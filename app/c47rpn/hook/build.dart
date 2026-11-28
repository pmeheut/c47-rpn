// SPDX-License-Identifier: GPL-3.0-only
// Builds and bundles the two C47 engine libraries (C47 and R47 builds) for the app's target,
// with native/build_gmp.sh and native/build_engine.sh (they skip what is up to date).
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

String? targetName(CodeConfig code) {
  final arch = code.targetArchitecture;
  switch (code.targetOS) {
    case OS.macOS:
      return arch == Architecture.arm64 ? 'mac' : 'mac-x64';
    case OS.iOS:
      if (code.iOS.targetSdk != IOSSdk.iPhoneSimulator) return 'ios';
      return arch == Architecture.x64 ? 'ios-sim-x64' : 'ios-sim';
    case OS.android:
      return switch (arch) {
        Architecture.arm64 => 'android-arm64',
        Architecture.arm => 'android-arm',
        Architecture.x64 => 'android-x64',
        _ => null,
      };
    case OS.linux:
      return arch == Architecture.x64 ? 'linux-x64' : null;
    case OS.windows:
      return switch (arch) {
        Architecture.x64 => 'windows-x64',
        Architecture.arm64 => 'windows-arm64',
        _ => null,
      };
    default:
      return null;
  }
}

Future<void> run(Uri repo, String script, List<String> args) async {
  final r = await Process.run('${repo.toFilePath()}native/$script', args, workingDirectory: repo.toFilePath());
  if (r.exitCode != 0) {
    throw StateError('native/$script ${args.join(' ')} failed:\n${r.stdout}\n${r.stderr}');
  }
}

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final target = targetName(code);
    if (target == null) {
      throw UnsupportedError('C47 RPN: no engine build for ${code.targetOS} ${code.targetArchitecture} yet');
    }
    final repo = input.packageRoot.resolve('../../');
    // Windows builds nothing: the DLLs are cross-compiled on the Mac (native/build_windows.sh).
    final windows = code.targetOS == OS.windows;
    if (!windows) await run(repo, 'build_gmp.sh', [target]);
    final ext = code.targetOS == OS.android || code.targetOS == OS.linux ? 'so' : 'dylib';
    for (final model in ['c47', 'r47']) {
      if (!windows) await run(repo, 'build_engine.sh', [model, target]);
      final built = File.fromUri(repo.resolve(windows
          ? 'native/prebuilt/$target/c47engine_$model.dll'
          : 'build/$target/$model/libc47engine_$model.$ext'));
      if (windows) output.dependencies.add(built.uri);
      // Flutter's copy into the app (iOS framework, Android jniLibs) only notices a new library
      // path, not a rebuilt file at the same path: the 2026-11-28 phone builds shipped the
      // previous day's engine (grey screen on the iPhone). So each build gets its own folder.
      final stamp = built.lastModifiedSync().millisecondsSinceEpoch;
      final shipDir = Directory.fromUri(repo.resolve('build/$target/$model/ship/'));
      final lib = shipDir.uri.resolve('$stamp/${built.uri.pathSegments.last}');
      if (!File.fromUri(lib).existsSync()) {
        if (shipDir.existsSync()) shipDir.deleteSync(recursive: true);
        Directory.fromUri(lib.resolve('.')).createSync(recursive: true);
        built.copySync(lib.toFilePath());
      }
      output.assets.code.add(CodeAsset(
        package: input.packageName,
        name: 'engine_$model',
        linkMode: DynamicLoadingBundled(),
        file: lib,
      ));
      output.dependencies.add(lib);
    }
    // Every source file, not the folders: a folder dependency only notices files added or removed,
    // so an edited .c file would ship last build's library.
    if (windows) return;
    for (final dir in ['engine/src/c47', 'native']) {
      for (final f in Directory.fromUri(repo.resolve('$dir/')).listSync(recursive: true)) {
        if (f is File && RegExp(r'\.(c|h|sh|txt|map)$').hasMatch(f.path)) output.dependencies.add(f.uri);
      }
    }
  });
}

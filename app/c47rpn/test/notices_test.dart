// SPDX-License-Identifier: GPL-3.0-only
// About › licences lists what the app contains besides Flutter's packages (NOTICES.md).
import 'package:c47rpn/src/notices.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the licences page has GMP, the C47 font, mingw-w64 and LLVM', () async {
    registerNotices();
    final found = <String, String>{};
    await for (final l in LicenseRegistry.licenses) {
      for (final p in l.packages) {
        found[p] = l.paragraphs.map((x) => x.text).join('\n');
      }
    }
    for (final name in notices.keys) {
      expect(found[name], isNotNull, reason: name);
      expect(found[name]!.length, greaterThan(100), reason: name);
    }
    expect(found['GMP'], contains('LESSER GENERAL PUBLIC LICENSE'));
    expect(found['mingw-w64 runtime, winpthreads'], contains('Lockless Inc.'));
    expect(found['decNumber'], contains('ICU License'));
    expect(found['PCG random numbers'], contains('Apache License'));
  });
}

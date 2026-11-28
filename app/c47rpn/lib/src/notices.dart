// SPDX-License-Identifier: GPL-3.0-only
// The licences of what C47 RPN contains besides Flutter and its packages (those Flutter lists itself),
// for About › licences. The texts are in assets/notices; NOTICES.md at the repo's root lists them.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const notices = {
  'C47 RPN and the C47 engine': 'gpl-3.0.txt',
  'C47 font': 'c47-font.txt',
  'GMP': 'gmp.txt',
  'decNumber': 'decnumber.txt',
  'PCG random numbers': 'pcg.txt',
  'mingw-w64 runtime, winpthreads': 'mingw-w64.txt',
  'LLVM compiler-rt': 'llvm.txt',
};

void registerNotices() {
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: name, value: file) in notices.entries) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/notices/$file'));
    }
  });
}

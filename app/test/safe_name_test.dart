import 'dart:io';

import 'package:datovka/data/ai.dart';
import 'package:datovka/data/safe_name.dart';
import 'package:datovka/data/user_error.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a sender\'s file name cannot leave the folder', () {
    expect(safeFileName('../../.bashrc'), '_.._.bashrc');
    expect(safeFileName(r'..\..\Startup\x.bat'), r'_.._Startup_x.bat');
    expect(safeFileName('C:\\x.txt'), 'C__x.txt');
    expect(safeFileName('..'), 'priloha');
    expect(safeFileName('.skryty'), 'skryty');
    expect(safeFileName('con.txt'), '_con.txt');
    expect(safeFileName('a\nb\x1b[0m.pdf'), 'ab[0m.pdf');
    expect(safeFileName('Smlouva č. 5 (kopie).pdf'), 'Smlouva č. 5 (kopie).pdf');
    for (final n in ['../x', r'a\b', '..', 'x/../../y']) {
      final s = safeFileName(n);
      expect(s.contains('/') || s.contains(r'\') || s == '..', isFalse);
    }
  });

  test('a temporary file name has nothing a command line reads', () {
    expect(tempFileName('x&calc&.pdf'), 'x_calc_.pdf');
    expect(tempFileName('a|b^c%PATH%<>"!.txt'), 'a_b_c_PATH_____.txt');
    expect(tempFileName('Příloha č. 1.pdf'), 'Příloha č. 1.pdf');
  });

  test('saving never overwrites a file that is there', () {
    final dir = Directory.systemTemp.createTempSync('datovka-test-');
    try {
      final first = freePath(dir.path, 'a.pdf');
      expect(first, '${dir.path}${Platform.pathSeparator}a.pdf');
      File(first).writeAsStringSync('1');
      final second = freePath(dir.path, 'a.pdf');
      expect(second, '${dir.path}${Platform.pathSeparator}a (2).pdf');
      File(second).writeAsStringSync('2');
      expect(freePath(dir.path, 'a.pdf'), endsWith('a (3).pdf'));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('a model address is https, or http on this computer only', () {
    for (final ok in [
      'https://api.example.com/v1',
      'http://127.0.0.1:11434/v1',
      'http://localhost:1234/v1',
      'http://[::1]:8080/v1',
    ]) {
      checkAssistantUrl(ok);
    }
    for (final bad in [
      'http://192.168.1.5:11434/v1',
      'http://example.com/v1',
      'http://localhost.example.com/v1',
      'http://127.0.0.1.example.com/v1',
    ]) {
      expect(() => checkAssistantUrl(bad), throwsA(isA<UserError>()), reason: bad);
    }
  });
}

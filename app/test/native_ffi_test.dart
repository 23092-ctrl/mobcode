import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/core/native_core.dart';
import 'package:path/path.dart' as p;

/// Runs only when libmobcode_core is on the library path:
///   LD_LIBRARY_PATH=../core/target/release flutter test test/native_ffi_test.dart
void main() {
  final native = NativeCore.available;

  test(
    'native search honours .gitignore and matches the Dart contract',
    () async {
      final dir = await Directory.systemTemp.createTemp('mobcode');
      addTearDown(() => dir.delete(recursive: true));
      Directory(p.join(dir.path, 'src')).createSync();
      File(p.join(dir.path, 'src/main.rs')).writeAsStringSync('fn main() {\n    let Total = 1;\n}\n');
      File(p.join(dir.path, 'debug.log')).writeAsStringSync('total');
      File(p.join(dir.path, '.gitignore')).writeAsStringSync('*.log\n');
      final r = await searchProject(dir.path, 'total');
      expect(r.native, isTrue);
      expect(r.hits.map((h) => h.path), ['src/main.rs']);
      expect((r.hits.single.line, r.hits.single.col), (1, 8));
      expect(await findFiles(dir.path, 'main'), ['src/main.rs']);
    },
    skip: native ? false : 'libmobcode_core not on the library path',
  );

  test('native errors surface as exceptions, not crashes', () {
    expect(() => NativeCore.instance!.search('/', {'query': '(', 'regex': true}), throwsStateError);
  }, skip: native ? false : 'libmobcode_core not on the library path');
}

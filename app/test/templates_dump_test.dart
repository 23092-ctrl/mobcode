import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/workspace/templates.dart';
import 'package:path/path.dart' as p;

/// Exports every project template, rendered, for the Alpine conformance
/// bench (tools/conformance). Only runs with `MOBCODE_DUMP_TEMPLATES=<dir>`.
void main() {
  final out = Platform.environment['MOBCODE_DUMP_TEMPLATES'];
  test('dump templates', () async {
    for (final t in projectTemplates) {
      for (final MapEntry(key: rel, value: content) in t.render('demo').entries) {
        final f = File(p.join(out!, t.id, rel));
        await f.parent.create(recursive: true);
        await f.writeAsString(content);
      }
    }
  }, skip: out == null ? 'set MOBCODE_DUMP_TEMPLATES' : false);
}

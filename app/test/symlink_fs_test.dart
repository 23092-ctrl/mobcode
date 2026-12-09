import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:path/path.dart' as p;

/// Regression: a project with symbolic links (node_modules/.bin, .venv)
/// crashed the explorer with "type '_Link' is not a subtype of type 'File'".
void main() {
  test('listing and deleting symbolic links', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode_links');
    addTearDown(() => dir.delete(recursive: true));
    await File(p.join(dir.path, 'real.txt')).writeAsString('hello');
    await Directory(p.join(dir.path, 'lib')).create();
    await Link(p.join(dir.path, 'file-link')).create(p.join(dir.path, 'real.txt'));
    await Link(p.join(dir.path, 'dir-link')).create(p.join(dir.path, 'lib'));
    await Link(p.join(dir.path, 'broken-link')).create(p.join(dir.path, 'missing'));

    final fs = LocalFs(dir.path);
    final byName = {for (final e in await fs.list(dir.path)) e.name: e};
    expect(byName['file-link']!.isDir, isFalse);
    expect(byName['file-link']!.size, 5);
    expect(byName['dir-link']!.isDir, isTrue);
    expect(byName['broken-link']!.isDir, isFalse);
    expect(byName['broken-link']!.size, 0);

    await fs.delete(p.join(dir.path, 'dir-link'), isDir: true);
    expect(Directory(p.join(dir.path, 'lib')).existsSync(), isTrue, reason: 'the target is never deleted');
    expect(FileSystemEntity.isLinkSync(p.join(dir.path, 'dir-link')), isFalse);
  });
}

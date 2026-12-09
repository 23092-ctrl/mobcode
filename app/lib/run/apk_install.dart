import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../workspace/project_fs.dart';

final _apkPath = RegExp(r'''(?:^|[\s'"(])((?:[\w.~-]+/)*[\w.-]+\.apk)\b''');
final _ansi = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]');

/// Path of an APK announced by a build tool ("✓ Built build/app/outputs/
/// flutter-apk/app-release.apk (21.6MB)", Gradle/EAS output). Null if none.
String? detectApkPath(String output) {
  String? found;
  for (final m in _apkPath.allMatches(output.replaceAll(_ansi, ''))) {
    found = m.group(1);
  }
  return found;
}

enum ApkInstallResult { started, needsPermission }

/// Copies (local) or downloads (SFTP) the APK into the app cache, then opens
/// the system installer. [path] is in the namespace of [fs].
Future<ApkInstallResult> installApk(ProjectFs fs, String path) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'apk'));
  await dir.create(recursive: true);
  final dest = File(p.join(dir.path, fs.ctx.basename(path)));
  if (fs is SftpFs) {
    final f = await fs.sftp.open(path);
    try {
      final sink = dest.openWrite();
      await sink.addStream(f.read());
      await sink.close();
    } finally {
      await f.close();
    }
  } else {
    await File(path).copy(dest.path);
  }
  final r = await const MethodChannel('mobcode/platform').invokeMethod<String>('installApk', {'path': dest.path});
  return r == 'permission' ? ApkInstallResult.needsPermission : ApkInstallResult.started;
}

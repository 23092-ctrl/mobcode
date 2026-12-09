import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// `KEY=VALUE` lines (comments `#`, blank lines ignored). Invalid keys skipped.
Map<String, String> parseEnvFile(String text) {
  final env = <String, String>{};
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    final key = eq > 0 ? line.substring(0, eq).trim() : '';
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(key)) continue;
    var value = line.substring(eq + 1).trim();
    if (value.length >= 2 && (value[0] == '"' || value[0] == "'") && value.endsWith(value[0])) {
      value = value.substring(1, value.length - 1);
    }
    env[key] = value;
  }
  return env;
}

/// Variables shared by every project (API keys for AI agents, cloud tokens).
/// Kept in the app's private storage; project `.mobcode/env` overrides them.
class GlobalEnv {
  static File? _override;

  /// Tests point the store at a temporary file.
  static set fileForTesting(File f) => _override = f;

  static Future<File> _file() async =>
      _override ?? File(p.join((await getApplicationSupportDirectory()).path, 'global.env'));

  static Future<String> readText() async {
    try {
      return await (await _file()).readAsString();
    } catch (_) {
      return '';
    }
  }

  static Future<void> writeText(String text) async {
    final f = await _file();
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }

  static Future<Map<String, String>> load() async => parseEnvFile(await readText());
}

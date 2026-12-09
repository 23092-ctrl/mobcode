import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n.dart';

/// A remote workspace host. Non-secret fields live in SharedPreferences;
/// the password / private key lives only in the Android Keystore.
class SshProfile {
  final String id;
  final String name;
  final String host;
  final int port;
  final String user;
  final bool useKey;

  const SshProfile({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    required this.user,
    this.useKey = false,
  });

  String get label => '$user@$host${port == 22 ? '' : ':$port'}';

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'port': port, 'user': user, 'useKey': useKey};

  factory SshProfile.fromJson(Map<String, dynamic> j) => SshProfile(
    id: j['id'] as String,
    name: j['name'] as String,
    host: j['host'] as String,
    port: (j['port'] as num?)?.toInt() ?? 22,
    user: j['user'] as String,
    useKey: (j['useKey'] as bool?) ?? false,
  );
}

class HostKeyMismatch implements Exception {
  final String host;
  HostKeyMismatch(this.host);
  @override
  String toString() =>
      tr('The host key of $host changed since the first connection. Connection refused (possible interception). Delete the remembered key in the profile if the server was reinstalled.', "La clé d'hôte de $host a changé depuis la première connexion. Connexion refusée "
      '(possible interception). Supprimez la clé mémorisée dans le profil si le serveur a été réinstallé.');
}

class SshProfileStore {
  static const _profilesKey = 'ssh_profiles';
  static const _secure = FlutterSecureStorage();

  Future<List<SshProfile>> list() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profilesKey);
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => SshProfile.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<SshProfile?> get(String id) async {
    for (final p in await list()) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> save(SshProfile profile, {String? secret}) async {
    final all = (await list()).where((p) => p.id != profile.id).toList()..add(profile);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profilesKey, jsonEncode(all.map((p) => p.toJson()).toList()));
    if (secret != null) await _secure.write(key: 'ssh_secret_${profile.id}', value: secret);
  }

  Future<void> delete(String id) async {
    final all = (await list()).where((p) => p.id != id).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profilesKey, jsonEncode(all.map((p) => p.toJson()).toList()));
    await prefs.remove('ssh_hostkey_$id');
    await _secure.delete(key: 'ssh_secret_$id');
  }

  Future<void> forgetHostKey(String id) async => (await SharedPreferences.getInstance()).remove('ssh_hostkey_$id');

  /// Opens an authenticated client. Host keys are pinned on first use (TOFU):
  /// a later mismatch throws [HostKeyMismatch] instead of connecting.
  Future<SSHClient> connect(SshProfile p) async {
    final prefs = await SharedPreferences.getInstance();
    final secret = await _secure.read(key: 'ssh_secret_${p.id}');
    final socket = await SSHSocket.connect(p.host, p.port, timeout: const Duration(seconds: 15));
    var mismatch = false;
    final client = SSHClient(
      socket,
      username: p.user,
      onVerifyHostKey: (type, Uint8List fingerprint) {
        final fp = '$type:${base64.encode(fingerprint)}';
        final known = prefs.getString('ssh_hostkey_${p.id}');
        if (known == null) {
          prefs.setString('ssh_hostkey_${p.id}', fp);
          return true;
        }
        mismatch = known != fp;
        return !mismatch;
      },
      identities: p.useKey && secret != null ? SSHKeyPair.fromPem(secret) : null,
      onPasswordRequest: p.useKey ? null : () => secret,
    );
    try {
      await client.authenticated;
    } catch (_) {
      client.close();
      if (mismatch) throw HostKeyMismatch(p.host);
      rethrow;
    }
    return client;
  }
}

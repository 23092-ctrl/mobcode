import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'linuxenv/linux_env.dart';
import 'plugins/activation.dart';
import 'plugins/registry.dart';
import 'run/ssh_profiles.dart';
import 'settings/editor_settings.dart';
import 'workspace/projects.dart';

/// Process-wide services, initialised once at startup.
class AppServices {
  AppServices._(this.registry, this.userPluginsDir, this.settings);

  static late AppServices instance;

  final PluginRegistry registry;

  /// Drop `<id>/plugin.json` here to add or override a plugin.
  final Directory userPluginsDir;
  final EditorSettingsStore settings;
  final projects = ProjectStore();
  final ssh = SshProfileStore();

  @visibleForTesting
  static AppServices forTesting(PluginRegistry registry, Directory userPluginsDir) =>
      instance = AppServices._(registry, userPluginsDir, EditorSettingsStore());

  static Future<AppServices> init() async {
    final registry = PluginRegistry();
    final bundle = jsonDecode(await rootBundle.loadString('assets/plugins_bundle.json')) as List;
    registry.addAllFromJson(bundle);

    final support = await getApplicationSupportDirectory();
    final userDir = Directory(p.join(support.path, 'plugins'));
    await userDir.create(recursive: true);
    await registry.loadDir(userDir); // user plugins override built-ins

    await PluginActivation.instance.load();
    await LinuxEnv.instance.init(projectsRoot: (await ProjectStore.projectsDir()).path);
    return instance = AppServices._(registry, userDir, await EditorSettingsStore.load());
  }

  Future<void> reloadPlugins() async {
    final bundle = jsonDecode(await rootBundle.loadString('assets/plugins_bundle.json')) as List;
    registry.errors.clear();
    registry.addAllFromJson(bundle);
    await registry.loadDir(userPluginsDir);
  }
}

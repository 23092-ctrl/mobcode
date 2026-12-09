import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'plugin.dart';

/// Deploy targets and stand-alone tools (AI agents, reverse engineering,
/// embedded toolchains…) apply to any project, so they are not detected:
/// the user activates the ones they use and only those appear in Run (a
/// project marker such as vercel.json or CLAUDE.md shows one too).
bool isOnDemand(PluginManifest m) =>
    m.kind == PluginKind.deploy || (m.kind == PluginKind.tool && m.extends_.isEmpty);

class PluginActivation {
  PluginActivation._();
  static final instance = PluginActivation._();

  static const _key = 'activePlugins';
  static const defaults = {'git', 'ssh-rsync'};

  final active = ValueNotifier<Set<String>>(defaults);

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getStringList(_key);
      if (v != null) active.value = v.toSet();
    } catch (_) {
      // No storage (tests): keep the defaults.
    }
  }

  bool isActive(String id) => active.value.contains(id);

  Future<void> set(String id, bool on) async {
    final next = {...active.value};
    on ? next.add(id) : next.remove(id);
    active.value = next;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, next.toList()..sort());
    } catch (_) {}
  }
}

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// UI language: 'en' or 'fr'. Follows the phone (French phones get French) unless the user
/// picks one in Settings.
final appLanguage = ValueNotifier<String>(_systemLanguage());

const _prefKey = 'ui_language'; // 'system', 'en' or 'fr'

String _systemLanguage() =>
    PlatformDispatcher.instance.locale.languageCode == 'fr' ? 'fr' : 'en';

/// Picks the string for the current language. Both are written inline so interpolations
/// stay next to their text.
String tr(String en, String fr) => appLanguage.value == 'fr' ? fr : en;

/// What the user picked: 'system', 'en' or 'fr'.
String languageSetting = 'system';

Future<void> loadLanguage() async {
  final p = await SharedPreferences.getInstance();
  languageSetting = p.getString(_prefKey) ?? 'system';
  appLanguage.value = _resolve(languageSetting);
}

/// Saves the choice and rebuilds every screen in place (open editors keep their state).
Future<void> setLanguage(String setting) async {
  languageSetting = setting;
  appLanguage.value = _resolve(setting);
  WidgetsBinding.instance.reassembleApplication();
  await (await SharedPreferences.getInstance()).setString(_prefKey, setting);
}

String _resolve(String setting) => setting == 'system' ? _systemLanguage() : setting;

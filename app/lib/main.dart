import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_services.dart';
import 'l10n.dart';
import 'ui/home_screen.dart';
import 'ui/theme/ide_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Ide.panel,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Ide.panel,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  await loadLanguage();
  await AppServices.init();
  runApp(const MobCodeApp());
}

class MobCodeApp extends StatelessWidget {
  const MobCodeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MobCode',
      debugShowCheckedModeBanner: false,
      theme: Ide.theme(),
      home: const HomeScreen(),
    );
  }
}

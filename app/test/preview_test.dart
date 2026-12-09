import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/apk_install.dart';
import 'package:mobcode/run/preview.dart';

void main() {
  test('detects dev-server URLs from common tools, normalized to 127.0.0.1', () {
    expect(detectLocalUrl('  ➜  Local:   \x1b[36mhttp://localhost:\x1b[1m5173\x1b[22m/\x1b[39m'), Uri.parse('http://127.0.0.1:5173/'));
    expect(detectLocalUrl(' * Running on http://0.0.0.0:8000 (Press CTRL+C to quit)'), Uri.parse('http://127.0.0.1:8000/'));
    expect(detectLocalUrl('Starting development server at http://127.0.0.1:8000/'), Uri.parse('http://127.0.0.1:8000/'));
    expect(detectLocalUrl('Uvicorn running on http://0.0.0.0:8000.'), Uri.parse('http://127.0.0.1:8000/'));
    expect(detectLocalUrl('serving at http://[::]:3000/app'), Uri.parse('http://127.0.0.1:3000/app'));
    expect(detectLocalUrl('Serveur prêt sur http://localhost:3000'), Uri.parse('http://127.0.0.1:3000/'));
  });

  test('ignores non-local URLs and garbage', () {
    expect(detectLocalUrl('see https://example.com:8080/docs'), isNull);
    expect(detectLocalUrl('nothing here'), isNull);
    expect(detectLocalUrl('http://localhost:99999'), isNull);
  });

  test('the last URL printed wins (Vite prints Local then Network)', () {
    expect(detectLocalUrl('http://localhost:5173/\nhttp://localhost:5174/'), Uri.parse('http://127.0.0.1:5174/'));
  });

  test('detects built APK paths from Flutter / Gradle / Expo output', () {
    expect(
      detectApkPath('\x1b[32m✓\x1b[0m Built build/app/outputs/flutter-apk/app-release.apk (21.6MB)'),
      'build/app/outputs/flutter-apk/app-release.apk',
    );
    expect(detectApkPath("APK: 'app/build/outputs/apk/debug/app-debug.apk'"), 'app/build/outputs/apk/debug/app-debug.apk');
    expect(detectApkPath('Saved to ~/builds/my-app.apk'), '~/builds/my-app.apk');
    expect(detectApkPath('BUILD SUCCESSFUL in 2m'), isNull);
  });
}

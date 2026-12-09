import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/l10n.dart';
import 'package:mobcode/ui/widgets/ide_widgets.dart';

void main() {
  tearDown(() => appLanguage.value = 'en');

  test('tr picks the current language', () {
    appLanguage.value = 'en';
    expect(tr('Save', 'Enregistrer'), 'Save');
    appLanguage.value = 'fr';
    expect(tr('Save', 'Enregistrer'), 'Enregistrer');
  });

  test('domain labels follow the language', () {
    appLanguage.value = 'en';
    expect(domainById('game')!.label, 'Games');
    appLanguage.value = 'fr';
    expect(domainById('game')!.label, 'Jeux');
  });
}

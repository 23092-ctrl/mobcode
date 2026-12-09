import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/workbench/emmet.dart';

void main() {
  test('expansions', () {
    expect(expandEmmet('div#app.card.big'), '<div id="app" class="card big">|</div>');
    expect(expandEmmet(r'ul>li.item$*3'), '<ul>\n  <li class="item1">|</li>\n  <li class="item2"></li>\n  <li class="item3"></li>\n</ul>');
    expect(expandEmmet('a[href=#top]{Haut}'), '<a href="#top">Haut</a>|');
    expect(expandEmmet('img'), '<img src="|" alt="">');
    expect(expandEmmet('section>h2{Titre}+p^footer'), '<section>\n  <h2>Titre</h2>\n  <p>|</p>\n</section>\n<footer></footer>');
    expect(expandEmmet('ul>.x'), '<ul>\n  <li class="x">|</li>\n</ul>', reason: 'implicit li');
    expect(expandEmmet('!'), startsWith('<!DOCTYPE html>'));
    expect(expandEmmet('>ul'), isNull);
  });

  test('abbreviation before the cursor', () {
    expect(emmetAbbreviation('    ul>li*2'), 'ul>li*2');
    expect(emmetAbbreviation('<p>Hello div.x'), 'div.x');
    expect(emmetAbbreviation('a[title=a b]{x y}'), 'a[title=a b]{x y}');
    expect(emmetAbbreviation('   '), isNull);
  });
}

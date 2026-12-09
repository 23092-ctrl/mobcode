import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/workspace/replace.dart';

void main() {
  test('literal, case, regex groups', () {
    expect(replaceInText('Foo foo FOO', 'foo', 'bar'), ('bar bar bar', 3));
    expect(replaceInText('Foo foo', 'foo', 'bar', caseSensitive: true), ('Foo bar', 1));
    expect(replaceInText('a.b a+b', 'a.b', 'x'), ('x a+b', 1), reason: 'literal dot');
    expect(replaceInText('getUser getItem', r'get(\w+)', r'fetch$1', regex: true), ('fetchUser fetchItem', 2));
    expect(replaceInText('v=1', r'(?<k>\w)=(\d)', r'${k}: $2 $$', regex: true), (r'v: 1 $', 1));
    expect(replaceInText('x', '', 'y'), ('x', 0));
  });
}

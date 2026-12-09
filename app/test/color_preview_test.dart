import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/workbench/diagnostic_spans.dart';

void main() {
  test('CSS colour literals', () {
    expect(parseCssColor('#3574f0'), const Color(0xFF3574F0));
    expect(parseCssColor('#fff'), const Color(0xFFFFFFFF));
    expect(parseCssColor('#11223380'), const Color(0x80112233), reason: 'RRGGBBAA → AARRGGBB');
    expect(parseCssColor('rgb(255, 0, 0)'), const Color(0xFFFF0000));
    expect(parseCssColor('rgba(0 128 0 / 50%)')!.a, closeTo(0.5, 0.01));
    expect(parseCssColor('hsl(120, 100%, 50%)'), const Color(0xFF00FF00));
    final found = colorLiterals('a { color: #fff; border: 1px solid rgb(1,2,3); } #id { }');
    expect(found.map((f) => f.$3), [const Color(0xFFFFFFFF), const Color(0xFF010203)], reason: '#id is not a colour');
  });

  test('swatch keeps the text and the syntax colour around it', () {
    const line = 'color: #ff0000;';
    final span = const TextSpan(
      children: [
        TextSpan(text: 'color', style: TextStyle(color: Color(0xFF00AAFF))),
        TextSpan(text: ': #ff0000;'),
      ],
    );
    final out = restyleRanges(span, colorSwatchRanges(line));
    final leaves = out.children!.cast<TextSpan>();
    expect(leaves.map((l) => l.text).join(), line);
    expect(leaves.first.style!.color, const Color(0xFF00AAFF));
    final swatch = leaves.firstWhere((l) => l.text == '#ff0000');
    expect(swatch.style!.backgroundColor, const Color(0xFFFF0000));
    expect(swatch.style!.color, const Color(0xFFFFFFFF), reason: 'readable on red');
  });
}

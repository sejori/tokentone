import 'package:flutter_test/flutter_test.dart';
import 'package:tokentone/speech_chunker.dart';

/// Feeds [text] in [size]-character deltas, like a token stream.
List<String> run(String text, {int size = 3}) {
  final c = SpeechChunker();
  final out = <String>[];
  for (var i = 0; i < text.length; i += size) {
    out.addAll(c.add(text.substring(i, (i + size).clamp(0, text.length))));
  }
  return out..addAll(c.flush());
}

void main() {
  test('emits each sentence as soon as it is complete', () {
    final c = SpeechChunker();
    expect(c.add('Hello there. How'), ['Hello there.']);
    expect(c.add(' are you?'), isEmpty);
    expect(c.add(' Good'), ['How are you?']);
    expect(c.flush(), ['Good']);
  });

  test('splits on newlines and keeps closing quotes', () {
    expect(run('He said "stop." Then left\nNext line'), [
      'He said "stop."',
      'Then left',
      'Next line',
    ]);
  });

  test('drops inline reasoning, even split across deltas', () {
    for (final size in [1, 2, 5, 50]) {
      expect(
        run('<think>secret plan. More.</think>The answer is four.', size: size),
        ['The answer is four.'],
        reason: 'delta size $size',
      );
    }
  });

  test('replaces code blocks with a spoken note', () {
    for (final size in [1, 4, 100]) {
      expect(
        run(
          'Here you go:\n```python\nprint("hi. there")\n```\nRun it.',
          size: size,
        ),
        ['Here you go:', 'I have put the code on screen.', 'Run it.'],
        reason: 'delta size $size',
      );
    }
  });

  test('strips markdown', () {
    expect(
      run(
        '## Title\n- **Bold** item\n1. See [docs](https://x.y).\n---\n'
        '| a | b |\n|---|---|\n`x` done.',
      ),
      ['Title', 'Bold item', 'See docs.', 'a, b', 'x done.'],
    );
  });

  test('does not split on list numbers, titles or abbreviations', () {
    expect(run('Ask Dr. Smith, e.g. today. It is. Done'), [
      'Ask Dr. Smith, e.g. today.',
      'It is.',
      'Done',
    ]);
  });

  test('unterminated reasoning is never spoken', () {
    expect(run('<think>still thinking about it'), isEmpty);
  });

  test('a lone backtick or angle bracket is still spoken', () {
    expect(run('Use 3 < 4 and `x`.', size: 1), ['Use 3 < 4 and x.']);
  });
}

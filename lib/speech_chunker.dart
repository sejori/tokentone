/// Turns a stream of model text deltas into speakable sentences.
///
/// The model's output is streamed token by token. To get the first audio out
/// as early as possible we hand text-to-speech one sentence at a time, as soon
/// as each sentence is complete. Along the way we drop anything that should
/// never be read aloud:
///
/// * `<think>...</think>` reasoning blocks (for models that inline them rather
///   than sending `reasoning_content`, which the client already ignores);
/// * fenced code blocks, replaced by a short spoken note;
/// * markdown syntax (emphasis, headings, list markers, links, table pipes).
class SpeechChunker {
  SpeechChunker({this.codeNotice = 'I have put the code on screen.'});

  /// Spoken in place of each fenced code block.
  final String codeNotice;

  static const _thinkOpen = '<think>';
  static const _thinkClose = '</think>';
  static const _fence = '```';

  /// Text received but not yet classified (may end in a partial tag/fence).
  String _pending = '';

  /// Prose waiting for a sentence boundary.
  String _sentence = '';

  bool _inThink = false;
  bool _inCode = false;

  /// Sentence boundary: terminal punctuation (plus closing quotes/brackets)
  /// followed by whitespace, or any newline.
  static final _boundary = RegExp(r'''([.!?…]["'”’)\]]*)\s+|\n+''');

  /// Text that ends in a full stop but is not a sentence: a list number on
  /// its own ("1."), a title ("Dr.") or a dotted abbreviation ("e.g.").
  static final _notSentence = RegExp(
    r'(?:^\d+|(?:^|\s)(?:Dr|Mr|Mrs|Ms|St|vs)|\p{L}\.\p{L})\.$',
    unicode: true,
  );

  /// Adds a delta and returns any sentences that are now complete.
  List<String> add(String delta) {
    _pending += delta;
    final out = <String>[];
    _drain(out, flushing: false);
    return out;
  }

  /// Call once the stream ends. Returns whatever is left.
  List<String> flush() {
    final out = <String>[];
    _drain(out, flushing: true);
    if (!_inThink && !_inCode) {
      _sentence += _pending;
    }
    _pending = '';
    _emit(_sentence, out);
    _sentence = '';
    return out;
  }

  void _drain(List<String> out, {required bool flushing}) {
    while (_pending.isNotEmpty) {
      if (_inThink) {
        final end = _pending.indexOf(_thinkClose);
        if (end < 0) {
          _pending = _keepTail(_pending, _thinkClose.length - 1);
          return;
        }
        _pending = _pending.substring(end + _thinkClose.length);
        _inThink = false;
        continue;
      }
      if (_inCode) {
        final end = _pending.indexOf(_fence);
        if (end < 0) {
          _pending = _keepTail(_pending, _fence.length - 1);
          return;
        }
        _pending = _pending.substring(end + _fence.length);
        _inCode = false;
        continue;
      }

      final think = _pending.indexOf(_thinkOpen);
      final fence = _pending.indexOf(_fence);
      final special = _firstNonNegative(think, fence);

      if (special < 0) {
        // No marker yet. Hold back a tail that could be the start of one.
        final hold = flushing ? 0 : _partialMarkerLength(_pending);
        _sentence += _pending.substring(0, _pending.length - hold);
        _pending = _pending.substring(_pending.length - hold);
        _splitSentences(out);
        return;
      }

      _sentence += _pending.substring(0, special);
      if (special == think) {
        _pending = _pending.substring(special + _thinkOpen.length);
        _inThink = true;
      } else {
        _pending = _pending.substring(special + _fence.length);
        _inCode = true;
        // Whatever preceded the code is a complete thought.
        _splitSentences(out);
        _emit(_sentence, out);
        _sentence = '';
        out.add(codeNotice);
      }
      _splitSentences(out);
    }
  }

  void _splitSentences(List<String> out) {
    var from = 0;
    for (final m in _boundary.allMatches(_sentence)) {
      final end = m.start + (m[1]?.length ?? 0);
      final candidate = _sentence.substring(from, end);
      if (m[1] != null && _notSentence.hasMatch(candidate.trim())) continue;
      _emit(candidate, out);
      from = m.end;
    }
    _sentence = _sentence.substring(from);
  }

  void _emit(String raw, List<String> out) {
    final cleaned = cleanMarkdown(raw);
    if (cleaned.isNotEmpty) out.add(cleaned);
  }

  static int _firstNonNegative(int a, int b) {
    if (a < 0) return b;
    if (b < 0) return a;
    return a < b ? a : b;
  }

  static String _keepTail(String s, int n) =>
      s.length <= n ? s : s.substring(s.length - n);

  /// Length of the longest suffix of [s] that is a proper prefix of a marker.
  static int _partialMarkerLength(String s) {
    var best = 0;
    for (final marker in const [_thinkOpen, _fence]) {
      for (var len = marker.length - 1; len > best; len--) {
        if (s.endsWith(marker.substring(0, len))) {
          best = len;
          break;
        }
      }
    }
    return best;
  }

  static final _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
  static final _heading = RegExp(r'^\s{0,3}#{1,6}\s+');
  static final _bullet = RegExp(r'^\s*(?:[-*+•]|\d+[.)])\s+');
  static final _tableRule = RegExp(r'^\s*\|?\s*:?-{2,}');
  static final _emphasis = RegExp(r'[*_`~]+');
  static final _spaces = RegExp(r'\s+');

  /// Strips markdown syntax so text-to-speech reads only the words.
  static String cleanMarkdown(String raw) {
    var s = raw.trim();
    if (_tableRule.hasMatch(s)) return '';
    s = s.replaceAllMapped(_link, (m) => m[1] ?? '');
    s = s.replaceFirst(_heading, '');
    s = s.replaceFirst(_bullet, '');
    s = s.replaceAll(RegExp(r'\s*\|\s*'), ', ');
    s = s.replaceAll(_emphasis, '');
    s = s.replaceAll(_spaces, ' ').trim();
    s = s.replaceAll(RegExp(r'^[,\s]+|[,\s]+$'), '');
    // Nothing left worth saying (e.g. a lone "---").
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(s)) return '';
    return s;
  }
}

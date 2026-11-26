import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'doubleword_client.dart';
import 'speech.dart';
import 'speech_chunker.dart';

const systemPrompt =
    'You are TokenTone, a voice assistant. Everything you write is read aloud '
    'by text-to-speech, so answer the way a person talks: short spoken '
    'sentences, normally two to four. Never use markdown, lists, tables, '
    'headings or emoji. Write numbers, symbols and abbreviations the way you '
    'would say them. Only write code if the user explicitly asks for it.';

enum ConversationState { idle, listening, thinking, speaking }

class Turn {
  Turn(this.role, this.text, {this.interrupted = false});
  final String role; // 'user' | 'assistant'
  String text;
  bool interrupted;
}

/// Timestamps for one exchange. "End of speech" is approximated by the last
/// change to the live transcript, so the end-of-utterance pause is included
/// in [total], as the user experiences it.
class TurnTrace {
  DateTime? lastPartialAt;
  DateTime? transcriptAt;
  DateTime? firstTokenAt;
  DateTime? firstAudioAt;

  Duration? _since(DateTime? a, DateTime? b) =>
      a == null || b == null ? null : b.difference(a);

  /// Silence detection + final transcript.
  Duration? get endpointing => _since(lastPartialAt, transcriptAt);

  /// Request sent to first content token (network + queue + prefill).
  Duration? get timeToFirstToken => _since(transcriptAt, firstTokenAt);

  /// First token to first audible sentence (sentence wait + TTS start).
  Duration? get tokenToAudio => _since(firstTokenAt, firstAudioAt);

  /// End of the user's speech to the first sound of the reply.
  Duration? get total => _since(lastPartialAt, firstAudioAt);

  Map<String, int?> toJson() => {
    'endpointing_ms': endpointing?.inMilliseconds,
    'ttft_ms': timeToFirstToken?.inMilliseconds,
    'token_to_audio_ms': tokenToAudio?.inMilliseconds,
    'total_ms': total?.inMilliseconds,
  };
}

/// Press start once, then talk back and forth until stopped.
///
/// Half-duplex: the microphone is off while the reply is spoken, so the app
/// never transcribes itself. Tapping during a reply interrupts it and goes
/// straight back to listening.
class Conversation extends ChangeNotifier {
  Conversation({
    required this.client,
    required this.model,
    required this.input,
    required this.output,
  });

  final DoublewordClient client;
  final String model;
  final SpeechInput input;
  final SpeechOutput output;

  final turns = <Turn>[];
  ConversationState state = ConversationState.idle;
  String partial = '';
  String? error;
  String? notice;
  TurnTrace? lastTrace;

  bool _running = false;
  bool _initialised = false;
  _ActiveReply? _reply;

  bool get running => _running;

  Future<void> start() async {
    if (_running) return;
    error = null;
    notice = null;
    _running = true;
    notifyListeners();
    try {
      if (!_initialised) {
        await input.init();
        await output.init();
        _initialised = true;
      }
      await _loop();
      // The loop also ends on an API error; make sure the UI shows idle.
      _running = false;
      _setState(ConversationState.idle);
    } catch (e) {
      error = e.toString();
      await stop();
    }
  }

  /// Ends the conversation.
  Future<void> stop() async {
    _running = false;
    _reply?.cancel();
    await input.cancel();
    await output.stop();
    _setState(ConversationState.idle);
  }

  /// Cuts off the reply in progress and returns to listening.
  Future<void> interrupt() async {
    final reply = _reply;
    if (reply == null) return;
    reply.cancel();
    await output.stop();
  }

  Future<void> _loop() async {
    var silentListens = 0;
    while (_running) {
      final trace = TurnTrace();
      partial = '';
      _setState(ConversationState.listening);
      final heard = (await input.listenOnce(
        onPartial: (text) {
          partial = text;
          trace.lastPartialAt = DateTime.now();
          notifyListeners();
        },
      )).trim();
      trace.transcriptAt = DateTime.now();
      partial = '';
      if (!_running) break;

      if (heard.isEmpty) {
        // Nobody is talking. Stop rather than hold the microphone open.
        if (++silentListens >= 2) {
          notice = 'Paused after silence. Tap to carry on.';
          await stop();
          break;
        }
        continue;
      }
      silentListens = 0;
      turns.add(Turn('user', heard));
      await _respond(trace);
    }
  }

  Future<void> _respond(TurnTrace trace) async {
    _setState(ConversationState.thinking);
    final reply = _ActiveReply();
    _reply = reply;
    final turn = Turn('assistant', '');
    turns.add(turn);

    final messages = [
      const ChatMessage('system', systemPrompt),
      for (final t in turns.where((t) => t != turn && t.text.isNotEmpty))
        ChatMessage(t.role, t.text),
    ];

    final chunker = SpeechChunker();
    final sentences = StreamController<String>();
    final speaker = _speak(sentences.stream, reply, trace);

    final streamDone = Completer<void>();
    reply.subscription = client
        .streamChat(model: model, messages: messages)
        .listen(
          (delta) {
            trace.firstTokenAt ??= DateTime.now();
            turn.text += delta;
            chunker.add(delta).forEach(sentences.add);
            notifyListeners();
          },
          onError: (Object e) {
            error = e.toString();
            _running = false;
            if (!streamDone.isCompleted) streamDone.complete();
          },
          onDone: () {
            if (!streamDone.isCompleted) streamDone.complete();
          },
          cancelOnError: true,
        );
    reply.onCancel = () {
      if (!streamDone.isCompleted) streamDone.complete();
    };

    await streamDone.future;
    if (!reply.cancelled) chunker.flush().forEach(sentences.add);
    await sentences.close();
    await speaker;

    turn.interrupted = reply.cancelled;
    if (turn.text.isEmpty) turns.remove(turn);
    _reply = null;
    lastTrace = trace;
    debugPrint('tokentone.trace ${jsonEncode(trace.toJson())}');
    notifyListeners();
  }

  Future<void> _speak(
    Stream<String> sentences,
    _ActiveReply reply,
    TurnTrace trace,
  ) async {
    await for (final sentence in sentences) {
      if (reply.cancelled) continue; // drain without speaking
      _setState(ConversationState.speaking);
      await output.speak(
        sentence,
        onStart: () {
          trace.firstAudioAt ??= DateTime.now();
          notifyListeners();
        },
      );
    }
  }

  void _setState(ConversationState s) {
    state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _running = false;
    _reply?.cancel();
    super.dispose();
  }
}

class _ActiveReply {
  StreamSubscription<String>? subscription;
  void Function()? onCancel;
  bool cancelled = false;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    subscription?.cancel();
    onCancel?.call();
  }
}

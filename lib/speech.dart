import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Speech-to-text. Implementations must keep audio on the device.
///
/// The PoC uses the phone's built-in recogniser; the plan is to replace this
/// with bundled open models (e.g. Whisper/Moonshine via sherpa-onnx).
abstract class SpeechInput {
  Future<void> init();

  /// Listens for one utterance and completes with its transcript, or an empty
  /// string if nothing was heard. [onPartial] receives live transcripts.
  Future<String> listenOnce({required void Function(String) onPartial});

  /// Abandons the current listen; [listenOnce] completes with ''.
  Future<void> cancel();
}

/// Text-to-speech, on device.
abstract class SpeechOutput {
  Future<void> init();

  /// Speaks [text] and completes when it has finished or been stopped.
  /// [onStart] fires when audio actually starts playing.
  Future<void> speak(String text, {void Function()? onStart});

  Future<void> stop();
}

class SpeechException implements Exception {
  SpeechException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Silence after speech that ends an utterance. This goes straight into the
/// reply latency, so keep it as short as natural pauses allow.
const endOfUtterancePause = Duration(milliseconds: 1000);

class DeviceSpeechInput implements SpeechInput {
  final _stt = SpeechToText();
  Completer<String>? _pending;
  String _last = '';

  @override
  Future<void> init() async {
    final ok = await _stt.initialize(
      onStatus: _onStatus,
      onError: _onError,
      // Return the last partial as final quickly if the OS is slow to.
      finalTimeout: const Duration(milliseconds: 400),
    );
    if (!ok) {
      throw SpeechException(
        'Speech recognition is unavailable or permission was denied.',
      );
    }
  }

  @override
  Future<String> listenOnce({required void Function(String) onPartial}) async {
    final done = Completer<String>();
    _pending = done;
    _last = '';
    await _stt.listen(
      onResult: (r) {
        _last = r.recognizedWords;
        onPartial(_last);
        if (r.finalResult) _complete(_last);
      },
      listenOptions: SpeechListenOptions(
        // Audio must not leave the phone. Fails rather than falling back to
        // server recognition if the locale has no on-device model.
        onDevice: true,
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
        pauseFor: endOfUtterancePause,
        listenFor: const Duration(seconds: 60),
      ),
    );
    return done.future;
  }

  void _onStatus(String status) {
    if (status == SpeechToText.doneStatus) _complete(_last);
  }

  void _onError(SpeechRecognitionError e) {
    // Nothing was said, or we cancelled: not failures. (iOS + Android codes.)
    const silent = {
      'error_no_match',
      'error_speech_timeout',
      'error_request_cancelled',
      'error_retry',
    };
    if (silent.contains(e.errorMsg)) {
      _complete('');
    } else {
      final p = _pending;
      _pending = null;
      if (p != null && !p.isCompleted) {
        p.completeError(SpeechException('Speech recognition: ${e.errorMsg}'));
      }
    }
  }

  void _complete(String text) {
    final p = _pending;
    _pending = null;
    if (p != null && !p.isCompleted) p.complete(text);
  }

  @override
  Future<void> cancel() async {
    _complete('');
    await _stt.cancel();
  }
}

class DeviceSpeechOutput implements SpeechOutput {
  final _tts = FlutterTts();
  Completer<void>? _done;
  void Function()? _onStart;

  @override
  Future<void> init() async {
    if (Platform.isIOS) {
      await _tts.setSharedInstance(true);
      // Don't deactivate the session after every sentence: it adds gaps and
      // fights the recogniser for the microphone.
      await _tts.autoStopSharedSession(false);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playAndRecord,
        [
          // Otherwise playAndRecord routes to the quiet earpiece.
          IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
          IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
        ],
        IosTextToSpeechAudioMode.voicePrompt,
      );
    }
    // We track completion ourselves: on iOS an awaited speak() never
    // completes if the utterance is cancelled by stop().
    await _tts.awaitSpeakCompletion(false);
    _tts.setStartHandler(() {
      final cb = _onStart;
      _onStart = null;
      cb?.call();
    });
    _tts.setCompletionHandler(_finish);
    _tts.setCancelHandler(_finish);
    _tts.setErrorHandler((_) => _finish());
  }

  void _finish() {
    final d = _done;
    _done = null;
    if (d != null && !d.isCompleted) d.complete();
  }

  @override
  Future<void> speak(String text, {void Function()? onStart}) async {
    _finish();
    final done = Completer<void>();
    _done = done;
    _onStart = onStart;
    final result = await _tts.speak(text);
    if (result != 1) _finish();
    return done.future;
  }

  @override
  Future<void> stop() async {
    await _tts.stop();
    _finish();
  }
}

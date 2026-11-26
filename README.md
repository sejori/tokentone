# TokenTone

Talk to Doubleword's open-weights models by voice. Speech recognition and
text-to-speech run on the phone; only text goes to `api.doubleword.ai`.

Tap once to start, then talk back and forth. The reply is spoken a sentence at
a time while the model is still generating. Tap while it's thinking or speaking
to cut in; "End conversation" stops. Two silent listens in a row pause it.

## Status: proof of concept

| Area | PoC | Planned |
| --- | --- | --- |
| Speech to text | iOS/Android built-in, `onDevice: true` (fails rather than use Apple's servers) | Bundled open model (Whisper/Moonshine via sherpa-onnx) |
| Text to speech | iOS/Android built-in voices | Bundled open model (Kokoro via sherpa-onnx) |
| Turn-taking | Half-duplex: mic off while speaking, 1 s silence ends a turn | Voice activity detection, barge-in with echo cancellation |
| Auth | Paste an API key (stored in Keychain / Keystore) | Sign in with Doubleword |

The speech engines sit behind `SpeechInput` / `SpeechOutput` in
`lib/speech.dart`, so swapping to bundled models doesn't touch the
conversation loop.

## Success criterion: reply latency

The time from the end of your speech to the first sound of the reply, measured
on a real phone:

- under 1.5 s is good
- under 2.5 s is fine
- over 3 s feels like a walkie-talkie and fails

Every turn shows its breakdown under the transcript and logs
`tokentone.trace {...}` (view it with `flutter logs`):

| Field | Meaning |
| --- | --- |
| `endpointing_ms` | Last transcript change → final transcript. Mostly the 1 s silence window (`endOfUtterancePause`). |
| `ttft_ms` | Request → first content token. This is Doubleword's latency for the model; reasoning tokens are hidden, so thinking time counts here. |
| `token_to_audio_ms` | First token → first sentence audible (wait for a full sentence + TTS start). |
| `total_ms` | The criterion above. |

On the budget, the 1 s endpointing pause alone uses most of the 1.5 s target,
so the model's TTFT decides between "good" and "fine". Pick non-reasoning,
low-TTFT models.

## Build and run on an iPhone (Mac)

Prerequisites: Xcode, CocoaPods (`brew install cocoapods`), Flutter
(`brew install --cask flutter`).

```bash
git clone <this repo> tokentone && cd tokentone
flutter pub get
open ios/Runner.xcworkspace   # Runner → Signing & Capabilities → pick your team
                              # (change the bundle ID if ai.doubleword.tokentone is taken)
flutter run --release         # iPhone plugged in, Developer Mode on
```

Use `--release` (or `--profile`) for latency measurements; debug builds are
slower and iOS won't launch them without the debugger attached.

On first launch, paste a Doubleword API key, tap **Load models**, pick one and
save. Grant microphone and speech-recognition access when asked.

## Develop

```bash
flutter analyze
flutter test      # sentence chunker + SSE client
```

| File | Role |
| --- | --- |
| `lib/doubleword_client.dart` | `/v1/models`, streaming `/v1/chat/completions`; drops `reasoning_content` |
| `lib/speech_chunker.dart` | Token stream → speakable sentences; strips `<think>`, code blocks, markdown |
| `lib/speech.dart` | Speech interfaces + built-in implementations |
| `lib/conversation.dart` | Listen → think → speak loop, interruption, latency trace |
| `lib/main.dart` | Setup and conversation screens |

## Known limits of the PoC

- Built-in voices sound robotic; that's the main reason for the bundled-model plan.
- On-device recognition needs a supported locale (English is fine on recent iPhones).
- No barge-in by voice: you tap to interrupt, because the mic is off while it speaks.
- Conversation history is in memory only and grows without trimming.

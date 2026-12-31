# Agent notes for Murmur

Murmur is push-to-talk dictation for macOS (Swift 6, SwiftUI) and an iPhone keyboard with dictation, autocorrect, swipe
typing and emoji (`ios/`). Both are in daily use by their owner. This file is read in every session, so it holds only what
every task needs. **Before you change a part of the code, read its file below**: each lists behaviour that looks broken and
is deliberate, and safe-looking changes that did real damage.

| You are changing | Read first |
|---|---|
| The Mac app, signing, permissions, the dictionary, storage shared by Mac and phone | [docs/agents/mac.md](docs/agents/mac.md) |
| Engines, cleanup, capture, the hotkey, history, training | [docs/agents/mac-speech.md](docs/agents/mac-speech.md) |
| Any view, colour, size or font | [docs/agents/design.md](docs/agents/design.md) |
| The iPhone app, its builds, settings and files shared by app and keyboard | [docs/agents/ios.md](docs/agents/ios.md) |
| Dictation in the keyboard, Hindi, sounds, haptics, the m | [docs/agents/keyboard-voice.md](docs/agents/keyboard-voice.md) |
| Autocorrect, swipes, predictions, learning, word lists | [docs/agents/keyboard-typing.md](docs/agents/keyboard-typing.md) |
| Keys, touches, geometry, the strip, emoji, history panel | [docs/agents/keyboard-ui.md](docs/agents/keyboard-ui.md) |
| A model, engine or library you want to propose | [docs/agents/measured.md](docs/agents/measured.md) |

## Never

- **Never commit private or licensed data.** The repository is public. `ios/TypingLM/learned-seed.json` (the owner's
  vocabulary), `ios/TypingLM/emoji-seed.txt`, `ios/Local.xcconfig`, and anything made from the Hinglish corpus
  (CC BY-NC-SA: `en.mtm` in `ios/TypingLM`, `added_tokens.json`, weights) stay out of git.
- **Never restore or copy code from before 2026-11-06 or from `per-simmons/murmur-youtube`.** It has no licence; Murmur is
  GPL-3.0-only. Do not paste from other keyboards either. Third-party terms go in `THIRD_PARTY.md`.
- **Never use an iOS simulator.** Run `make ios-install` only when the owner asks: it installs on their phone.
- **Never send what was typed or dictated off the device.**
- **Do not change what the owner chose by feel** without asking: haptic patterns, key tap strength,
  auto-capitalisation off, the look of the trace, the trail and the m.
- **Never sign ad hoc (`--sign -`)**: macOS then drops the Accessibility permission. `tccutil reset` needs the bundle ID,
  `ai.pivotstudio.murmur`, or it resets every app.

## Traps that compile

- `MainActor.assumeIsolated` crashes off the main actor. Use `await MainActor.run`.
- Never mutate `@State` inside a `Canvas` draw closure.
- Load Bark with `MLModel.load`, never `AsrModels.load(from:)`: on a failure that replaces Bark with other weights.
- Never capture with `AVAudioEngine`. It follows the system's default input and has crashed the app at launch.
- `MurmurEnvironment.configure` runs once and first on the phone, and never on the Mac.
- Views hold no literal sizes or colours: they come from `Sources/MurmurDesign/DesignSystem.swift`.
- The keyboard has about 177 MB, a new controller at many appearances, and no memory warning before it is killed. What is
  heavy or lasting belongs to the process, not to the controller.

## Build and check

Build with `make`, never a bare `swift build`: output belongs in `~/Library/Caches/MurmurBuild`. Run one job at a time, niced.

| Changed | Run |
|---|---|
| `Sources/`, `Tests/` | `make test` |
| How dictionary corrections work | `Tests/MurmurDictionaryTests/dictionary-test-vectors.json` first, see it fail, then the code |
| The Mac app, resources, `Package.swift` | `make xcbuild` |
| `ios/`, `MurmurKit`, `MurmurTyping` | `make ios-build` (unsigned, no phone needed) |
| `ios/Keyboard/TypingController.swift` or what it calls | `make keyboard-check`: unit tests have passed while the keyboard was broken |
| `ios/project.yml`, `Package.resolved` | `make ios-project`, and commit the generated project |
| A speech or cleanup model | `make bench`, before and after |

What a phone does is unverified until it ran there: say so in a report. Before believing a report about a build, check
which one is installed ([docs/agents/ios.md](docs/agents/ios.md)).

## Keeping these notes short

- A new note goes into the topic file, not here. It belongs here only if an agent on an unrelated task would do harm
  without it. `make test` fails when this file passes its limit (`make agents-check`).
- Write the rule and its reason. Correct or replace the old passage instead of adding a dated one after it. How a bug was
  found belongs in the commit message.
- After a larger addition, `python3 Tools/agents_check.py --jev <file>` scores each sentence and lists what every session does
  not need and what is only a record. It sends the file's text to TypeSafe, so use it on committed notes only.

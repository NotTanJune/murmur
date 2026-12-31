# The Mac app

Sources/Murmur: building, signing, permissions, dictionary regexes and what the Mac shares with the iPhone. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

## The project

Murmur is push-to-talk dictation for macOS, built with Swift 6 and SwiftUI. A held key records, and on release
the cleaned-up text goes into the focused app. Speech comes from Apple `SpeechAnalyzer` or from Bark and
Parakeet through FluidAudio. Cleanup comes from rules, S1-mini through MLX, or Apple Intelligence. The app is
in daily use. A Windows port is in git history (removed 2026-11-03). An iPhone app and a dictation keyboard
live in `ios/` (see "iOS keyboard" below).

## Start with the dictionary vectors

`Tests/MurmurDictionaryTests/dictionary-test-vectors.json` defines correction behaviour. For any
change to how corrections work, edit the vectors first, see them fail, then make them pass.

```bash
swift test --scratch-path ~/Library/Caches/MurmurBuild/scratch --filter VectorTests
```

## Deliberate behaviour that can look like a bug

**"input file was modified during the build" from `swift build`.** Build with `make`, which keeps
all output in `~/Library/Caches/MurmurBuild`. In a synced folder the sync engine changes files
while the compiler reads them, and a bare `swift build` also fills a `.build/` directory that the
engine then has to process. If the error appears, retry after a few seconds.

**Compare mode types nothing.** `Settings.compareMode` sends one recording through several engines
and lists the results together. Injecting from each would put competing transcripts into one field,
so none of them inject.

**Compare timings are not one ranking.** Murmur's engines are timed on local compute, and the clock
starts once the model is loaded. Wispr Flow reports its own `e2eLatency`, which covers a network
round trip plus its cleanup.

**`MainActor.assumeIsolated` can crash the process.** It asserts isolation without checking first. From
non-main-actor code, use `await MainActor.run`.

**Never mutate `@State` inside a `Canvas` draw closure.** It floods the log and corrupts
state. The old VU meter hit this; the current `LevelMeter` avoids `Canvas` entirely and
`PaperBackground`'s `Canvas` draws without touching state. Keep it that way.

## macOS notes

**The signing identity has to stay stable.** TCC saves a code-signing requirement for each entry,
so a matching path is not enough. Ad-hoc signatures differ per build, so a rebuilt app no longer
meets the saved requirement, and the Accessibility toggle then shows **on** while the app is
untrusted. The `Makefile` finds a Developer ID through `security find-identity`. Keep that, and do
not switch to `--sign -`.

To clear a stuck grant, reset that single entry with its bundle ID. Toggling does not fix it:

```bash
tccutil reset Accessibility ai.pivotstudio.murmur
```

Leaving out the bundle ID resets Accessibility for every app on the Mac. Afterwards press ⌘Q in
System Settings before reopening it, because the Privacy pane keeps a cached list.

**Use `/usr/bin/log` by full path.** The user's shell may define its own `log`.

**Run the installed app, not a build in the repo.** A sync engine can break the signature of a
bundle inside a synced folder. `make install` copies the app to `/Applications`.

## Dictionary regexes

**Keep NFC normalization** in `DictionaryCorrector`. macOS returns decomposed strings, so
without it an accented trigger silently never fires.

## License and provenance

Murmur's source is GPL-3.0-only (`LICENSE`). The fork parent, `per-simmons/murmur-youtube`, has no
license, so its code was replaced from behaviour specs on 2026-11-06 and older commits are not covered
by the GPL grant. Never restore or copy code from those commits or from that repository. Third-party
terms live in `THIRD_PARTY.md`.

## Shared code

`Package.swift` has three library products besides the Mac executable. `MurmurKit` holds what
the Mac and the iPhone both run: the text pipeline (`TextFormatter`, `TranscriptRepair`,
`CleanupPipeline`, `TranscriptFinisher`), the Bark and Parakeet engines and window seams,
`Settings`, `RunLog`, `RecordingStore`, the training export and import, and `CrashMarker`.
`MurmurDictionary` is the corrector and `MurmurDesign` is the design system. Pieces that exist
only for macOS input stay in `Sources/Murmur`: the hotkey, capture, injection, the main window,
S1-mini and its helper, and the check commands.

`MurmurEnvironment` says where storage and settings live. The iPhone app and keyboard call
`MurmurEnvironment.configure` (through `PhoneEnvironment.configure()`). **The Mac's `main.swift`
never does.** Unconfigured, the Mac uses `Application Support/Murmur` and the standard defaults,
or the suite named in `MURMUR_SETTINGS_DOMAIN`; configuring it would defeat that seam and the
`bench/` runner with it. `configure` must run once, before anything reads `Settings.shared` or a
store, because they pin the first answer; a second or late call is logged as a fault and trips
an assertion in debug builds.

Settings → Training on the Mac has an "Import from iPhone" button (`TrainingImport`). It unzips
an export from the phone with `/usr/bin/ditto`, which iOS does not have, and merges the runs
into the Mac's history and recordings.

**The listening pill gets a new window for every hold** (`HUD` in `HUDPanel.swift`). A window kept from launch
goes missing over full-screen apps: macOS's list of the Spaces it belongs to goes stale, and it then fades in on a
Space that is not in front. `isVisible` and `alphaValue` say nothing about that, and a picture taken by window number
shows it all the same; ask `isOnActiveSpace`, or `kCGWindowIsOnscreen`.

## Not built yet

1. **Command Mode.** Holding a second key over selected text would rewrite it on request, such as
   "make this more formal."
2. **Onboarding on the Mac.** A first-run window would walk through the macOS permissions. The
   iPhone app already has this as its Setup tab.
3. **Notarization.** The app is signed with a Developer ID but not notarized for
   distribution.
4. **Automatic profiles.** The cleanup profile is chosen by hand, not from the focused app.
5. **The rest of the iPhone keyboard's plan** (`plans/001-keyboard-v2.md`): edits to dictated text as
   training labels.

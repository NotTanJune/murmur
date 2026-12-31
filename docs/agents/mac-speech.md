# Speech, cleanup and capture on the Mac

Engines, windows, S1-mini, the microphone, the hotkey, history and the training loop. Much of it is shared with the iPhone through Sources/MurmurKit. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

## Murmur streaming options and verification

The macOS product, executable, and source target are `Murmur`; the bundle ID is
`ai.pivotstudio.murmur`. Build output lives in `~/Library/Caches/MurmurBuild`.
`make` defaults to release, `make build CONFIG=debug` opts into debug, and `make test`
runs tests with the same external scratch directory. The app regression target is added
on macOS 26 and newer; it exercises the streaming adapter, settings choices, migration,
and timing decoding without downloading recognition models.

FluidAudio remains at the resolved 0.15.6 version. Its actual streaming API supports
Parakeet EOU at 160 ms and Nemotron at 560 ms minimum, not the Nemotron 160 ms option
shown in some indexed documentation. Use `.cpuAndNeuralEngine` for the int8 Nemotron
encoder; the generic factory otherwise supplies a `.all` configuration.

Streaming models (Parakeet EOU, Nemotron) are loaded explicitly from Settings or the menu
bar and retained for the process lifetime; unlike Bark and S1-mini they are not released on
idle. The adapter serializes load, reset, feed, and finish so actor
reentrancy cannot reset a decoder during inference. Release drains queued audio and
flushes the final buffer; partial snapshots are never substituted for final text.
The old comparison mode still compares Apple and Parakeet batch, not the streaming options;
it adds Bark 3.0 Clean only when that model is already loaded.

Bark 3.0 Clean (`SpeechEngineChoice.barkClean`) reuses `ParakeetEngine` with
`ParakeetModels.barkClean`. `BarkModelStore` pins `FluidInference/bark-3.0-coreml` to one
revision and verifies size and SHA-256 per file before publishing the folder. Bark's
components are loaded with `MLModel.load` directly, **not** `AsrModels.load(from:)`: on a
load failure FluidAudio purges the folder and re-downloads stock v3 into it, which would
silently replace Bark with NVIDIA's weights. Keep the ANE `Encoder.mlmodelc`; the repo's
`Encoder_lut3` GPU build measured about 2× slower on an M2. Bark gates recording only
while it isn't on disk (a download is needed); once installed it loads at launch and Apple's
transcriber stands in until it's ready (see `ModelResidency` below).

Parakeet v3 is gated the same way as Bark: `requiresPreparedModel` covers `.parakeet`.
`StreamingModelPreparation.loadIfInstalled` loads an on-disk model at launch and when the
engine is picked; it never starts a download.

Holds are pipelined. Each one is an `Utterance` owning its engine, tasks and transcript, so
a press while the previous hold is still finishing starts capture at once. The new hold's
`engine.start()` waits on `engineIdle` (the shared streaming sessions and Parakeet's one
model must not overlap), and delivery waits on `deliveryTail` so text lands in the order
spoken. Compare mode does not overlap. `HotkeyMonitor` takes down/up from the event's
device-dependent modifier bit, never by alternating, and a watchdog releases a hold whose
key-up was missed; it only trusts a source after that source has seen the key down once.
It has two sources: `PhysicalKeyWatcher`, which reads the key's own element from the
keyboards' HID reports (below every event tap, matched to that one usage so no other key
reaches the process), and `CGEventSource.keyState`. The second alone read "up" through
every hold checked on 2026-11-13, so the watchdog had never been able to fire. Reading the
keyboards needs Input Monitoring, and `Permissions.hasInputMonitoring` asks IOKit
(`IOHIDCheckAccess`), whose answer decides whether the keyboards open. On 2026-11-13 it said
yes and they opened, although the system's permission database listed only Accessibility
for Murmur; why the key table read "up" regardless is not known. Every release logs `keyboard reported
the hold: true/false (device, key table, devices open)` so a blind watchdog shows up; false
with devices open means no keyboard sends that key (it is produced by another app). On 2026-11-03 WindowServer's own KeyboardEvent log
showed no Right ⌘ release for 27 s while the user had let go, so the session kept ⌘ held and a
trackpad click became ⌘-click before the paste. Active event taps on that Mac (Vorssaint with
keyboard debounce, openlogi-agent) can swallow a key-up. `HotkeyMonitor.releaseIfStuck` posts
the missing key-up when the keyboard says up but the session says held, after a watchdog
release and before every delivery. `RunLog` does all file I/O and dashboard rendering
on one serial queue and publishes snapshots to `RunStore`; keep it off the main actor.
The three interface sounds play through `Sounds` on a queue of their own: `NSSound.play()`
held the main thread for 0.22 to 0.30 s on every press, ahead of the model wake and the
engine start. `TextInjector` remembers for ten minutes an app that refused an accessibility
insert (`PasteOnlyApps`) and pastes there directly.
History expires: unsaved runs older than `RunLog.retention` (30 days) are pruned on every
history change, at launch and hourly. `DictationRun.isSaved` (the row's Save chip) exempts
a run; lines written before the field existed decode as unsaved.
The paste fallback marks the transcript transient/concealed for clipboard managers, and
nothing is typed or filed when focus is an `AXSecureTextField`.

Cleanup has three engines (`CleanupEngine`): the rule pass, S1-mini by Superwhisper, and
Apple Intelligence; the old `smartCleanup` bool migrates to Apple Intelligence. S1-mini runs
through `MLXLMCommon` directly, **not** the FoundationModels `MLXLanguageModel` adapter: the
adapter measured the same speed but can't hold a prompt cache, and `S1MiniRuntime` caches each
profile's 69-token prefix (system prompt plus control line), which saved 40–60 ms per
utterance with token-identical output. Keep the system prompt verbatim and the control lines
inside the trained values; the model card warns it hallucinates otherwise, which is why
`CleanupProfile` is a closed enum. `enable_thinking` must be false or it returns nothing.
`S1MiniModelStore` pins commit `88f6b158` (the repo has no `v1` tag despite its card),
verifies size and SHA-256, converts BF16 to 4-bit affine g64 in-app (measured bit-identical
to `mlx_lm.convert`) and deletes the original. The cleanup guard exempts numerals and a short
list of colloquial expansions for S1-mini only. Cleanup never gates recording. In the General profile an utterance
of three words or fewer takes the rule pass alone (`S1MiniFormatter.rulesSuffice`): the model
costs 0.11 to 0.20 s there and rewrote "NUS." as "Nus.". A cleanup that
arrives while S1-mini is still loading waits for it (`S1MiniEngine.waitUntilReady`); if the
helper fails or isn't installed, it falls back to the rule pass. `make app` builds with `xcodebuild` because SwiftPM's
command line can't compile MLX's Metal kernels, and copies every SwiftPM resource bundle into
`Contents/Resources`; a missing `mlx-swift_Cmlx.bundle` fails at the first GPU call, and a
missing generated bundle traps in `Bundle.module`. `Murmur --cleanup-check` verifies the
installed bundle end to end without a microphone.

`TranscriptRepair` (added 2026-11-08) runs under every cleanup engine and fixes three habits of
Bark's decoder measured on the run log. At a short pause Bark writes a period and leaves the
next word lowercase (123 times against 208 real sentence ends it capitalised itself, in batch
and streaming alike, so it is the model and not the window seam); `dropPausePeriods` removes a
period between a word of two or more letters and a lowercase word, sparing spelled letters,
"e.g.", "etc.", "vs.", ellipses and decimals. It runs in the rule pass before capitalisation
and on the input to S1-mini and Apple Intelligence, which otherwise capitalise the word.
`CleanupPipeline` likewise does not cut a piece at such a period. Bark Clean never writes
digits, and S1-mini writes them only sometimes on Bark's already-punctuated text, so
`writeNumerals` runs after every engine: ten and above and every multi-word number become
digits with thousands separators (`six thousand` → `6,000`), `point` makes a decimal, two
tens-groups read as a year or model number (`twenty twenty-six` → `2026`, `ten eighty` →
`1080`), a bare string of digits stays a string (`one two three` → `1 2 3`), and a lone word
under ten stays a word unless `to`, `through` or `or` joins it to a number that converted
(`six to eleven` → `6 to 11`). Ordinals and anything the grammar does not recognise stay as
spoken. Bark also spells acronyms out in three styles ("m. c. p.", "N T U", "x y z"), and
S1-mini then wrote "M.C.P.S." or "H-T-M-L"; `joinSpelledLetters` (2026-11-13) joins a run of
two or more into one uppercase word before the pause periods are dropped, in the rule pass
and on the input to both models. A bare "a" or "I" joins only beside bare letters, a
lowercase "s" closing a dotted run of four or more is a plural ("MCPs"; three letters
ending in "s" are an acronym, as in NUS and AWS), and "i. e." and "e. g."
are left alone. Dictionary triggers written as spaced letters ("C L I") still match the
joined word, because the corrector allows nothing between trigger words. Apple Intelligence's guard counts digits as invented words, so numerals come after it.
Pause-stutter repeats ("where. Where the", "Then, then") are left alone: without the audio
they cannot be told from a real sentence start, and they are what the decoder fine-tune is for.

Capture never uses the system default input. `MicrophonePolicy` picks the HyperX SoloCast
when connected, otherwise the built-in mic, and nothing else (no Bluetooth, iPhone or other
USB devices; no allowed mic means recording refuses rather than falling back).
`AudioCapture` records through its own input-only AUHAL (`kAudioUnitSubType_HALOutput`,
output side disabled) with `kAudioOutputUnitProperty_CurrentDevice` set to that mic, and an
input callback that calls `AudioUnitRender`. **Never go back to `AVAudioEngine` for capture.**
Its input node follows the system default input (`AVAudioIONode.h` says so): a device set on
its audio unit is switched back to the default aggregate within about 50 ms whenever the
default is another device. On 2026-11-03, with a Bluetooth headset (16 kHz mono) as the
default, that revert landed between `prepare()` and `start()`, `installTapOnBus` raised an
Objective-C exception for the 48 kHz/16 kHz mismatch, AppKit swallowed it inside a main-actor
`Task`, Swift's executor tracking was left pointing at dead stack, and the next SwiftUI
tooltip hit-test (`MainActor.assumeIsolated`) crashed the app on every launch. The unit's
app-side format is Float32 at the device's own rate and channel count (AUHAL can't resample
input); `AVAudioConverter` takes it to the engine's format. Devices plugged or unplugged
re-pin while idle, or after the current hold ends. `Murmur --mic-benchmark <file>
[seconds]` measures what an always-open mic would cost; on the M2 it was about 3–3.5% of one
core in `coreaudiod` plus `usbaudiod`, under 1% in Murmur, and about 1 MB of memory (measured
with the earlier engine-based capture).

`SystemInputGuard` (on by default, `Settings.keepSystemInput`, Settings → Microphone) also
keeps the **system** default input on the same allowed mic for every app. macOS makes a
Bluetooth headset the default input whenever it connects; the guard listens for changes to
the default and to the device list, moves an unallowed default back, and gives up after 5
corrections in 30 s instead of fighting something else in a loop. It never touches the
default output.

The pinned device has listeners for `kAudioDevicePropertyDeviceIsAlive` and
`kAudioDevicePropertyNominalSampleRate`. While idle a change rebuilds the unit; while
capturing, `restartAfterRouteChange` rebuilds it on whichever allowed mic remains and starts
it again. The engine-based version looped every 2.4 s for 278 restarts on 2026-10-31 after a
Bluetooth headset changed state; the loop breaker (more than 6 restarts in 30 s stops capture
and reports an interruption) stays as a guard.

`Settings.alwaysOpenMic` (default on) keeps capture running between holds. In `beginDictation`
the attach (`openCapture`) must stay the first thing after the utterance is created: the
start sound and `ModelResidency.wake` ran before it once and delayed it by up to 0.67 s,
past the pre-roll, which clipped the start of speech. `CaptureRouter`
sends audio to the attached hold, or between holds into a pre-roll capped at 0.3 s, and a
press attaches with that pre-roll first, so the hold includes the moment before the key
landed. Nothing is stored beyond that in-memory buffer. The controller tracks the running
format as `captureKey`; a release detaches and `syncOpenMicrophone()` keeps, restarts or
closes capture to match the setting, engine and compare mode (observed with
`withObservationTracking`). Off, the mic opens at the press as before.

S1-mini is resident only while used (`ModelResidency`): it waits for the first press
(unless `Settings.idleUnload` is "never") and is released after the idle timeout. **Bark and
Parakeet load at launch and are never released**: they cost about 30 MB resident, and every
reload risks Core ML recompiling the encoder for the Neural Engine, which happened on
2026-10-31 after macOS dropped `~/Library/Caches/ai.pivotstudio.murmur/com.apple.e5rt.e5bundlecache`
and took 157 s at 100% CPU in `ANECompilerService` (the code's "about a minute" is
optimistic). `CompileCacheGuard.ensure()` (first thing at launch, before any model load) keeps the real
folder at `~/Library/Application Support/Murmur/Models/ane-cache` and makes the Caches path a
symlink to it; a purge removes only the link, which the next launch recreates. Measured
loads through the link: 0.3–0.5 s, same as direct, and a deleted link was repaired with no
recompile. It also deletes `*.tmp.<pid>_*.bundle` folders (400 MB each) that killed
compiles leave behind, when their pid is gone. While a batch model is `.loading`, a press is not blocked: `beginDictation`
sets `Utterance.standIn = .apple`, the hold runs on Apple's transcriber with its own input
format, the history row reads "Apple (streaming) · Bark 3.0 Clean (batch) preparing", and
the dock shows a highlighted tag. Only a model that would need a download blocks recording.
 **S1-mini runs in a helper process**: the same executable
with `--s1-server` (`main.swift` branches before SwiftUI starts), speaking line-delimited JSON
over stdin/stdout (`S1MiniServer`, `S1MiniEngine` is the client, `S1MiniRuntime` is the MLX
code). Releasing it in-process left 40–100 MB of fragmented heap that grew with every load;
ending the helper returns all of it. Measured on an M2: app at rest about 52–74 MB, helper
start about 1.4 s, cleanup about 100 ms, Bark reload 0.2–0.5 s.
`Murmur --residency-check <file>` measures this. Builds and tests are CPU-heavy on the
user's Mac: batch edits and run them niced with few jobs.

Long holds no longer pay for their length at release (added 2026-10-31). Three pieces:

- **Incremental Bark/Parakeet** (`IncrementalParakeetEngine`, default via
  `Settings.transcribeTiming = .whileSpeaking`; "On release" keeps the old `ParakeetEngine`
  batch path). Its recognizer is Murmur's own `OverlapWindowRecognizer`, an `AsrManager`
  loaded with the **same** `AsrModels` the batch engine holds (`ParakeetModels.loadedModels()`),
  never a no-argument `loadModels()`, which would download NVIDIA's weights over Bark's. A
  window is 2 s of earlier audio, an 11 s centre and 2 s of later audio (15 s, the model's
  input), decoded on its own from a fresh decoder state through the public
  `AsrManager.transcribe`, exactly as the batch engine decodes a 15 s clip, so a window's
  text depends only on its samples. `WindowSeam.join` joins consecutive windows on a word
  both decoded within a second of the boundary between their centres (aimed half a second
  past it, where the earlier window still has 1.5 s of audio ahead), taking everything
  before that word from the earlier window and the rest from the later one; with no word in
  common it cuts by time on word midpoints. Words within a second of the next boundary are
  held back, so `stable` never changes. At release the audio left over (2 to 13 s once any
  window has been decoded) is one last window. **Do not go back to FluidAudio's
  `SlidingWindowAsrManager`.** It decodes each window to its last sample, keeps that text and
  removes the next window's copy as a duplicate, and Bark closes audio that stops mid-speech
  with the half word it heard plus a period, so the kept copy was the broken one:
  "inference.ringement", "act.tions", "to. do" (26 in 27 labelled runs, 2026-11-08 to
  11-13), and at release it cut again at every 11 s of leftover with no later audio, which
  put one in the last seconds of nearly every long hold. Replayed on 78 recordings
  (27 min) on 2026-11-13: 8 glued tokens before, none after, and every window-end period
  gone; word error against the 27 labels 4.09% before, 3.69% after, batch 4.28%. Release
  tail on a 22.8 s clip 0.18 s (0.24 s before). The engine's old seam rules
  (`compose`, "MacBookbook") went with the old recognizer. Compare mode still uses batch.
  `Murmur --incremental-check <audio-file>` runs both engines on a file at 2× real time;
  `--fast` skips the pacing and gives the same text.
- **The last window is decoded at a pause** (`OverlapWindowRecognizer.anticipate`, added
  2026-11-13). The key comes up a median 0.50 s after the talking stops (81 recordings), so
  once the audio has been quiet for 0.26 s the audio so far is decoded exactly as release
  would decode it; if the key then comes up with only silence in between, that text is the
  result and release decodes nothing. Speech after the pause discards it. Silence is judged
  against the hold itself: the room is the quietest 0.2 s so far, speech the 95th percentile
  of 20 ms levels, and without a tenfold range between them the early decode stays off. Do
  not loosen that: an earlier rule (three times the 10th percentile) took the first 0.4 s of
  a quiet 0.8 s recording for the whole of it and typed "Yeah." for "Okay.". Bark's wording
  shifts a little with how much trailing silence it is given, in either direction, so an
  early decode is not word-for-word the release decode; `--incremental-check --fast` with and
  without `--no-anticipation` is the comparison to rerun after any change here.
- **Cleanup pipeline** (`CleanupPipeline`, General profile only): finished sentences from
  `stable` are cleaned while the key is held, at least 12 words per piece, each through the
  normal formatter with its guard, so one rejected piece falls back alone. A piece is
  never cut on a period that is the last stable word: what follows is not known yet, and
  cutting there typed "to. Do" at a pause. At release the
  final transcript must still begin with the pipelined words verbatim or the whole text is
  cleaned in one pass. Email, Notes and Message place greetings, bullets and the dropped
  final period from the whole text, so they are not pipelined. Measured on an idle M2:
  131-word paragraph, release tail 270 ms against 2.3 s whole (2026-11-06; an earlier run
  measured 109 ms against 2.1 s). Under heavy load from other apps the same text took 5 to
  7 s, which is why the S1-mini budget adapts to measured throughput (see `S1MiniEngine`).
- **Prompt-lookup decoding** in `S1MiniRuntime` (`Decoding.promptLookup`, the default;
  `.greedy` is the reference and `--cleanup-check` runs both). Drafts the next tokens from the
  transcript by n-gram match and verifies them in one pass, rolling the KV cache back with
  `trim`. On an M2 a pass over 1 + k tokens costs about one single-token pass plus a third
  of one per extra token, so the draft length adapts (2…12) and the gain is 1.1–2.2× on short
  texts and about nothing on long paragraphs; the pipeline, not this, is what makes long
  holds fast. Both decoders are greedy but round differently, so a near tie can land either
  way; the check reports that as DIFFERENT without failing.

Training loop (added 2026-11-01). Every non-compare hold keeps its audio; `RunLog.record(_:audio:)`
writes `Recordings/<id>.flac` on the history queue and deletes it with the run. `DictationRun`
gained `rawText`, `label`, `hasAudio`, `exportedAt`; a labelled run (history edit, or a
dictionary hit) with unexported audio outlives the 30 days. A label is always what was said,
in Bark's form. On a rules-cleaned run the history edit starts from the typed text and the
row then shows the correction. S1-mini and Apple Intelligence rewrite, so their rows are
corrected against `rawText` (`TrainingLabel.editBase`): the editor opens on what Bark heard
under a "Heard" eyebrow, and once corrected the row shows the correction with a Labelled tag
(a row that reverted to the typed text read as the edit being lost). The row's copy button
copies what the row shows, `TrainingLabel.displayText`. Until
2026-11-09 those rows had no edit at all, which left the loop dead with S1-mini on (11 of 14
recorded runs could not be labelled). A model-cleaned run without `rawText` stays uneditable. Settings → Training exports
`Training/export-<date>.zip` (`TrainingExport`), and installs a fine-tuned decoder + joint
pair (`CustomDecoderSlot`, verified by size and SHA-256 and by `baseRevision ==
BarkModelStore.revision`; a folder with an encoder is refused). `loadBarkClean(slot:)` loads
the pair from the slot and the encoder from stock, so a switch is a 0.3 s reload with no
Neural Engine recompile. `training/finetune_local.py` (2026-11-13) runs the same fine-tune on the Mac's CPU from the
run log in place, in three stages (`prepare`, `train`, `export`), and marks nothing as
exported. It cuts recordings into segments of at most 14 s, because the transducer loss on a
90 s recording needs about 11 GB, and builds each segment's target as the stock model's own
text with only the user's edits laid over it: the untouched words of a correction are the
old streaming engine's wording and would teach noise. `export --stock` plus
`--decoder-check` proved the Core ML conversion (0 words differing). The first run, on 27
corrected recordings, exported nothing: the model either barely moved or memorised
(`training/README.md` has the table). The stock joint's `token_prob` is the softmax
probability of the chosen token, not the raw logit the notebook used to write.
`training/bark_decoder_finetune.ipynb` is the Colab side; its Core ML
export cells must be checked against the stock package's `metadata.json` on the first run, and
`Murmur --decoder-check <slot> <audio>` is how.

`AppStorage` imports dictionary/history once without deleting originals or replacing
existing destination files. Its two legacy names are intentional compatibility references.
New runs preserve `processSeconds` and add optional `deliverySeconds`, measured through
AX insertion or posting the paste event, not the target app's rendering. The history UI
uses delivery timing when available. Clipboard restoration remains delayed and conditional
on the pasteboard generation; the fixed pre-paste delay is removed.

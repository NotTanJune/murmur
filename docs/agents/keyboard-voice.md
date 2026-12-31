# Dictation in the iPhone keyboard

Capture through WebKit, the microphone's life, Bark's loading and crash marker, holds, Hindi, sounds, haptics, the talk key and the trace. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

**Capture runs in WebKit, and Apple may close the path.** A keyboard extension cannot record:
it lacks the entitlement, so `AVAudioEngine` and audio queues fail inside it. A `WKWebView` in
the keyboard's own view hierarchy can still call `getUserMedia`, because WebKit records in its
own media process under the containing app's microphone permission. `WebMicrophone` hosts a
1x1 web view, and its page posts base64 Float32 samples back over a script message handler.
Several details are load-bearing:

- The view stays in the hierarchy at `alpha` 0.01. Hidden or removed, WebKit throttles it.
- The page loads from `https://murmur-keyboard.invalid/`, which is never fetched; the https
  origin only gives `getUserMedia` its secure context.
- The `AudioContext` is created when the microphone opens and not before: creating one can take
  audio focus or move a Bluetooth route while the keyboard is merely loaded. With "Keep
  microphone ready" on (the default) that is at each appearance, so the route can move then.
- The page reports the context's own rate, which was 48 kHz in the spike and can arrive at
  other rates, for example a Bluetooth headset's 16 kHz. `PCMConverter` resamples to the
  engine's format, so nothing assumes a rate.
- **Capture modes, and why (the Dynamic Island).** The island showed a speaker icon beside the
  orange microphone dot whenever the keyboard was up. The dot is the microphone in use and
  cannot be hidden; the speaker is most likely WebKit reporting the page as playing audio,
  because the page's `ScriptProcessorNode` fed a zero-gain `GainNode` into `context.destination`
  under `navigator.audioSession.type = 'play-and-record'`. `WebMicrophone.CaptureMode` has two
  setups. `recordOnly` (the first try) connects the processor to an `AnalyserNode` with no
  output, which a context pulls on its own, so nothing reaches `context.destination`.
  `playAndRecord` is the original graph, known to deliver audio. **`audioSession.type =
  'record'` is not a valid value** (the spec lists `auto`, `playback`, `transient`,
  `transient-solo`, `ambient` and `play-and-record`), so the page's attempt is ignored and the
  session stays `play-and-record` in both modes: record-only differs only in the audio graph.
  Whether that removes the speaker icon is pending a device check. If both modes look the same
  on the phone, remove the machinery (the mode, the fallback, the status field and the Setup
  line) and keep the original graph. Whether this WebKit processes a `ScriptProcessorNode`
  without an output path is also unverified, and an `AudioWorkletNode` is no better (WebKit
  pulls it from the destination too), so the fallback is automatic: a `recordOnly` open that
  delivers no audio within 1.5 s of the page's `started` message, or within the 3 s start
  deadline, stops the page and restarts it once in `playAndRecord` (once per open, even if
  record-only worked on an earlier open), without calling `onEnded`, so it cannot show the
  permissions message. A silence after the fallback fails as before and puts the mode back to
  the last one that worked. The permissions message therefore takes about 4.5 s when a started
  page stays silent and about 6 s when the page never posts `started`. The first audio of an
  open stores the mode in the shared defaults (`keyboardCaptureMode`); the owner's phone
  reported `recordOnly` on 2026-11-26. Every process starts in `recordOnly` even when `playAndRecord`
  is stored, so one transient silence cannot pin the fallback for good; the result of that
  open decides the mode for the rest of the process, at the cost of up to about 1.5 s on
  the first open of a process on a phone where record-only never works. The log line `web
  microphone starting in <mode> mode` and the page's reported audio session type say which
  ran. Every page message carries a run number and a stopped run's late messages are dropped,
  so a fallback's old run cannot cancel the new run's deadline. `WebMicrophone` is created
  before `PhoneEnvironment.configure()` runs (a stored property of the controller), so it reads
  the shared defaults only in `attach(to:)`.
- **Heartbeat dead-man's switch.** Swift calls `murmurHeartbeat()` every second, and the page
  ends capture if none arrives for 3 s. A keyboard that froze or was killed does not leave the
  microphone open. It runs whenever capture is open, warm or attached to a hold.
- The heartbeat and the deadlines are timers in the `.common` run-loop modes. In the default
  mode only, a `ScrollView` tracking a finger (emoji, history) stops them and about 3 s of
  scrolling starved the page's watchdog.
- The 3 s deadline starts when the page is asked to start (`begin()`), so page load and
  WebContent launch do not count; a page that never loads fails after 10 s.
- `open()` ends with a reason if no audio message arrives within 3 s (Full Access off, or the
  app's microphone permission missing). The deadline is cancelled by the first `audio`
  message, not by the page's `started`, so a context that starts and delivers nothing fails too.
  The page also ends on a track ending, the `AudioContext`
  leaving `running`, an interrupted audio session or `pagehide`, and a terminated WebKit
  content process ends capture and reloads the page. Every failure reaches `onEnded` with a
  reason; nothing is swallowed, because a silent failure here looks like a dead key.
- The keyboard needs `RequestsOpenAccess` (Full Access) in its `Info.plist`; without it the
  "no audio within 3 s" deadline is what the user sees.

The technique was shown by Raycast in November 2026. `stephancill/ios-keyboard-dictation` and
Hex's keyboard (both MIT) were read for it; the code here is Murmur's own, as the provenance
rule above requires. Do not paste from either.

**Spike results** (2026-11-22, iPhone 15 Pro, iOS 27.2.1, from a throwaway target that has
since been deleted): WebKit capture ran inside the keyboard at 48 kHz. Bark Clean's first load
took 84.8 s (the Neural Engine compile) and left a 33 MB footprint; an Apple-engine hold peaked
at 41 MB. About 56 s of dictation with Bark read as accurate with good punctuation. That is one
device and one run. The real keyboard's memory with Bark loaded during a long hold has not been
measured.

**The crash marker.** iOS kills a keyboard that uses too much memory, with no callback. If Bark
was the cause, loading it on the next appearance would kill the keyboard every time.
`KeyboardDictation` therefore arms `CrashMarker` (the `bark-loading` file) before Bark loads,
and:

- disarms it after a Bark hold has been typed and recorded;
- disarms it when the load finishes while the keyboard is hidden, because nothing else would
  clear it;
- disarms it when the keyboard goes away after Bark has loaded, but only if this process armed
  it;
- disarms it when the load throws;
- **leaves it armed** if the keyboard goes away mid-load, since the load is the riskiest window.

A marker already armed at launch (`wasArmedAtLaunch`) means the last process died loading Bark.
`KeyboardEngineChoice` then picks Apple's transcriber, the history row names the engine as
Apple with Bark "stopped last time", and the marker stays armed until the Setup tab's "Try Bark
again" button clears it. Do not clear it from the keyboard: the next launch would load Bark
into the same kill. `wasArmedAtLaunch` is a per-process snapshot, so at each appearance the
keyboard also asks `CrashMarker.isArmed`, which reads the file now: if this process did not arm
the marker and the file is gone, the app cleared it, and Bark is allowed again (subject to the
engine setting) with the real state reported. The Setup tab treats the marker as a death only
when the keyboard's last reported Bark state is not `loading` or `ready`, or when it says
`loading` but its `lastSeen` is older than `SetupStatus.loadingStaleAfter` (2 minutes), which is
a keyboard that died mid-load. Bark does not gate a press. While it loads or
is not downloaded, Apple's transcriber takes the hold, as `Utterance.standIn` does on the Mac.

**The microphone is warm.** The first version opened capture at touch-down, which ran
`getUserMedia`, a new `AudioContext`, `resume()` and the first 2048-frame block before anything
was recorded, so the start of speech was lost while the key already showed red. It now does what
the Mac does with `Settings.alwaysOpenMic` and `CaptureRouter`. With `alwaysOpenMic` on (Settings → Microphone → "Keep microphone ready", on by default; **it
yields to other audio since 2026-11-26**: a microphone opened at each appearance stopped the owner's
music, because WebKit's capture takes a play-and-record session that does not mix and the page cannot
change that. So `keyboardAppeared` keeps it warm only while `AVAudioSession.isOtherAudioPlaying` is
false, and a warm microphone that ends while other audio plays (music started over it) is not
reopened: `yieldToOtherAudio` sets `micState` to `off` for the rest of that appearance, and the next
press opens it cold. A build that day had turned the setting off instead; `PhoneEnvironment` turns
it back on once, keyed `micReadyYieldsApplied`. Whether `isOtherAudioPlaying` reads correctly inside
the extension is unverified on a device. A hold notes whether other audio was playing at the press
(`otherAudioWasPlaying`, read before the attach), and its release, or the keyboard closing under it,
calls `resumeOtherAudio`: 0.3 s after the microphone shuts, if nothing plays again and the
microphone is not warm, the keyboard activates a non-mixing `.playback` session of its own and
deactivates it with `notifyOthersOnDeactivation`, so apps that honour `shouldResume` carry on. There
is no public call to play another app's media. Whether the notice reaches an app that WebKit's
session paused, and which apps (YouTube) resume, is unverified on a device), `keyboardAppeared` calls
`WebMicrophone.open()` and the page delivers samples until `close()`. Between holds they go into
a `PreRollBuffer` (MurmurKit, 0.3 s, at the page's own rate; a rate change clears it), and a press
drains it into the start of the hold's `pending` audio before any live block. The pre-roll is
never written anywhere else: not to the recording, the run log or the status file. A press while
the microphone is still `warming` attaches at once and takes samples as they arrive, so nothing
the microphone could have heard after the press is lost. With the setting off, or after a failed
open, the press opens the microphone as before and release closes it. The setting is read at each
appearance and not at each press. `keyboardDisappeared` always closes the microphone and drops
the pre-roll. A warm microphone that ends after it had delivered audio (a content-process kill,
a call or Siri, a lapsed heartbeat, backgrounding) is treated as transient: the key shows
"Microphone paused · press to start" and the keyboard reopens it once after 1 s, at most 3 times
in 30 s (`maxAutoReopens`, `autoReopenWindow`; after that only a press reopens it). An open that
never delivered audio shows the failure message with "Open Murmur", and a press retries as a cold
open. A microphone that ends while a released hold is finishing never abandons it: `finish`
still types the dictation, and a reopen then does not relabel that hold's rate. One that ends
under a hold still listening fails the hold: "Dictation failed. Try again." if audio had flowed
(and the same automatic reopen), the permissions message if none had. The cost is a base64 message about 23 times a second for as long
as the microphone is open, and iOS shows its microphone indicator for the same time; the Settings
footnote says so.

**The warm microphone closes when idle.** An open microphone keeps the Dynamic Island's indicator
lit, so "Keep microphone ready" no longer holds for as long as the keyboard is up.
`KeyboardDictation.warmIdleSeconds` (30) after the last hold finished, or after the keyboard
appeared if no hold has run, `closeIdleMicrophone` closes it and drops the pre-roll. The timer
(`idleCloseTask`) restarts at the end of every hold (`finish`, `fail`, `holdTimedOut`) and at each
appearance, and is cancelled by a press and by `keyboardDisappeared`. The idle close is not a
failure: `micState` goes to `off`, the key shows no caption, nothing reopens it (a pending
automatic reopen is cancelled when the idle clock fires, and a reopen that does run starts a
new idle clock), and the next press
opens it cold as it does with the setting off (a cold open, so the start of that first hold can be
clipped). A `failed` microphone is left as it is, and a hold in flight or an engine being wound
down defers the close. The pre-roll exists only while the microphone is warm and delivering.

**Sounds.** A hold plays a start tone once the microphone hears: after `attachMicrophone` returns
when the microphone was already `live` (capture first, as on the Mac), and otherwise at the
hold's first live samples (`noteHeard`), so a cold open does not beep before it listens
(`.warming` has no audio, so it waits). It plays a done tone right after `insert` succeeds, both through `KeyboardSounds` and gated by
`Settings.soundEnabled` (the Mac's key, default on, shared through the defaults suite; Settings
tab → Sounds on the phone). The Mac's Tink and Pop are macOS system files and cannot ship on
iOS, so the phone uses `AudioServicesPlaySystemSound` with iOS system sounds 1113
(`begin_record.caf`) and 1114 (`end_record.caf`). The API is public; the IDs are not documented
by Apple, and an ID that stops existing plays nothing. The call is dispatched to a global queue
so it cannot delay capture or the typed text. Once, before the first sound, it also calls
`AVAudioSession.setAllowHapticsAndSystemSoundsDuringRecording(true)` on the process's shared
session, ignoring the result and never activating it or changing its category; the recording
is in WebKit's own session, so this may have no effect, and it is unverified. The page uses `echoCancellation`, but the start
tone can still reach the recording because the microphone is already open when it plays, and
Bark has to ignore it, as the Mac's engines ignore its Tink. Unverified on a device: whether
system sounds play while WebKit holds a recording session (`AVAudioSession` can mute system
sounds during recording), in a keyboard extension with Full Access, and whether the tones are
audible without being picked up by the microphone.

**Haptics.** `KeyboardHaptics` plays the user's own patterns through Core Haptics
(`HapticPlayer`, one lazily made `CHHapticEngine`), at the same moment as the start tone
(`playStartTone`) and right after `insert` succeeds. The user designed them by feel on the phone on
2026-11-22, in a temporary in-app lab that has since been deleted: start `tap@0 i1.00 s0.50 |
tap@70 i1.00 s0.50` (two firm taps 70 ms apart) and done `buzz@0 i1.00 s0.20 d50 | tap@80 i1.00
s0.50 | tap@120 i1.00 s0.50` (a 50 ms soft buzz, then two taps). Do not change them without the
user. If Core Haptics refuses a pattern or the engine fails, the UIKit generators stand in: a
`.medium` impact for start, the system's success pattern for done. A failed hold (`fail`, a
release with no audio, the finish watchdog) plays the system's error pattern. The generators are
attached to the keyboard's view (`init(style:view:)`); the engine and the start generator are
prepared right after the attach, and the outcome ones at the release. Main actor only, and always
after the attach or the insert, never ahead of them. `Settings.hapticsEnabled` (key
`hapticsEnabled`, default on, re-read by `reloadFromDefaults`) gates them, as Settings tab →
Haptics on the phone; the Mac ignores it. A keyboard extension plays haptics only with Full
Access. Unverified on a device: whether Core Haptics plays in the keyboard while WebKit holds a
recording session (a silent success cannot be detected, so the fallback does not cover it). The
lab's keys `hapticLabStart`, `hapticLabDone` and `hapticLabActive` may linger in the shared
defaults on the user's phone; nothing reads them.

**Readiness is shown on the key.** `KeyboardDictation.micState` is `off`, `warming` (opened, no
samples yet), `live` or `failed`, and `heardAudio` is true once the current hold has its first
samples, pre-roll included. While recording, the `VoiceTrace` is a flat line in `DS.Keyboard.waveformFlat`
until `heardAudio`, then the red trace, so it never claims a microphone that is not hearing yet
(`VoiceTrace` takes an `idleTint`, red by default, so the Mac's HUD is unchanged).
Idle, "Murmur" has a caption under it only while something is not ready: "Starting
microphone…" while `warming`, "Loading Bark · Apple until ready", "Bark not downloaded · using
Apple" and the stopped and failed equivalents. Nothing shows when all is ready.

**Start latency is not measured any more.** The first-audio timing, its log line and its Setup
line went with the diagnostics on 2026-11-26. No device number was ever recorded for it.

**Holds.** Touch-down starts recording at once. A quick tap locks recording on and the next tap
ends it; a long touch is a hold and ends on release (`HoldGesture`). A hold ends by itself at
`KeyboardDictation.maxHoldSeconds` (300 s) and finishes as if the key had come up, because the
engine, the recording and the run log each keep a copy of the audio in memory. A hold still in
flight when the keyboard disappears is abandoned: nothing is typed and no run is filed. A press
is ignored while the last hold finishes or its engine is being wound down, and the key dims to
say so. If a release's finish or an abandon's teardown has not completed
`KeyboardDictation.teardownTimeoutSeconds` (20 s) later, a watchdog logs a fault, drops the hold,
clears the busy state and writes nothing (no text, no run); a stuck engine would otherwise leave
the key dead for the life of the process. Holds are not pipelined on the phone. A hold uses
`CleanupPipeline` only with Apple Intelligence on and the General profile, fed with the engine's
stable text as on the Mac. A failed hold shows "Microphone unavailable" with an "Open Murmur"
button when the microphone is the cause and "Dictation failed. Try again." otherwise; the cause
goes to the log, not onto the key. The history panel lists the newest 30 runs.

**The key is a HUD, with no text.** While recording, the main key becomes the Mac's HUD: the
glass capsule below with the `VoiceTrace` (a grey flat line until the hold has audio, then the
red trace; see "The listening trace"). The user removed the live words that briefly showed on it on
2026-11-22. Do not bring them back.

**The listening trace.** Added 2026-11-26, replacing the `Waveform` bars (phase-offset sines scaled
by a level), which moved whether or not anyone spoke. It was one red line first; the owner found
that jagged and asked for the reference video's braided dot matrix, then found the 11-row dot
grid low resolution and chose the smooth vector body below (all 2026-11-26). `VoiceTrace`
(`Sources/MurmurDesign`) is written from a public description of the idea and none of anyone's code.
The signal is `VoiceTraceModel`, a pure type with its own tests (`MurmurDesignTests`).
Audio is cut into 10 ms frames of RMS in dB (the phone's 2048-sample block, about 23 a second,
becomes 4 to 13 frames; the Mac passes one RMS per capture buffer, about 30 a second, repeated
for the frames since the last). A noise floor falls to a quieter frame with a 0.25 s time constant
and creeps up 1 dB a second; a speech peak jumps up and decays 6 dB a second; a frame maps between
them to 0...1 after a 4 dB gate over the floor, so a whisper and a shout both fill the height. The
range never counts as under 20 dB (a tenfold amplitude, as the anticipation rule demands), the
floor never goes below -70 dBFS and the peak never counts as under -55 dBFS, so a silent room, even
digital silence, is not amplified into motion. The envelope is a pair of first-order filters: 90% of
a step up in 35 ms and 90% of a step down in 95 ms (`riseSeconds`, `fallSeconds`, the reference's
numbers). A frame that climbs 0.3 out of a dip in the last 150 ms to at least 0.35 kicks a damped
spring (5 Hz, damping 0.32), so each word overshoots, dips under the steady level by about a third
of that and settles in about 0.3 s; the kick is sized so the first peak is `1 - bodyCeiling` (0.2)
of the height at most, and the steady level reaches 0.8. Each frame goes into a 1.8 s ring, read by
age with the frames interpolated: now in the middle, older values pushed out to both edges, so a
pause shows the last words leaving. Time since the newest frame also pushes values outward, and the
middle holds the newest frame for 0.1 s and then dies away, so a stalled feed holds no level.
The view draws a silk line with fanned echoes (style A7 of a trace lab of six directions and then ten silk variations, chosen by the owner on 2026-11-27 after calling the vector body an intestine). `VoiceTrace.strands` returns five lines: a 1.75 pt main line and four echoes, faintest first (`DS.HUD.traceEchoLags`, `traceEchoOpacities`, `traceEchoWidths`). Each is a sine of `traceCycles` (1.6) waves across the width travelling at `traceSpeed` (2.6 rad/s); an echo trails by its lag times `traceEchoPhase` and is lower by its lag times `traceEchoFalloff`, so they fan out like threads. The height is `traceReach` (0.42) of the view at full voice, driven by the loudest level of the last `traceLevelWindow` (0.12 s), so a short gap between syllables does not flatten it, and every line closes onto the middle over the outer `traceTaper` (22%) of each side. Lines are quadratic curves through sample midpoints, stroked with round caps; no blur and no gradient. Silence is the lines lying flat. The pure helpers are `nonisolated`: they sit in a `View`, which is main-actor, and the
tests call them off it (a closure inside one trapped at run time before that). `strands` is a
pure function, so it is tested (`VoiceTraceBodyTests`); the view reads the model under a
`GeometryReader` and hands the `Canvas` plain arrays, so nothing mutates state in the draw (see
above). The timeline runs at 60 Hz while active and is paused otherwise. Before the phone's hold
has audio (`heardAudio` false) it is one `traceIdleWidth` hairline in `DS.Keyboard.waveformFlat`. Reduce Motion
stops the lines' travel (their height still follows the level) and redraws at 15 Hz.
The model lives in a `VoiceTraceSource`, fed from where the audio arrives
(`KeyboardDictation.received` and the pre-roll, `DictationController`'s capture callback). The
pre-roll goes in so the room is calibrated before the press. The Mac's `AudioCapture` reports
linear RMS and the controller maps it to the meter's old -50...0 dBFS window, so the meter is
unchanged. `MURMUR_TRACE_PREVIEW=<folder> swift test --filter VoiceTracePreview` writes
`voice-trace.png`: the Mac HUD and a 236 pt phone capsule at six moments of a synthetic
sentence. **Unverified on a device or in the HUD:** how the motion looks (the preview is stills;
whether it reads as liquid or as a plain waveform when it moves is the owner's call), whether
the spring and the 35 and 95 ms numbers feel right with a real microphone, the cost of the
Canvas at 60 Hz in the keyboard extension (a Release build on the phone has not run it) and the
phone capsule's real width (the preview assumes 236 pt). Reading the first real holds' dB values
off the phone is how to tune the model.

**Hindi and English in one dictation** (2026-12-31; tested on the Mac, unverified on a device). The owner speaks
both. Bark knows no Hindi, and Apple's `SpeechTranscriber` has `mul-IN`, a multilingual Indian model that writes
Hindi in Roman letters by itself (`hi-IN` gave the same text). `BilingualEngine` lets both hear every hold and types
Bark's text unless the other heard Hindi (`Hinglish.isIn`), so there is no language to choose.

- **Why not `mul-IN` alone:** over the owner's 37 corrected recordings it has 7.6% word errors, Apple's English
  8.3%, Bark 3.8% (the corrections are edits of Bark's text, which favours it). While Bark is not ready `mul-IN` stands in.
- **What counts as Hindi:** two words of the keyboard's own list, making up a tenth of the text (`isHindiWord`: the 8,000
  words from Hindi tweets that `ios/TypingLM/en.mtm` has and the English list lacks), written in lowercase and not heard by
  Bark too, because the list also holds names and "tiktok". Beside it stand short hand-made lists, all there is in a build
  without that file and what finds a single word: one of `sure`, or two of `likely` ("Suno", a "bolo" tie and lo "mein" are
  English). `lookalikes` ("tab", "se", "bas") alone never count. 59 of 60 Hindi transcripts are found and none of 114 English
  ones; the short lists were made looking at them, the long one was not. Apple's `NLLanguageRecognizer` takes Hindi in Roman
  letters for Indonesian.
- **If the Hindi engine fails or never ends**, its text counts only when it is at least 0.7 as long as the English one: "yaar"
  once replaced a whole English sentence.
- **The wait:** the second engine gets 350 ms after Bark, more only once it has heard Hindi. With two Apple engines
  on the Mac, one file at a time, a release took 117 to 253 ms against 73 to 209 for one. Bark and Apple's model
  both use the Neural Engine, and what that does to Bark on the phone is not measured.
- **Spelling:** Apple writes "nahin", "yeh" and stray capitals; `Hinglish.tidy` writes "nahi", "ye", or the owner's own
  spelling once they have typed it twice (a dictation does not count for these words: Murmur chose the spelling). A word in
  capitals, and a capitalised one that is a name (`names`, contacts, dictionary terms), stays as it is. Hindi goes through the rule pass only: a model that rewrites English
  would translate it.
- The owner has no Hindi recordings; the accuracy was read by eye on 60 clips of MUCS and on synthetic speech.

**The talk key is Liquid Glass tinted brown.** The flat `DS.Color.hud` capsule blended into the
keyboard's backdrop, so the key is now `glassEffect(.regular.tint(DS.Keyboard.talkGlassTint), in:
.capsule)` in every state (idle, recording, finishing, failed). The tint is the HUD's brown, nearly
opaque near-black in light and a lighter brown (0x4A3A2E) in dark, where the HUD's own colour
would sink into the dark keyboard. It is not `.interactive()`: that adds its own touch tracking
beside the `DragGesture`, which must keep reporting touch-down at once. Do not wrap the key in a
`compositingGroup`, which flattens what the glass samples. The failed state's label is
`Color.clear`, not `EmptyView`: modifiers on an empty view render nothing, and the glass would
vanish from under the failure message. Idle and finishing, the capsule carries the wordmark, so
pressing it no longer jumps from a light key to a dark one. The m is set in EB Garamond Italic, the app icon's face
(`Tools/Fonts/EBGaramond-Italic[wght].ttf`, PostScript name `EBGaramond-Italic`), in
`DS.Keyboard.wordmark`, a soft orange (0xF2A57E) that is the same in both appearances because the
glass is dark in both. It is deliberately paler than `DS.Color.record`: red means recording and
nothing else. The keyboard target bundles the TTF and `OFL-EBGaramond.txt` from `Tools/Fonts` and
registers the font through its own `UIAppFonts` (the app target bundles only the licence text, for
Settings, Licences). `DS.Keyboard.mGlyphFont` checks that `UIFont(name:size:)` resolved and falls
back to SF italic (there is no `wordmarkFont`). The caption under the word is `wordmarkCaption` (the same orange at 90%), and the
failure message and its button use `onTalkKey`, `talkAction` and `onTalkAction`, because the old
`.primary` text is black in light mode and unreadable on the dark glass.

**Bark is prepared once per process, then warmed.** `ParakeetModels.manager()` already decodes a
second of silence on the shared manager inside every load, Mac and phone; for the batch
("On release") path that is the identical call, so the keyboard adds nothing there. For "While
speaking", whose engine goes through `OverlapWindowRecognizer`'s own `AsrManager` over the same
models, `barkPreparationTask` decodes one more second of silence through `makeBarkEngine` before
any controller sets `barkReady`; whether that pass helps is pending device numbers. Preparation
(arm the crash marker, load, warm-up) is one process-wide task that every controller awaits,
because `ParakeetModels.isLoaded` turns true when the load returns, before the warm-up ends, and a
second controller must not run a hold on the models meanwhile. A press during it uses Apple. The
marker stays armed through the warm-up. A warm-up error is logged and Bark is still used; one
that has not finished in `warmupTimeoutSeconds` (15 s) logs a fault, disarms the marker and
reports `failed`, and that result stays cached so a second warm-up never overlaps the first.
`barkLoadSeconds` includes `manager()`'s own pass.

**Bark's timings are in the log only.** The keyboard logs "Bark loaded in N s, warm-up N s" and
"release: N ms speech + N ms cleanup" (category `speech`); the status file and the Setup tab no
longer carry them. On the owner's phone Bark's first load after an install took 84 to 106 s
(the Neural Engine compile) and 0.55 s after that (2026-11-26).

# The iPhone app and its builds

The targets, the App Group, settings and history shared by two processes, building and installing. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

## iOS keyboard

Added 2026-11-22. `ios/project.yml` is an XcodeGen spec for two targets: `MurmurPhone`, the app
(tabs Setup, History, Dictionary and Settings), and `MurmurKeyboard`, the keyboard extension it
embeds. The deployment target is iOS 26.0. Version 1 was dictation only (a talk key and no
letters). On the `keyboard-v2` branch it is a full keyboard: letters, number and symbol pages, an
emoji panel, autocorrect, suggestions and swipe typing, with dictation on the **m** in the
suggestion strip (`plans/001-keyboard-v2.md`). Sections below that describe the talk key are
version 1's and partly superseded. **The iPhone app is the owner's own**, installed from this
Mac with `make ios-install`: there is no TestFlight or App Store build to prepare for
(2026-11-26), so the Xcode Cloud notes below describe set-up that is not in use, and the
language model can stay a local file outside git. S1-mini never runs on the phone, so the rule pass and Apple
Intelligence are its cleanup engines, and the phone defaults to Bark Clean where the Mac
defaults to Apple.

**App Group layout.** Both targets declare `group.ai.pivotstudio.murmur`. `PhoneEnvironment`
points `MurmurEnvironment` at `Library/Application Support/Murmur` inside that container and at
a `UserDefaults` suite of the same name, and registers `engine = barkClean` as a default (a
stored choice wins). **`PhoneEnvironment.configure()` must be the first statement in both entry
points** (`MurmurPhoneApp.init` and `KeyboardViewController.init(nibName:bundle:)`), followed by
`RunLog.prepare()`. The keyboard's controller can be made more than once in one process, so a
repeat call is a no-op in `PhoneEnvironment`. Unsigned builds and a missing entitlement fall
back to the process's own Application Support, so the app and keyboard then see different
folders; the Setup tab reports `PhoneEnvironment.isShared`. Besides the Mac's files, the shared
root holds `bark-loading` (the crash marker) and `keyboard-status.json` (`KeyboardStatus`:
Bark's state, the language model's state, Full Access and when it was written), which the
keyboard writes at each appearance and at each change of either state and the Setup tab reads.
Without Full Access the keyboard has no shared container, so its status never reaches the app:
Setup shows "Not reported yet" with a hint to turn on Allow Full Access, and the "Full Access
off" branch is defensive.

**Settings are re-read, not cached.** The app and the keyboard share a `UserDefaults` suite but
not memory, and `Settings.shared` is a snapshot built in `init`. A keyboard that stays alive
would keep the values it launched with (`keepRecordings` after the app's Training toggle turned
it off, the engine, cleanup and timing). `Settings.reloadFromDefaults()` re-reads every key,
assigns without writing back and does not call `onAppearanceChange`; the keyboard calls it at
the top of `keyboardAppeared` and at the start of each press. A press also re-evaluates Bark when
the engine setting changed: leaving Bark reports `off` (a loaded or loading model stays in
memory), and returning to it reports the earlier load's state or starts one. The keyboard also
calls `DictionaryStore.reload()` at each appearance, because a keyboard that ran before the app
first launched has no working watcher on a dictionary file the app seeds later.

Entitlements are declared under `entitlements.properties` in `project.yml`, and XcodeGen writes
the checked-in `.entitlements` files from it. Left out, the files come out empty, which happened
in the spike's first build and drops the App Group. `ios/Local.xcconfig` (the signing team) is
git-ignored. The generated `Murmur.xcodeproj` (with its shared `MurmurPhone` scheme and a copy of
`Package.resolved` under `project.xcworkspace/xcshareddata/swiftpm`) and the two `Info.plist`
files are committed, because Xcode Cloud builds the checked-in project and resolves no packages
itself: after editing `project.yml` or `Package.resolved`, run `make ios-project` and commit the
result. `ios/ci_scripts/ci_post_clone.sh` writes `Local.xcconfig` on Xcode Cloud from
`CI_TEAM_ID` and `CI_BUILD_NUMBER` (TestFlight needs a rising build number) and turns off macro
and plugin fingerprint checks. Both targets read `MARKETING_VERSION` and
`CURRENT_PROJECT_VERSION` from `Base.xcconfig`, and the app declares
`ITSAppUsesNonExemptEncryption = false` (only HTTPS is used), so TestFlight asks no export
question. The App Store Connect app is "Murmur", bundle ID `ai.pivotstudio.murmur.ios`.

**The run log has two writers.** The keyboard and the app both write `runs.jsonl`. Every change
runs under `NSFileCoordinator`, first re-reads the file if the other process changed it, then
applies itself, then posts the Darwin notification `ai.pivotstudio.murmur.runs-changed` only
when the change wrote to the file;
`RunLog.prepare()` observes it and reloads. The notification carries no sender, so a process
hears its own writes and reloads an unchanged file. An append is coordinated for merging and a
rewrite with no options; both exclude other writers. If coordination is refused the change is
applied anyway and logged, because losing a dictation from history is worse than an
uncoordinated write. Runs from the phone carry `source = .phone`.

**The diagnostics are gone** (2026-11-26). With typing, predictions and swiping working, the
owner asked for every test tool out of the app and the keyboard. Removed: the touch log and the
swipe recorder (`TypingDiagnostics`, `typing-diagnostics.jsonl`, `swipe-samples.jsonl`), the
two-key staged test, the window and touch probes, the stall monitor, the memory sampler, the
typing and prediction counters, the timing fields of `KeyboardStatus`, the typing lab and the
model self-test in the app, and `Tools/typing_live_log.py`. The keyboard's behaviour with them
switched off was kept line for line: the staged test's normal path is the only path now,
`relaxTouchDelays` still changes the same recognizers, and the plane's strip reach, empty
`draw(_:)` and touch backing are untouched. All of it is in git at `3b9ab87` if a problem needs
it again; the swipe recorder is the piece most likely to come back, for tuning the decoder on
real swipes. The status file is no longer rewritten every 10 s, only when a state changes, so
Setup allows a Bark load 300 s before it reads a silent `loading` as a death. A screenshot
hides any third-party keyboard until it is saved; Gboard does the same, so that is iOS and not
a bug.

**Building.** Output goes under `~/Library/Caches/MurmurBuild/ios`, never the repo.

```bash
make ios-project   # XcodeGen: ios/Murmur.xcodeproj and the two Info.plists
make keyboard-check  # the real keyboard controller on this Mac against a simulated app, a minute
make ios-build     # unsigned, generic/platform=iOS, both targets, no simulator
make ios-install   # Release, signed with ios/Local.xcconfig, installed on the first physical iPhone
make ios-publish   # the same Release build on a private install page, for a phone away from this Mac
```

**Right after an install the keyboard can come up stock or empty.** Traced on 2026-11-26 with a temporary lifecycle log: while the keyboard that was on screen during `make ios-install` stays up, choosing Murmur (globe or list) launches nothing (no `viewDidLoad`, no crash or jetsam report), so iOS shows the stock keyboard or leaves the space empty. Dismissing the keyboard and raising it again starts Murmur, which laid out at 393 x 257 and appeared 0.18 s after `viewDidLoad`. No Murmur code runs in that window, so nothing in the keyboard can fix it; after an install, dismiss and raise the keyboard once.

`ios-publish` (2026-12-30, `Tools/ios_publish.py`) needs no phone nearby: it packs the signed build and
serves an install page over Tailscale (tailnet only, port 8443), and the owner taps Install in Safari.
The Mac must be awake, and after a restart it has to be run again. The development profile that lists
the phone is enough; no TestFlight and no upload.

**Check which build is on the phone before believing a report about it.** `ios-install` and `ios-publish` give
each build its own number (`CURRENT_PROJECT_VERSION`, date and time), and `xcrun devicectl device info apps
--device <id> --bundle-id ai.pivotstudio.murmur.ios` prints the installed one. Until 2026-12-31 every build
was "1". On that day the phone had downloaded two builds from the install page and neither was installed: the
app's bundle folder was the one from before both, and the learned-words file of the newer builds did not exist.
Why iOS did not install them is not known. The day before, downloads had broken off at least five times and
started again from nothing, because the server knew no ranges; it does now. Crash reports come off the phone
with `--domain-type systemCrashLogs`; look there first too.

`ios-build` (Debug) is the check an agent runs; `ios-install` builds Release and installs from
`Release-iphoneos`. **Run `ios-install` only when the user asks.** It
installs on their phone and needs the phone unlocked and trusted. Never use a simulator. What
the keyboard does on a device (capture, Bark's memory, the marker) is unverified until the user
runs it, and a report should say so. `swift Tools/makeicon.swift --ios <file.png>` writes the
iPhone icon, which lives at `ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png`.

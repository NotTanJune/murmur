# Typing in the iPhone keyboard

Autocorrect, swipes, predictions, learning, the word lists and models, and how to test the controller. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

**Check the controller, not a copy of it.** `make keyboard-check` (about a minute) runs the real
`TypingController` on this Mac, built for Mac Catalyst with the shipped models, against a simulated app that
reports late, in part, with odd spaces or without an identity (`Tools/keyboard_rig`). Two rounds of fixes
passed every unit test and changed nothing on the phone, because the unit tests cover the pure types and
the faults were in the controller. Run it after any change to `ios/Keyboard/TypingController.swift`, and
add the app's behaviour to `CHECKS` when a new one is found. `scenarios.swift` holds exact sequences that
were faults once (typing on after a corrected swipe, changing fields, learned counts) and random ones in which
an edit may touch only the last two words.

**Autocorrect reads the sentence and does not give up** (2026-12-30; tested on the Mac, unverified on a
device). The owner asked for real but wrong words to be fixed, for the previous word to be looked at
again, and for long or jumbled words to be tried.

- **The word before.** `Autocorrector.revise` (`SentenceCorrection.swift`) weighs the last finished word
  again once the next one is known, with the language model's answers for each reading. It never goes
  back more than one word. `WordContext` lists the words written for one another ("their", "there").
- **No word at all.** `WordRescue` compares the whole run of taps with every word of the list when the
  beam search in `TapDecoder` finds nothing.
- **`WordTapTracker` knows the text.** A host reports an edit late, and a fast typist's next key is
  already in by then, which is one reason autocorrect seemed to fire at random. The tracker keeps the
  last 16 whole states of the text before the cursor; a report equal to one of them is late and the
  newest state stands for it, and after `hostLag` (0.3 s) without an edit the host is believed
  (`resync`). **Compare whole states only.** The first version guessed from the letters alone, and
  deleting back into "away" and typing "ay" again gave "awa". Every path that inserts or deletes text
  must tell the tracker (`settle`, `insert`, `dropLast`, `reset`), and **every change of a word goes
  through `TypingController.replaceEnd`**, which tells it of each deleted letter: an app may report them one
  by one, and a report of a change half made that the tracker does not know reads as the app's own edit. A
  letter typed after a corrected swipe then joined the word ("to then", 13 of 37 in the rig, 2026-12-31).
- **A field's identity says little** (`checkField`, 2026-12-31). iOS can report no `documentIdentifier`
  while the text changes, and gives the same field a new one when the keyboard comes up again. Both read
  as a new field and threw away the word being typed: with an identity that goes missing now and then, 0
  of 15 slips were fixed, and 14 of 15 since. A new identity over the text the keyboard just left is the
  same field; over an empty one it is another field, because every message starts empty (a search query was
  learned when the focus moved to an empty message). That this is what the owner's phone did is inferred, not observed.
- **Read the host's text through `contextBefore`.** Web editors report no-break spaces, and one that does so
  everywhere had nothing corrected (0 of 14).
- **Only a word typed by hand is corrected as it ends** (`isTouched`). A word that was dictated, pasted,
  tapped in the strip or already there stays as it is; tapping the word in quotes keeps it for the
  field. `ChatWords` lists slang, abbreviations and developer words that are never changed. A letter
  three times where a common word has two ("neeed") is a slip; the list also holds "shh", "goo" and "byee",
  hence `ChatWords.commonFloor`.
- **A swiped word is read in its sentence and can still change** (`SwipeReading.swift`, 2026-12-31). Until
  then it was final as typed and read with one word of context. The lift ranks all 36 readings with the
  language model's answer (`rankSwipe`), and the next word, swiped or typed, may put another reading in its
  place (`revise`). Over 1,769 simulated swipes 93.8% come out right, 83.2% before. A reading chosen in the
  strip is final.
- **Short words lean on the sentence** (2026-12-31). The word list holds nearly every pair of letters, so "se"
  for "we" was a word and stayed. Where the language model has answered, a neighbour hit in a word of up to
  three letters costs less (`shortSubstitutionPenalty`), a rare short entry needs less to lose
  (`rareShortMargin`), and a short chat word yields to a neighbour the sentence expects (`chatFloor`: "coming
  yo" is "to", "yo what" stays). A real word loses a letter only on twice the evidence ("hit" became "it").
  Two-letter slips right: 83.2% before, 91.8% after; three letters 91.7 and 97.0%. Sweep with `MODE=short` in
  the rig; `Tools/keyboard_rig/right.txt` holds sentences, many of them Hinglish, that must stay as typed.
  At the first word of a message there is no sentence, and "ky" stays.
- **The swipe preview and the word typed** differ when the finger went on after the last decode. The end of the
  path is now read too. Typing the previewed word instead was measured and is worse: where they differ the
  final reading is right 38 times and the preview 6.
- **Nothing slow at the space** (2026-12-31). The word end is decided on the main thread, and a badly jumbled
  word held it for up to 32 ms on a Mac; the touches that waited were felt as a burst of late haptics. The word
  is now decoded in the background as each letter lands and at each answer of the language model
  (`prepareWordEnd`, `Autocorrector.wordEnd`), and the space finds the reading in `DecodeMemo`, or waits for the
  rest of one under way: 2.2 ms at most over the same text. `run.py --stalls` measures it, alone on a quiet Mac.
  `KeyTapPacer` also turns touches that waited into one click and tap.
- **Measured on the owner's iPhone 15 Pro** (2026-12-31, a temporary timer, driven at about ten keys a second with
  many slips): a key's own work takes 0.6 ms at the finger's landing and 0.4 at its lift, a space with its
  correction 1.0 and at most 3.0, a language model answer 7 to 18 in the background. The lift of a swipe held
  the main thread for 18 ms, at most 24, because the strip was drawn twice: once as the preview left and again a
  turn later with the other readings. It is one pass now (`apply`, `swiped`), with buttons that stay
  (`SuggestionStrip.wordCell`): 11 ms, at most 14. The phone runs slower when idle than while Bark compiles, so
  measure it at rest.
- **Not covered:** the last word of a message sent with the app's own button (no key ends it, and the text
  is gone when the host reports), and fields that turn autocorrection off, as some mail apps do.
- **White keys after an app switch.** Key layers hold plain colours. iOS draws both styles for the app
  switcher, and the change back can pass while the keyboard is off screen, so
  `KeyPlaneView.syncAppearance` compares the drawn style with the current one at every occasion. The
  cause is inferred, not traced.

**Swipe typing.** Added 2026-11-25 (Milestone 6 of `plans/001-keyboard-v2.md`). The decoder is
`SwipeDecoder` (`Sources/MurmurTyping/Swipe`); the touch rules are in `TypingEngine`, which stays
pure. **Precedence.** A touch that lands on a letter of the letters page while `swipeEnabled` is
set is a candidate; the controller sets the flag at touch-down only, so a touch keeps the answer it
was born with. A candidate becomes a swipe at the first move that has carried it more than one key
pitch (q to w across) from where it landed, provided that move is within 0.36 s of touch-down, or the finger had moved more than a pitch in all by then ("the" curls back past its t),
(`accentHoldDelay`) and no accent row has opened. From then on its key never types, its pop-up is
hidden, no accent row can open however long it dwells, and every move emits `swipeUpdate(path)`
with the whole path so far. Any touch that stays within one pitch, or travels later than 0.36 s,
is the old touch exactly: it types the key it landed on unless it slid more than
`slideCommitDistance` (12 pt), then the key under the lift. `TypingEngineTests` is unchanged and
`TypingEngineSwipeTests` compares the effects of one touch with the setting on and off. Shift,
123, delete, space, return, emoji and globe never start a swipe, and neither does any page but
letters. **Ending.** At the lift a path that comes back to its starting key and never went past
1.6 pitches (`SwipeDecoder.isTap`) types that key as a tap, at the point where the finger landed.
Anything else emits `swipeEnded(path, times:)` and types nothing itself. A second finger landing
on a key ends the swipe first (`swipeEnded`, then the new finger's own effects, in one batch). A
cancelled swipe emits `swipeUpdate([])`, which only clears the trail. **Decode.** While the finger
moves the controller decodes off the main thread at most every `swipeLiveDecodeSeconds` (70 ms)
and shows the best reading in the strip's centre cell (`swipePreview`); a result overtaken by a
newer one or by the end of the swipe is dropped by a generation counter. The path is also read ahead
at each move (`prepareSwipe`, `SwipeMemo`, 2026-12-31), so the lift, which finishes on the main thread because
the word must be in the field before any later effect or key, mostly finds its readings made. **Whoever changes
the decoder or the lexicon starts a new memo and hands the new lexicon to the swipe under way** (`swipeLive`):
contacts' names that arrived mid-swipe left old readings in the new memo, and "Kushagra" came out "krna". **What
is typed.** The word goes in after a space unless the text before the cursor is empty, ends in
whitespace or ends in an opening mark (`SwipeInsertion.needsLeadingSpace`). A word typed just
before it is finished first, as a space would finish it (autocorrect, a lone "i"), unless that word
was itself swiped. Shift capitalises the first letter and is spent like a typed capital, caps lock
uppercases all, and the sentence-start rule is judged on the text with the swipe's own space in.
**The space after the word is owed, not typed** (`SwipeOffer`, the reverse of `PendingSpace`):
the next swipe types it, a typed letter types it first, and the space key, `, . ! ? ; : ) ] } ' -
/` and the rest sit against the word, so there is no space to take back. A delete after a swipe
removes one character, like any other delete, and ends the offer: the first version took the
whole word and its space, and the owner asked for a backspace per character (2026-11-25).
The strip then keeps the typed word in the centre, on the pill, with the best other reading on either
side (until 2026-12-31 the best *other* one was in the centre, and the owner read that as the keyboard
knowing the word and not typing it); a tap on a side swaps the word, a tap on the centre keeps it for good. Any other edit, or a field that no longer ends with the word,
drops the offer. A swipe resets the word-tap tracker; while its own offer stands the strip shows no revert chip, and `CorrectionHistory` keeps its entries. **Where it is off:** the
setting `Settings.swipeTyping` (Settings tab, default on), VoiceOver running, a secure, number or
phone field, a word model that has not loaded, and any page but letters. It was also off wherever
autocorrect is (`AutocorrectPolicy.allows`), until the owner asked for it in web and email
address fields and in mail apps' message fields, which turn autocorrection off (2026-11-25): a
swipe is how the word is typed, not a correction. In a web or email address field
(`TypingController.swipesJoin`) swiped words go in with no space before or after and with no
previous word as context, because an address has none. The trail is a `CAShapeLayer`
in `KeyPlaneView` over the keys, the last 0.45 s of the path. The owner uses it daily and
calls typing with it good (2026-11-26). **Not measured on a device:** the 0.36 s window and the one-pitch threshold against real thumbs, the
trail's width and look, whether the lift-time decode is quick enough on a phone, how often the
live preview flickers, the decoder's accuracy on real swipes (its noise model is synthetic), and
whether the owed-space rules feel right in Notes and Messages.

**The swipe decoder is tuned on sloppy swipes, which are still simulated.** The owner found
swiping inaccurate unless exact (2026-11-25). The first benchmark swiped neat paths with no
previous word. `SwipeBenchTests.sloppySentences` swipes 229 sentences word by word with the
previous word as context and with cut corners, overshoot, missing doubled-letter loops, ends up
to 0.6 pitch off the key and a constant thumb offset; odd sentences are held out. Held-out
first-choice accuracy with context went from 70.8% to 85.3% (top three 78.6% to 94.2%); the neat
benchmark is 92.65%. What changed: the decoder reads the five nearest keys at each end within
1.8 pitches (three within 1.2 before, which threw away about 10% of intended words), allows 50%
plus 0.6 pitch of length difference, ranks cheaply first on how near the finger passed each key
in order and re-scores the best 36, and scores a doubled letter with and without its loop.
Both stages read their tables through bare pointers (2026-11-25, scoring unchanged to the last
digit), which took the debug build's 99th percentile from 12 to 14 ms down to 5 to 6 ms, and that
paid for `scanBudget` 8,000 words read (4,000 before): held-out first choice 85.3% to 86.0%, top
three 94.2% to 95.2%, the neat benchmark 92.65% to 92.60% (one word in 2,000), debug 99th
percentile about 9 to 11 ms. The cost: an exact swipe of a rare word can lose to a common
look-alike ("swipe" reads "store" first). The noise model is a guess, so these numbers say
nothing certain about a thumb; real swipes from the owner's phone are what to tune on next
(the recorder that collected them is in git history, see "The diagnostics are gone").

**The first real swipes: 8 of 10, and what they showed.** On 2026-11-25 the owner swiped "this
is a test of swipe typing on the new keyboard" with the swipe recorder on; the ten paths are
`Tests/MurmurTypingTests/real-swipes.json`, and `RealSwipeReplayTests` replays them (the Mac
gives the phone's first reading on all ten). "swipe" came out "serious" and was not offered, and
"typing" came out "tripping" with "typing" fourth. An agent diagnosed both and changed nothing
in the decoder, because nothing it tried was clearly better without fitting ten samples.
What it found: "swipe" was never scored (the start lay nearer d than s, and `scanBudget` ran out
before the s-to-e words were read), would have been cut from the 36 re-scored words by short
frequent ones, and loses on the language model anyway (the stored pair "of serious" against a
backoff for "swipe"); the "typing" path really did run left to between e and r first, so
"tripping" is a fair reading. Against the simulated noise the real hand hits its keys (0.21
pitch from the middle keys, simulated 0.43), runs on past the last key (0.27 pitch, simulated
none), starts sideways of the first key (0.47 pitch across, 0.21 up and down) and overshoots its
turns, so a corner of the path is not evidence of a key. Measured and worth taking next: both
stages on bare pointers halved the debug 99th percentile with accuracy unchanged, which pays for
a larger `scanBudget`. A rare word like "swipe" will not come first after "of" from geometry;
that needs the owner's own words to carry weight (plan Milestone 7) and more samples.

**Next-word predictions never volunteer explicit words and do not loop.** The pair counts are
SymSpell's, taken from web pages, where adult and spam pages are loud: after "dog" the likeliest
next word was "sex", and tapping the centre cell from there wrote "video porno gratis" over and
over (the owner's screenshot, 2026-11-25). Two rules in `SuggestionEngine.predictNext`:
`neverVolunteered` (about forty explicit and spam words) are never offered as a next word,
though they still complete when typed, are left alone by autocorrect and are read from a swipe;
and within the last `repeatWindow` (12) words of the sentence a prediction that would repeat a
pair of neighbouring words is dropped, and a word already used keeps 5% of its score unless it
is one of thirty function words. Chains of centre taps are still not sentences ("the same time
to the first to be a few"): a pair model knows one word of context. That is what the plan's
language model (Milestone 9) is for.

**The strip's words come from a small transformer, with the pair model underneath.** The
owner called the pair model's predictions comically bad (2026-11-25: "my dog breeds of the same
time to the first to be a new window") and asked for a better model. It is
`distilbert/distilgpt2` (Apache-2.0, 82 M parameters, revision `2290a626`), converted to Core ML
with a 4-bit embedding and 6-bit layers (51.5 MB), a fixed window of the last 32 tokens, no
cache between calls, `.cpuOnly`. Measured on an M2 over 4,337 word positions of chat and note
style sentences (`training/typing-lm/`, 229 replay sentences and 290 from Tatoeba): the next word
is among the three offered 39.2% of the time against the pair model's 22.9%, first choice 23.5%
against 12.8%, keystrokes saved 54% against 39%; one pass takes 3.5 ms, the first load 0.55 s
and 25 MB of footprint. SmolLM2-135M was 3 points better and too large; pythia-70m was 3.5
points worse. How it works:

- **One pass per word boundary, nothing per keystroke.** `NextWordPredictor`
  (`Sources/MurmurTyping/Predict`, with our own byte-level BPE in `BPETokenizer`, checked against
  379 vectors from the reference tokenizer) returns a `WordPrediction`: a probability for each
  word of the keyboard's list that is a single token (20,182 words, 96% of the words in the
  evaluation). After a space its top three are the predictions; mid-word the same answer ranks
  the completions by typed prefix. A fresh pass mid-word was measured and is far worse (the
  letters typed so far are not how the tokenizer spells the word), and a second pass for
  two-token words gained 0.1 points, so neither exists.
- **`SuggestionEngine` still decides what is shown.** It takes the prediction only when it was
  made for the text's own word boundary, and applies every rule it had: `neverVolunteered`, no
  repeated pair, casing, the likeliest in the centre, a correction's place mid-word. The pair
  model fills any cell the prediction leaves empty and is the whole answer when there is none.
- **`SmartPredictions` (`ios/Keyboard`) owns the load, and the model loads before Bark.**
  `TypingController.keyboardAppeared` calls `prepare` at every appearance, and Bark's
  preparation waits in `SmartPredictions.waitForLoad` (at most
  `KeyboardDictation.predictionsFirstSeconds`, 8 s) before it loads. **Do not let Bark start
  first, and do not move the model's load back to the first key** (see the paragraph on the
  105 s load below). A load needs `Settings.smartPredictions` (Settings tab, default on), the
  model in the bundle and 60 MB left before the extension's limit
  (`os_proc_available_memory`). It ends with one prediction on the background queue, and only
  then is the state `ready`: Setup's Predictions row shows its check mark for a model that has
  answered in the keyboard's process, and the status file is written at every change of state.
  The `typing-lm-loading` marker is armed before the load and disarmed after that prediction,
  about a second. A marker found armed at launch means the last keyboard ended there; once is
  not proof of a memory death (an install leaves the same marker), so the first time only a
  second marker (`typing-lm-strike`) is armed and the load is tried again. With both armed
  nothing loads for `lockSeconds` (30 minutes) or until the app clears them (Setup's "Try
  again", or the switch turned on); the lock lifts by itself because a model that silently
  never returns is worse than one more try. One prediction runs at a time on a background
  queue and only the newest waiting request is kept. **It is one per process
  (`SmartPredictions.shared`), never the controller's:** iOS makes a new input view controller
  at many appearances (a screenshot does it), and a controller-owned model lost its load and
  left the marker armed, which locked every later keyboard out.
- **Why the CPU.** On the Neural Engine a first load of this file put 240 MB into the process,
  over the keyboard's 177 MB limit, for 2 ms saved per pass.
- **The model is not in git.** `uv run Tools/fetch_typing_lm.py --fetch` downloads the pinned
  weights (size and SHA-256 checked), converts them and writes the compiled model and the
  tokenizer's files into `ios/TypingLM`, a git-ignored folder the keyboard target copies whole.
  A checkout without it builds and runs on the pair model (`SmartPredictions` reports
  `missing`), and so would an Xcode Cloud build, which the owner does not use.

Known limits: it never offers a contraction as a next word ("I'm" is two tokens), it has GPT-2's
web taste ("please enable javascript to view the comments"), and everything on the phone is
unverified: whether Core ML keeps its 174 MiB compile cache in the extension's container. On the
owner's phone the load with its first prediction takes 0.80 s and adds 8.5 MB, and a prediction
takes 5 to 22 ms (2026-11-26). Setup has a Predictions row with a check mark when the model is
`ready`, and a note under it with the load time and the last prediction.
**A fine-tune exists and is not in git** (2026-11-26). `training/typing-lm/finetune.py` trained
the model for a quarter of an epoch on Tatoeba's sentences and SODA's dialogue turns, most of
them lowercased, on a Colab L4. On Murmur's own 229 sentences the next word is among the three
offered 54.5% of the time (stock 45.1%), and centre taps read like messages ("please don't worry
about it I know you will do great in your new job"). The weights are on the owner's Mac only
(`~/Library/Caches/MurmurBuild/typing-lm-ft/quarter`, SHA-256 `952ef2d8...`), built with
`Tools/fetch_typing_lm.py --weights <folder>`; `training/typing-lm/README.md` has the numbers.
The fallbacks beyond that are in `plans/001-keyboard-v2.md`, Milestone 9. **The pair model's words kept coming back on the phone: two causes** (2026-11-26). The owner
saw "my dog breeds of the same time to the first to be a new window" with the model installed,
on three builds in a row. First cause: the model belonged to `TypingController`, the controller
was replaced during the load, the load was thrown away and the marker it had armed made every
later keyboard report `stoppedLastTime`. Fixed by one model per process and two strikes before
the lock; the owner's next test still showed the pair model's words. Second cause, read off
`keyboard-status.json` after that test: the model was `ready`, but its load had taken 104.75 s
and Bark's 105.83 s in the same process, the first keyboard after an install. Alone on the same
phone the model loads in 0.64 s (a self-test in the app, since removed). The model's first load in a
container, which compiles it, started at the first key while Bark was compiling for the Neural
Engine, and waited for the whole of it; the owner's test fell inside those two minutes each
time, because each build was tried right after its install. That the load waits behind Bark's
compile is read off those times, not traced inside Core ML. The fix is the order: the model
loads at the keyboard's appearance and Bark waits for it. Verified from the Mac on the phone
the same day, with no typing: with the app launched right after an install so that a text
field took focus, the keyboard reported the model `ready` 3 s later, loaded and answered in 0.80 s, with Bark still
`loading` (it then compiled in 83.7 s); and a test in the app showed a model
that loaded first answering 160 times in a row through an 84.1 s Bark compile, median 5.8 ms
and slowest 12.1 ms. The owner then confirmed it on the phone ("it returns a real sentence
now"), and the keyboard's record of that session read: loaded and answered in 0.82 s, Bark in
0.55 s (already compiled), 16 answers, none stale, 20 of 22 strip passes with an answer, 142 MB
left, no marker armed.
**When debugging the keyboard, read `keyboard-status.json` off the phone before changing
code** (`xcrun devicectl device copy from --domain-type appGroupDataContainer
--domain-identifier group.ai.pivotstudio.murmur`): two rounds were spent on a theory the file
would have ruled out. It now carries the two states only, which is enough to see whether a
model loaded.

**Text replacement and revert** (2026-11-26; unverified on a device). The system's Settings text
replacements arrive in `UILexicon` as (userInput, documentText) pairs through
`requestSupplementaryLexicon`. `TextReplacements` expands a matching trailing token on space, return
or a closing mark in
prose fields (not secure, default or web search keyboards), before autocorrect looks at the
word; shortcuts are protected system words, so autocorrect never changes them, and phrases are
not. While the shortcut is typed the strip shows the phrase in the centre, with the pill. The
one-shot undo offer is gone: `CorrectionHistory` keeps the last 8 corrections and expansions with
24 characters of context each, and `refreshText` offers the original in the left cell whenever
the cursor sits at the end of a word that still reads as the replacement. It therefore comes
back after deleting through later words or moving the cursor, and is cleared only when the field
changes (`resetFieldState`). **The pill:** `autocorrectSlot` is published with `suggestions`, and
the centre cell holds whatever the space will type, even a fix that only extends the typed
letters, on a translucent continuous rounded rectangle (`DS.Keyboard.autocorrectPill*`) with a
spring keyed on its presence. The text it shows follows the same casing rule as the space
(`TypingController.casedReplacement`: with auto-capitalisation off a word typed in lowercase
keeps a lowercase start, "i'm"), without the smart apostrophe. It animates at 120 Hz through
`CADisableMinimumFrameDurationOnPhone`.

**A contact's name does not respell a plain word.** `UILexicon` supplies contacts' names, and many
are also words (Will, Mark, May, Rose). Both decoders used the lexicon's spelling for any word it
held, so swiped and corrected words came out capitalised at random (owner, 2026-11-25).
`UserLexicon.Entry.respellsKnownWords` is false for the system's entries: a word the model knows
types in lowercase, and for a swipe the name is the first alternative in the strip. The owner's
dictionary terms still set their own spelling, and a name the model lacks types as written.
Separately, `TypingController.recheckAutoShift` checks an automatic shift against the text at
each touch-down and takes it back if the text no longer starts a sentence: auto-shift is
otherwise worked out only after a text change or a host call, and a host call with an empty
context reads as a sentence start. That second cause is suspected, not observed.

**Auto-capitalisation is a setting, off by default.** The owner types in lowercase and asked for
it off (2026-11-25). `Settings.autoCapitalise` (key `autoCapitalise`, default false; Settings tab,
Auto-capitalisation). Off, `TypingController` reads every field as asking for no capitals, so
no automatic shift is set for typing, swiping or dictation; a lone "i" stays as typed, "im"
becomes "i'm", and the double-space period types no shift after it. Shift and caps lock work as
before. Do not flip the default without the owner.

**The keyboard learns from its owner, on the phone only** (2026-12-30; tested on the Mac, unverified on a
device). `PersonalModel` (`Sources/MurmurTyping/Personal`) is pure: word counts, what follows one or two
words, spellings, and the words the owner put back. `TypingLearner` (`ios/Keyboard`) owns the one copy per
process and its file, `typing-learned.json` in the shared folder, read and written off the main thread. No
sentence is stored and Murmur sends it nowhere; the phone's own backup includes the file.

- **What counts as a word.** A word the list lacks is protected once it was written about four times on two
  different days, or put back after a correction and left there until it ended (`pendingKeep`). Counts fade
  with a 45-day half-life, and a kept word goes after about five months unused. Do not loosen the two days:
  one slip typed twice in a message must not become a word. The strip's quoted cell only counts, because it
  is there at every letter and a mis-tap on it would keep "tomo". The strip offers no word that is neither
  in the list nor known.
- **What is counted.** Only a word typed or swiped just now (`countsWord`, asked before `settle`), once, at
  its end; one the keyboard changes afterwards is taken back (`takeBack`). A message sent with the app's own
  button is caught when the host empties the field, only in hosts that have reported text.
- **What it changes.** Own words join `UserLexicon`, so both decoders can read them; words of the list that
  the owner uses often get a bonus of at most 0.7 nats (`familiar`). **Words written for one another get
  none** (`MixedUpWords`): a lean on "their" would have to be outweighed by the sentence, and at 1.5 nats
  "their" stayed where "there" was meant.
- **Where it never reads.** `TypingLearningPolicy`: password, address, search (also a plain keyboard with a
  Search key) and number fields, fields without autocorrection, and fields that set `textContentType`.
- **Dictations** are counted as they are typed, by the rules of the field they go into, and not from the run
  log: the log does not say which field it was, and it keeps what was dictated while learning was off. A
  dictated word the list lacks counts only once the owner has typed it: Bark writes the same wrong word every
  day, and four of those would have made it theirs.
- **The voice side learns too** (`HeardWords.swift`, 2026-12-31). When a dictated word is replaced by hand with one that
  sounds like it (`DictationEdits`), the pair is kept (`PersonalModel.heard`) and `putRight` applies it to later transcripts.
  **An edit counts only when the dictation is over** (`TypingController.endDictation`: sent, another field, keyboard gone).
  Counted at each word's end, half a retyped word became a rule, and a message already sent was compared with the next one.
  - A word that is none is replaced after one change if both sound the same, otherwise after two; a rare word, or a phrase
    with a rare word in it, after two; common words ("cloud", "going to") never. `isMisheard` is tight on purpose: Rohit and
    Rahul, or "dikhaunga" and "dikhaungi", are a change of mind.
  - The owner's own words and dictionary terms are never replaced. Putting a word back leaves it alone (`leftAlone`) and
    makes no rule the other way round.
  - A word that is none and sounds like exactly one of theirs becomes that one, if digits and the last vowel agree. Over the
    Mac's 115 dictations 12 changes, all right (`MURMUR_HEARD_EVAL=1`).
  - Apple's engine is also told the owner's words (`contextualStrings`). Bark cannot be told anything, and FluidAudio's
    rescoring was worse than nothing (see "Tried and not kept").
  - Holds with Hindi stay out of the training export: Bark is an English model.
- **Limits.** 5,000 words, 20 followers under a context, 20,000 pairs. Without the last two, a simulated
  300,000 words took 48 MB in the extension.
- **The starting counts** are `ios/TypingLM/learned-seed.json`, made by `make ios-seed` from this Mac's run
  log. It is the owner's vocabulary, so it is git-ignored and **must never be committed**.
- **Erasing** is a date in the shared defaults, not only a deleted file: a running keyboard holds the counts
  in memory and would write them back. It compares the date at each appearance, also with learning off.
- **Measured** on the Mac: taught 90 dictations, the next word of the 23 newer ones is among the three
  offered 31.6% of the time against 28.6% (`MURMUR_LEARN_EVAL`, 1,369 words).

**Hinglish words come from a local word list that is never committed** (2026-11-26, plan 003). The owner types Hindi in Roman script. `Tools/hinglish_words.py` counts L3Cube-HingCorpus (52.93M tweets, CC BY-NC-SA 4.0, downloaded to `~/Library/Caches/MurmurBuild/hinglish/`), and `Tools/build_typing_model.py --hinglish <dir>` adds the top 8,000 words not in the English list (an edit-distance guard drops 1,000 that look like English typos) and 1.3M pairs, scaled by the median English/corpus ratio of shared words times 0.5, into `ios/TypingLM/en.mtm` (9.7 MB, git-ignored). The keyboard loads that file when the bundle has it and the committed `en.mtm` otherwise. **The repository is public and the corpus licence is non-commercial share-alike, so nothing derived from it is committed**; without the flag the builder's output is byte-identical to the committed model. The corpus is Twitter, so `SuggestionEngine.hinglishAbuse` (54 Hindi and Urdu abuses) joins `neverVolunteered`, and since then no never-volunteered word is ever an autocorrect target unless typed exactly, nor a swipe's first reading while another candidate exists (`NeverVolunteeredGuaranteeTests`). Checked on the Mac with the built file (`MURMUR_HINGLISH_MTM=ios/TypingLM/en.mtm swift test --filter HinglishModelTests`): kya, nahi, acha, yaar and 11 others are kept, teh, adn, becuase, recieve still correct. The strip's language model offers single-token words only, and only 22% of Hinglish word use is one GPT-2 token; `training/typing-lm/README.md` (Hinglish) has the coverage table, the proposal to add 2,000 Hinglish tokens, and the prepared Colab run, which ran on 2026-11-27 (plan 004).

**Hinglish tokens for the strip's language model** (2026-11-26, plan 004; trained on Kaggle and installed on the owner's phone 2026-11-27, see the plan's "Status and handoff" for the run, the numbers, the rollback and what to try next; training and evaluation run on Kaggle, never on the owner's Mac). The model only offers words that are one token, so `training/typing-lm/hinglish_tokens.py --emit` writes the 2,000 most frequent multi-token Hinglish words (a space and letters a to z) to `~/Library/Caches/MurmurBuild/hinglish/added-tokens.txt`, and `finetune.py --added-tokens` adds them as ids 50257 on, with embedding rows set to the mean of each word's old pieces. They are not Hugging Face `AddedToken`s: `single_word=False` cuts " kyaa" into " kya" and "a", and `single_word=True` rejects " kya" after any word. The reference is a `tokenizers` BPE with the words in its vocabulary and `ignore_merges` on (`added_tokens.py`), and `BPETokenizer` does the same with an optional `added_tokens.json`: a whole piece equal to an added word is its id, anything else merges as before. Without the file nothing changes (the 379 plain vectors still pass). `NextWordPredictor` reads the file through `Files.addedTokens` and refuses a model whose `logp` is narrower than the tokenizer's ids. The list, `added_tokens.json`, any weights and any model built from them derive from CC BY-NC-SA data: they stay under `~/Library/Caches/MurmurBuild` or the ignored `ios/TypingLM`, and the committed test vectors use a hand-written table of three ordinary words (`added-tokens-test.txt`). A model built with the pinned weights and added tokens has untrained rows (the mean of each word's pieces), so it is a proof of the path and not something to ship; `MURMUR_ADDED_TOKENS_JSON` and `MURMUR_ADDED_VECTORS` run the same tokenizer check against the real list.

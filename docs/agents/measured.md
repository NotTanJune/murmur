# Measured, and tried and not kept

Models and ideas that were measured or dropped, with the numbers. Look here before proposing a model or a library. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

## Tried and not kept

**FluidAudio's vocabulary rescoring** (`VocabularyBoostingSession`, a Parakeet CTC 110M pass
that swaps transcript words for dictionary terms the audio fits better). Measured on
2026-11-13 over 82 recordings cut into 161 stretches, with the dictionary's 94 terms and
default thresholds: it changed 99 stretches and made 196 replacements, about 20 of them
right ("Kelpy" to "Kelpie", "Erickson" to "Ericsson", "excalibra" to "Excalidraw") and the
rest wrong ("not" to ".NET" eight times, "model" and "context" to "Codex", "app" to "API",
"run" to "Bun"). It did not recover "NUS" from "in U S", and cost 0.21 s per stretch. The
right ones are names a dictionary correction already fixes. Short terms that sound like
common words are what break it, so a retry would need a list of long, distinctive names only
and its own measurement.

**Fluid Speech Pro** (FluidVoice, `FluidVoice-Labs/fluid-speech-pro-coreml` at `3b9d38a9`,
a Parakeet v3 fine-tune, CC BY 4.0). Measured on 2026-11-20 with `bench/` over 173
recordings (63.8 min, 29 corrected), S1-mini General. Typed word errors against the
corrections: Bark 1.29%, Parakeet 3.14%, Fluid 3.26% paced; at 5 dB babble plus pink noise
Bark 11.99%, Parakeet 11.10%, Fluid 8.62%. Release to typed median 273, 326 and 340 ms. It
heard the same as stock Parakeet on 118 of 173 recordings, returned nothing for "Yeah.",
"No." and "Okay.", and its Core ML build has no clean mode, so fillers reach the cleanup.
Better only in noise; the model was deleted.

**Clear** (Desert Ant Labs speech enhancement, a fine-tuned DeepFilterNet 3, SDK
`desert-ant-core` v4.3.0, model v0.3.0) in front of recognition. Measured on 2026-11-21 with
`bench/` as a `preprocess` candidate over 175 recordings, Bark Clean streaming, S1-mini
General, loudness mastering bypassed. Typed word errors against the corrections, current /
`clear-natural` / `clear-studio`: 3.99 / 10.02 / 11.02% clean, 1.29 / 9.80 / 10.91% paced,
11.13 / 40.16 / 40.90% at 5 dB babble plus pink noise. Release to typed median 270, 353 and
365 ms; Clear itself 67 ms a clip. It returned nothing for "Okay.", "No." and "And she said.".
It is tuned for podcast sound, not recognition, and keeps babble because babble is speech.
Its licence (Desert Ant Labs Source-Available 1.0) is not GPL-compatible and its SDK checks
in with `events.desertant.com` on every model load. Everything was deleted.

**TinyASR** (`TelegramMessenger/TinyASR` at `c2e03f26`, Apache-2.0, 37 MB a model). Measured on
2026-12-30 with `bench/` as `command` candidates over 112 readable recordings (37 corrected), S1-mini
General. Typed word errors against the corrections, current (Bark Clean streaming) / `en-ru-uk` /
`en-es-it-pt` / `en-es-it-pt` live: 3.92 / 4.89 / 6.03 / 5.06% clean, 2.25 / 4.89 / 6.03 / 5.09% paced,
11.20 / 15.54 / 24.72 / 19.41% at 5 dB babble plus pink noise. It hears more dictionary terms before the
dictionary runs (32 of 78 against 17) and returned nothing for "Okay.", "Yeah." and one more. Speed is no
reason to switch: whole clips decode at 0.03 to 0.04 of their length on the CPU, live at 0.35, and live
finishes a median 142 ms after the last audio before any cleanup (8 recordings, one core busy with another
job). Its size is the only draw, for a phone where Bark does not fit. Not adopted; nothing is in the app.

**Preemptive Prompter** (`ecogpt/preemptive-prompter` at `37c6ef73`, 1.1 M parameters). Read on 2026-12-31, not
run. It scores how likely a draft is to be sent soon, so an app can start its answer early; it does not choose
or correct words. Its own replay catches 25 of 25 drafts ending in "?" and 0 of 25 without punctuation, and its
licence is noncommercial, which GPL-3.0 code cannot take in. Murmur already works ahead at a pause
(`OverlapWindowRecognizer.anticipate`).

**Apple's sentence embedding for emoji search** (`NLEmbedding.sentenceEmbedding(for: .english)`,
blended under the keyword ranker, with a cached table of one vector per emoji). Measured on
2026-11-26 on the Mac: over 51 in-sample queries the first five held an accepted emoji 94% of the
time with keywords alone and 96% blended; over 20 held-out queries 15 against 14. Embedding the
1,906 emoji took about 6 s. It added nothing held out, and it was the only memory risk in the
keyboard besides Bark, so the owner chose keyword-only search and the code, its cache file and
its tests were deleted. A retry would need a model that beats keywords on the held-out set
before it is worth a load in the extension.

## Benchmarking models

`bench/` (see its README) runs candidate models against the current setup, which it reads
from the installed app's Settings at run time, so adopting a model makes it the next
baseline. It is a `swift test` target that imports the app's code and is skipped without a
job file; it never ships in the app. Three seams in the app serve it and nothing else:
`ParakeetModels.Source.folder` (a Parakeet v3-layout folder, never downloads);
`MURMUR_S1_HELPER`, which points `S1MiniEngine` at the installed app's binary because a test
process has no `--s1-server`; and `MURMUR_SETTINGS_DOMAIN`, which points `Settings.shared` at
a copy of the app's domain, because the test process's own domain holds values earlier tests
wrote (it said `engine = apple` on 2026-11-20). Core ML would not reuse the app's compiled
models from the test process, so the runner keeps its own cache under `Benchmarks/ane-cache`
and must never be linked to the app's. Fetch candidates with `bench/fetch.py`, which pins
and verifies every file.

## Bark Clean against Parakeet v3

Measured on 2026-11-13 over 85 recordings (28.6 min, 27 corrected), S1-mini General, paced:

- **Speed is the same.** One architecture, one conversion: 49.7 s against 49.6 s of decoding
  for all of it. Release to typed text, median 247 ms for Bark and 279 ms for Parakeet (322
  against 443 ms on holds over 30 s), because Parakeet hands the cleanup more words.
- **Parakeet returns nothing for some short utterances.** "Yeah." twice, "Okay." and "One
  thousand fifty nine." came back empty, streaming and on release alike. Bark typed all four.
- **Parakeet is verbatim and the cleanup hides most of it.** It heard 116 fillers and typed
  none. False starts and "like" mostly survive, and once S1-mini cut a clause of 13 words
  that began with one.
- **Names are level once the dictionary has run.** Of 29 names and acronyms the corrections
  fixed, Parakeet heard 17 as written and Bark 1; typed, both got 23. Parakeet alone wrote
  "Playwright", "unslop" and "NUS"; Bark alone wrote "Jev", "compaction" and "NTU".
- Against the corrections Bark's typed text has 31 word errors in 2,495 and Parakeet's 86,
  but the corrections are edits of Bark's own text, so that count favours Bark. By place, 21
  differences are shared, Bark has 9 more (6 mishearings) and Parakeet 33 more: 7 are
  spelling ("workflow", "database"), 15 are words kept or cut around a false start, and 11
  are mishearings ("dry" for "drive", "n to" for "NTU", "writed").

These numbers give no reason to move the default off Bark. Its fine-tune is what drops
fillers and keeps one-word answers, and those are what a switch would lose.

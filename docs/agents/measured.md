# Measured, and tried and not kept

Look here before proposing a model or a library: each entry says what lost, why, and what a retry would need. The full
measurements are in git, in this file at `af1404d`.

## Tried and not kept

Word errors are of the typed text against the owner's corrections, with recordings played at speaking speed, then with loud
background noise added.

- **FluidAudio's vocabulary rescoring** (swaps transcript words for dictionary terms). About 20 of 196 replacements were
  right; the rest were wrong ("not" to ".NET", "app" to "API"). The right ones are names a dictionary correction already
  fixes. Short terms that sound like common words break it, so a retry needs a list of long, distinctive names only.
- **Fluid Speech Pro** (a Parakeet v3 fine-tune). 3.26% against Bark's 1.29%, and 8.62% against 11.99% in noise. It
  returns nothing for "Yeah.", "No." and "Okay." and leaves fillers in. Better only in noise.
- **Clear** (Desert Ant Labs speech enhancement in front of recognition). 9.80% against 1.29%, and 40.16% against 11.13% in
  noise. It is tuned for podcast sound, not recognition, and keeps babble because babble is speech. Its licence does not
  fit GPL-3.0 and its SDK contacts a server on every load.
- **TinyASR** (`TelegramMessenger/TinyASR`, 37 MB). 4.89% against 2.25%, and 15.54% against 11.20% in noise. It returns
  nothing for "Okay." and "Yeah.". Its size is the only draw, for a phone where Bark does not fit.
- **Preemptive Prompter** (`ecogpt/preemptive-prompter`). It scores how likely a draft is to be sent soon; it does not
  choose or correct words. Its licence is noncommercial, which GPL-3.0 code cannot take in. Murmur already works ahead at a
  pause (`OverlapWindowRecognizer.anticipate`).
- **Apple's sentence embedding for emoji search.** 15 of 20 held-out queries against 14 with keywords alone, for a memory
  risk in the keyboard. The owner chose keyword-only search. A retry needs a model that beats keywords on the held-out set.
- **SmolLM2-135M and pythia-70m for the strip's words.** The first is 3 points better than distilgpt2 and too large for the
  keyboard; the second is 3.5 points worse.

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

Keep Bark as the default. Its fine-tune is what drops fillers and keeps one-word answers, and a switch would lose both.

- **Speed is the same.** One architecture, one conversion.
- **Parakeet returns nothing for some short utterances** ("Yeah.", "Okay."). Bark types them.
- **Parakeet is verbatim and the cleanup hides most of it.** False starts and "like" mostly survive.
- **Names are level once the dictionary has run.** Parakeet hears more of them as written.
- Bark has 31 word errors in 2,495 words and Parakeet 86, but the corrections are edits of Bark's own text, which favours it.

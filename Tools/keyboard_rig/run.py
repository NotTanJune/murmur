"""Types and swipes through the iPhone keyboard's real controller on this Mac, in about a minute.

    make keyboard-check                       every app behaviour below, with a pass mark for each
    python3 Tools/keyboard_rig/run.py --sentences | --scenarios
                                              one half of it (after --build, both can run at once)
    python3 Tools/keyboard_rig/run.py --stalls
                                              how long the main thread is busy under fast, bad typing; run it alone
    python3 Tools/keyboard_rig/run.py --tune "none;1,1;1.5,1"
                                              swipe settings (sentence weight, second-look margin), no clock

A behaviour is a set of environment variables for the rig (`main.swift`): VIEW (what the app reports: full,
sentence, window, web, weball, zero, nospace, none), IDENTITY (stable, changing, flicker, missing), LAG, JITTER and
PACE in seconds, MODE (type, swipe, scenario with TEST), LEVEL, LM=off, REOPEN, PAUSE and RETYPE as shares of the words. Every
miss is in ~/Library/Caches/MurmurBuild/rig/out. The typing noise and the swipes are simulated.
"""
import collections, os, re, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
build = os.path.expanduser("~/Library/Caches/MurmurBuild/rig")
base = dict(os.environ, SENTENCES=os.path.join(here, "../../Tests/MurmurTypingTests/replay-sentences.txt"))
# name, settings, the share of wrong words (or of swipes) that must come out right
CHECKS = [
    ("plain", "SKIP=8 SEED=2", 0.8),
    ("late", "LAG=0.2 JITTER=0.1 SKIP=110 SEED=10", 0.7),
    ("identity", "IDENTITY=flicker SKIP=0 SEED=3", 0.8),
    ("web", "VIEW=weball SKIP=0 SEED=3", 0.8),
    ("sentence", "VIEW=sentence IDENTITY=changing SKIP=20 SEED=3", 0.7),
    ("reopened", "REOPEN=0.5 SKIP=0 SEED=3", 0.8),
    ("retyped", "RETYPE=0.6 PAUSE=0.3 PACE=0.08 SKIP=150 SEED=12", 0.7),
    ("swipe", "MODE=swipe IDENTITY=flicker SKIP=11 SEED=2", 0.75),
]
# name, settings, the least number of words the next one must have changed for the run to show anything
SCENARIOS = [
    ("joined", "TEST=joined LAG=0.02 JITTER=0.15", 3),
    ("joined 2", "TEST=joined LAG=0.12 JITTER=0.05 SEED=5", 3),
    ("chosen", "TEST=chosen LAG=0.1 JITTER=0.1", 0),
    ("field", "TEST=field", 0),
    ("nameless", "TEST=field IDENTITY=missing", 0),
    ("learned", "TEST=learned", 3),
    ("dictated", "TEST=dictated", 0),
    ("dictated late", "TEST=dictated LAG=0.15 JITTER=0.1 IDENTITY=flicker", 0),
    ("dictated renamed", "TEST=dictated LAG=0.1 JITTER=0.1 IDENTITY=changing", 0),
    ("rewritten", "TEST=rewritten LAG=0.2", 0),
    ("drawn out", "TEST=drawnout PACE=0.08", 0),
    ("short", "TEST=short PACE=0.1", 0),
    ("names", "TEST=names", 0),
    ("neighbours", "TEST=neighbours LAG=0.05 JITTER=0.05", 0),
    ("short late", "TEST=short PACE=0.08 LAG=0.15 JITTER=0.1 IDENTITY=flicker", 0),
    ("anything", "TEST=anything LAG=0.05 JITTER=0.1 SEED=3", 3),
    ("anything 2", "TEST=anything LAG=0.15 JITTER=0.1 IDENTITY=flicker SEED=8", 3),
]


def start(settings, **more):
    env = dict(base, **dict(p.split("=", 1) for p in settings.split()), **more)
    return subprocess.Popen(["./rig"], cwd=build, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def check():
    os.makedirs(build + "/out", exist_ok=True)
    runs = [(name, floor, start(s, COUNT=os.environ.get("COUNT", "5"), VERBOSE="1")) for name, s, floor in CHECKS]
    failed = False
    for name, floor, process in runs:
        try:
            text = process.communicate(timeout=120)[0]
        except subprocess.TimeoutExpired:
            process.kill()
            text = process.communicate()[0]
        open(f"{build}/out/{name}.txt", "w").write(text)
        found = {k: (int(n), int(ok)) for k, n, ok in re.findall(r"RESULT (.*?): (\d+) words, right (\d+)", text)}
        clean, wrong = found.pop("clean", (0, 0)), [sum(v) for v in zip(*found.values())] or [0, 0]
        ok = process.returncode == 0 and "model ready" in text and wrong[0] > 0
        ok = ok and wrong[1] >= floor * wrong[0] and clean[1] == clean[0]
        failed |= not ok
        print(f"{'ok  ' if ok else 'FAIL'} {name:9} {wrong[1]} of {wrong[0]} put right, {clean[1]} of {clean[0]} correct words left alone")
    return failed


def scenarios():
    os.makedirs(build + "/out", exist_ok=True)
    failed = False
    for name, least, process in [(n, l, start("MODE=scenario " + s)) for n, s, l in SCENARIOS]:
        try:
            text = process.communicate(timeout=120)[0]
        except subprocess.TimeoutExpired:
            process.kill()
            text = process.communicate()[0]
        open(f"{build}/out/{name.replace(' ', '-')}.txt", "w").write(text)
        found = re.search(r"SCENARIO .*?: (\d+) checks, (\d+) failed, (\d+) words", text)
        tried, bad, revised = map(int, found.groups()) if found else (0, 0, 0)
        ok = process.returncode == 0 and "model ready" in text and tried > 0 and bad == 0 and revised >= least
        failed |= not ok
        print(f"{'ok  ' if ok else 'FAIL'} {name:10} {tried - bad} of {tried} sequences right, {revised} words changed by the next")
    return failed


def tune(settings):
    parts = 6
    runs = [start("MODE=tune", SETTINGS=settings, PARTS=str(parts), PART=str(i)) for i in range(parts)]
    total = collections.OrderedDict()
    for process in runs:
        for line in process.communicate(timeout=300)[0].splitlines():
            if line.startswith("TUNE"):
                _, name, *values = line.split()
                total[name] = [a + int(b) for a, b in zip(total.get(name, [0] * 6), values)]
    for name, (n, right, held_n, held, fixed, broke) in total.items():
        print(f"{name:10} {100 * right / n:.1f}% of {n}, odd sentences {100 * held / held_n:.1f}%, second look fixed {fixed} broke {broke}")


def stalls():
    """The longest a word end may hold the main thread: a touch that waits is felt as a late, bunched haptic."""
    text = start("MODE=timing PACE=0.09 SKIP=30 COUNT=8").communicate(timeout=120)[0]
    print("\n".join(l for l in text.splitlines() if l.startswith("TIMING")))
    worst = re.search(r"TIMING word end.*? max +([\d.]+)", text)
    return not worst or float(worst[1]) > 8


if __name__ == "__main__":
    began = time.time()
    if subprocess.run(["/bin/zsh", here + "/build.sh"]).returncode: sys.exit("the rig did not build")
    part = sys.argv[1:2]
    if part == ["--build"]: sys.exit(0)
    if part == ["--tune"]: result = tune(sys.argv[2])
    elif part == ["--sentences"]: result = check()
    elif part == ["--stalls"]: result = stalls()
    elif part == ["--scenarios"]: result = scenarios()
    else: result = [check(), scenarios()].count(True)
    print(f"{time.time() - began:.0f} s")
    sys.exit(1 if result else 0)

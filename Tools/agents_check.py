"""Keeps AGENTS.md short: it is read at the start of every agent session, so each line in it costs every task.

    make agents-check                          the length, and links that lead nowhere; exits 1 when either is wrong
    python3 Tools/agents_check.py --jev        asks Jev about every sentence and lists those that belong in docs/agents
    python3 Tools/agents_check.py --jev FILE   the same for another file (--json OUT writes every score)

Jev (TypeSafe, https://api.typesafe.ai) answers yes-or-no questions with a probability and writes no text. It is sent the
file's text and nothing else, with the key in TYPESAFE_API_KEY. Its scores are advice: a person or agent decides.
"""
import concurrent.futures, json, os, re, sys, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAX_WORDS = 1000
CONTEXT = (
    "Notes for coding agents working on Murmur, a dictation app for macOS and an iPhone keyboard. The file is loaded into "
    "every session, whatever the task. Details that matter only to one part of the code can live in a separate document that "
    "is read when that part is changed."
)
QUESTIONS = {
    "always": "Must an agent know sentence {n} at the start of any task in this repository, because without it the agent could lose "
    "data, publish something private, break the licence, break the build or act against a standing order of the owner?",
    "guard": "Does sentence {n} state a rule or a non-obvious fact that keeps an agent who edits the related code from breaking "
    "something, and that the code itself would not show?",
    "record": "Is sentence {n} only a record: a past measurement, a date, how a bug was found, or something tried and dropped?",
}


def blocks(text):
    """(heading, sentences) of each paragraph. Code blocks stay whole."""
    heading, result = "", []
    for block in re.split(r"\n\s*\n(?=(?:[^`]|`(?!``)|```[\s\S]*?```)*$)", text):
        lines = block.strip().split("\n")
        if lines[0].startswith("#"):
            heading, lines = lines[0].lstrip("# "), lines[1:]
        body = "\n".join(lines).strip()
        if not body or body == "---":
            continue
        if body.startswith(("```", "|")):
            result.append((heading, [body]))
            continue
        flat = re.sub(r"\s*\n\s*(?=[-*] |\d+\. )", "\0", body).replace("\n", " ")
        parts = [s for item in flat.split("\0") for s in re.split(r"(?<=[.:!?])\*{0,2}\s+(?=[A-Z`*\"(])", item)]
        result.append((heading, [re.sub(r"\s+", " ", p).strip() for p in parts if p.strip()]))
    return result


def ask(heading, sentences):
    questions = {
        f"{kind}_{n}": {"type": "noul", "instructions": text.format(n=n)}
        for n in range(1, len(sentences) + 1) for kind, text in QUESTIONS.items()
    }
    state = {"context": CONTEXT, "section": heading, "sentences": {str(n): s for n, s in enumerate(sentences, 1)}}
    request = urllib.request.Request(
        "https://api.typesafe.ai/v1/systemone", method="POST",
        data=json.dumps({"model": "jev-latest", "state": state, "questions": questions}).encode(),
        headers={"authorization": "Bearer " + os.environ["TYPESAFE_API_KEY"], "content-type": "application/json",
                 "user-agent": "agents-check"})
    with urllib.request.urlopen(request, timeout=60) as response:
        answers = json.load(response)["answers"]
    return [dict(section=heading, text=s, **{k: answers[f"{k}_{n}"]["noul"] for k in QUESTIONS}) for n, s in enumerate(sentences, 1)]


def score(path, out):
    jobs = [(h, s[i:i + 15]) for h, s in blocks(open(path).read()) for i in range(0, len(s), 15)]
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        rows = [row for part in pool.map(lambda job: ask(*job), jobs) for row in part]
    if out:
        json.dump(rows, open(out, "w"), indent=1, ensure_ascii=False)
    # Of the 1,085 sentences this file had on 2026-12-31, the rules every task needs scored 0.25 to 0.66.
    move, records = [r for r in rows if r["always"] < 0.25], [r for r in rows if r["record"] >= 0.5]
    print(f"{len(rows)} sentences; {len(move)} are not needed in every session, {len(records)} are only records")
    for title, found, key in [("not needed in every session", move, lambda r: r["always"]), ("only records", records, lambda r: -r["record"])]:
        print(f"\n{title}:")
        for r in sorted(found, key=key)[:40]:
            print(f"  {r['always']:.2f} {r['record']:.2f} [{r['section']}] {r['text'][:110]}")


def check():
    text = open(os.path.join(ROOT, "AGENTS.md")).read()
    words, wrong = len(text.split()), []
    if words > MAX_WORDS:
        wrong.append(f"AGENTS.md has {words} words, the limit is {MAX_WORDS}: move detail to docs/agents/")
    for name in os.listdir(os.path.join(ROOT, "docs/agents")):
        if name.endswith(".md") and f"docs/agents/{name}" not in text:
            wrong.append(f"AGENTS.md does not mention docs/agents/{name}, so nobody will read it")
    for link in re.findall(r"\]\((?!https?:)([^)#]+)", text):
        if not os.path.exists(os.path.join(ROOT, link)):
            wrong.append(f"AGENTS.md links to {link}, which does not exist")
    print("\n".join(wrong) or f"AGENTS.md: {words} of {MAX_WORDS} words")
    return 1 if wrong else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if "--jev" not in args:
        sys.exit(check())
    out = args.pop(args.index("--json") + 1) if "--json" in args else None
    files = [a for a in args if not a.startswith("--")]
    score(files[0] if files else os.path.join(ROOT, "AGENTS.md"), out)

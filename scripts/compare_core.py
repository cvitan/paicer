"""Compare the Rust core with the Python plan code on randomly damaged plans.

    uv run python scripts/compare_core.py --seconds 40 --seed 1

Exits with 1 if the two give different results for a plan, or if Python refuses
one that Rust accepts. Rust may refuse some YAML that Python accepts, mostly
quoted text continuing on a badly indented line. The smallest example of each
difference is saved in output/.
"""

import argparse
from collections import Counter
import json
from multiprocessing import Pool
import os
import random
import sys
import time

import save_cases

from paicer import _core

KINDS = {
    "different": "different results",
    "python": "refused only by Python",
    "rust": "refused only by Rust",
}
KEEP = 40


def difference(text):
    """Return which kind of difference a plan shows, or None."""
    try:
        data, python = save_cases.answer(text)
    except (AttributeError, KeyError, IndexError):
        # PyYAML itself stops on a few odd tags, such as `!!int ""`.
        data, python = None, [{"code": "invalid_yaml", "path": "$", "message": ""}]
    rust = json.loads(_core.check(text))
    for error in rust:
        if error["code"] == "invalid_yaml":
            error["message"] = ""
    if python != rust:
        if any(e["code"] == "invalid_yaml" for e in python):
            return "python"
        return "rust" if any(e["code"] == "invalid_yaml" for e in rust) else "different"
    if python:
        return None
    computed = json.loads(json.dumps(save_cases.computed(data)))
    opened = json.loads(_core.open(text))["plan"]
    if save_cases.take_computed(opened, "$", {}) != computed:
        return "different"
    written = {k: v for k, v in data.items() if not k.startswith("x-")}
    if json.dumps(opened) != json.dumps(written):
        return "different"
    for scope, want in save_cases.shown(data).items():
        week, _, day = scope[1:].partition("d")
        shown = json.loads(_core.show(text, int(week), int(day) if day else None))
        if json.dumps(shown["result"]) != json.dumps(want):
            return "different"
    return None


def shrink(text, kind, stop):
    """Remove lines for as long as the same kind of difference remains."""
    lines = text.split("\n")
    size = len(lines) // 2
    while size:
        at = 0
        while at < len(lines) and time.monotonic() < stop:
            shorter = lines[:at] + lines[at + size :]
            if difference("\n".join(shorter)) == kind:
                lines = shorter
            else:
                at += size
        size //= 2
    return "\n".join(lines)


def work(job):
    seed, plans, seconds = job
    rng, count, found = random.Random(seed), 0, {kind: [] for kind in KINDS}
    totals = Counter()
    stop = time.monotonic() + seconds
    while time.monotonic() < stop:
        text = save_cases.damage(rng, rng.choice(plans))
        count += 1
        if kind := difference(text):
            totals[kind] += 1
            if len(found[kind]) < KEEP:
                found[kind].append(text)
    limit = time.monotonic() + 10
    small = {k: [shrink(t, k, limit) for t in texts] for k, texts in found.items()}
    return count, totals, small


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--seconds", type=float, default=40)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    cases = save_cases.load()["checks.json"]
    # Long plans take most of the time and add nothing the short ones lack.
    fair = [c["yaml"] for c in cases if not c["errors"] and not c["rust_refuses"]]
    plans = [text for text in fair if len(text) < 12_000]
    workers = max(1, (os.cpu_count() or 2) // 2)
    jobs = [(args.seed * 1000 + n, plans, args.seconds) for n in range(workers)]
    with Pool(workers) as pool:
        results = pool.map(work, jobs)
    totals = sum((result[1] for result in results), Counter())
    print(f"damaged plans compared: {sum(result[0] for result in results)}")
    folder = save_cases.ROOT / "output"
    folder.mkdir(exist_ok=True)
    for kind, label in KINDS.items():
        print(f"{label}: {totals[kind]}")
        examples = sorted({t for r in results for t in r[2][kind]}, key=len)
        path = folder / f"compare-{kind}.json"
        path.write_text(json.dumps(examples, indent=1), encoding="utf-8")
        for text in examples[:3]:
            print(f"  {text[:300]!r}")
    return 1 if totals["different"] or totals["python"] else 0


if __name__ == "__main__":
    sys.exit(main())

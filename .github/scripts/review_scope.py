"""Prepare a pull request for review and check that every file was read.

    review_scope.py prepare BASE     write .review/files.txt and one diff per file
    review_scope.py check < RESULT   exit 1 if the review skipped a file
"""

import json
import subprocess
import sys
from pathlib import Path

OUT = Path(".review")
# Generated files, bundled copies and long sample data. Reading them uses up
# the review without finding bugs. They are listed so the reviewer can sample them.
SKIPPED = (
    "*.lock",
    "src/paicer/data/*exercises.json",
    "core/tests/cases/**",
    "ios/Answers/**",
    "examples/*.yaml",
    "plugins/*/skills/*/references/*",
)


def git(*args):
    return subprocess.run(
        ["git", *args], check=True, capture_output=True, text=True
    ).stdout


def changed(base, *patterns):
    names = git("diff", "-z", "--name-only", "--no-renames", base, "HEAD", "--", *patterns)
    return [name for name in names.split("\0") if name]


def prepare(base):
    everything = changed(base)
    files = changed(base, ".", *(f":(exclude,glob){p}" for p in SKIPPED))
    (OUT / "diffs").mkdir(parents=True)
    (OUT / ".gitignore").write_text("*\n")
    for name in files:
        path = OUT / "diffs" / f"{name}.diff"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(git("diff", "--no-renames", base, "HEAD", "--", f":(literal){name}"))
    (OUT / "files.txt").write_text("".join(f"{name}\n" for name in files))
    skipped = sorted(set(everything) - set(files))
    (OUT / "skipped.txt").write_text("".join(f"{name}\n" for name in skipped))
    print(f"{len(files)} files to review, {len(skipped)} generated or sample files left out")


def check(result):
    files = (OUT / "files.txt").read_text().splitlines()
    if not result.strip():
        if ".github/workflows/claude-code-review.yml" in files:
            print("::warning::Not reviewed. The action skips changes to its own workflow.")
            return 0
        print("::error::The review did not finish.")
        return 1
    missing = sorted(set(files) - set(json.loads(result)["files_read"]))
    if missing:
        print(f"::error::Incomplete review. Not read: {', '.join(missing)}")
        return 1
    print(f"All {len(files)} files were read.")
    return 0


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        prepare(sys.argv[2])
    else:
        sys.exit(check(sys.stdin.read()))

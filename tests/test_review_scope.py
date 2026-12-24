"""The script behind the Claude review workflow."""

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[1] / ".github/scripts/review_scope.py"


@pytest.fixture
def repo(tmp_path):
    # Ignore the developer's own git settings, such as commit signing.
    env = dict(
        os.environ,
        GIT_CONFIG_GLOBAL=os.devnull,
        GIT_CONFIG_NOSYSTEM="1",
        GIT_AUTHOR_NAME="t",
        GIT_AUTHOR_EMAIL="t@example.org",
        GIT_COMMITTER_NAME="t",
        GIT_COMMITTER_EMAIL="t@example.org",
    )

    def git(*args):
        subprocess.run(["git", *args], cwd=tmp_path, check=True, env=env)

    git("init", "-q")
    (tmp_path / "old.py").write_text("removed = 1\n", encoding="utf-8")
    git("add", "."), git("commit", "-qm", "base")
    (tmp_path / "old.py").unlink()
    for name in (
        "src/a b.py",
        "uv.lock",
        "examples/plan.yaml",
        "src/paicer/data/exercises.json",
        "core/tests/cases/documents/plan.md",
        "ios/Answers/10k/01.sse",
    ):
        path = tmp_path / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("new\n", encoding="utf-8")
    git("add", "."), git("commit", "-qm", "change")
    return tmp_path


def run(repo, *args, stdin=""):
    command = [sys.executable, str(SCRIPT), *args]
    return subprocess.run(command, cwd=repo, input=stdin, capture_output=True, text=True, encoding="utf-8")


def test_prepare_splits_the_diff_and_leaves_out_generated_files(repo):
    assert run(repo, "prepare", "HEAD^1").returncode == 0
    review = repo / ".review"
    assert (review / "files.txt").read_text(encoding="utf-8").splitlines() == ["old.py", "src/a b.py"]
    assert "+new" in (review / "diffs/src/a b.py.diff").read_text(encoding="utf-8")
    assert "-removed = 1" in (review / "diffs/old.py.diff").read_text(encoding="utf-8")
    assert len((review / "skipped.txt").read_text(encoding="utf-8").splitlines()) == 5


@pytest.mark.parametrize(
    "result,code,text",
    [
        (json.dumps({"files_read": ["src/a b.py", "old.py"]}), 0, "All 2 files"),
        (json.dumps({"files_read": ["old.py"]}), 1, "Not read: src/a b.py"),
        ("", 1, "did not finish"),
    ],
)
def test_check_fails_unless_every_file_was_read(repo, result, code, text):
    run(repo, "prepare", "HEAD^1")
    done = run(repo, "check", stdin=result)
    assert done.returncode == code and text in done.stdout


def test_changing_the_workflow_itself_is_not_a_failure(repo):
    run(repo, "prepare", "HEAD^1")
    (repo / ".review/files.txt").write_text(".github/workflows/claude-code-review.yml\n", encoding="utf-8")
    done = run(repo, "check")
    assert done.returncode == 0 and "::warning::" in done.stdout

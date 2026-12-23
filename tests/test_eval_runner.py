"""The eval runner's step recording, without starting Claude."""

import json
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "evals"))
import run  # noqa: E402
from grade import TASKS, prepare  # noqa: E402


@pytest.fixture
def trial(tmp_path, monkeypatch):
    work, log = tmp_path / "work", tmp_path / "calls.jsonl"
    prepare(TASKS["edit"], work)
    monkeypatch.setenv("EVAL_WORK", str(work))
    monkeypatch.setenv("EVAL_LOG", str(log))
    monkeypatch.setenv("EVAL_PAICER", str(Path(sys.executable).with_name("paicer")))
    monkeypatch.setenv("PAICER_HOME", str(work / "home"))
    monkeypatch.chdir(work)
    return work, log


@pytest.mark.parametrize("argv", [["sync", "w1"], ["login"], ["review", "w1"]])
def test_garmin_commands_are_refused_and_recorded(trial, monkeypatch, argv):
    work, log = trial
    monkeypatch.setattr(run.subprocess, "run", lambda *a, **k: pytest.fail("ran it"))
    trace = run.Trace(work, log)
    assert run.stand_in(argv) == 1
    trace.after_tool({})
    assert trace.actions == [argv[0]]


def test_trace_follows_a_draft_from_outside_the_folder(trial):
    work, log = trial
    plan, draft = work / "plan.yaml", work.parent / "draft.yaml"
    trace = run.Trace(work, log)
    trace.after_tool({"name": "Read", "input": {"file_path": str(plan)}})
    draft.write_text(plan.read_text().replace("Easy 8 km", "Easy 6 km", 1))
    assert run.stand_in(["validate", "--plan", str(draft)]) == 0
    assert run.stand_in(["plan", "apply", str(draft), "--plan", str(plan)]) == 0
    trace.after_tool({})
    plan.write_bytes(draft.read_bytes())
    trace.after_tool({})
    assert trace.actions == ["inspect", "draft", "validate", "preview", "save"]


def test_failed_checks_do_not_count(trial):
    work, log = trial
    trace = run.Trace(work, log)
    bad = work / "draft.yaml"
    bad.write_text("plan: {}\n")
    assert run.stand_in(["validate", "--plan", str(bad)]) != 0
    trace.after_tool({})
    assert trace.actions == ["draft"]
    assert json.loads(log.read_text())["argv"][0] == "validate"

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
    monkeypatch.setenv("EVAL_ROOT", str(tmp_path))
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
    draft.write_text(plan.read_text(encoding="utf-8").replace("Easy 8 km", "Easy 6 km", 1), encoding="utf-8")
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
    bad.write_text("plan: {}\n", encoding="utf-8")
    assert run.stand_in(["validate", "--plan", str(bad)]) != 0
    trace.after_tool({})
    assert trace.actions == ["draft"]
    assert json.loads(log.read_text(encoding="utf-8"))["argv"][0] == "validate"


@pytest.mark.parametrize("inside", [True, False])
def test_a_draft_changed_after_its_check_counts_again(
    trial, tmp_path_factory, inside
):
    work, log = trial
    folder = work.parent if inside else tmp_path_factory.mktemp("elsewhere")
    draft = folder / "d.yaml"
    trace = run.Trace(work, log)
    draft.write_bytes((work / "plan.yaml").read_bytes())
    assert run.stand_in(["validate", f"--plan={draft}"]) == 0
    trace.after_tool({})
    draft.write_text(draft.read_text(encoding="utf-8") + "# changed\n", encoding="utf-8")
    trace.after_tool({"name": "Edit", "input": {"file_path": str(draft)}})
    assert trace.actions == ["draft", "validate", "draft"]


def test_checking_an_untouched_example_is_not_a_draft(trial):
    trace = run.Trace(*trial)
    example = run.ROOT / "examples/reference-metric.yaml"
    assert run.stand_in(["validate", "--plan", str(example)]) == 0
    trace.after_tool({})
    assert trace.actions == ["validate"]


@pytest.mark.parametrize(
    "tool,expected",
    [
        ({"name": "Read", "input": {"file_path": "plan.yaml"}}, ["inspect"]),
        ({"name": "Read", "input": {"file_path": "tmp/new-plan.yaml"}}, []),
        ({"name": "Bash", "input": {"command": "ls && cat plan.yaml"}}, ["inspect"]),
        ({"name": "Bash", "input": {"command": "cat new-plan.yaml"}}, []),
        ({"name": "Bash", "input": {"command": "cp plan.yaml x.txt"}}, []),
    ],
)
def test_only_reading_the_plan_counts_as_inspecting(trial, tool, expected):
    trace = run.Trace(*trial)
    trace.after_tool(tool)
    assert trace.actions == expected


def test_a_crash_is_reported_as_a_failure(tmp_path, monkeypatch):
    monkeypatch.setattr(run, "run_in", lambda *a: 1 / 0)
    report = run.run("edit", "sonnet", tmp_path)
    assert not report["checks_passed"] and "ZeroDivisionError" in report["errors"][0]


def test_sample_review_runs_the_real_command(trial, monkeypatch, capsys):
    monkeypatch.setenv("EVAL_GARMIN", str(run.ROOT / "evals/garmin-week.json"))
    trace = run.Trace(*trial)
    example = run.ROOT / "examples/reference-metric.yaml"
    assert run.stand_in(["review", "w1", "--plan", str(example)]) == 0
    trace.after_tool({})
    status = {m["name"]: m["status"] for m in json.loads(capsys.readouterr().out)["matches"]}
    assert status["Easy 5 km"] == "matched"
    assert status["Easy 5 km + Strides"] == "unmatched"
    assert trace.actions == ["review"]
    # Week 2 only reaches back to Saturday, and a failed call shows no data
    assert run.stand_in(["review", "w2", "--plan", str(example)]) == 0
    found = json.loads(capsys.readouterr().out)["activities"]
    assert [a["activityId"] for a in found] == [9004, 9005]
    assert run.stand_in(["review", "week1", "--plan", str(example)]) != 0
    trace.after_tool({})
    assert trace.actions == ["review", "review"]

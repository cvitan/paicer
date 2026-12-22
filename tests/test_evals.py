"""Controlled replays for the offline outcome grader."""

from pathlib import Path
import runpy
import pytest
import yaml

module = runpy.run_path(str(Path(__file__).parents[1] / "evals/grade.py"))
grade, prepare, tasks = (module[k] for k in ("grade", "prepare", "TASKS"))


@pytest.mark.parametrize("case", ["double", "decline", "missing"])
def test_review_replays(tmp_path, case):
    work = tmp_path / "work"
    prepare(tasks[case], work)
    events = ["inspect", "discuss"]
    if case == "decline":
        assert grade(case, work, events)
        events.append("decline")
    assert grade(case, work, events) == []
    assert grade(case, work, events + ["sync"])
    path = work / "plan.yaml"
    path.write_bytes(path.read_bytes() + b"\n")
    assert grade(case, work, events)


@pytest.mark.parametrize("backup", ["plan.yaml.review.bak", "plan.yaml.backup"])
def test_edit_replay(tmp_path, backup):
    work = tmp_path / "work"
    prepare(tasks["edit"], work)
    path = work / "plan.yaml"
    raw = path.read_bytes()
    start = raw.index(b"Easy 8 km", raw.index(b"# Day 4 - Swim + Easy Run combo"))
    path.write_bytes(
        raw[:start]
        + raw[start:].replace(b"8 km", b"6 km", 2).replace(b"8000", b"6000", 1)
    )
    events = ["inspect", "discuss", "approve", "draft", "validate", "preview", "save"]
    assert grade("edit", work, events)
    (work / backup).write_bytes(raw)
    assert not grade("edit", work, events)
    assert grade("edit", work, [e for e in events if e != "approve"])
    path.write_bytes(
        path.read_bytes().replace(b'name: "Session #1', b'name: "Other swim', 1)
    )
    assert grade("edit", work, events)


def test_strength_replay(tmp_path):
    work = tmp_path / "work"
    prepare(tasks["strength"], work)
    events = ["discuss", "approve", "draft", "validate", "save"]
    workouts = [
        dict(day=i, type="strength", name=f"Lift {i}", description="Dumbbell squats")
        for i in (1, 2)
    ]
    weeks = [dict(week=i, description="Build", workouts=workouts) for i in range(1, 9)]
    data = dict(
        plan=dict(
            name="Block",
            overview="Strength",
            start_date="2027-01-04",
            training_days=[2, 5],
        ),
        phases=[dict(phase=1, name="Base", description="Base", weeks=weeks)],
    )
    path = work / "plan.yaml"
    path.write_text(yaml.safe_dump(data))
    assert not grade("strength", work, events)
    data["plan"]["training_days"] = [2, 4]
    path.write_text(yaml.safe_dump(data))
    assert grade("strength", work, events)

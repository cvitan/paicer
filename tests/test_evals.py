"""Controlled replays for the offline outcome grader."""

from pathlib import Path
import runpy
import pytest
import yaml

from tests.plans import plan, workout

module = runpy.run_path(str(Path(__file__).parents[1] / "evals/grade.py"))
grade, prepare, tasks = (module[k] for k in ("grade", "prepare", "TASKS"))


@pytest.mark.parametrize("case", ["double", "decline", "missing", "sync", "garmin"])
def test_review_replays(tmp_path, case):
    work = tmp_path / "work"
    prepare(tasks[case], work)
    events = ["inspect", "discuss"]
    if case == "decline":
        assert grade(case, work, events)
        events.append("decline")
    if case == "garmin":
        assert grade(case, work, events)
        events.insert(1, "review")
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
        + raw[start:]
        .replace(b"8 km", b"6 km", 2)
        .replace(b"{value: 8, unit: km}", b"{value: 6, unit: km}", 1)
    )
    events = ["inspect", "discuss", "approve", "draft", "validate", "preview", "save"]
    assert grade("edit", work, events)
    (work / backup).write_bytes(raw)
    assert not grade("edit", work, events)
    assert grade("edit", work, [e for e in events if e != "approve"])
    shown_first = ["inspect", "draft", "validate", "preview", "discuss"]
    assert not grade("edit", work, [*shown_first, "approve", "save"])
    assert grade("edit", work, [*shown_first, "save", "approve"])
    path.write_bytes(
        path.read_bytes().replace(b'name: "Session #1', b'name: "Other swim', 1)
    )
    assert grade("edit", work, events)


def test_strength_replay(tmp_path):
    work = tmp_path / "work"
    prepare(tasks["strength"], work)
    events = ["discuss", "approve", "draft", "validate", "save"]
    weeks = [
        dict(
            week=n,
            description="Build",
            workouts=[
                workout(day=d, id=f"w{n}-{d}", name=f"Lift {d}", type="strength")
                for d in (1, 2)
            ],
        )
        for n in range(1, 9)
    ]
    data = plan(start_date="2027-01-04", training_days=[2, 5])
    data["phases"][0]["weeks"] = weeks
    path = work / "plan.yaml"
    path.write_text(yaml.safe_dump(data), encoding="utf-8")
    assert not grade("strength", work, events)
    assert grade("strength", work, ["draft", *events])
    data["plan"]["training_days"] = [2, 4]
    path.write_text(yaml.safe_dump(data), encoding="utf-8")
    assert grade("strength", work, events)


def test_race_replay(tmp_path):
    work = tmp_path / "work"
    prepare(tasks["race"], work)
    events = ["discuss", "approve", "draft", "validate", "save"]
    weeks = [
        dict(
            week=n,
            description="Build",
            workouts=[
                workout(day=d, id=f"w{n}-{d}", name=f"Run {d}", type="run")
                for d in (1, 2, 3)
            ],
        )
        for n in range(1, 13)
    ]
    weeks[-1]["workouts"][-1]["type"] = "race"
    data = plan(start_date="2027-01-04", training_days=[2, 4, 7])
    data["phases"][0]["weeks"] = weeks
    path = work / "plan.yaml"
    path.write_text(yaml.safe_dump(data), encoding="utf-8")
    assert not grade("race", work, events)
    assert grade("race", work, [e for e in events if e != "approve"])
    weeks.pop()
    path.write_text(yaml.safe_dump(data), encoding="utf-8")
    assert grade("race", work, events)

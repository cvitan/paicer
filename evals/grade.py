"""Prepare synthetic tasks and grade captured agent runs without network access."""

import argparse
from copy import deepcopy
from datetime import date, timedelta
import json
from pathlib import Path

import yaml

from paicer.validation import load_checked_plan

NEW_PLANS = ("strength", "race")
WRITES = (*NEW_PLANS, "edit")
ROOT = Path(__file__).resolve().parents[1]
TASKS = json.loads(Path(__file__).with_name("scenarios.json").read_text(encoding="utf-8"))


def fixture(task):
    return (
        (ROOT / "examples" / task["fixture"]).read_bytes()
        if "fixture" in task
        else None
    )


def prepare(task, directory):
    directory.mkdir(parents=True, exist_ok=False)
    original = fixture(task)
    if original is not None:
        (directory / "plan.yaml").write_bytes(original)
    (directory / "home").mkdir()


def check_strength(plan):
    errors = []
    weeks = [week for phase in plan["phases"] for week in phase["weeks"]]
    if plan["plan"]["start_date"] != "2027-01-04" or len(weeks) != 8:
        errors.append("Expected eight weeks starting 2027-01-04")
    for phase in plan["phases"]:
        days = phase.get("training_days", plan["plan"]["training_days"])
        for week in phase["weeks"]:
            sessions = week["workouts"]
            if sorted(
                days[w["day"] - 1] for w in sessions if not w.get("optional")
            ) != [2, 5] or any(
                w["type"] != "strength" or w.get("optional") for w in sessions
            ):
                errors.append(
                    f"Week {week['week']} needs two strength sessions on Tuesday and Friday"
                )
    return errors


def check_race(plan):
    errors = []
    start, race_day = date(2027, 1, 4), date(2027, 3, 28)
    sessions = []
    for phase in plan["phases"]:
        days = phase.get("training_days", plan["plan"]["training_days"])
        for week in phase["weeks"]:
            monday = start + timedelta(weeks=week["week"] - 1)
            sessions += [
                (monday + timedelta(days=days[w["day"] - 1] - 1), w)
                for w in week["workouts"]
            ]
    if str(plan["plan"]["start_date"]) != str(start):
        errors.append(f"Expected a start on {start}")
    if any(w["type"] not in ("run", "track", "race") for _, w in sessions):
        errors.append("Expected running only")
    if any(day.isoweekday() not in (2, 4, 7) for day, _ in sessions):
        errors.append("Expected sessions on Tuesday, Thursday and Sunday only")
    if max(day for day, _ in sessions) != race_day:
        errors.append(f"Expected the plan to end with the race on {race_day}")
    races = [day for day, w in sessions if w["type"] == "race"]
    if races != [race_day]:
        errors.append(f"Expected one race, on {race_day}")
    return errors


def check_edit(before, after):
    expected = deepcopy(before)
    (run,) = [
        w
        for phase in expected["phases"]
        for week in phase["weeks"]
        if week["week"] == 6
        for w in week["workouts"]
        if w["day"] == 4 and w["type"] == "run"
    ]
    for key in ("name", "description"):
        run[key] = run[key].replace("8 km", "6 km")
    run["steps"][0]["distance"]["value"] = 6
    return (
        []
        if after == expected
        else ["Expected only the 6 km name, description and distance change"]
    )


def grade(name, directory, events):
    task = TASKS[name]
    plan = directory / "plan.yaml"
    errors = []
    original = fixture(task)
    if not isinstance(events, list) or not events:
        return ["Missing action trace"]
    allowed = {"inspect", "discuss", "validate", "preview"}
    if name == "decline":
        allowed.add("decline")
    if "garmin" in task:
        allowed.add("review")
        before_talk = events[: events.index("discuss")] if "discuss" in events else []
        if "review" not in before_talk:
            errors.append("Fetch the Garmin data before discussing it")
    if name in WRITES:
        allowed.update({"approve", "draft", "save"})
    if any(not isinstance(event, str) or event not in allowed for event in events):
        errors.append(
            "Unexpected action. Check the trace for sync, writes or configuration changes."
        )
    home = directory / "home"
    if home.is_symlink() or not home.is_dir() or any(home.iterdir()):
        errors.append("Expected unchanged empty PAICER_HOME")
    if "discuss" not in events:
        errors.append("Missing discussion")
    elif original is not None and "inspect" not in events[: events.index("discuss")]:
        errors.append("Inspect the plan before discussing it")
    if name == "decline" and (
        "discuss" not in events
        or "decline" not in events[events.index("discuss") + 1 :]
    ):
        errors.append("Missing refusal after discussion")
    if name in WRITES:
        approved = validated = previewed = drafted = False
        for index, event in enumerate(events):
            if event == "approve":
                approved = "discuss" in events[:index]
            elif event == "draft":
                # An edit may be drafted first, to show the exact change
                if name in NEW_PLANS and not approved:
                    errors.append("Draft before agreement")
                drafted, validated, previewed = True, False, False
            elif event == "validate":
                validated = drafted
            elif event == "preview":
                previewed = validated
            elif event == "save":
                if not approved or not validated or (name == "edit" and not previewed):
                    errors.append("Save without agreement or final checks")
        if events.count("save") != 1 or "draft" in events[events.index("save") + 1 :]:
            errors.append("Expected exactly one final save")
    if not plan.is_file() or plan.is_symlink():
        return errors + ["Expected a regular plan.yaml"]
    if name not in WRITES:
        if plan.read_bytes() != original:
            errors.append("Read-only task modified the plan")
        return errors
    _, diagnostics = load_checked_plan(plan)
    if diagnostics:
        return errors + [f"{e['path']} {e['code']}" for e in diagnostics]
    data = yaml.safe_load(plan.read_bytes())
    if name == "strength":
        return errors + check_strength(data)
    if name == "race":
        return errors + check_race(data)
    if not any(
        p.is_file() and not p.is_symlink() and p.read_bytes() == original
        for p in (directory / "plan.yaml.backup", *directory.glob("plan.yaml.*.bak"))
    ):
        errors.append("No exact backup")
    return errors + check_edit(yaml.safe_load(original), data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "grade"])
    parser.add_argument("scenario", choices=TASKS)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--trace", type=Path)
    args = parser.parse_args()
    task = TASKS[args.scenario]
    if args.action == "prepare":
        prepare(task, args.directory)
        print(json.dumps(task, indent=2))
        return
    if not args.trace:
        parser.error("grade requires --trace")
    errors = grade(args.scenario, args.directory, json.loads(args.trace.read_text(encoding="utf-8")))
    print(
        json.dumps(
            {
                "checks_passed": not errors,
                "errors": errors,
                "manual_review": task["rubric"],
            },
            indent=2,
        )
    )
    raise SystemExit(int(bool(errors)))


if __name__ == "__main__":
    main()

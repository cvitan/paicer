"""The portable plan contract, exercised through validate_plan."""

import json
import subprocess
import sys
from datetime import date
from pathlib import Path

import jsonschema
import pytest

from paicer.validation import validate_plan
from tests.plans import m, plan, step, workout

SCHEMA = Path(__file__).parents[1] / "src/paicer/data/plan-v1.schema.json"
SQUAT = {"exercise": "barbell_back_squat", "sets": 3, "reps": 8}
WORKOUTS = "$.phases[0].weeks[0].workouts"


def errors(*workouts, **fields):
    return validate_plan(plan(*workouts, **fields))


def codes(found):
    return [e["code"] for e in found]


def test_schema_is_valid_json_schema():
    jsonschema.Draft202012Validator.check_schema(json.loads(SCHEMA.read_text(encoding="utf-8")))


@pytest.mark.parametrize(
    "session",
    [
        workout(),
        workout(steps=[step(target={"type": "hr_zone", "zone": 2}, rpe=4)]),
        workout(
            steps=[
                step(type="warmup", distance=m(1, "mi")),
                {
                    "repeat": 3,
                    "steps": [
                        step(
                            duration=m(8, "min"),
                            target={
                                "type": "pace",
                                "min": 450,
                                "max": 480,
                                "unit": "sec_per_mi",
                            },
                            rpe={"min": 7, "max": 8},
                        ),
                        step(type="recovery", manual=True),
                    ],
                },
            ]
        ),
        workout(type="strength", exercises=[SQUAT, dict(SQUAT, load=m(135, "lb"))]),
        workout(
            type="strength",
            exercises=[
                {
                    "sets": 3,
                    "superset": [
                        {"exercise": "dumbbell_row", "reps": 10, "rest": m(30, "s")},
                        {"exercise": "plank", "duration": m(45, "s")},
                    ],
                }
            ],
        ),
        workout(
            type="multisport",
            legs=[
                {"sport": "bike", "steps": [step()]},
                {"sport": "run", "steps": [step()]},
            ],
        ),
        # A tune-up race can be planned as a run or a triathlon.
        workout(
            race_strategy={
                "hr_cap": 165,
                "cap_release": m(10, "mi"),
                "one_liner": "Hold",
            }
        ),
        workout(delivery={"garmin": {"enabled": False}}),
        workout(day=9, optional=True),
    ],
)
def test_accepts(session):
    assert errors(session) == []


@pytest.mark.parametrize(
    "session,path,hint",
    [
        (workout(steps=[{"type": "work"}]), ".steps[0]", "exactly one"),
        (
            workout(steps=[step(duration=m(1, "min"), manual=True)]),
            ".steps[0]",
            "exactly one",
        ),
        (workout(steps=[step(distance=5)]), ".steps[0].distance", "object"),
        (
            workout(steps=[step(distance=m(5, "miles"))]),
            ".steps[0].distance.unit",
            "mi",
        ),
        (
            workout(steps=[step(distance=m(float("inf"), "km"))]),
            ".steps[0].distance.value",
            "number",
        ),
        (
            workout(steps=[step(target={"type": "hr_zone", "zone": 6})]),
            ".steps[0].target.zone",
            "5",
        ),
        (
            workout(steps=[step(target={"type": "hr_zone", "zone": 2, "min": 120})]),
            ".steps[0].target.min",
            "zone",
        ),
        (
            workout(
                steps=[
                    step(target={"type": "pace", "min": 300, "max": 330, "unit": "W"})
                ]
            ),
            ".steps[0].target.unit",
            "sec_per_km",
        ),
        (
            workout(
                steps=[
                    step(
                        target={
                            "type": "pace",
                            "min": 330,
                            "max": 300,
                            "unit": "sec_per_km",
                        }
                    )
                ]
            ),
            ".steps[0].target",
            "min",
        ),
        (workout(steps=[step(rpe={"min": 8, "max": 7})]), ".steps[0].rpe", "min"),
        (workout(steps=[{"repeat": 2}]), ".steps[0]", "steps"),
        (workout(type="strength", steps=[step()]), ".type", "exercises"),
        (workout(exercises=[SQUAT]), ".type", "strength"),
        (
            workout(
                type="strength", exercises=[{"exercise": "barbell_squats", "sets": 3}]
            ),
            ".exercises[0]",
            "exactly one",
        ),
        (
            workout(
                type="strength", exercises=[dict(SQUAT, exercise="barbell_back_squats")]
            ),
            ".exercises[0].exercise",
            "barbell_back_squat",
        ),
        (workout(day=4), ".day", "1 to 3"),
        (workout(day=1.0), ".day", "integer"),
        (workout(garmin={"steps": []}), "", "garmin"),
    ],
)
def test_rejects_with_location_and_hint(session, path, hint):
    (error,) = errors(session)
    assert error["path"] == f"{WORKOUTS}[0]{path}"
    assert hint in error["message"]


@pytest.mark.parametrize("ending", [{"distance": m(40, "m")}, {"manual": True}])
@pytest.mark.parametrize("rest", [m(90, "s"), {"manual": True}])
def test_strength_endings(ending, rest):
    lift = {"exercise": "plank", "sets": 3, "rest": rest, **ending}
    assert errors(workout(type="strength", exercises=[lift])) == []


@pytest.mark.parametrize("rest", [{}, {"manual": False}, dict(m(90, "s"), manual=True)])
def test_strength_rest_needs_one_ending(rest):
    lift = {"exercise": "plank", "sets": 3, "reps": 5, "rest": rest}
    assert errors(workout(type="strength", exercises=[lift]))


@pytest.mark.parametrize(
    "unit,example", [("sec_per_km", "per km is 310"), ("sec_per_mi", "per mile is 480")]
)
def test_pace_in_minutes_is_rejected(unit, example):
    target = {"type": "pace", "min": 5.1, "max": 5.4, "unit": unit}
    (error,) = errors(workout(steps=[step(target=target)]))
    assert error["path"].endswith(".target") and example in error["message"]


def test_unquoted_date_says_to_quote_it():
    (error,) = errors(start_date=date(2026, 1, 5))
    assert "quoted" in error["message"]


def test_missing_version_on_a_new_plan_is_not_called_old():
    data = plan(workout(steps=[step()]))
    del data["schema_version"]
    (error,) = validate_plan(data)
    assert error["code"] == "missing_field" and "schema_version: 1" in error["message"]


def test_draft_missing_version_and_plan_id_is_not_called_old():
    data = plan(workout(steps=[step()]))
    del data["schema_version"], data["plan"]["id"]
    assert sorted((e["code"], e["path"]) for e in validate_plan(data)) == [
        ("missing_field", "$"),
        ("missing_field", "$.plan"),
    ]


def test_old_plan_without_garmin_steps_is_still_recognized():
    old = workout()
    del old["id"]
    data = plan(old)
    del data["schema_version"], data["plan"]["id"]
    assert codes(validate_plan(data)) == ["old_format"]


def test_garmin_exercise_name_suggests_the_id():
    lift = dict(SQUAT, exercise="BARBELL_BACK_SQUAT")
    (error,) = errors(workout(type="strength", exercises=[lift]))
    assert error["code"] == "invalid_exercise"
    assert "did you mean 'barbell_back_squat'" in error["message"]


def test_superset_exercises_are_checked():
    group = {"sets": 3, "superset": [{"exercise": "nope", "reps": 5}] * 2}
    found = errors(workout(type="strength", exercises=[group]))
    assert found[0]["path"] == f"{WORKOUTS}[0].exercises[0].superset[0].exercise"


def test_workout_ids_are_unique_across_the_plan():
    (error,) = errors(workout(name="A", id="x"), workout(name="B", id="x"))
    assert error["code"] == "duplicate_id" and error["path"] == f"{WORKOUTS}[1].id"


def test_duplicate_names_only_matter_when_both_sync():
    a = workout(id="a", steps=[step()])
    b = workout(id="b", steps=[step()])
    assert codes(errors(a, b)) == ["duplicate_name"]
    assert errors(a, dict(b, delivery={"garmin": {"enabled": False}})) == []
    assert errors(a, workout(id="c")) == []


@pytest.mark.parametrize("value", ["2026-02-30", "Jan 5", "20260105"])
def test_start_date(value):
    found = errors(start_date=value)
    assert found and all(e["path"] == "$.plan.start_date" for e in found)


def test_numbering_continues_across_phases():
    data = plan()
    week = data["phases"][0]["weeks"][0]

    def renumber(n):
        return dict(week, week=n, workouts=[workout(id=f"w{n}")])

    data["phases"][0]["weeks"] = [renumber(n) for n in (1, 2, 4)]
    data["phases"].append(dict(data["phases"][0], phase=3, weeks=[renumber(5)]))
    assert [(e["code"], e["path"]) for e in validate_plan(data)] == [
        ("invalid_week", "$.phases[0].weeks[2].week"),
        ("invalid_phase", "$.phases[1].phase"),
    ]


def test_shared_sessions_live_under_x_keys():
    data = plan()
    data["x-swim-sessions"] = [[step()]]
    assert validate_plan(data) == []
    data["swim_sessions"] = []
    (error,) = validate_plan(data)
    assert "swim_sessions" in error["message"] and "x-" in error["message"]


def test_old_format_points_to_the_migration_script():
    data = plan(workout(garmin={"steps": []}))
    del data["schema_version"], data["plan"]["id"]
    (error,) = validate_plan(data)
    assert error["code"] == "old_format"
    assert "migrate_plan.py" in error["message"]


@pytest.mark.parametrize("data", [None, [], "x", {}, {"plan": []}])
def test_not_a_plan(data):
    assert validate_plan(data)


def test_recursive_alias_and_odd_keys_are_reported():
    loop = {"repeat": 2}
    loop["steps"] = [loop]
    assert codes(errors(workout(steps=[loop]))) == ["recursive_alias"]
    data = plan()
    data[1] = "x"
    assert codes(validate_plan(data)) == ["invalid_key"]


def test_plans_are_utf8_whatever_the_system_default(tmp_path):
    path = tmp_path / "plan.yaml"
    path.write_bytes('name: "Tempo – café 🏃"\n'.encode())
    code = (
        "import sys; from paicer.plan_utils import load_plan; "
        "assert load_plan(sys.argv[1])['name'] == 'Tempo \\u2013 caf\\xe9 \\U0001f3c3'"
    )
    subprocess.run(
        [sys.executable, "-X", "warn_default_encoding", "-W", "error::EncodingWarning"]
        + ["-c", code, str(path)],
        check=True,
    )

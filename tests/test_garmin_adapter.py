"""Translation from the portable format to Garmin workout JSON."""

import json
from pathlib import Path
from unittest.mock import MagicMock

import pytest

from paicer.config import write_config
from paicer.integrations.garmin import GarminIntegration
from tests.plans import m, opened_workout, step, workout


@pytest.fixture(autouse=True)
def home(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    return tmp_path


def build(session):
    return GarminIntegration().build_workout(opened_workout(session))


def steps(session):
    return build(session)["workoutSegments"][0]["workoutSteps"]


def one(**fields):
    (result,) = steps(workout(steps=[step(**fields)]))
    return result


def lift(*exercises):
    return steps(workout(type="strength", exercises=list(exercises)))


SQUAT = {
    "exercise": "barbell_back_squat",
    "sets": 3,
    "reps": 8,
    "rest": m(90, "s"),
    "rpe": 7,
}


@pytest.mark.parametrize(
    "fields,condition,value",
    [
        ({"distance": m(1, "mi")}, 3, 1609.344),
        ({"distance": m(400, "m")}, 3, 400),
        ({"duration": m(8, "min")}, 2, 480),
        ({"manual": True}, 1, None),
    ],
)
def test_step_endings(fields, condition, value):
    built = one(**fields)
    assert built["endCondition"]["conditionTypeId"] == condition
    assert built.get("endConditionValue") == value


@pytest.mark.parametrize(
    "kind,number",
    [("warmup", 1), ("cooldown", 2), ("work", 3), ("recovery", 4), ("rest", 5)],
)
def test_step_types(kind, number):
    assert one(type=kind)["stepType"]["stepTypeId"] == number


@pytest.mark.parametrize(
    "unit,expected",
    [
        ("m", {"unitId": 1, "unitKey": "meter", "factor": 100.0}),
        ("km", {"unitId": 2, "unitKey": "kilometer", "factor": 100000.0}),
        ("mi", {"unitId": 4, "unitKey": "mile", "factor": 160934.4}),
        ("yd", {"unitId": 230, "unitKey": "yard", "factor": 91.44}),
    ],
)
def test_distance_is_shown_in_the_plan_unit(unit, expected):
    """A 1 mi warmup once appeared as 1.61 km on an imperial account."""
    assert one(distance=m(1, unit))["preferredEndConditionUnit"] == expected


def test_heart_rate_zone():
    built = one(target={"type": "hr_zone", "zone": 2})
    assert built["targetType"]["workoutTargetTypeId"] == 4
    assert built["zoneNumber"] == 2


@pytest.mark.parametrize(
    "low,high,unit", [(310, 340, "sec_per_km"), (498.897, 547.177, "sec_per_mi")]
)
def test_pace_is_sent_in_meters_per_second_fastest_first(low, high, unit):
    """Garmin stores pace bounds as speeds, with the faster one first."""
    built = one(target={"type": "pace", "min": low, "max": high, "unit": unit})
    assert built["targetType"]["workoutTargetTypeId"] == 6
    assert (built["targetValueOne"], built["targetValueTwo"]) == (3.2258, 2.9412)


@pytest.mark.parametrize(
    "target,number,values",
    [
        ({"type": "power", "min": 200, "max": 220, "unit": "W"}, 2, (200, 220)),
        ({"type": "cadence", "min": 85, "max": 95, "unit": "rpm"}, 3, (85, 95)),
        ({"type": "speed", "min": 18, "max": 36, "unit": "km_per_h"}, 5, (5, 10)),
    ],
)
def test_other_targets(target, number, values):
    built = one(target=target)
    assert built["targetType"]["workoutTargetTypeId"] == number
    assert (built["targetValueOne"], built["targetValueTwo"]) == values


def test_no_target_and_effort_note():
    assert one()["targetType"]["workoutTargetTypeId"] == 1
    assert "description" not in one()
    assert one(rpe={"min": 7, "max": 8})["description"] == "RPE 7-8"
    assert one(rpe=7, description="Smooth")["description"] == "Smooth"


def test_repeats_get_unique_group_ids():
    group = {"repeat": 2, "steps": [step(), step(type="recovery")]}
    built = steps(workout(steps=[group, step(), dict(group, repeat=4)]))
    assert [s["stepOrder"] for s in built] == [1, 2, 3]
    assert [s.get("childStepId") for s in built] == [1, None, 2]
    assert [s["childStepId"] for s in built[2]["workoutSteps"]] == [2, 2]
    assert built[2]["numberOfIterations"] == 4


def test_swim_steps_have_no_target(home):
    pool = workout(type="swim", steps=[step(manual=True, description="100 m easy")])
    (cue,) = steps(pool)
    assert cue["targetType"] is None and cue["description"] == "100 m easy"
    assert "drillType" not in cue
    write_config({"swim_tracking": "drill"})
    assert steps(pool)[0]["drillType"]["drillTypeKey"] == "drill"


def test_multisport_legs():
    built = build(
        workout(
            type="multisport",
            legs=[
                {"sport": "bike", "steps": [step(), step()]},
                {"sport": "run", "steps": [step()]},
            ],
        )
    )
    assert built["sportType"]["sportTypeKey"] == "multi_sport"
    assert built["isSessionTransitionEnabled"] is True
    bike, run = built["workoutSegments"]
    assert [bike["sportType"]["sportTypeId"], run["sportType"]["sportTypeId"]] == [2, 1]
    assert [s["stepOrder"] for s in bike["workoutSteps"] + run["workoutSteps"]] == [
        1,
        2,
        3,
    ]


def test_strength_sets():
    (group,) = lift(SQUAT)
    assert group["type"] == "RepeatGroupDTO" and group["numberOfIterations"] == 3
    work, rest = group["workoutSteps"]
    assert (work["category"], work["exerciseName"]) == ("SQUAT", "BARBELL_BACK_SQUAT")
    assert work["endCondition"]["conditionTypeId"] == 10
    assert work["endConditionValue"] == 8
    assert work["targetType"]["workoutTargetTypeId"] == 1
    assert work["description"] == "8 reps @ RPE 7"
    # Connect uses null, not no.target, for strength rest steps.
    assert rest["targetType"] is None and rest["endConditionValue"] == 90
    assert "category" not in rest


def test_strength_by_distance_and_until_ready():
    carry = {"exercise": "farmers_walk", "sets": 2, "distance": m(40, "yd")}
    (group, last) = lift(
        dict(carry, rest={"manual": True}), {"exercise": "push_up", "sets": 1, "manual": True}
    )
    work, rest = group["workoutSteps"]
    assert work["endCondition"]["conditionTypeId"] == 3
    assert work["endConditionValue"] == 36.576
    assert work["preferredEndConditionUnit"]["unitKey"] == "yard"
    assert work["description"] == "40 yd"
    assert rest["endCondition"]["conditionTypeId"] == 1
    assert rest["targetType"] is None and "endConditionValue" not in rest
    assert last["endCondition"]["conditionTypeId"] == 1
    assert last["description"] == "Until done"


def test_superset_and_single_timed_set():
    a = {"exercise": "dumbbell_row", "reps": 10, "rest": m(30, "s")}
    b = {"exercise": "push_up", "reps": 12}
    group, plank = lift(
        {"sets": 4, "superset": [a, b]},
        {"exercise": "plank", "sets": 1, "duration": m(45, "s")},
    )
    assert group["numberOfIterations"] == 4
    assert [s.get("exerciseName") for s in group["workoutSteps"]] == [
        "DUMBBELL_ROW",
        None,
        "PUSH_UP",
    ]
    assert plank["type"] == "ExecutableStepDTO"
    assert plank["endCondition"]["conditionTypeId"] == 2
    assert plank["endConditionValue"] == 45


@pytest.mark.parametrize(
    "system,load,value",
    [
        ("statute_us", m(135, "lb"), 135),
        ("statute_us", m(60, "kg"), 132.3),
        ("metric", m(135, "lb"), 61.2),
        ("metric", m(60, "kg"), 60),
    ],
)
def test_load_uses_the_garmin_account_unit(system, load, value):
    """Garmin shows weightValue verbatim in the account's unit.

    Sending 27215.54 (60 lb in grams) rendered as "27,215.5 kg" in Connect.
    """
    garmin = GarminIntegration()
    garmin.client = MagicMock()
    garmin.client.get_userprofile_settings.return_value = {"measurementSystem": system}
    garmin.read_account_units()
    session = workout(type="strength", exercises=[dict(SQUAT, load=load)])
    built = garmin.build_workout(opened_workout(session))
    work = built["workoutSegments"][0]["workoutSteps"][0]["workoutSteps"][0]
    assert work["weightValue"] == value
    # The note keeps the prescribed unit.
    assert work["description"].startswith(f"8 reps @ {load['value']} {load['unit']}")


@pytest.mark.parametrize("settings", [{}, None, {"measurementSystem": "statute_uk"}])
def test_unknown_account_unit_is_an_error(settings):
    garmin = GarminIntegration()
    garmin.client = MagicMock()
    garmin.client.get_userprofile_settings.return_value = settings
    with pytest.raises(ValueError, match="weight unit"):
        garmin.read_account_units()


def test_weight_unit_is_always_connects_constant():
    """Without weightUnit Garmin silently drops weightValue."""
    (group,) = lift(SQUAT)
    for part in group["workoutSteps"]:
        assert part["weightUnit"] == {
            "unitId": 9,
            "unitKey": "pound",
            "factor": 453.59237,
        }
        assert part["weightValue"] is None
    assert "weightUnit" not in one()


def test_whole_seconds_are_sent_without_a_fraction():
    """480 == 480.0 in Python, so compare the text Garmin receives."""
    sent = json.dumps(one(duration=m(8, "min"))["endConditionValue"])
    rest = json.dumps(lift(dict(SQUAT, sets=1))[1]["endConditionValue"])
    assert (sent, rest) == ("480", "90")


def test_every_example_builds():
    from paicer.validation import load_checked_plan

    for path in (Path(__file__).parents[1] / "examples").glob("*.yaml"):
        data, errors = load_checked_plan(path)
        assert errors == []
        garmin = GarminIntegration()
        for phase in data["phases"]:
            for week in phase["weeks"]:
                for session in week["workouts"]:
                    if session["computed"]["garmin_sync"]:
                        json.dumps(garmin.build_workout(session), allow_nan=False)

"""Strength sets logged on the watch, normalized for review."""

import pytest


# --- review normalization --------------------------------------------------
# Fixture captured verbatim from a real Garmin response on 2026-08-18
# (activity logged specifically to pin this shape down).

REAL_SETS = {"activityId": 1, "exerciseSets": [
    # Warmup — a fumbled activity start. The only entry in the real
    # response with differing confidences, and all candidates are UNKNOWN,
    # so it is dropped regardless of which one is picked.
    {"exercises": [{"category": "UNKNOWN", "name": None, "probability": 99.6},
                   {"category": "UNKNOWN", "name": None, "probability": 0.0},
                   {"category": "UNKNOWN", "name": None, "probability": 0.0}],
     "duration": 6.3, "repetitionCount": 0, "weight": None,
     "setType": "ACTIVE", "wktStepIndex": 0, "messageIndex": 0},
    # A set the watch failed to count reps on, weight 0.0 not null.
    {"exercises": [{"category": "SQUAT", "name": "BARBELL_BACK_SQUAT",
                    "probability": 99.609375}] * 3,
     "duration": 22.7, "repetitionCount": 0, "weight": 0.0,
     "setType": "ACTIVE", "wktStepIndex": 1, "messageIndex": 1},
    {"exercises": [], "duration": 43.0, "repetitionCount": None,
     "weight": None, "setType": "REST", "wktStepIndex": 2, "messageIndex": 2},
    # A good set: 22687 g is exactly 50.0 lb.
    {"exercises": [{"category": "SQUAT", "name": "BARBELL_BACK_SQUAT",
                    "probability": 99.609375}] * 3,
     "duration": 19.9, "repetitionCount": 8, "weight": 22687.0,
     "setType": "ACTIVE", "wktStepIndex": 1, "messageIndex": 3},
    # Time-based exercise: reps is null, not zero.
    {"exercises": [{"category": "PLANK", "name": "PLANK",
                    "probability": 99.609375}] * 3,
     "duration": 2.1, "repetitionCount": None, "weight": None,
     "setType": "ACTIVE", "wktStepIndex": 12, "messageIndex": 25},
    # Trailing unclassified block after the workout ended.
    {"exercises": [{"category": "UNKNOWN", "name": None,
                    "probability": 98.8}],
     "duration": 11.4, "repetitionCount": None, "weight": None,
     "setType": "ACTIVE", "wktStepIndex": None, "messageIndex": 32},
]}


def test_real_response_drops_rest_and_unknown_blocks():
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "imperial")
    assert len(out) == 3
    assert all(r["exerciseName"] for r in out)
    assert not any(r["category"] == "UNKNOWN" for r in out)


def test_real_response_weight_grams_to_pounds():
    """22687 g is exactly 50 lb — confirms Garmin's base unit is grams."""
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "imperial")
    good = next(r for r in out if r["reps"] == 8)
    assert good["weight"] == 50.0
    assert good["weightUnit"] == "lb"


def test_real_response_weight_grams_to_kg():
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "metric")
    good = next(r for r in out if r["reps"] == 8)
    assert good["weight"] == 22.7
    assert good["weightUnit"] == "kg"


def test_zero_weight_reads_as_none():
    """weight 0.0 means nothing recorded, not zero kilograms."""
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "imperial")
    uncounted = next(r for r in out if r["reps"] == 0)
    assert uncounted["weight"] is None


def test_wkt_step_index_preserved():
    """Links a logged set back to the planned workout step."""
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "imperial")
    assert [r["wktStepIndex"] for r in out] == [1, 1, 12]


def test_time_based_exercise_has_null_reps():
    from paicer.review_data import normalize_exercise_sets
    out = normalize_exercise_sets(REAL_SETS, "imperial")
    plank = next(r for r in out if r["exerciseName"] == "PLANK")
    assert plank["reps"] is None
    assert plank["duration"] == 2.1


def test_highest_confidence_candidate_wins():
    """Defensive, not observed: in the one real response captured, every
    working set had identical candidates and the highest confidence was
    already first. Nothing documents that Garmin sorts the array, so the
    parser picks by probability rather than relying on order."""
    from paicer.review_data import normalize_exercise_sets
    data = {"exerciseSets": [{
        "setType": "ACTIVE", "repetitionCount": 5, "weight": None,
        "exercises": [
            {"category": "SQUAT", "name": "AIR_SQUAT", "probability": 12.0},
            {"category": "SQUAT", "name": "BARBELL_BACK_SQUAT",
             "probability": 88.0},
        ]}]}
    out = normalize_exercise_sets(data)
    assert out[0]["exerciseName"] == "BARBELL_BACK_SQUAT"
    assert out[0]["confidence"] == 88.0


def test_normalize_tolerates_bare_list():
    from paicer.review_data import normalize_exercise_sets
    data = [{"setType": "ACTIVE", "repetitionCount": 10,
             "exercises": [{"category": "PLANK", "name": "PLANK",
                            "probability": 99.0}]}]
    assert normalize_exercise_sets(data)[0]["reps"] == 10


def test_normalize_tolerates_garbage():
    from paicer.review_data import normalize_exercise_sets
    assert normalize_exercise_sets(None) == []
    assert normalize_exercise_sets("nonsense") == []
    assert normalize_exercise_sets({}) == []
    assert normalize_exercise_sets({"exerciseSets": [None, 5]}) == []


def test_unknown_units_falls_back_to_metric_consistently():
    """A bad units config must not report kilograms labelled as pounds."""
    from paicer.review_data import normalize_exercise_sets
    data = {"exerciseSets": [{
        "setType": "ACTIVE", "repetitionCount": 8, "weight": 22687.0,
        "exercises": [{"category": "SQUAT", "name": "BARBELL_BACK_SQUAT",
                       "probability": 99.0}]}]}
    out = normalize_exercise_sets(data, "nonsense")[0]
    assert out["weight"] == 22.7
    assert out["weightUnit"] == "kg"


@pytest.mark.parametrize(
    "category,name,exercise",
    [
        ("SQUAT", "BARBELL_BACK_SQUAT", "barbell_back_squat"),
        ("SUSPENSION", "PLANK", "suspension_plank"),
        ("SQUAT", "SOMETHING_NEW", None),
    ],
)
def test_logged_sets_carry_the_plan_exercise_id(category, name, exercise):
    from paicer.review_data import normalize_exercise_sets

    logged = {"setType": "ACTIVE", "exercises": [{"category": category, "name": name}]}
    (row,) = normalize_exercise_sets({"exerciseSets": [logged]})
    assert row["exercise"] == exercise
    assert row["exerciseName"] == name

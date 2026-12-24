"""Conversions the Garmin code relies on, and how measures read."""

import pytest

from paicer import _core
from tests.plans import m, opened_workout, step, workout


@pytest.mark.parametrize(
    "value,unit,meters",
    [(400, "m", 400), (5, "km", 5000), (5, "mi", 8046.72), (100, "yd", 91.44)],
)
def test_distance(value, unit, meters):
    assert _core.convert(value, unit, "m") == pytest.approx(meters)


@pytest.mark.parametrize("value,unit,seconds", [(90, "s", 90), (8, "min", 480), (1.5, "h", 5400)])
def test_duration(value, unit, seconds):
    assert _core.convert(value, unit, "s") == seconds


def test_pace_and_speed_to_meters_per_second():
    def speed(value, unit):
        return _core.convert(value, unit, "m_per_s")

    assert speed(310, "sec_per_km") == pytest.approx(3.2258, abs=1e-4)
    assert speed(480, "sec_per_mi") == pytest.approx(3.3528)
    assert speed(36, "km_per_h") == pytest.approx(10)
    assert speed(10, "mi_per_h") == pytest.approx(4.4704)
    assert speed(3, "m_per_s") == 3


def test_weight():
    assert _core.convert(100, "lb", "kg") == pytest.approx(45.359237)
    assert _core.convert(60, "kg", "kg") == 60


def test_units_that_do_not_belong_together():
    assert _core.convert(1, "kg", "m") is None


@pytest.mark.parametrize(
    "kind,measure,text",
    [
        ("distance", m(5, "km"), "5 km"),
        ("distance", m(1.5, "mi"), "1.5 mi"),
        ("distance", m(5.0, "km"), "5 km"),
        ("duration", m(45, "s"), "45s"),
        ("duration", m(90, "s"), "1:30"),
        ("duration", m(8, "min"), "8 min"),
    ],
)
def test_measures_in_step_lines(kind, measure, text):
    swim = opened_workout(workout(type="swim", steps=[step(**{kind: measure})]))
    assert swim["computed"]["lines"] == [text]


def test_loads_in_exercise_text():
    lift = {"exercise": "plank", "sets": 1, "reps": 5, "load": m(135, "lb")}
    session = opened_workout(workout(type="strength", exercises=[lift]))
    assert session["exercises"][0]["computed"]["text"] == "5 reps @ 135 lb"

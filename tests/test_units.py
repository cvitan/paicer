import pytest

from paicer.units import (
    format_measure,
    speed_from_pace,
    to_kilograms,
    to_meters,
    to_meters_per_second,
    to_seconds,
)
from tests.plans import m


@pytest.mark.parametrize(
    "measure,meters",
    [
        (m(400, "m"), 400),
        (m(5, "km"), 5000),
        (m(5, "mi"), 8046.72),
        (m(100, "yd"), 91.44),
    ],
)
def test_distance(measure, meters):
    assert to_meters(measure) == pytest.approx(meters)


@pytest.mark.parametrize(
    "measure,seconds", [(m(90, "s"), 90), (m(8, "min"), 480), (m(1.5, "h"), 5400)]
)
def test_duration(measure, seconds):
    assert to_seconds(measure) == seconds


def test_pace_and_speed_to_meters_per_second():
    assert speed_from_pace(310, "sec_per_km") == pytest.approx(3.2258, abs=1e-4)
    assert speed_from_pace(480, "sec_per_mi") == pytest.approx(3.3528)
    assert to_meters_per_second(36, "km_per_h") == pytest.approx(10)
    assert to_meters_per_second(10, "mi_per_h") == pytest.approx(4.4704)
    assert to_meters_per_second(3, "m_per_s") == 3


def test_weight():
    assert to_kilograms(m(100, "lb")) == pytest.approx(45.359237)
    assert to_kilograms(m(60, "kg")) == 60


@pytest.mark.parametrize(
    "measure,text",
    [
        (m(5, "km"), "5 km"),
        (m(1.5, "mi"), "1.5 mi"),
        (m(5.0, "km"), "5 km"),
        (m(45, "s"), "45s"),
        (m(90, "s"), "1:30"),
        (m(8, "min"), "8 min"),
        (m(135, "lb"), "135 lb"),
    ],
)
def test_format(measure, text):
    assert format_measure(measure) == text

"""Convert the units a plan is written in.

A measure is `{"value": 5, "unit": "mi"}`. Plans keep the athlete's own
units. Each consumer converts to what it needs.
"""

METERS = {"m": 1.0, "km": 1000.0, "mi": 1609.344, "yd": 0.9144}
SECONDS = {"s": 1, "min": 60, "h": 3600}
KILOGRAMS = {"kg": 1.0, "lb": 0.45359237}
PACE_METERS = {"sec_per_km": METERS["km"], "sec_per_mi": METERS["mi"]}
SPEED = {"m_per_s": 1.0, "km_per_h": 1000 / 3600, "mi_per_h": METERS["mi"] / 3600}


def to_meters(measure):
    return measure["value"] * METERS[measure["unit"]]


def to_seconds(measure):
    return measure["value"] * SECONDS[measure["unit"]]


def to_kilograms(measure):
    return measure["value"] * KILOGRAMS[measure["unit"]]


def speed_from_pace(value, unit):
    """Return metres per second for a pace in seconds per km or mile."""
    return PACE_METERS[unit] / value


def to_meters_per_second(value, unit):
    return value * SPEED[unit]


def number(value):
    """Drop a trailing .0 for display."""
    return f"{value:g}" if abs(value) < 1e6 else str(value)


def format_measure(measure):
    value, unit = measure["value"], measure["unit"]
    if unit != "s":
        return f"{number(value)} {unit}"
    if value < 60:
        return f"{number(value)}s"
    return f"{int(value) // 60}:{int(value) % 60:02d}"

"""Small valid plans for tests."""

import json

import yaml

from paicer import _core


def m(value, unit):
    return {"value": value, "unit": unit}


def step(**fields):
    if not {"duration", "distance", "manual"} & set(fields):
        fields["distance"] = m(5, "km")
    return {"type": "work", **fields}


def workout(day=1, name="Easy", **fields):
    return {
        "id": name.lower().replace(" ", "-").replace(".", "-"),
        "day": day,
        "type": "run",
        "name": name,
        "description": "Session",
        **fields,
    }


def plan(*workouts, **fields):
    week = {
        "week": 1,
        "description": "Build",
        "workouts": list(workouts or [workout()]),
    }
    phase = {"phase": 1, "name": "Base", "description": "Base", "weeks": [week]}
    return {
        "schema_version": 1,
        "plan": {
            "id": "test",
            "name": "Test",
            "start_date": "2026-01-05",
            "training_days": [1, 2, 3],
            "units": "metric",
            "overview": "Overview",
            **fields,
        },
        "phases": [phase],
    }


def written(data):
    """Return a plan as the text of its file."""
    return yaml.safe_dump(data, allow_unicode=True, sort_keys=False)


def check(data):
    """Return the problems in a plan."""
    return json.loads(_core.check(written(data)))


def opened(data):
    """Return a plan as the CLI reads it, with its `computed` values."""
    result = json.loads(_core.open(written(data)))
    assert result["errors"] == []
    return result["plan"]


def opened_workout(session):
    """Return one workout as the CLI reads it."""
    return opened(plan(session))["phases"][0]["weeks"][0]["workouts"][0]

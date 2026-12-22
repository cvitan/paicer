"""Small valid plans for tests."""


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

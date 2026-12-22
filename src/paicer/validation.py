"""Offline plan diagnostics. Paths use zero-based YAML array indexes.

`data/plan-v1.schema.json` defines the format and is shared with other
consumers. This module turns its errors into short messages and adds the
rules JSON Schema cannot express.
"""

import json
from datetime import date
from functools import lru_cache
from math import isfinite
from pathlib import Path

import jsonschema
import yaml

from .exercises import unknown_exercise
from .plan_utils import iter_exercises, load_plan, syncs_to_garmin

SCHEMA_PATH = Path(__file__).parent / "data" / "plan-v1.schema.json"
OLD_FORMAT = (
    "This plan uses the format from Paicer 0.3 and earlier. Convert it with "
    "scripts/migrate_plan.py from the Paicer repository."
)
# No athlete covers a kilometre in a minute, so less means minutes were used.
MIN_PACE_SECONDS = 60
PACE_EXAMPLES = {
    "sec_per_km": "5:10 per km is 310, not 5.1.",
    "sec_per_mi": "8:00 per mile is 480, not 8.",
}
CODES = {
    "additionalProperties": "unknown_field",
    "required": "missing_field",
    "type": "invalid_type",
    "enum": "invalid_enum",
    "const": "invalid_enum",
    "format": "invalid_date",
}
# Fields whose schema describes the fix better than the raw error does.
DESCRIBED = {"oneOf", "not", "enum", "const", "pattern", "format"}


def validate_file(path):
    """Return diagnostics for callers that do not need the parsed plan."""
    return load_checked_plan(path)[1]


def load_checked_plan(path):
    """Return the parsed plan and diagnostics without reading the file twice."""
    try:
        data = load_plan(path)
    except (yaml.YAMLError, ValueError, OverflowError, RecursionError) as exc:
        return None, [_error("invalid_yaml", "$", str(exc))]
    except OSError as exc:
        return None, [_error("read_error", "$", str(exc))]
    return data, validate_plan(data)


def require_plan(path):
    """Fail before formatting or contacting an external service."""
    import sys

    data, errors = load_checked_plan(path)
    if errors:
        for error in errors:
            print(f"Error at {error['path']}: {error['message']}", file=sys.stderr)
        raise SystemExit(1)
    return data


def validate_plan(data):
    """Return a list of {code, path, message}. Empty means valid."""
    if isinstance(data, dict) and isinstance(data.get("plan"), dict):
        if "schema_version" not in data:
            if _looks_old(data):
                return [_error("old_format", "$", OLD_FORMAT)]
    try:
        problem = _structure_error(data)
        if problem:
            return [problem]
        return _schema_errors(data) or list(_plan_errors(data))
    except RecursionError:
        return [_error("too_deep", "$", "The plan is nested too deeply.")]


def _looks_old(data):
    """Tell a 0.3 plan from a new one that only forgot its version."""

    def rows(parent, key):
        values = parent.get(key)
        values = values if isinstance(values, list) else []
        return [value for value in values if isinstance(value, dict)]

    workouts = [
        workout
        for phase in rows(data, "phases")
        for week in rows(phase, "weeks")
        for workout in rows(week, "workouts")
    ]
    if any("garmin" in w or "skip_garmin" in w for w in workouts):
        return True
    # 0.3 had no ids at all.
    return "id" not in data["plan"] and not any("id" in w for w in workouts)


def _error(code, path, message):
    return {"code": code, "path": path, "message": message}


def _structure_error(data):
    """Find YAML shapes that JSON cannot represent."""
    done = set()

    def walk(node, path, parents):
        if not isinstance(node, (dict, list)) or id(node) in done:
            return None
        if id(node) in parents:
            return _error("recursive_alias", path, "This YAML alias contains itself.")
        parents = parents | {id(node)}
        if isinstance(node, dict):
            for key in node:
                if not isinstance(key, str):
                    return _error("invalid_key", path, f"Quote the key {key!r}.")
        rows = node.items() if isinstance(node, dict) else enumerate(node)
        for key, value in rows:
            found = walk(value, path + _part(key), parents)
            if found:
                return found
        done.add(id(node))
        return None

    return walk(data, "$", frozenset())


def _part(key):
    return f"[{key}]" if isinstance(key, int) else f".{key}"


@lru_cache(maxsize=1)
def _validator():
    base = jsonschema.Draft202012Validator
    # JSON Schema counts 1.0 as an integer and YAML allows .inf and .nan.
    types = base.TYPE_CHECKER.redefine_many(
        {
            "integer": lambda _, value: type(value) is int,
            "number": lambda _, value: (
                type(value) is int or (type(value) is float and isfinite(value))
            ),
        }
    )
    return jsonschema.validators.extend(base, type_checker=types)(
        json.loads(SCHEMA_PATH.read_text(encoding="utf-8")),
        format_checker=base.FORMAT_CHECKER,
    )


def _schema_errors(data):
    errors = []
    for error in _validator().iter_errors(data):
        message = error.message
        if len(message) > 300:
            # The default text repeats the whole value.
            message = f"Invalid value ({error.validator})."
        if error.validator == "required" and "'schema_version'" in message:
            message = "Add schema_version: 1 at the top."
        elif error.validator == "pattern" and error.absolute_path[-1] == "exercise":
            # Usually a Garmin name. The catalog can suggest the right id.
            message = unknown_exercise(error.instance)
        elif error.validator in DESCRIBED and "description" in error.schema:
            message = error.schema["description"]
        elif error.validator == "type" and isinstance(error.instance, date):
            message = 'YAML read this as a date. Use quoted text like "2026-01-05".'
        elif error.validator == "type":
            kind = {"object": "a mapping (object)", "array": "a list"}.get(
                error.validator_value, f"type {error.validator_value!r}"
            )
            message = f"Expected {kind}, got {str(error.instance)[:60]!r}."
        elif error.validator == "minItems":
            message = f"Expected at least {error.validator_value} item(s)."
        path = "$" + "".join(_part(key) for key in error.absolute_path)
        code = CODES.get(error.validator, "invalid_value")
        if error.validator == "pattern" and path.endswith(".exercise"):
            code = "invalid_exercise"
        errors.append(_error(code, path, message))
    return errors


def _plan_errors(data):
    """Check numbering, training slots, ids, ranges and exercise names."""
    expected_phase = expected_week = 1
    ids = set()
    for p, phase in enumerate(data["phases"]):
        path = f"$.phases[{p}]"
        if phase["phase"] != expected_phase:
            yield _error(
                "invalid_phase", f"{path}.phase", f"Expected phase {expected_phase}."
            )
        expected_phase = max(expected_phase, phase["phase"]) + 1
        slots = len(phase.get("training_days", data["plan"]["training_days"]))
        for w, week in enumerate(phase["weeks"]):
            loc = f"{path}.weeks[{w}]"
            if week["week"] != expected_week:
                yield _error(
                    "invalid_week", f"{loc}.week", f"Expected week {expected_week}."
                )
            expected_week = max(expected_week, week["week"]) + 1
            yield from _workout_errors(week, loc, slots, ids)


def _workout_errors(week, path, slots, ids):
    names = set()
    for index, workout in enumerate(week["workouts"]):
        loc = f"{path}.workouts[{index}]"
        if workout["id"] in ids:
            yield _error(
                "duplicate_id",
                f"{loc}.id",
                f"Another workout already uses {workout['id']!r}. Ids are unique across the plan.",
            )
        ids.add(workout["id"])
        if workout["day"] > slots and not workout.get("optional"):
            yield _error(
                "invalid_day",
                f"{loc}.day",
                f"Expected a training slot from 1 to {slots}.",
            )
        if syncs_to_garmin(workout):
            if workout["name"] in names:
                yield _error(
                    "duplicate_name",
                    f"{loc}.name",
                    "Duplicate Garmin workout name in this week.",
                )
            names.add(workout["name"])
        yield from _range_errors(workout, loc)
        for exercise, part in iter_exercises(workout):
            problem = unknown_exercise(exercise["exercise"])
            if problem:
                yield _error("invalid_exercise", f"{loc}.{part}.exercise", problem)


def _range_errors(node, path):
    """A min above its max is always a mistake, wherever it appears."""
    if isinstance(node, dict):
        if "min" in node and "max" in node and node["min"] > node["max"]:
            hint = (
                " A faster pace is the smaller number."
                if node.get("type") == "pace"
                else ""
            )
            yield _error("invalid_range", path, f"min is greater than max.{hint}")
        if node.get("type") == "pace" and node["min"] < MIN_PACE_SECONDS:
            yield _error(
                "invalid_range",
                path,
                f"Write pace in seconds. {PACE_EXAMPLES[node['unit']]}",
            )
        rows = node.items()
    elif isinstance(node, list):
        rows = enumerate(node)
    else:
        return
    for key, value in rows:
        yield from _range_errors(value, path + _part(key))

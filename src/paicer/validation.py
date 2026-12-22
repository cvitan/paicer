"""Offline plan diagnostics. Paths use zero-based YAML array indexes."""

from datetime import datetime
from math import isfinite

import yaml

from .exercises import validate as validate_exercise
from .integrations.garmin import CONDITION_TYPES, STEP_TYPES, TARGET_TYPES
from .plan_utils import SPORT_LABELS, load_plan


def _positive(value):
    return type(value) is int and value > 0


def _text(value):
    return isinstance(value, str) and bool(value.strip())


def validate_file(path):
    """Return diagnostics for callers that do not need the parsed plan."""
    return load_checked_plan(path)[1]


def load_checked_plan(path):
    """Return the parsed plan and diagnostics without reading the file twice."""
    try:
        data = load_plan(path)
    except (yaml.YAMLError, ValueError, OverflowError, RecursionError) as exc:
        return None, [{"code": "invalid_yaml", "path": "$", "message": str(exc)}]
    except OSError as exc:
        return None, [{"code": "read_error", "path": "$", "message": str(exc)}]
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


def finite(value):
    return type(value) is int or (type(value) is float and isfinite(value))


class _Checks:
    def __init__(self):
        self.errors = []
        self.last_number = {"phase": 0, "week": 0}

    def error(self, code, path, message):
        self.errors.append({"code": code, "path": path, "message": message})

    def fields(self, obj, path, *keys):
        for key in keys:
            if not _text(obj.get(key)):
                self.error("invalid_text", f"{path}.{key}", "Expected non-empty text.")

    def items(self, obj, key, path, *, include_invalid=False):
        values = obj.get(key)
        if not isinstance(values, list) or not values:
            self.error("invalid_list", f"{path}.{key}", "Expected a non-empty list.")
            return
        for index, value in enumerate(values):
            location = f"{path}.{key}[{index}]"
            if isinstance(value, dict):
                yield value, location
            else:
                self.error("invalid_object", location, "Expected a mapping.")
                if include_invalid:
                    yield None, location

    def numbered(self, obj, field, path):
        for item, loc in self.items(obj, field + "s", path, include_invalid=True):
            expected = self.last_number[field] + 1
            self.last_number[field] = expected
            if item is None:
                continue
            actual = item.get(field)
            if not _positive(actual) or actual != expected:
                self.error(
                    f"invalid_{field}",
                    f"{loc}.{field}",
                    f"Expected {field} {expected}.",
                )
            if _positive(actual) and actual >= expected:
                self.last_number[field] = actual
            yield item, loc

    def number(self, obj, path, key):
        value = obj.get(key)
        if not (
            _positive(value) or (type(value) is float and isfinite(value) and value > 0)
        ):
            self.error(
                "invalid_number", f"{path}.{key}", "Expected a positive finite number."
            )

    def strategy(self, strategy, path):
        if strategy is None:
            return
        if not isinstance(strategy, dict):
            self.error("invalid_object", path, "Expected a race strategy mapping.")
            return
        self.fields(strategy, path, "one_liner")
        self.number(strategy, path, "hr_cap")
        self.number(strategy, path, "cap_release_km")
        if "notes" in strategy and not isinstance(strategy["notes"], str):
            self.error("invalid_text", path + ".notes", "Expected text.")

    def days(self, obj, path, default):
        days = obj.get("training_days", default)
        if (
            not isinstance(days, list)
            or not days
            or not all(_positive(day) and day <= 7 for day in days)
            or len(set(days)) != len(days)
        ):
            self.error(
                "invalid_training_days",
                path + ".training_days",
                "Use distinct weekdays from 1 to 7.",
            )
            return default
        return days

    def target(self, step, loc):
        target = self.enum(step, loc, "targetType", TARGET_TYPES, "workoutTargetTypeId")
        if target is None:
            return
        hr = target == TARGET_TYPES["heart.rate.zone"]
        if hr:
            zone = step.get("zoneNumber")
            if not _positive(zone) or zone > 5:
                self.error(
                    "invalid_zone",
                    loc + ".zoneNumber",
                    "Use a heart rate zone from 1 to 5.",
                )
        elif step.get("zoneNumber") is not None:
            self.error(
                "invalid_zone",
                loc + ".zoneNumber",
                "Only heart rate targets use zoneNumber.",
            )
        for key in ("targetValueOne", "targetValueTwo"):
            value = step.get(key)
            if hr or target == TARGET_TYPES["no.target"]:
                if value is not None:
                    self.error(
                        "invalid_target",
                        f"{loc}.{key}",
                        "Omit range values for this target.",
                    )
            elif target == TARGET_TYPES["grade"]:
                if not finite(value):
                    self.error(
                        "invalid_target", f"{loc}.{key}", "Expected a finite grade."
                    )
            else:
                self.number(step, loc, key)

    def steps(self, obj, path, sport, ancestors=()):
        if id(obj) in ancestors or len(ancestors) >= 64:
            self.error(
                "invalid_repeat", path, "Recursive or excessively nested repeat."
            )
            return
        for step, loc in self.items(obj, "steps", path):
            if "description" in step and not isinstance(step["description"], str):
                self.error(
                    "invalid_text",
                    loc + ".description",
                    "Quote the step description as text.",
                )
            weight = step.get("weightValue")
            if weight is not None and (not finite(weight) or weight < 0):
                self.error(
                    "invalid_number",
                    loc + ".weightValue",
                    "Expected a non-negative weight.",
                )
            kind = step.get("stepType")
            self.enum(step, loc, "stepType", STEP_TYPES, "stepTypeId")
            kind_id = kind.get("stepTypeId") if isinstance(kind, dict) else kind
            repeat = kind_id in ("repeat", STEP_TYPES["repeat"])
            if repeat or "numberOfIterations" in step or "steps" in step:
                if not repeat:
                    self.error(
                        "invalid_repeat",
                        loc + ".stepType",
                        "Use repeat for a group of steps.",
                    )
                if not _positive(step.get("numberOfIterations")):
                    self.error(
                        "invalid_repeat",
                        loc + ".numberOfIterations",
                        "Expected a positive repetition count.",
                    )
                self.steps(step, loc, sport, (*ancestors, id(obj)))
                continue
            condition = self.enum(
                step, loc, "endCondition", CONDITION_TYPES, "conditionTypeId"
            )
            if condition is not None and condition != CONDITION_TYPES["lap.button"]:
                self.number(step, loc, "endConditionValue")
            if sport == "swim" or (sport == "strength" and kind == "rest"):
                continue
            self.target(step, loc)
            if sport == "strength":
                category, name = step.get("category"), step.get("exerciseName")
                problem = (
                    validate_exercise(category, name)
                    if _text(category) and _text(name)
                    else "Provide category and exerciseName."
                )
                if problem:
                    self.error("invalid_exercise", loc, problem)

    def enum(self, obj, path, key, options, id_key):
        value = obj.get(key)
        if isinstance(value, dict):
            value = value.get(id_key)
        elif _text(value) and value in options:
            return options[value]
        if _positive(value) and value in options.values():
            return value
        self.error(
            "invalid_enum",
            f"{path}.{key}",
            f"Expected one of {', '.join(options)} or its Garmin ID.",
        )

    def workouts(self, week, path, days):
        names = set()
        for workout, loc in self.items(week, "workouts", path):
            self.fields(workout, loc, "name", "description")
            self.strategy(workout.get("race_strategy"), loc + ".race_strategy")
            day = workout.get("day")
            if not _positive(day) or (day > len(days) and not workout.get("optional")):
                self.error(
                    "invalid_day",
                    loc + ".day",
                    f"Expected a training slot from 1 to {len(days)}.",
                )
            for flag in ("optional", "skip_garmin"):
                if flag in workout and type(workout[flag]) is not bool:
                    self.error(
                        "invalid_flag", f"{loc}.{flag}", "Expected true or false."
                    )
            sport = workout.get("type", "run")
            if not _text(sport) or sport not in SPORT_LABELS:
                self.error("invalid_sport", loc + ".type", "Unknown workout type.")
            if (
                sport == "race"
                and "garmin" in workout
                and not workout.get("skip_garmin")
            ):
                self.error(
                    "invalid_sport",
                    loc + ".type",
                    "Use skip_garmin for race placeholders.",
                )
            if "garmin" not in workout:
                continue
            name = workout.get("name")
            if _text(name) and not workout.get("skip_garmin"):
                if name in names:
                    self.error(
                        "duplicate_name",
                        loc + ".name",
                        "Duplicate Garmin workout name in this week.",
                    )
                names.add(name)
            garmin = workout["garmin"]
            if not isinstance(garmin, dict):
                self.error("invalid_object", loc + ".garmin", "Expected a mapping.")
            elif sport == "multisport":
                for leg, leg_path in self.items(garmin, "legs", loc + ".garmin"):
                    if leg.get("sport") not in (
                        "run",
                        "track",
                        "bike",
                        "swim",
                        "strength",
                    ):
                        self.error(
                            "invalid_sport", leg_path + ".sport", "Unknown leg sport."
                        )
                    self.steps(leg, leg_path, leg.get("sport"))
            else:
                self.steps(garmin, loc + ".garmin", sport)


def validate_plan(data):
    checks = _Checks()
    if not isinstance(data, dict) or not isinstance(data.get("plan"), dict):
        checks.error("invalid_object", "$.plan", "Expected a plan mapping.")
        return checks.errors
    plan = data["plan"]
    checks.fields(plan, "$.plan", "name", "overview")
    try:
        datetime.strptime(plan.get("start_date"), "%Y-%m-%d")
    except (TypeError, ValueError):
        checks.error(
            "invalid_date", "$.plan.start_date", 'Use a quoted date like "2026-01-05".'
        )
    days = checks.days(plan, "$.plan", list(range(1, 8)))
    for phase, path in checks.numbered(data, "phase", "$"):
        checks.fields(phase, path, "name", "description")
        phase_days = checks.days(phase, path, days)
        for week, loc in checks.numbered(phase, "week", path):
            checks.fields(week, loc, "description")
            checks.workouts(week, loc, phase_days)
    return checks.errors

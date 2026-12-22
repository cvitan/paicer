"""Offline plan diagnostics. Paths use zero-based YAML array indexes."""

from datetime import datetime

import yaml

from .exercises import validate as validate_exercise
from .integrations.garmin import CONDITION_TYPES, STEP_TYPES, TARGET_TYPES
from .plan_utils import SPORT_LABELS, load_plan


def _positive(value):
    return type(value) is int and value > 0


def _text(value):
    return isinstance(value, str) and bool(value.strip())


def validate_file(path):
    try:
        data = load_plan(path)
    except (yaml.YAMLError, UnicodeError, RecursionError) as exc:
        return [{"code": "invalid_yaml", "path": "$", "message": str(exc)}]
    except OSError as exc:
        return [{"code": "read_error", "path": "$", "message": str(exc)}]
    return validate_plan(data)


class _Checks:
    def __init__(self):
        self.errors = []

    def error(self, code, path, message):
        self.errors.append({"code": code, "path": path, "message": message})

    def fields(self, obj, path, *keys):
        for key in keys:
            if not _text(obj.get(key)):
                self.error("invalid_text", f"{path}.{key}", "Expected non-empty text.")

    def items(self, obj, key, path):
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

    def steps(self, obj, path, sport, ancestors=()):
        if id(obj) in ancestors or len(ancestors) >= 64:
            self.error(
                "invalid_repeat", path, "Recursive or excessively nested repeat."
            )
            return
        for step, loc in self.items(obj, "steps", path):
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
            self.enum(step, loc, "endCondition", CONDITION_TYPES, "conditionTypeId")
            if sport == "swim" or (sport == "strength" and kind == "rest"):
                continue
            self.enum(step, loc, "targetType", TARGET_TYPES, "workoutTargetTypeId")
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
        if not (_positive(value) or (_text(value) and value in options)):
            self.error(
                "invalid_enum",
                f"{path}.{key}",
                f"Expected one of {', '.join(options)} or a Garmin ID.",
            )

    def workouts(self, week, path, days):
        names = set()
        for workout, loc in self.items(week, "workouts", path):
            self.fields(workout, loc, "name", "description")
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
            if "garmin" not in workout:
                continue
            name = workout.get("name")
            if _text(name) and not workout.get("skip_garmin"):
                if name in names:
                    self.error(
                        "duplicate_name",
                        loc + ".name",
                        "Duplicate Garmin name in this week.",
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
    number = 0
    for index, (phase, path) in enumerate(checks.items(data, "phases", "$"), 1):
        checks.fields(phase, path, "name", "description")
        if not _positive(phase.get("phase")) or phase["phase"] != index:
            checks.error("invalid_phase", path + ".phase", f"Expected phase {index}.")
        phase_days = checks.days(phase, path, days)
        for week, loc in checks.items(phase, "weeks", path):
            number += 1
            checks.fields(week, loc, "description")
            if not _positive(week.get("week")) or week["week"] != number:
                checks.error("invalid_week", loc + ".week", f"Expected week {number}.")
            checks.workouts(week, loc, phase_days)
    return checks.errors

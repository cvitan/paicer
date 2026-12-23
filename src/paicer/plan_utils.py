"""Shared utilities for training plan processing."""

from datetime import datetime, timedelta
from typing import Dict

from .exercises import exercise_name
from .units import format_measure, number

SPORT_LABELS = {
    "run": "Run",
    "track": "Track",
    "bike": "Bike",
    "swim": "Swim",
    "strength": "Strength",
    "multisport": "Brick",
    "race": "Race",
}

SPORT_LABEL = {
    "run": "Run",
    "track": "Track",
    "bike": "Bike",
    "swim": "Swim",
    "strength": "Strength",
    "multisport": "Multisport",
    "race": "Race",
}


def format_display_date(date_str: str) -> str:
    """Format YYYY-MM-DD as 'Mar 3' (no year, no zero-padding)."""
    dt = datetime.strptime(date_str, "%Y-%m-%d")
    return f"{dt.strftime('%b')} {dt.day}"


def first_monday_on_or_after(start_date: str) -> datetime:
    """Find the first Monday on or after a date string (YYYY-MM-DD)."""
    start = datetime.strptime(start_date, "%Y-%m-%d")
    days_until_monday = (7 - start.weekday()) % 7
    return start + timedelta(days=days_until_monday)


def calculate_workout_date(
    start_date: str, week: int, day: int, training_days: list[int]
) -> str:
    """Calculate workout date from plan start date, week, day, and training days.

    Args:
        start_date: Plan start date (YYYY-MM-DD)
        week: Week number (1-based)
        day: Day number (1-based index into training_days)
        training_days: List of weekday numbers [1-7] where 1=Mon, 7=Sun

    Returns:
        Workout date as YYYY-MM-DD string
    """
    if day < 1 or day > len(training_days):
        raise ValueError(
            f"Day {day} out of range for {len(training_days)} training days"
        )

    first_monday = first_monday_on_or_after(start_date)

    # Get the weekday for this day
    weekday = training_days[day - 1]  # day is 1-based, list is 0-based

    # Calculate: week start Monday + (weekday - 1) days
    week_start = first_monday + timedelta(weeks=(week - 1))
    workout_date = week_start + timedelta(days=(weekday - 1))

    return workout_date.strftime("%Y-%m-%d")


def calculate_week_dates(start_date: str, week: int) -> str:
    """Calculate week date range string (Monday to Sunday).

    Returns format like: "Feb 23 – Mar 1" or "Feb 23 – 27"
    """
    first_monday = first_monday_on_or_after(start_date)

    # Week runs Monday to Sunday
    week_start = first_monday + timedelta(weeks=(week - 1))
    week_end = week_start + timedelta(days=6)  # Sunday

    # Format: show month on end date if different from start
    start_str = f"{week_start.strftime('%b')} {week_start.day}"
    if week_start.month == week_end.month:
        return f"{start_str} – {week_end.day}"
    else:
        return f"{start_str} – {week_end.strftime('%b')} {week_end.day}"


def calculate_phase_dates(start_date: str, phase_weeks: list[Dict]) -> str:
    """Calculate phase date range from list of weeks.

    Returns format like: "Feb 23 – Mar 8"
    """
    if not phase_weeks:
        return ""

    first_week = phase_weeks[0]["week"]
    last_week = phase_weeks[-1]["week"]

    first_monday = first_monday_on_or_after(start_date)

    # Phase start = first week's Monday
    phase_start = first_monday + timedelta(weeks=(first_week - 1))
    # Phase end = last week's Sunday
    phase_end = first_monday + timedelta(weeks=last_week) - timedelta(days=1)

    start_str = f"{phase_start.strftime('%b')} {phase_start.day}"
    end_str = f"{phase_end.strftime('%b')} {phase_end.day}"
    return f"{start_str} – {end_str}"


def garmin_enabled(workout: Dict) -> bool:
    return workout.get("delivery", {}).get("garmin", {}).get("enabled", True)


def syncs_to_garmin(workout: Dict) -> bool:
    """Structured workouts sync unless the plan turns that off."""
    structured = any(key in workout for key in ("steps", "exercises", "legs"))
    return structured and garmin_enabled(workout)


def iter_exercises(workout: Dict):
    """Yield (exercise, path) for every exercise, including supersets."""
    for index, block in enumerate(workout.get("exercises", [])):
        path = f"exercises[{index}]"
        if "superset" in block:
            for inner, exercise in enumerate(block["superset"]):
                yield exercise, f"{path}.superset[{inner}]"
        else:
            yield block, path


def format_rpe(rpe) -> str:
    """7 -> 'RPE 7', {min: 7, max: 8} -> 'RPE 7-8'."""
    if isinstance(rpe, dict):
        return f"RPE {number(rpe['min'])}-{number(rpe['max'])}"
    return f"RPE {number(rpe)}"


def race_marker(distance: Dict) -> tuple[str, str]:
    """Return ('km', '16') or ('mile', '10') for 'until km 16'."""
    names = {"mi": "mile", "m": "meter", "yd": "yard"}
    unit = distance["unit"]
    return names.get(unit, unit), number(distance["value"])


def exercise_cue(exercise: Dict) -> str:
    """Build '8 reps @ RPE 7' or '5 reps @ 135 lb, RPE 8'.

    An explicit description replaces the generated text.
    """
    if "description" in exercise:
        return exercise["description"]
    if "reps" in exercise:
        count = exercise["reps"]
        amount = f"{count} rep{'' if count == 1 else 's'}"
    elif "manual" in exercise:
        amount = "Until done"
    else:
        amount = format_measure(exercise.get("duration") or exercise["distance"])
    effort = []
    if "load" in exercise:
        effort.append(format_measure(exercise["load"]))
    if "rpe" in exercise:
        effort.append(format_rpe(exercise["rpe"]))
    return f"{amount} @ {', '.join(effort)}" if effort else amount


def _swim_step_label(step: Dict) -> str | None:
    """Swim steps are cue cards, so the description is the whole content."""
    if "description" in step:
        return step["description"]
    measure = step.get("distance") or step.get("duration")
    return format_measure(measure) if measure else None


def extract_step_lines(workout: Dict) -> list:
    """Extract per-step display lines for a workout.

    Returns a flat list where each item is either:
    - str: a step line
    - tuple: (repeat_count, [nested lines])

    Rest steps are excluded (only relevant to the watch). Sports with no
    per-step display (run, bike, track, race) return an empty list. Their
    content lives in the workout description.
    """
    if workout["type"] == "strength":
        return _strength_lines(workout)
    if workout["type"] != "swim":
        return []

    def lines(steps):
        for step in steps:
            if "repeat" in step:
                nested = list(lines(step["steps"]))
                if nested:
                    yield (step["repeat"], nested)
            elif step["type"] != "rest":
                label = _swim_step_label(step)
                if label:
                    yield label

    return list(lines(workout.get("steps", [])))


def _strength_lines(workout):
    def label(exercise):
        return f"{exercise_name(exercise['exercise'])} — {exercise_cue(exercise)}"

    lines = []
    for block in workout.get("exercises", []):
        labels = [label(e) for e in block.get("superset", [block])]
        if block["sets"] == 1:
            lines.extend(labels)
        else:
            lines.append((block["sets"], labels))
    return lines


def strength_exercise_names(workout: Dict) -> list[str]:
    """List the distinct exercises in a strength workout, in order.

    A printed plan doesn't need every set spelled out. What's useful at a
    glance is which lifts the session covers. The sets and reps live in the
    workout description.
    """
    names = [exercise_name(e["exercise"]) for e, _ in iter_exercises(workout)]
    return list(dict.fromkeys(names))


def load_plan(plan_file: str) -> Dict:
    """Load and return plan data from YAML file."""
    import yaml

    with open(plan_file) as f:
        return yaml.safe_load(f)

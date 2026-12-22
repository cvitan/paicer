"""Read-only projections of validated plans."""

from .plan_utils import calculate_workout_date


def select_workouts(data, week_number, day=None):
    """Keep every session in the selected slot, in plan order."""
    plan = data["plan"]
    for phase in data["phases"]:
        for week in phase["weeks"]:
            if week["week"] != week_number:
                continue
            days = phase.get(
                "training_days", plan.get("training_days", list(range(1, 8)))
            )
            workouts = []
            for workout in week["workouts"]:
                slot = workout["day"]
                if day is not None and slot != day:
                    continue
                date = None
                if slot <= len(days):
                    date = calculate_workout_date(
                        plan["start_date"], week_number, slot, days
                    )
                workouts.append(
                    {
                        **workout,
                        "date": date,
                        "type": workout.get("type", "run"),
                        "optional": workout.get("optional", False),
                        "skip_garmin": workout.get("skip_garmin", False),
                    }
                )
            if not workouts:
                return None
            return {
                "plan": plan["name"],
                "phase": phase["phase"],
                "phase_name": phase["name"],
                "week": week_number,
                "description": week["description"],
                "training_days": days,
                "workouts": workouts,
            }
    return None

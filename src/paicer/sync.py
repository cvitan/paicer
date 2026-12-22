import json
import os
import re
from .plan_utils import calculate_workout_date, iter_exercises, syncs_to_garmin
from .validation import require_plan


def parse_filter(filter_str: str) -> tuple[int | None, int | None, int | None]:
    """Parse filter like 'p1', 'w7', 'w7d2', or 'all'."""
    if filter_str.lower() == "all":
        return None, None, None

    match = re.match(r"[pP](\d+)$", filter_str)
    if match:
        return int(match.group(1)), None, None

    match = re.match(r"[wW](\d+)(?:[dD](\d+))?$", filter_str)
    if match:
        week = int(match.group(1))
        day = int(match.group(2)) if match.group(2) else None
        return None, week, day

    raise ValueError(
        f"Invalid filter: {filter_str}. Use 'p1', 'w7', 'w7d2', or 'all'"
    )


def _get_integration(name: str):
    if name == "garmin":
        from .integrations.garmin import GarminIntegration
        return GarminIntegration()
    raise ValueError(f"Integration '{name}' not found")


def run_sync(plan_file: str, filter_str: str, no_schedule: bool = False, *, dry_run: bool = False) -> None:
    """Sync workouts from plan to the configured integration."""
    filter_phase, filter_week, filter_day = parse_filter(filter_str)

    data = require_plan(plan_file)
    start_date = data["plan"]["start_date"]
    global_training_days = data["plan"]["training_days"]

    integration_name = os.getenv("WORKOUT_INTEGRATION", "garmin").lower()
    integration = _get_integration(integration_name)
    prepared = {}
    weighted = []

    uploaded_dates = []
    uploaded_names = []
    skipped_workouts = []

    for phase in data["phases"]:
        phase_num = phase["phase"]
        if filter_phase is not None and phase_num != filter_phase:
            continue

        phase_training_days = phase.get("training_days", global_training_days)

        for week_data in phase["weeks"]:
            week_num = week_data["week"]
            if filter_week is not None and week_num != filter_week:
                continue

            for workout in week_data["workouts"]:
                day_num = workout["day"]
                if filter_day is not None and day_num != filter_day:
                    continue

                if not syncs_to_garmin(workout):
                    skipped_workouts.append(workout)
                    continue

                garmin_name = f"W{week_num}: {workout['name']}"
                is_optional = workout.get("optional", False)

                workout_date = None
                if not is_optional or day_num <= len(phase_training_days):
                    workout_date = calculate_workout_date(
                        start_date, week_num, day_num, phase_training_days
                    )

                if garmin_name in prepared:
                    print(f"Error: Duplicate Garmin workout name: {garmin_name}")
                    raise SystemExit(1)
                try:
                    session = {**workout, "name": garmin_name}
                    payload = integration.build_workout(session)
                    json.dumps(payload, allow_nan=False)
                except Exception as e:
                    print(f"Error building {garmin_name}: {e}")
                    raise SystemExit(1) from e
                schedule_date = None if no_schedule or is_optional else workout_date
                prepared[garmin_name] = (payload, schedule_date)
                if any("load" in exercise for exercise, _ in iter_exercises(session)):
                    weighted.append(session)

    if not prepared:
        if skipped_workouts:
            for w in skipped_workouts:
                print(f"Skipped: {w['name']} (no structured steps, or Garmin sync is off)")
            return
        print("Error: No workouts found matching filter")
        raise SystemExit(1)

    if dry_run:
        print("Offline preview. Sync replaces existing workouts with matching names.")
        for name, (_, date) in prepared.items():
            action = f"schedule for {date}" if date else "library only"
            print(f"Upload {name} ({action})")
        for workout in skipped_workouts:
            print(f"Skipped: {workout['name']}")
        return

    try:
        integration.authenticate()
        if weighted:
            # Rebuild in the unit the account displays, which only it knows.
            integration.read_account_units()
            for session in weighted:
                name = session["name"]
                prepared[name] = (integration.build_workout(session), prepared[name][1])
        existing = integration.existing_workouts(prepared)
    except Exception as exc:
        raise SystemExit(f"Error before upload: {exc}") from exc
    for garmin_name, (workout_json, workout_date) in prepared.items():
        # A single day can hold more than one session — a run and a
        # lift, say — so name each one. Wider scopes print a header
        # once and report a count at the end instead.
        if filter_day:
            print(f"Syncing {garmin_name}")
        elif len(uploaded_names) == 0:
            if filter_week:
                print(f"Syncing Week {filter_week}")
            elif filter_phase:
                print(f"Syncing Phase {filter_phase}")
            else:
                print("Syncing all workouts...")

        previous = existing.get(garmin_name)
        workout_id = None
        stage = "upload"
        try:
            workout_id = integration.upload_workout(workout_json)
            if workout_date:
                stage = "schedule"
                integration.schedule_workout(workout_id, workout_date)
            if previous and previous != workout_id:
                stage = "remove previous workout"
                integration.delete_by_id(previous)
        except Exception as exc:
            # Never auto-delete on an uncertain network result.
            raise SystemExit(
                f"Failed to {stage} {garmin_name}: {exc}. "
                f"Completed: {len(uploaded_names)}. Check Garmin before retrying "
                f"(previous ID: {previous or 'none'}, upload ID: {workout_id or 'unknown'})."
            ) from exc

        if workout_date:
            uploaded_dates.append(workout_date)
        uploaded_names.append(garmin_name)

    count = len(uploaded_names)
    plural = f"{count} workouts " if count > 1 else ""
    if not no_schedule and len(uploaded_dates) < count:
        print(f"✓ Uploaded {count} workouts to Garmin Connect. Scheduled: {len(uploaded_dates)}. Library only: {count - len(uploaded_dates)}.")
    elif no_schedule:
        if filter_day:
            print(f"✓ Uploaded {plural}to Garmin Connect")
        else:
            print(f"✓ Uploaded {count} workout{'s' if count > 1 else ''} to Garmin Connect")
    else:
        if filter_day and uploaded_dates:
            print(
                f"✓ Synced {plural}to Garmin Connect and scheduled for "
                f"{uploaded_dates[0]}"
            )
        elif filter_day:
            print(f"✓ Uploaded {plural}to Garmin Connect")
        elif filter_week or filter_phase:
            print(f"✓ Synced {count} workout{'s' if count > 1 else ''} to Garmin Connect")
        else:
            print("✓ Synced to Garmin Connect")

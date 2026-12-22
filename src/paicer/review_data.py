"""Normalize Garmin data and reconcile planned sessions for paicer review."""

import sys
from datetime import datetime, timedelta

from .integrations.garmin_exercises import paicer_exercise
from .plan_utils import first_monday_on_or_after, syncs_to_garmin


def default_review_week(plan_data, today=None):
    """Select the default week and an optional explanation for stderr."""
    today = today or datetime.now()
    first_monday = first_monday_on_or_after(plan_data["plan"]["start_date"])
    elapsed = (today - first_monday).days
    if elapsed < 0:
        raise ValueError(f"The plan starts on {first_monday.date()}. No training week has started.")
    last_week = plan_data["phases"][-1]["weeks"][-1]["week"]
    if elapsed >= last_week * 7:
        return last_week, f"The plan has ended. Reviewing its final week (week {last_week})."
    # Keep the Sunday review convention and the first-week fallback.
    return max(1, (elapsed + 1) // 7), None


def get_week_dates(start_date, week_num):
    """Get Monday-Sunday date range for a week, padded +/- 2 days."""
    first_monday = first_monday_on_or_after(start_date)

    week_start = first_monday + timedelta(weeks=(week_num - 1))
    week_end = week_start + timedelta(days=6)

    # Pad range to catch workouts done on different days
    search_start = week_start - timedelta(days=2)
    search_end = week_end + timedelta(days=2)

    return week_start, week_end, search_start, search_end


def get_planned_workouts(plan_data, week_num):
    """Extract planned workouts for a given week."""
    workouts = []
    for phase in plan_data["phases"]:
        for week in phase["weeks"]:
            if week["week"] == week_num:
                for w in week["workouts"]:
                    workouts.append(
                        {
                            "id": w["id"],
                            "day": w["day"],
                            "name": w["name"],
                            "type": w["type"],
                            "description": w["description"],
                            "garmin_sync": syncs_to_garmin(w),
                        }
                    )
    return workouts


def get_activity_intervals(garmin, activity_id):
    """Pull structured workout intervals for an activity.

    Uses typed splits which match the Garmin Connect "Intervals" tab.
    Only includes INTERVAL_* types (warmup, active, recovery, cooldown),
    filtering out RWD_* noise (walk/run/stand detection).
    """
    try:
        data = garmin.client.get_activity_typed_splits(activity_id)
    except Exception as e:
        print(
            f"Warning: failed to fetch intervals for activity {activity_id}: {e}",
            file=sys.stderr,
        )
        return None

    if not isinstance(data, dict) or not isinstance(data.get("splits"), list):
        return None
    intervals = []
    for split in data["splits"]:
        if not isinstance(split, dict) or not isinstance(split.get("type"), str):
            continue
        split_type = split.get("type", "")
        if not split_type.startswith("INTERVAL_"):
            continue

        speed = split.get("averageSpeed")
        pace = (
            round(1000 / speed, 1)
            if type(speed) in (int, float) and speed > 0
            else None
        )
        intervals.append(
            {
                "type": split_type,
                "distance": split.get("distance"),
                "duration": split.get("duration"),
                "paceSecPerKm": pace,
                "averageHR": split.get("averageHR"),
                "maxHR": split.get("maxHR"),
                "averagePower": split.get("averagePower"),
            }
        )
    return intervals


GRAMS_PER = {"metric": 1000.0, "imperial": 453.59237}


def _best_exercise(raw):
    """Pick the most confident exercise guess from a set's candidates.

    Garmin returns an `exercises` array per set — in the one real response
    captured, three identical candidates for every working set. Only a
    fumbled warmup block had differing confidences, and its highest was
    already first. Nothing documents that the array is sorted, so pick by
    probability rather than trusting order.
    """
    candidates = [e for e in (raw.get("exercises") or []) if isinstance(e, dict)]
    if not candidates:
        return {}
    return max(candidates, key=lambda e: e.get("probability") or 0.0)


def normalize_exercise_sets(data, units="metric"):
    """Normalize a Garmin exerciseSets response into per-set records.

    Verified against a real response (2026-08-18). Garmin returns one
    entry per set, interleaved with REST entries, plus UNKNOWN blocks for
    warmup and any trailing unclassified time. Weight is in grams —
    22687 g round-trips to exactly 50.0 lb.

    Rest entries and unidentifiable blocks are dropped; they carry no
    training content and only add noise to a review. `wktStepIndex` is
    kept because it links a logged set back to the step in the planned
    workout, which is what makes planned-vs-actual matching possible.
    """
    if isinstance(data, dict):
        raw_sets = data.get("exerciseSets") or []
    elif isinstance(data, list):
        raw_sets = data
    else:
        return []

    # An unrecognised units value falls back to metric, so the label has
    # to key off the same decision — otherwise a bad config would report
    # kilograms labelled "lb".
    imperial = units == "imperial"
    divisor = GRAMS_PER["imperial"] if imperial else GRAMS_PER["metric"]
    label = "lb" if imperial else "kg"
    result = []

    for raw in raw_sets:
        if not isinstance(raw, dict):
            continue
        if (raw.get("setType") or "").upper() == "REST":
            continue

        best = _best_exercise(raw)
        name = best.get("name")
        category = best.get("category")
        # Warmup and trailing blocks come back as UNKNOWN with a null name.
        if not name or category == "UNKNOWN":
            continue

        # 0.0 means "no weight recorded", not "zero kilograms".
        weight_grams = raw.get("weight")
        weight = None
        if isinstance(weight_grams, (int, float)) and weight_grams:
            weight = round(weight_grams / divisor, 1)

        result.append(
            {
                "exercise": paicer_exercise(category, name),
                "category": category,
                "exerciseName": name,
                "reps": raw.get("repetitionCount"),
                "weight": weight,
                "weightUnit": label,
                "duration": raw.get("duration"),
                "confidence": best.get("probability"),
                "wktStepIndex": raw.get("wktStepIndex"),
            }
        )

    return result


def get_activity_exercise_sets(garmin, activity_id, units="metric"):
    """Pull per-exercise sets for a strength activity.

    Returns [] for no set data and None for a failed call —
    strength activities recorded without exercise detection are normal.
    """
    try:
        data = garmin.client.get_activity_exercise_sets(activity_id)
    except Exception as e:
        print(
            f"Warning: failed to fetch exercise sets for activity {activity_id}: {e}",
            file=sys.stderr,
        )
        return None

    if not isinstance(data, list) and not (
        isinstance(data, dict) and isinstance(data.get("exerciseSets"), list)
    ):
        return None
    return normalize_exercise_sets(data, units)


def extract_training_status(status):
    """Extract key training metrics from Garmin training status.

    Garmin's API returns explicit `null` for missing sections (not absent
    keys), so each level needs an `or {}` fallback rather than a default
    in the .get() call.
    """
    result = {}
    if not status:
        return result

    # VO2max
    vo2 = (status.get("mostRecentVO2Max") or {}).get("generic") or {}
    if vo2:
        result["vo2Max"] = vo2.get("vo2MaxPreciseValue")

    # Load balance (aerobic low/high, anaerobic vs targets)
    balance = status.get("mostRecentTrainingLoadBalance") or {}
    balance_map = balance.get("metricsTrainingLoadBalanceDTOMap") or {}
    for device_data in balance_map.values():
        if device_data.get("primaryTrainingDevice"):
            result["loadBalance"] = {
                "aerobicLow": device_data.get(
                    "monthlyLoadAerobicLow",
                ),
                "aerobicLowTarget": [
                    device_data.get("monthlyLoadAerobicLowTargetMin"),
                    device_data.get("monthlyLoadAerobicLowTargetMax"),
                ],
                "aerobicHigh": device_data.get(
                    "monthlyLoadAerobicHigh",
                ),
                "aerobicHighTarget": [
                    device_data.get("monthlyLoadAerobicHighTargetMin"),
                    device_data.get("monthlyLoadAerobicHighTargetMax"),
                ],
                "anaerobic": device_data.get(
                    "monthlyLoadAnaerobic",
                ),
                "anaerobicTarget": [
                    device_data.get("monthlyLoadAnaerobicTargetMin"),
                    device_data.get("monthlyLoadAnaerobicTargetMax"),
                ],
                "feedback": device_data.get(
                    "trainingBalanceFeedbackPhrase",
                ),
            }
            break

    # Acute training load and acute-to-chronic ratio
    ts = status.get("mostRecentTrainingStatus") or {}
    ts_map = ts.get("latestTrainingStatusData") or {}
    for device_data in ts_map.values():
        if device_data.get("primaryTrainingDevice"):
            acute = device_data.get("acuteTrainingLoadDTO") or {}
            result["trainingStatus"] = {
                "status": device_data.get(
                    "trainingStatusFeedbackPhrase",
                ),
                "fitnessTrend": device_data.get("fitnessTrend"),
                "acuteLoad": acute.get("dailyTrainingLoadAcute"),
                "chronicLoad": acute.get(
                    "dailyTrainingLoadChronic",
                ),
                "acuteChronicRatio": acute.get(
                    "dailyAcuteChronicWorkloadRatio",
                ),
                "acwrStatus": acute.get("acwrStatus"),
                "optimalRange": [
                    acute.get("minTrainingLoadChronic"),
                    acute.get("maxTrainingLoadChronic"),
                ],
            }
            break

    return result


def activity_matches(sport, kind):
    families = {
        "run": {
            "running",
            "street_running",
            "trail_running",
            "treadmill_running",
            "indoor_running",
            "track_running",
            "ultra_run",
        },
        "bike": {
            "cycling",
            "road_biking",
            "indoor_cycling",
            "virtual_ride",
            "mountain_biking",
            "gravel_cycling",
        },
        "swim": {"swimming", "lap_swimming", "open_water_swimming"},
        "strength": {"strength_training"},
        "multisport": {"multi_sport", "multisport", "triathlon"},
    }
    if isinstance(kind, dict):
        kind = kind.get("typeKey")
    return isinstance(kind, str) and kind in families.get(
        "run" if sport == "track" else sport, set()
    )


def match_sessions(week, planned, activities, day=None):
    """Never choose silently between multiple activities or prescriptions."""
    from collections import Counter

    def syncable(workout):
        return (
            workout["garmin_sync"]
            and workout["name"].strip().casefold() != "rest"
        )

    counts = Counter(w["name"] for w in planned if syncable(w))
    sessions = []
    for workout in planned:
        if day is not None and workout["day"] != day:
            continue
        name = workout["name"]
        candidates = [
            a
            for a in activities
            if a.get("activityName") == f"W{week}: {name}"
            and activity_matches(workout["type"], a.get("activityType"))
        ]
        if not syncable(workout):
            status = "not_synced"
            candidates = []
        elif counts[name] > 1 or len(candidates) > 1:
            status = "ambiguous"
        elif candidates:
            status = "matched"
        else:
            status = "unmatched"
        sessions.append(
            {
                "planned": workout,
                "status": status,
                "activity": candidates[0] if status == "matched" else None,
                "candidateIds": [a.get("activityId") for a in candidates],
            }
        )
    return sessions


def build_review(plan_data, week_num, day_num):
    from .integrations.garmin import GarminIntegration

    start_date = plan_data["plan"]["start_date"]
    week_start, week_end, search_start, search_end = get_week_dates(
        start_date, week_num
    )
    planned = get_planned_workouts(plan_data, week_num)
    if not planned or (
        day_num is not None and not any(w["day"] == day_num for w in planned)
    ):
        raise ValueError("No workouts in the selected week or training slot.")

    try:
        garmin = GarminIntegration()
        garmin.authenticate()
        activities = garmin.client.get_activities_by_date(
            search_start.strftime("%Y-%m-%d"),
            search_end.strftime("%Y-%m-%d"),
        )
    except Exception as e:
        raise ValueError(f"Failed to fetch Garmin data: {e}") from e

    units = plan_data["plan"]["units"]
    activity_data = []
    if not isinstance(activities, list):
        raise ValueError(
            "Garmin returned no activity list. Retry before drawing conclusions."
        )
    for a in activities:
        if not isinstance(a, dict):
            continue
        activity_id = a.get("activityId")
        activity_type = a.get("activityType")
        if isinstance(activity_type, dict):
            activity_type = activity_type.get("typeKey")
        if not isinstance(activity_type, str):
            activity_type = "unknown"
        entry = {
            "activityId": activity_id,
            "activityName": a.get("activityName"),
            "activityType": activity_type,
            "startTimeLocal": a.get("startTimeLocal"),
            "distance": a.get("distance"),
            "duration": a.get("duration"),
            "averageSpeed": a.get("averageSpeed"),
            "averageHR": a.get("averageHR"),
            "maxHR": a.get("maxHR"),
            "averagePower": a.get("averagePower"),
            "maxPower": a.get("maxPower"),
            "elevationGain": a.get("elevationGain"),
            "elevationLoss": a.get("elevationLoss"),
            "aerobicTrainingEffect": a.get("aerobicTrainingEffect"),
            "hrTimeInZones": {
                f"zone{i}": a.get(f"hrTimeInZone_{i}")
                for i in range(1, 6)
                if a.get(f"hrTimeInZone_{i}") is not None
            },
        }
        strength = activity_type == "strength_training"
        field = "exerciseSets" if strength else "intervals"
        details = None
        if activity_id:
            details = (
                get_activity_exercise_sets(garmin, activity_id, units)
                if strength
                else get_activity_intervals(garmin, activity_id)
            )
        entry[field] = details or []
        entry[field + "Status"] = (
            "unavailable"
            if not activity_id
            else "fetch_failed"
            if details is None
            else "available"
            if details
            else "not_recorded"
        )
        activity_data.append(entry)

    training_status = {}
    try:
        status = garmin.client.get_training_status(week_end.strftime("%Y-%m-%d"))
        training_status = extract_training_status(status)
    except Exception as e:
        print(f"Warning: failed to fetch training status: {e}", file=sys.stderr)

    output = {
        "week": week_num,
        "week_dates": {
            "start": week_start.strftime("%Y-%m-%d"),
            "end": week_end.strftime("%Y-%m-%d"),
        },
        "planned": planned,
        "activities": activity_data,
        "trainingStatus": training_status,
    }

    sessions = match_sessions(week_num, planned, activity_data, day_num)
    if day_num is not None:
        output = {"week": week_num, "day": day_num}
        if len(sessions) == 1:
            # Keep legacy single-session fields for existing clients.
            output.update(
                planned=sessions[0]["planned"], activity=sessions[0]["activity"]
            )
        output["sessions"] = sessions
    else:
        output["matches"] = [
            {
                "id": s["planned"]["id"],
                "day": s["planned"]["day"],
                "name": s["planned"]["name"],
                "status": s["status"],
                "candidateIds": s["candidateIds"],
            }
            for s in sessions
        ]

    return output

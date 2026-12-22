"""Garmin Connect integration."""

from itertools import count
from tempfile import TemporaryDirectory
from garminconnect import Garmin as GarminAPI, GarminConnectAuthenticationError
from .base import WorkoutIntegration
from .garmin_exercises import garmin_exercise
from ..config import _config_path, get_swim_tracking
from ..plan_utils import exercise_cue, format_rpe
from ..units import (
    KILOGRAMS,
    speed_from_pace,
    to_kilograms,
    to_meters,
    to_meters_per_second,
    to_seconds,
)


SPORT_TYPES = {
    "run": {"sportTypeId": 1, "sportTypeKey": "running", "displayOrder": 1},
    "track": {"sportTypeId": 1, "sportTypeKey": "running", "displayOrder": 1},
    "bike": {"sportTypeId": 2, "sportTypeKey": "cycling", "displayOrder": 2},
    "swim": {"sportTypeId": 4, "sportTypeKey": "swimming", "displayOrder": 3},
    "strength": {
        "sportTypeId": 5,
        "sportTypeKey": "strength_training",
        "displayOrder": 5,
    },
    "multisport": {
        "sportTypeId": 10,
        "sportTypeKey": "multi_sport",
        "displayOrder": 4,
    },
}

# Connect writes this exact dict on every strength step — verified against
# two user-authored workouts, one created while the Garmin account was set
# to statute_us and one while it was set to metric. Garmin has never been
# observed emitting a kilogram unit, so it is a constant.
#
# It is also required: uploading a step without weightUnit makes Garmin
# silently drop weightValue. Despite the name, it does not determine how
# the weight is displayed — the account's measurement system does that.
WEIGHT_UNIT = {"unitId": 9, "unitKey": "pound", "factor": 453.59237}

# Connect shows a distance in the unit sent with it, not the account's own.
# Values come from workouts exported from Connect. The factor is centimetres.
DISTANCE_UNITS = {
    "m": {"unitId": 1, "unitKey": "meter", "factor": 100.0},
    "km": {"unitId": 2, "unitKey": "kilometer", "factor": 100000.0},
    "mi": {"unitId": 4, "unitKey": "mile", "factor": 160934.4},
    "yd": {"unitId": 230, "unitKey": "yard", "factor": 91.44},
}

# Garmin's measurementSystem setting. statute_uk is left out because nobody
# has checked which weight unit Connect shows for it.
ACCOUNT_WEIGHT_UNITS = {"metric": "kg", "statute_us": "lb"}

STROKE_TYPES = {
    "free": {"strokeTypeId": 6, "strokeTypeKey": "free", "displayOrder": 6},
    "any": {"strokeTypeId": 1, "strokeTypeKey": "any_stroke", "displayOrder": 1},
    "none": {"strokeTypeId": 0, "displayOrder": 0},
}

DRILL_TYPES = {
    "kick": {"drillTypeId": 1, "drillTypeKey": "kick"},
    "pull": {"drillTypeId": 2, "drillTypeKey": "pull"},
    "drill": {"drillTypeId": 3, "drillTypeKey": "drill"},
}

# Garmin API constants (actual values, library constants are wrong!)
STEP_TYPES = {
    "warmup": 1,
    "cooldown": 2,
    "work": 3,
    "recovery": 4,
    "rest": 5,
    "repeat": 6,
}

CONDITION_TYPES = {
    "lap.button": 1,
    "time": 2,
    "distance": 3,
    "reps": 10,
}

TARGET_TYPES = {
    "none": 1,
    "power": 2,
    "cadence": 3,
    "hr_zone": 4,
    "speed": 5,
    "pace": 6,
}


class GarminIntegration(WorkoutIntegration):
    """Garmin Connect workout integration."""

    def __init__(self):
        self.client = None
        self.tokenstore = str(_config_path().parent / "garmin-session")
        self.swim_tracking = get_swim_tracking()
        # Only matters for exercises with a load. Sync reads the real one
        # from the account. Until then this is good enough to check a plan.
        self.weight_unit = "kg"

    def build_workout(self, workout: dict) -> dict:
        """Build Garmin workout JSON from a plan workout."""
        sport = workout["type"]
        if sport == "multisport":
            return self._build_multisport(workout)
        if sport == "strength":
            steps = self._strength_steps(workout["exercises"])
        else:
            steps = self._convert_steps(workout["steps"], sport)
        return self._workout(workout, SPORT_TYPES[sport], [(SPORT_TYPES[sport], steps)])

    @staticmethod
    def _workout(workout, sport_type, segments):
        return {
            "workoutName": workout["name"],
            "description": workout["description"],
            "sportType": sport_type,
            "workoutSegments": [
                {"segmentOrder": i, "sportType": sport, "workoutSteps": steps}
                for i, (sport, steps) in enumerate(segments, 1)
            ],
        }

    def _build_multisport(self, workout: dict) -> dict:
        segments = []
        offset = 0
        for leg in workout["legs"]:
            steps = self._convert_steps(leg["steps"], leg["sport"], offset)
            offset += len(steps)
            segments.append((SPORT_TYPES[leg["sport"]], steps))
        return {
            **self._workout(workout, SPORT_TYPES["multisport"], segments),
            "isSessionTransitionEnabled": True,
        }

    def _convert_steps(self, steps, sport, offset=0):
        groups = count(1)

        def convert(items, group=None, start=1):
            for order, step in enumerate(items, start):
                if "repeat" in step:
                    child = next(groups)
                    yield self._repeat(
                        order, child, step["repeat"], list(convert(step["steps"], child))
                    )
                else:
                    yield self._endurance_step(step, sport, order, group)

        return list(convert(steps, start=offset + 1))

    @staticmethod
    def _repeat(order, child, times, steps):
        return {
            "type": "RepeatGroupDTO",
            "stepOrder": order,
            "stepType": {"stepTypeId": STEP_TYPES["repeat"]},
            "childStepId": child,
            "numberOfIterations": times,
            "workoutSteps": steps,
            "smartRepeat": False,
        }

    @staticmethod
    def _step(kind, order, group, *, reps=None, duration=None, distance=None):
        """Build the fields every executable step shares."""
        if reps:
            condition, value = "reps", reps
        elif duration:
            condition, value = "time", round(to_seconds(duration), 2)
        elif distance:
            condition, value = "distance", round(to_meters(distance), 3)
        else:
            condition, value = "lap.button", None
        step = {
            "type": "ExecutableStepDTO",
            "stepOrder": order,
            "stepType": {"stepTypeId": STEP_TYPES[kind]},
            "endCondition": {"conditionTypeId": CONDITION_TYPES[condition]},
            "targetType": {"workoutTargetTypeId": TARGET_TYPES["none"]},
            "strokeType": STROKE_TYPES["none"],
            "equipmentType": {"equipmentTypeId": 0, "displayOrder": 0},
        }
        if value is not None:
            step["endConditionValue"] = value
        if group is not None:
            step["childStepId"] = group
        if condition == "distance":
            step["preferredEndConditionUnit"] = DISTANCE_UNITS[distance["unit"]]
        return step

    def _endurance_step(self, step, sport, order, group):
        result = self._step(
            step["type"],
            order,
            group,
            duration=step.get("duration"),
            distance=step.get("distance"),
        )
        if "description" in step:
            result["description"] = step["description"]
        elif "rpe" in step:
            result["description"] = format_rpe(step["rpe"])
        if sport == "swim":
            # Garmin pool workouts carry no intensity target.
            result["targetType"] = None
            if self.swim_tracking == "drill":
                result["drillType"] = DRILL_TYPES["drill"]
        elif "target" in step:
            result.update(self._target(step["target"]))
        return result

    @staticmethod
    def _target(target):
        kind = target["type"]
        result = {"targetType": {"workoutTargetTypeId": TARGET_TYPES[kind]}}
        if kind == "hr_zone":
            return {**result, "zoneNumber": target["zone"]}
        low, high = target["min"], target["max"]
        # Garmin stores pace as metres per second with the faster bound
        # first, which is the smaller number of seconds in the plan.
        if kind == "pace":
            low, high = (speed_from_pace(v, target["unit"]) for v in (low, high))
        elif kind == "speed":
            low, high = (to_meters_per_second(v, target["unit"]) for v in (low, high))
        return {
            **result,
            "targetValueOne": round(low, 4),
            "targetValueTwo": round(high, 4),
        }

    def _strength_steps(self, blocks):
        """Turn sets into repeat groups. A single set needs no group."""
        steps = []
        groups = count(1)
        for block in blocks:
            exercises = block.get("superset", [block])
            if block["sets"] == 1:
                steps += self._exercise_steps(exercises, None, len(steps) + 1)
            else:
                group = next(groups)
                inner = self._exercise_steps(exercises, group, 1)
                steps.append(self._repeat(len(steps) + 1, group, block["sets"], inner))
        return steps

    def _exercise_steps(self, exercises, group, start):
        steps = []
        for exercise in exercises:
            category, name = garmin_exercise(exercise["exercise"])
            work = self._step(
                "work",
                start + len(steps),
                group,
                reps=exercise.get("reps"),
                duration=exercise.get("duration"),
                distance=exercise.get("distance"),
            )
            work.update(
                category=category,
                exerciseName=name,
                description=exercise_cue(exercise),
                weightUnit=WEIGHT_UNIT,
                weightValue=self._weight(exercise.get("load")),
            )
            steps.append(work)
            if "rest" in exercise:
                until_ready = "manual" in exercise["rest"]
                rest = self._step(
                    "rest",
                    start + len(steps),
                    group,
                    duration=None if until_ready else exercise["rest"],
                )
                # Connect emits null, not no.target, on strength rest steps,
                # and keeps weightUnit on them. Verified by round-tripping an
                # uploaded workout, 2026-08-18.
                rest.update(targetType=None, weightUnit=WEIGHT_UNIT, weightValue=None)
                steps.append(rest)
        return steps

    def _weight(self, load):
        """Convert a load to the unit the Garmin account displays.

        Garmin shows weightValue verbatim in the account's own unit. Sending
        27215.54 renders as "27,215.5 kg", not "60 lb". Confirmed on-screen
        2026-08-18. Logged sets differ and really are in grams.
        """
        if load is None or load["unit"] == self.weight_unit:
            return load and load["value"]
        return round(to_kilograms(load) / KILOGRAMS[self.weight_unit], 1)

    def login(self, email, password, prompt_mfa):
        """Authenticate afresh. Replace the cached session only after success."""
        client = GarminAPI(email, password, prompt_mfa=prompt_mfa)
        # A fresh, explicit store prevents existing sessions or GARMINTOKENS
        # from silently selecting another account instead of testing credentials.
        with TemporaryDirectory() as empty_store:
            client.login(tokenstore=empty_store)
            client.client.dump(self.tokenstore)

    def authenticate(self):
        """Only paicer login may request credentials."""
        client = GarminAPI()
        try:
            client.login(tokenstore=self.tokenstore)
        except GarminConnectAuthenticationError as exc:
            raise RuntimeError("Run paicer login in your terminal to sign in to Garmin.") from exc
        self.client = client

    def read_account_units(self):
        """Learn which weight unit the athlete's Garmin account displays.

        Asks Garmin every time, because the athlete can change it in Connect.
        """
        settings = self.client.get_userprofile_settings() or {}
        system = settings.get("measurementSystem")
        if system not in ACCOUNT_WEIGHT_UNITS:
            raise ValueError(
                f"Cannot tell which weight unit your Garmin account uses (got {system!r})."
            )
        self.weight_unit = ACCOUNT_WEIGHT_UNITS[system]

    def upload_workout(self, workout_data: dict) -> str:
        """Upload workout to Garmin Connect."""
        result = self.client.upload_workout(workout_data)
        return self._workout_id(result)

    def schedule_workout(self, workout_id: str, date: str):
        """Schedule workout to Garmin calendar."""
        self.client.schedule_workout(workout_id, date)

    @staticmethod
    def _workout_id(row):
        value = str(row.get("workoutId"))
        if not value.isascii() or not value.isdecimal() or int(value) < 1:
            raise ValueError("Missing or invalid Garmin workout ID")
        return value

    def existing_workouts(self, names):
        """Snapshot exact matches before any remote writes."""
        matches = {}
        seen = set()
        while True:
            # Garmin treats both 0 and 1 as the first row. Advancing by
            # the number actually returned also handles capped page sizes.
            rows = self.client.get_workouts(start=len(seen) + 1, limit=100)
            if not isinstance(rows, list):
                raise ValueError("Unexpected Garmin workout list")
            for row in rows:
                workout_id = self._workout_id(row)
                if workout_id in seen:
                    raise ValueError("Garmin returned overlapping pages. Retry sync.")
                seen.add(workout_id)
                name = row.get("workoutName")
                if name in names:
                    matches.setdefault(name, []).append(workout_id)
            if not rows:
                break
        for name, ids in matches.items():
            if len(ids) > 1:
                raise ValueError(f"Multiple Garmin workouts named {name} (IDs: {', '.join(ids)}). "
                                 "Check the calendar and resolve duplicates before syncing.")
        return {name: ids[0] for name, ids in matches.items()}

    def delete_by_id(self, workout_id):
        self.client.delete_workout(workout_id)

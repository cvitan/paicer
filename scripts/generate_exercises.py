#!/usr/bin/env python3
"""Regenerate Paicer's exercise catalog and its Garmin mapping.

Garmin Connect does not expose its exercise catalog to authenticated API
clients — every candidate endpoint returns 404 or 410. The canonical source
is the FIT SDK profile, which defines an `exercise_category` enum plus one
`<category>_exercise_name` enum per category. Connect's uppercase
`category` / `exerciseName` strings are those enum values uppercased.

Two files come out. `exercises.json` is Paicer's own catalog, with a stable
id, name and category per exercise. `garmin-exercises.json` maps each id to
Garmin's category and name, and only the Garmin adapter reads it.

Garmin files some names under several categories. PRIMARY picks which one
gets the plain id, or None when every variant depends on its equipment. The
others are prefixed with their category, for example
`suspension_plank`. Plans store these ids, so never change an existing one.

Run this when Garmin ships new exercises:

    uv run python scripts/generate_exercises.py

`garmin-fit-sdk` is a dev-only dependency; paicer does not import it at
runtime.
"""

import json
from collections import defaultdict
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent / "src/paicer/data"

PRIMARY = {
    "ARM_CIRCLES": "WARM_UP",
    "BEAR_CRAWL": "PLANK",
    "BICYCLE_CRUNCH": "CRUNCH",
    "BIKE": "BIKE",
    "CHEST_PRESS": None,
    "CLEAN": "OLYMPIC_LIFT",
    "CLEAN_AND_PRESS": "OLYMPIC_LIFT",
    "CRUNCH": "CRUNCH",
    "CURL": None,
    "ELLIPTICAL": "ELLIPTICAL",
    "FACE_PULL": "ROW",
    "FRONT_RAISE": "LATERAL_RAISE",
    "GLUTE_BRIDGE": None,
    "HAMSTRING_CURL": None,
    "HIP_CIRCLES": "WARM_UP",
    "INVERTED_ROW": "ROW",
    "JUMPING_JACKS": "CARDIO",
    "LUNGE": "LUNGE",
    "MOUNTAIN_CLIMBER": "PLANK",
    "PLANK": "PLANK",
    "PULL_UP": "PULL_UP",
    "PUSH_UP": "PUSH_UP",
    "REVERSE_CRUNCH": "CRUNCH",
    "ROW": "ROW",
    "RUSSIAN_TWIST": "CORE",
    "SIDE_LUNGE": "LUNGE",
    "SIDE_PLANK": "PLANK",
    "SIT_UP": "SIT_UP",
    "SPRINT": "RUN",
    "SQUAT": "SQUAT",
    "UPRIGHT_ROW": "SHRUG",
    "ZERCHER_SQUAT": "SQUAT",
}


def garmin_names() -> list[tuple[str, str]]:
    from garmin_fit_sdk import Profile

    types = Profile["types"]
    pairs = set()
    for category in types["exercise_category"].values():
        # `cardio_sensors` and `unknown` carry no exercise names.
        for name in types.get(f"{category}_exercise_name", {}).values():
            pairs.add((category.upper(), name.upper()))
    return sorted(pairs)


def assign_ids(pairs) -> dict[str, tuple[str, str]]:
    owners = defaultdict(list)
    for category, name in pairs:
        owners[name].append(category)
    result = {}
    for category, name in pairs:
        if len(owners[name]) > 1 and name not in PRIMARY:
            raise SystemExit(
                f"{name} is in {', '.join(owners[name])}. Add the category that "
                "already owns the plain id to PRIMARY."
            )
        plain = len(owners[name]) == 1 or PRIMARY[name] == category
        prefix = category.removesuffix("_EXERCISES")
        key = (name if plain else f"{prefix}_{name}").lower()
        if key in result:
            raise SystemExit(f"Two exercises would share the id {key}.")
        result[key] = (category, name)
    return dict(sorted(result.items()))


def check_stable(published, mapping):
    """Refuse to rename or repoint an id that plans may already use."""
    changed = [
        key for key, pair in published.items() if tuple(mapping.get(key, ())) != tuple(pair)
    ]
    if changed:
        raise SystemExit(
            f"These ids would disappear or change meaning: {', '.join(changed)}. "
            "Nothing was written. Keep them in assign_ids before refreshing."
        )


def write(path, rows):
    """One entry per line, so a catalog update reads as a short diff."""
    lines = ",\n".join(f"{json.dumps(k)}: {json.dumps(v)}" for k, v in rows.items())
    path.write_text("{\n" + lines + "\n}\n", encoding="utf-8")
    print(f"Wrote {path.name}: {len(rows)} exercises")


def main() -> None:
    mapping = assign_ids(garmin_names())
    check_stable(json.loads((DATA / "garmin-exercises.json").read_text(encoding="utf-8")), mapping)
    write(
        DATA / "exercises.json",
        {
            key: {
                "name": " ".join(word.capitalize() for word in key.split("_")),
                "category": category.removesuffix("_EXERCISES").lower(),
            }
            for key, (category, _) in mapping.items()
        },
    )
    write(DATA / "garmin-exercises.json", mapping)


if __name__ == "__main__":
    main()

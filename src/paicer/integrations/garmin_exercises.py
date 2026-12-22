"""Translate Paicer exercise ids to Garmin's category and exercise name."""

import json
from functools import lru_cache
from pathlib import Path

_PATH = Path(__file__).parents[1] / "data" / "garmin-exercises.json"


@lru_cache(maxsize=1)
def garmin_mapping():
    return json.loads(_PATH.read_text(encoding="utf-8"))


def garmin_exercise(key: str) -> tuple[str, str]:
    category, name = garmin_mapping()[key]
    return category, name

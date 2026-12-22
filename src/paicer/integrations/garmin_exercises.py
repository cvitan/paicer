"""Translate between Paicer exercise ids and Garmin's category and name."""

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


@lru_cache(maxsize=1)
def _reverse():
    return {tuple(pair): key for key, pair in garmin_mapping().items()}


def paicer_exercise(category, name) -> str | None:
    """Return the id for a Garmin pair, or None for one the catalog lacks."""
    return _reverse().get((str(category).upper(), str(name).upper()))

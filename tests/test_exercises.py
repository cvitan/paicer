"""Paicer's exercise catalog and its separate Garmin mapping."""

import json
import re
import runpy
from pathlib import Path

import pytest
from click.testing import CliRunner

from paicer import _core
from paicer.cli import cli
from paicer.integrations.garmin_exercises import garmin_exercise
from tests.plans import check, opened_workout, plan, workout

ROOT = Path(__file__).parents[1]
DATA = ROOT / "src/paicer/data"
CATALOG = json.loads((DATA / "exercises.json").read_text(encoding="utf-8"))


def lift(exercise):
    return workout(type="strength", exercises=[{"exercise": exercise, "sets": 1, "reps": 5}])


def unknown_exercise(exercise):
    problems = check(plan(lift(exercise)))
    return problems[0]["message"] if problems else None


def test_every_exercise_maps_to_one_garmin_entry():
    mapping = json.loads((DATA / "garmin-exercises.json").read_text(encoding="utf-8"))
    assert set(mapping) == set(CATALOG) == set(_core.search(""))
    assert len({tuple(pair) for pair in mapping.values()}) == len(mapping) == 1846


def test_catalog_is_provider_neutral():
    for key, entry in CATALOG.items():
        assert re.fullmatch(r"[a-z0-9][a-z0-9_-]*", key)
        assert set(entry) == {"name", "category"}
    assert "garmin" not in (DATA / "exercises.json").read_text(encoding="utf-8").lower()


@pytest.mark.parametrize(
    "key,pair",
    [
        ("barbell_back_squat", ("SQUAT", "BARBELL_BACK_SQUAT")),
        ("plank", ("PLANK", "PLANK")),
        ("suspension_plank", ("SUSPENSION", "PLANK")),
        ("clean", ("OLYMPIC_LIFT", "CLEAN")),
        ("face_pull", ("ROW", "FACE_PULL")),
    ],
)
def test_garmin_mapping(key, pair):
    assert garmin_exercise(key) == pair


def test_names():
    for exercise, name in [
        ("barbell_back_squat", "Barbell Back Squat"),
        ("suspension_plank", "Suspension Plank"),
    ]:
        assert opened_workout(lift(exercise))["computed"]["exercise_names"] == [name]


def test_unknown_exercise_suggests():
    assert unknown_exercise("plank") is None
    assert "barbell_back_squat" in unknown_exercise("barbell_back_squats")
    # Old plans used Garmin's uppercase names.
    assert "barbell_back_squat" in unknown_exercise("BARBELL_BACK_SQUAT")


def test_search_by_name_and_category():
    assert "barbell_bench_press" in _core.search("Bench Press")
    assert _core.search("bench press") == _core.search("BENCH_PRESS")
    assert "leg_press" in _core.search("squat")


def run(*args):
    return CliRunner().invoke(cli, ["exercises", *args])


def test_command():
    assert "squat (" in run().output
    assert "barbell_bench_press" in run("--search", "bench").output.splitlines()
    assert "air_squat" in run("--category", "SQUAT").output.splitlines()
    assert "squat" in run("--category", "squatt").output
    assert run("--category", "squatt").exit_code == 1
    assert run("--search", "zzz").exit_code == 1
    assert run("--search", "a", "--category", "squat").exit_code != 0


def test_catalog_refresh_cannot_change_an_existing_id():
    """Plans store ids, so losing one variant must not rename another."""
    generator = runpy.run_path(str(ROOT / "scripts/generate_exercises.py"))
    assign, check = generator["assign_ids"], generator["check_stable"]
    published = assign([("PLANK", "PLANK"), ("SUSPENSION", "PLANK")])
    assert set(published) == {"plank", "suspension_plank"}
    with pytest.raises(SystemExit, match="suspension_plank"):
        check(published, assign([("SUSPENSION", "PLANK")]))
    with pytest.raises(SystemExit, match="plank"):
        check(published, {**published, "plank": ("POSE", "PLANK")})
    grown = assign([("PLANK", "PLANK"), ("SUSPENSION", "PLANK"), ("SQUAT", "NEW_ONE")])
    check(published, grown)
    # JSON stores each pair as a list.
    check({key: list(pair) for key, pair in published.items()}, published)

"""The Rust core must give the saved answers through the installed package."""

import json
from pathlib import Path
import threading

import pytest

from paicer import _core, exercises

CASES = Path(__file__).parents[1] / "core/tests/cases"


def cases(name):
    rows = json.loads((CASES / name).read_text(encoding="utf-8"))
    return [pytest.param(row, id=row["name"]) for row in rows]


def take_computed(node, path, found):
    """Remove every `computed` from an opened plan, noting where it was."""
    if isinstance(node, dict):
        if "computed" in node:
            found[path] = node.pop("computed")
        for key, value in node.items():
            take_computed(value, f"{path}.{key}", found)
    elif isinstance(node, list):
        for index, value in enumerate(node):
            take_computed(value, f"{path}[{index}]", found)
    return found


@pytest.mark.parametrize("case", cases("checks.json"))
def test_checks_match(case):
    errors = json.loads(_core.check(case["yaml"]))
    if case["rust_refuses"]:
        assert [error["code"] for error in errors] == ["invalid_yaml"]
        return
    for error in errors:
        if error["code"] == "invalid_yaml":
            assert "(line " in error["message"]
            error["message"] = ""
    assert errors == case["errors"]


@pytest.mark.parametrize("case", cases("opened.json"))
def test_opened_plans_match(case):
    opened = json.loads(_core.open(case["yaml"]))
    assert opened["errors"] == []
    assert take_computed(opened["plan"], "$", {}) == case["computed"]


@pytest.mark.parametrize("case", cases("opened.json"))
def test_shown_weeks_match(case):
    for scope, want in case["show"].items():
        week, _, day = scope[1:].partition("d")
        shown = json.loads(_core.show(case["yaml"], int(week), int(day) if day else None))
        # Text, because the order of the fields matters too.
        assert json.dumps(shown) == json.dumps({"errors": [], "result": want})


def test_core_never_raises_on_odd_text():
    for text in ["", "\0", "\ud7ff", "&a [*a]", "[" * 5000, "a: " + "9" * 5000]:
        assert json.loads(_core.check(text))


def test_the_deepest_plan_fits_a_small_thread():
    repeats = "{repeat: 2, steps: [" * 44 + "{type: work, manual: true}" + "]}" * 44
    plan = (
        "schema_version: 1\n"
        'plan: {id: a, name: A, start_date: "2026-01-05", training_days: [1], units: metric, overview: O}\n'
        "phases: [{phase: 1, name: A, description: A, weeks: [{week: 1, description: A, workouts: "
        f"[{{id: a, day: 1, type: swim, name: A, description: A, steps: [{repeats}]}}]}}]}}]\n"
    )
    results = []
    threading.stack_size(256 * 1024)
    try:
        thread = threading.Thread(target=lambda: results.append(_core.open(plan)))
        thread.start()
        thread.join()
    finally:
        threading.stack_size(0)
    assert json.loads(results[0])["errors"] == []


def test_exercise_lookups_match_python():
    for term in ["bench press", "SQUAT", "nothing like this"]:
        assert _core.search(term) == exercises.search(term)
    assert dict(_core.categories()) == exercises.categories()
    assert _core.in_category("Squat") == exercises.exercises_in("Squat")
    assert _core.suggest("air_squats", list(exercises.catalog())) == "air_squat"
    assert _core.suggest("zzzz", list(exercises.catalog())) is None


def test_units_convert():
    assert _core.convert(1, "mi", "m") == 1609.344
    assert _core.convert(1, "kg", "m") is None

"""The Rust core must give the saved answers through the installed package."""

import json
from pathlib import Path
import runpy
import threading

import random

import pytest

from paicer import _core
from tests.damage import damage

ROOT = Path(__file__).parents[1]
CASES = ROOT / "core/tests/cases"
take_computed = runpy.run_path(str(ROOT / "scripts/save_cases.py"))["take_computed"]


def cases(name):
    rows = json.loads((CASES / name).read_text(encoding="utf-8"))
    return [pytest.param(row, id=row["name"]) for row in rows]


@pytest.mark.parametrize("case", cases("checks.json"))
def test_checks_match(case):
    assert json.loads(_core.check(case["yaml"])) == case["errors"]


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


def test_finished_weeks_of_a_draft_match():
    plans = {row.values[0]["name"]: row.values[0]["yaml"] for row in cases("opened.json")}
    for case in json.loads((CASES / "drafted.json").read_text(encoding="utf-8")):
        text = plans[case["plan"]][: case["cut"]]
        want = {"text": text[: case["text"]], "weeks": case["weeks"]}
        assert json.loads(_core.drafted(text, case["complete"])) == want, case


def test_core_never_raises_on_odd_text():
    for text in ["", "\0", "\ud7ff", "&a [*a]", "[" * 5000, "a: " + "9" * 5000]:
        assert json.loads(_core.check(text))
        assert json.loads(_core.drafted(text, True)) == {"text": "", "weeks": []}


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


def test_damaged_plans_give_problems_not_bugs():
    rng = random.Random(1)
    plans = [case.values[0]["yaml"] for case in cases("opened.json")]
    plans = [text for text in plans if len(text) < 12_000]
    for _ in range(10_000):
        text = damage(rng, rng.choice(plans))
        opened = json.loads(_core.open(text))
        assert opened["errors"] == json.loads(_core.check(text))
        assert bool(opened["errors"]) == (opened["plan"] is None)
        assert "internal_error" not in {e["code"] for e in opened["errors"]}, text


def test_exercise_lookups():
    assert len(_core.search("")) == sum(count for _, count in _core.categories()) == 1846
    assert "leg_press" in _core.search("SQUAT") and not _core.search("nothing like this")
    assert "air_squat" in _core.in_category("Squat")
    assert _core.suggest("air_squats", _core.search("")) == "air_squat"
    assert _core.suggest("zzzz", _core.search("")) is None

import json
from pathlib import Path

import pytest
from click.testing import CliRunner

from paicer.cli import cli
from paicer.validation import validate_plan


@pytest.fixture(autouse=True)
def isolated_home(monkeypatch, tmp_path):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))


@pytest.mark.parametrize(
    "path", sorted((Path(__file__).parents[1] / "examples").glob("*.yaml"))
)
def test_examples(path, tmp_path):
    plan = tmp_path / "plan.yaml"
    original = path.read_bytes()
    plan.write_bytes(original)
    result = CliRunner().invoke(cli, ["validate", "--plan", str(plan), "--json"])
    assert result.exit_code == 0, result.output
    assert json.loads(result.stdout) == {"valid": True, "errors": []}
    assert list(tmp_path.iterdir()) == [plan]
    assert plan.read_bytes() == original


@pytest.mark.parametrize(
    "text,code",
    [
        ("plan: [", "invalid_yaml"),
        ("", "invalid_object"),
        ("plan: []", "invalid_object"),
        ("plan: {start_date: 2026-02-30}", "invalid_yaml"),
        ("plan: {start_date: 2026-01-05}", "invalid_date"),
        ("plan: {}\nphases: 4", "invalid_list"),
    ],
)
def test_bad_input(tmp_path, text, code):
    path = tmp_path / "input.yaml"
    path.write_text(text)
    (tmp_path / "config").write_text(f'plan = "{path}"')
    result = CliRunner().invoke(cli, ["validate", "--json"])
    assert result.exit_code == 1
    assert code in {e["code"] for e in json.loads(result.stdout)["errors"]}
    human = CliRunner().invoke(cli, ["validate"])
    assert human.exit_code == 1
    assert human.stderr and not human.stdout


def test_no_prompt_or_config(tmp_path):
    for args, code in [
        ([], "missing_plan"),
        (["--plan", str(tmp_path / "absent")], "read_error"),
    ]:
        result = CliRunner().invoke(cli, ["validate", "--json", *args])
        assert result.exit_code == 1
        assert json.loads(result.stdout)["errors"][0]["code"] == code
    assert not list(tmp_path.iterdir())


def test_reports_multiple_nested_errors():
    step = dict(
        stepType="interval", endCondition="reps", endConditionValue=8, targetType="typo"
    )
    repeat = dict(stepType="repeat", numberOfIterations=3, steps=[step])
    workout = dict(
        day=2,
        type="strength",
        name="A",
        description="Lift",
        garmin=dict(steps=[repeat]),
    )
    week = dict(week=2, description="Build", workouts=[workout, workout])
    phase = dict(
        phase=1, name="Base", training_days=[2], description="Base", weeks=[week]
    )
    plan = dict(
        name="Test", overview="Overview", start_date="2026-01-05", training_days=[1, 1]
    )
    errors = validate_plan(dict(plan=plan, phases=[phase]))
    assert {e["code"] for e in errors} == {
        "invalid_training_days",
        "invalid_week",
        "invalid_day",
        "invalid_enum",
        "invalid_exercise",
        "duplicate_name",
    }
    assert any(
        e["path"]
        == "$.phases[0].weeks[0].workouts[0].garmin.steps[0].steps[0].targetType"
        for e in errors
    )


def test_malformed_config(tmp_path):
    (tmp_path / "config").write_text("plan = [")
    result = CliRunner().invoke(cli, ["validate", "--json"])
    assert result.exit_code == 1
    assert json.loads(result.stdout)["errors"][0]["code"] == "config_error"


def _plan_for(workout):
    week = dict(
        week=1,
        description="Build",
        workouts=[dict(day=1, name="A", description="Session", **workout)],
    )
    phase = dict(phase=1, name="Base", description="Base", weeks=[week])
    return dict(
        plan=dict(name="Test", overview="Overview", start_date="2026-01-05"),
        phases=[phase],
    )


@pytest.mark.parametrize("condition", ["reps", 2, {"conditionTypeId": 3}])
@pytest.mark.parametrize("value", [None, "8-10", False, 0, -1, float("inf")])
def test_condition_value(condition, value):
    step = dict(stepType="interval", endCondition=condition, targetType="no.target")
    if value is not None:
        step["endConditionValue"] = value
    errors = validate_plan(_plan_for(dict(garmin=dict(steps=[step]))))
    assert len(errors) == 1
    assert errors[0]["path"].endswith(".endConditionValue")


@pytest.mark.parametrize("condition", ["lap.button", 1, {"conditionTypeId": 1}])
def test_lap_button_needs_no_value(condition):
    step = dict(stepType=3, endCondition=condition, targetType=1)
    assert not validate_plan(_plan_for(dict(garmin=dict(steps=[step]))))


def test_unknown_ids():
    step = dict(stepType=99, endCondition={"conditionTypeId": 999}, targetType=99)
    errors = validate_plan(_plan_for(dict(garmin=dict(steps=[step]))))
    assert [e["code"] for e in errors] == ["invalid_enum"] * 3


@pytest.mark.parametrize(
    "strategy,fields",
    [
        ("hold HR", ["race_strategy"]),
        ({}, ["one_liner", "hr_cap", "cap_release_km"]),
        (dict(one_liner="Hold", hr_cap=150, cap_release_km=5.5, notes=[]), ["notes"]),
        (None, []),
    ],
)
def test_strategy(strategy, fields):
    errors = validate_plan(_plan_for(dict(type="race", race_strategy=strategy)))
    assert [e["path"].split(".")[-1] for e in errors] == fields


def test_numbering_resumes_after_gap_and_malformed_entries():
    data = _plan_for({})
    phase = data["phases"][0]
    week = phase["weeks"][0]
    phase["weeks"] = [dict(week, week=n) for n in (1, 2, 4, 5, 6)] + [None]
    data["phases"] += [None, dict(phase, phase=3, weeks=[dict(week, week=8)])]
    assert [e["code"] for e in validate_plan(data)] == [
        "invalid_week",
        "invalid_object",
        "invalid_object",
    ]


def test_explicit_empty_path_ignores_config(tmp_path):
    (tmp_path / "config").write_text('plan = "missing.yaml"')
    result = CliRunner().invoke(cli, ["validate", "--plan", "", "--json"])
    assert json.loads(result.stdout)["errors"][0]["code"] == "missing_plan"

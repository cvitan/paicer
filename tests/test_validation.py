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
    step = dict(stepType="interval", endCondition="reps", targetType="typo")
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

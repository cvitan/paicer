import json
from pathlib import Path

import pytest
import yaml
from click.testing import CliRunner

from paicer.cli import cli
from tests.plans import plan, step, workout

EXAMPLES = Path(__file__).parents[1] / "examples"


@pytest.fixture(autouse=True)
def home(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))


def show(*args):
    return CliRunner().invoke(cli, ["plan", "show", *args])


def test_same_day_with_yaml_alias(tmp_path):
    path = tmp_path / "plan.yaml"
    original = (EXAMPLES / "hm-tri-combo.yaml").read_bytes()
    path.write_bytes(original)
    result = show("W6D4", "--plan", str(path), "--json")
    assert result.exit_code == 0, result.output
    data = json.loads(result.stdout)
    assert data["week"] == 6
    swim, run = data["workouts"]
    assert swim["type"] == "swim"
    assert swim["steps"] and swim["garmin_sync"] is True
    assert run["steps"][0]["distance"] == {"value": 8, "unit": "km"}
    assert swim["date"] == run["date"] == "2026-04-02"
    assert path.read_bytes() == original
    assert list(tmp_path.iterdir()) == [path]


@pytest.fixture
def configured(tmp_path):
    path = tmp_path / "plan.yaml"
    data = plan(
        workout(steps=[step()], delivery={"garmin": {"enabled": False}}),
        workout(day=2, name="Extra", optional=True, description="Walk\nCool down\n"),
        start_date="2026-01-04",
    )
    data["phases"][0]["training_days"] = [3]
    data["reviews"] = [{"week": 1, "date": "2026-01-12", "notes": "private"}]
    path.write_text(yaml.safe_dump(data), encoding="utf-8")
    (tmp_path / "config").write_text(f"plan = '{path}'", encoding="utf-8")
    return path


def test_week_uses_phase_schedule(configured):
    result = show("w1", "--json")
    assert result.exit_code == 0, result.output
    data = json.loads(result.stdout)
    assert "private" not in result.stdout
    assert data["training_days"] == [3]
    easy, extra = data["workouts"]
    assert easy["date"] == "2026-01-07"
    assert easy["garmin_sync"] is False and not easy["optional"]
    assert data["units"] == "metric"
    assert extra["date"] is None and extra["optional"]
    human = show("w1d2")
    assert human.exit_code == 0
    assert "Unscheduled | Extra (optional)" in human.stdout
    assert "Easy" not in human.stdout
    assert human.stdout.endswith("  Walk\n  Cool down\n")


@pytest.mark.parametrize(
    "scope,code",
    [
        ("w0", "invalid_scope"),
        ("w1d0", "invalid_scope"),
        ("p1", "invalid_scope"),
        ("w2", "scope_not_found"),
        ("w1d3", "scope_not_found"),
    ],
)
def test_bad_scope(configured, scope, code):
    result = show(scope, "--json")
    assert result.exit_code == 1
    assert "valid" not in json.loads(result.stdout)
    assert json.loads(result.stdout)["errors"][0]["code"] == code


def test_no_plan(tmp_path):
    result = show("w1", "--json")
    assert result.exit_code == 1
    assert json.loads(result.stdout)["errors"][0]["code"] == "missing_plan"
    assert not list(tmp_path.iterdir())


def test_explicit_plan_overrides_config_and_uses_validation_errors(
    configured, tmp_path
):
    path = tmp_path / "invalid.yaml"
    path.write_text("plan: [", encoding="utf-8")
    args = ["--plan", str(path), "--json"]
    result = show("w1", *args)
    validation = CliRunner().invoke(cli, ["validate", *args])
    assert result.exit_code == validation.exit_code == 1
    assert json.loads(result.stdout) == json.loads(validation.stdout)

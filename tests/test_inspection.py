import json
from pathlib import Path

import pytest
from click.testing import CliRunner

from paicer.cli import cli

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
    assert swim["garmin"]["steps"]
    assert run["garmin"]["steps"][0]["endConditionValue"] == 8000
    assert swim["date"] == run["date"] == "2026-04-02"
    assert path.read_bytes() == original
    assert list(tmp_path.iterdir()) == [path]


@pytest.fixture
def configured(tmp_path):
    path = tmp_path / "plan.yaml"
    path.write_text("""
plan: {name: Test, start_date: "2026-01-04", overview: Intro, training_days: [1, 2]}
phases:
  - phase: 1
    name: Build
    description: Build
    training_days: [3]
    weeks:
      - week: 1
        description: First
        workouts:
          - {day: 1, name: Easy, description: Run, skip_garmin: true,
             race_strategy: {hr_cap: 155, cap_release_km: 8, one_liner: Hold,
                             race_date: 2026-05-16, start: 2026-05-16T08:00:00Z}}
          - day: 2
            name: Extra
            optional: true
            description: |
              Walk
              Cool down
reviews: [{notes: private}]
""")
    (tmp_path / "config").write_text(f'plan = "{path}"')
    return path


def test_week_uses_phase_schedule(configured):
    result = show("w1", "--json")
    assert result.exit_code == 0, result.output
    data = json.loads(result.stdout)
    assert "private" not in result.stdout
    assert data["training_days"] == [3]
    easy, extra = data["workouts"]
    assert easy["date"] == "2026-01-07"
    assert easy["skip_garmin"] and not easy["optional"]
    assert extra["date"] is None and extra["optional"]
    human = show("w1d2")
    assert human.exit_code == 0
    assert "Unscheduled | Extra (optional)" in human.stdout
    assert "Easy" not in human.stdout
    assert human.stdout.endswith("  Walk\n  Cool down\n")


def test_nested_dates_as_iso_text(configured):
    result = show("w1d1", "--json")
    assert result.exit_code == 0, result.output
    strategy = json.loads(result.stdout)["workouts"][0]["race_strategy"]
    assert strategy["race_date"] == "2026-05-16"
    assert strategy["start"] == "2026-05-16T08:00:00+00:00"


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
    path.write_text("plan: [")
    args = ["--plan", str(path), "--json"]
    result = show("w1", *args)
    validation = CliRunner().invoke(cli, ["validate", *args])
    assert result.exit_code == validation.exit_code == 1
    assert json.loads(result.stdout) == json.loads(validation.stdout)

from datetime import date
from unittest.mock import patch

import pytest
import yaml
from click.testing import CliRunner

from paicer.cli import cli
from paicer.review_data import get_activity_intervals, match_sessions
from paicer.validation import validate_plan


@pytest.fixture(autouse=True)
def isolate(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))


def plan(*steps):
    run = dict(
        day=1, name="Run", type="run", description="Easy", garmin={"steps": list(steps)}
    )
    week = dict(week=1, description="Build", workouts=[run])
    return dict(
        plan=dict(name="Example", start_date="2027-01-04", overview="Overview"),
        phases=[dict(phase=1, name="Base", description="Base", weeks=[week])],
    )


STEP = dict(
    stepType="interval",
    endCondition="distance",
    endConditionValue=500,
    targetType="no.target",
)


@pytest.mark.parametrize(
    "extra",
    [
        {"targetType": "pace.zone"},
        {"targetType": 6, "targetValueOne": "5:25", "targetValueTwo": 350},
        {"targetType": {"workoutTargetTypeId": 4}, "zoneNumber": 99},
        {"zoneNumber": False},
        {"weightValue": -2},
        {"stepType": "intervall"},
        {"endConditionValue": -5},
    ],
)
def test_invalid_targets_and_steps(extra):
    assert validate_plan(plan({**STEP, **extra}))


@pytest.mark.parametrize(
    "args", [["render"], ["review", "w1"], ["sync", "w1"], ["sync", "w1", "--dry-run"]]
)
@pytest.mark.parametrize(
    "text",
    [
        "",
        "plan: {start_date: 2027-01-04}",
        yaml.safe_dump(plan(dict(STEP, description=date(2027, 1, 4)))),
    ],
)
def test_all_paths_validate_before_auth(tmp_path, args, text):
    file = tmp_path / "p.yaml"
    file.write_text(text)
    with patch("paicer.integrations.garmin.GarminIntegration.authenticate") as auth:
        result = CliRunner().invoke(cli, args + ["--plan", str(file)])
    assert result.exit_code == 1 and "$" in result.stderr
    auth.assert_not_called()


def test_selection_cannot_hide_duplicate(tmp_path):
    data = plan(STEP)
    rows = data["phases"][0]["weeks"][0]["workouts"]
    rows.append(dict(rows[0], day=2))
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(data))
    result = CliRunner().invoke(cli, ["sync", "w1d2", "--dry-run", "--plan", str(file)])
    assert result.exit_code == 1 and "Duplicate Garmin" in result.stderr


def test_serialization_before_authentication(tmp_path):
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(plan(STEP)))
    with patch("paicer.sync._get_integration") as factory:
        factory.return_value.build_workout.return_value = {"bad": float("nan")}
        result = CliRunner().invoke(cli, ["sync", "w1", "--plan", str(file)])
    assert result.exit_code == 1 and "Error building" in result.output
    factory.return_value.authenticate.assert_not_called()


def test_render_aliases(tmp_path):
    file = tmp_path / "p.yaml"
    raw = yaml.safe_dump(plan(STEP))
    file.write_text(raw)
    symlink, hardlink = tmp_path / "sym", tmp_path / "hard"
    symlink.symlink_to(file)
    hardlink.hardlink_to(file)
    for path in (file, symlink, hardlink):
        result = CliRunner().invoke(
            cli, ["render", "--plan", str(file), "-o", str(path)]
        )
        assert result.exit_code == 1 and "overwrite" in result.stderr
        assert file.read_text() == raw


def test_review_no_prompt(tmp_path):
    result = CliRunner().invoke(cli, ["review"])
    assert result.exit_code == 1 and not result.stdout
    assert not (tmp_path / "config").exists()


def test_interval_and_sport_handling():
    from unittest.mock import MagicMock

    garmin = MagicMock()
    garmin.client.get_activity_typed_splits.side_effect = [
        None,
        {"splits": [None, {"type": "INTERVAL_ACTIVE"}]},
    ]
    assert get_activity_intervals(garmin, 1) is None
    assert get_activity_intervals(garmin, 2)[0]["paceSecPerKm"] is None
    (result,) = match_sessions(
        1,
        [{"type": "run", "name": "Easy", "day": 1}],
        [{"activityName": "W1: Easy", "activityType": "cycling"}],
    )
    assert result["status"] == "unmatched"


def test_optional_nested_swim(tmp_path):
    data = plan(STEP)
    workouts = data["phases"][0]["weeks"][0]["workouts"]
    group = dict(
        stepType="repeat",
        numberOfIterations=2,
        steps=[dict(STEP, description="Kick drill")],
    )
    workouts.append(
        dict(
            workouts[0],
            name="Swim",
            type="swim",
            optional=True,
            garmin={"steps": [dict(group, steps=[group])]},
        )
    )
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(data))
    for options in ([], ["--html"]):
        result = CliRunner().invoke(cli, ["render", "--plan", str(file), *options])
        assert result.exit_code == 0, result.output
        text = file.with_suffix(".html" if options else ".md").read_text()
        assert "Optional" in text and "Kick drill" in text and text.count("2x:") == 2
    with patch("paicer.sync._get_integration") as factory:
        factory.return_value.build_workout.return_value = {}
        result = CliRunner().invoke(cli, ["sync", "w1d1", "--plan", str(file)])
    assert "Scheduled: 1. Library only: 1" in result.output

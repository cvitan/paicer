from datetime import date
from unittest.mock import patch

import pytest
import yaml
from click.testing import CliRunner

from paicer.cli import cli
from paicer.review_data import get_activity_intervals, match_sessions
from tests.plans import plan, step, workout

RUN = workout(name="Run", steps=[step()])


@pytest.fixture(autouse=True)
def isolate(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))


@pytest.mark.parametrize(
    "args", [["render"], ["review", "w1"], ["sync", "w1"], ["sync", "w1", "--dry-run"]]
)
@pytest.mark.parametrize(
    "text",
    [
        "",
        "plan: {start_date: 2027-01-04}",
        yaml.safe_dump(plan(workout(steps=[step(description=date(2027, 1, 4))]))),
    ],
)
def test_all_paths_validate_before_auth(tmp_path, args, text):
    file = tmp_path / "p.yaml"
    file.write_text(text, encoding="utf-8")
    with patch("paicer.integrations.garmin.GarminIntegration.authenticate") as auth:
        result = CliRunner().invoke(cli, args + ["--plan", str(file)])
    assert result.exit_code == 1 and "$" in result.stderr
    auth.assert_not_called()


def test_selection_cannot_hide_duplicate(tmp_path):
    data = plan(RUN)
    rows = data["phases"][0]["weeks"][0]["workouts"]
    rows.append(dict(rows[0], day=2, id="again"))
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(data), encoding="utf-8")
    result = CliRunner().invoke(cli, ["sync", "w1d2", "--dry-run", "--plan", str(file)])
    assert result.exit_code == 1 and "Duplicate Garmin" in result.stderr


def test_serialization_before_authentication(tmp_path):
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(plan(RUN)), encoding="utf-8")
    with patch("paicer.sync._get_integration") as factory:
        factory.return_value.build_workout.return_value = {"bad": float("nan")}
        result = CliRunner().invoke(cli, ["sync", "w1", "--plan", str(file)])
    assert result.exit_code == 1 and "Error building" in result.output
    factory.return_value.authenticate.assert_not_called()


def test_render_aliases(tmp_path):
    file = tmp_path / "p.yaml"
    raw = yaml.safe_dump(plan(RUN))
    file.write_text(raw, encoding="utf-8")
    symlink, hardlink = tmp_path / "sym", tmp_path / "hard"
    symlink.symlink_to(file)
    hardlink.hardlink_to(file)
    for path in (file, symlink, hardlink):
        result = CliRunner().invoke(
            cli, ["render", "--plan", str(file), "-o", str(path)]
        )
        assert result.exit_code == 1 and "overwrite" in result.stderr
        assert file.read_text(encoding="utf-8") == raw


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
        [{"type": "run", "name": "Easy", "day": 1, "garmin_sync": True}],
        [{"activityName": "W1: Easy", "activityType": "cycling"}],
    )
    assert result["status"] == "unmatched"


def test_optional_nested_swim(tmp_path):
    group = {"repeat": 2, "steps": [step(manual=True, description="Kick drill")]}
    swim = workout(
        name="Swim", type="swim", optional=True, steps=[dict(group, steps=[group])]
    )
    data = plan(RUN, swim)
    file = tmp_path / "p.yaml"
    file.write_text(yaml.safe_dump(data), encoding="utf-8")
    for options in ([], ["--html"]):
        result = CliRunner().invoke(cli, ["render", "--plan", str(file), *options])
        assert result.exit_code == 0, result.output
        text = file.with_suffix(".html" if options else ".md").read_text(encoding="utf-8")
        assert "Optional" in text and "Kick drill" in text and text.count("2x:") == 2
    with patch("paicer.sync._get_integration") as factory:
        factory.return_value.build_workout.return_value = {}
        result = CliRunner().invoke(cli, ["sync", "w1d1", "--plan", str(file)])
    assert "Scheduled: 1. Library only: 1" in result.output

import io
import json
import os
import subprocess
import sys

import pytest
import yaml
from click.testing import CliRunner
from unittest.mock import MagicMock, patch

from tests.plans import plan as make_plan, step, workout, written


@pytest.fixture
def config_home(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    return tmp_path


def test_version():
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["version"])
    assert result.exit_code == 0
    assert "paicer" in result.output


def test_render_no_plan_configured(config_home):
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["render"], input="/nonexistent/path.yaml\n")
    # Should prompt for plan path; path doesn't exist so exits non-zero
    assert result.exit_code != 0


def test_render_with_plan_flag(config_home, tmp_path):
    from paicer.cli import cli
    import yaml

    plan = make_plan(workout(name="Easy run"))
    plan_file = tmp_path / "plan.yaml"
    plan_file.write_text(yaml.dump(plan), encoding="utf-8")

    runner = CliRunner()
    result = runner.invoke(cli, ["render", "--plan", str(plan_file)])
    assert result.exit_code == 0
    out_file = tmp_path / "plan.md"
    assert out_file.exists()
    assert "Easy run" in out_file.read_text(encoding="utf-8")
    assert str(out_file) in result.output


def test_render_html_with_plan_flag(config_home, tmp_path):
    from paicer.cli import cli
    import yaml

    plan = make_plan(workout(name="Easy run"))
    plan_file = tmp_path / "plan.yaml"
    plan_file.write_text(yaml.dump(plan), encoding="utf-8")

    runner = CliRunner()
    result = runner.invoke(cli, ["render", "--html", "--plan", str(plan_file)])
    assert result.exit_code == 0
    out_file = tmp_path / "plan.html"
    assert out_file.exists()
    assert "<html" in out_file.read_text(encoding="utf-8").lower()
    assert str(out_file) in result.output


def test_render_output_flag(config_home, tmp_path):
    from paicer.cli import cli
    import yaml

    plan = make_plan(workout(name="Easy run"))
    plan_file = tmp_path / "plan.yaml"
    plan_file.write_text(yaml.dump(plan), encoding="utf-8")
    out_file = tmp_path / "out.md"

    runner = CliRunner()
    result = runner.invoke(cli, ["render", "--plan", str(plan_file), "-o", str(out_file)])
    assert result.exit_code == 0
    assert out_file.exists()
    assert "Easy run" in out_file.read_text(encoding="utf-8")


def test_sync_missing_scope():
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["sync"])
    assert result.exit_code != 0


def test_config_set_valid(config_home):
    from paicer.cli import cli
    from paicer.config import read_config
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "set", "units", "imperial"])
    assert result.exit_code == 0
    assert read_config()["units"] == "imperial"


def test_config_set_plan(config_home, tmp_path):
    from paicer.cli import cli
    from paicer.config import read_config
    plan = tmp_path / "plan.yaml"
    plan.write_text("plan: {}", encoding="utf-8")
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "set", "plan", str(plan)])
    assert result.exit_code == 0
    assert read_config()["plan"] == str(plan)


def test_config_set_invalid_key(config_home):
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "set", "bogus_key", "value"])
    assert result.exit_code != 0


def test_config_set_invalid_value(config_home):
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "set", "units", "furlongs"])
    assert result.exit_code != 0


def test_config_show_empty(config_home):
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "show"])
    assert result.exit_code == 0
    assert "No config file found" in result.output


def test_config_show_with_values(config_home):
    from paicer.cli import cli
    from paicer.config import write_config
    runner = CliRunner()
    write_config({"units": "metric", "swim_tracking": "drill", "garmin_email": "x@y.com"})
    result = runner.invoke(cli, ["config", "show"])
    assert result.exit_code == 0
    assert "units = metric" in result.output
    assert "swim_tracking = drill" in result.output
    assert "garmin_email" not in result.output


def test_config_set_plan_nonexistent(config_home):
    from paicer.cli import cli
    runner = CliRunner()
    result = runner.invoke(cli, ["config", "set", "plan", "/nonexistent/plan.yaml"])
    assert result.exit_code != 0


# --- review command fixtures and helpers ---

@pytest.fixture
def review_plan(tmp_path):
    plan = make_plan(
        workout(name="Easy Run", steps=[step(manual=True)]),
        workout(day=2, name="Tempo 5km"),
    )
    f = tmp_path / "plan.yaml"
    f.write_text(yaml.dump(plan), encoding="utf-8")
    return f


MOCK_ACTIVITY = {
    "activityId": 1234,
    "activityName": "W1: Easy Run",
    "activityType": {"typeKey": "running"},
    "startTimeLocal": "2026-01-05 08:00:00",
    "distance": 8000.0,
    "duration": 2400.0,
    "averageSpeed": 3.2,
    "averageHR": 140,
    "maxHR": 155,
    "averagePower": None,
    "maxPower": None,
    "elevationGain": 50.0,
    "elevationLoss": 50.0,
    "aerobicTrainingEffect": 2.5,
}

MOCK_SPLITS = {"splits": [
    {"type": "INTERVAL_WARMUP", "distance": 500, "duration": 180,
     "averageSpeed": 2.8, "averageHR": 130, "maxHR": 135, "averagePower": None},
    {"type": "INTERVAL_ACTIVE", "distance": 7500, "duration": 2220,
     "averageSpeed": 3.38, "averageHR": 142, "maxHR": 158, "averagePower": None},
    {"type": "RWD_WALK", "distance": 100, "duration": 60,
     "averageSpeed": 1.5, "averageHR": 120, "maxHR": 125, "averagePower": None},
]}


def _garmin_mock():
    client = MagicMock()
    client.get_activities_by_date.return_value = [MOCK_ACTIVITY]
    client.get_activity_typed_splits.return_value = MOCK_SPLITS
    client.get_training_status.return_value = {}
    instance = MagicMock()
    instance.client = client
    instance.swim_tracking = "auto"
    return instance


def test_review_week_scope(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "w1", "--plan", str(review_plan)])
    assert result.exit_code == 0, result.output
    data = json.loads(result.output)
    assert data["week"] == 1
    assert len(data["activities"]) == 1
    assert data["activities"][0]["activityName"] == "W1: Easy Run"
    # RWD_WALK noise should be filtered out of intervals
    intervals = data["activities"][0]["intervals"]
    assert all(i["type"].startswith("INTERVAL_") for i in intervals)
    assert len(intervals) == 2


def test_review_day_scope_matched(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "w1d1", "--plan", str(review_plan)])
    assert result.exit_code == 0, result.output
    data = json.loads(result.output)
    assert data["week"] == 1
    assert data["day"] == 1
    assert data["planned"]["name"] == "Easy Run"
    assert data["activity"]["activityName"] == "W1: Easy Run"


def test_review_day_scope_no_match(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "w1d2", "--plan", str(review_plan)])
    assert result.exit_code == 0, result.output
    data = json.loads(result.output)
    assert data["day"] == 2
    assert data["planned"]["name"] == "Tempo 5km"
    assert data["activity"] is None  # no Garmin activity matched


def test_review_invalid_scope(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "xyz", "--plan", str(review_plan)])
    assert result.exit_code != 0


def test_review_week_zero(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "w0", "--plan", str(review_plan)])
    assert result.exit_code != 0


def test_review_day_field_lookup(config_home, review_plan):
    from paicer.cli import cli
    runner = CliRunner()
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=_garmin_mock()):
        result = runner.invoke(cli, ["review", "w1d1", "--plan", str(review_plan)])
    assert result.exit_code == 0, result.output
    data = json.loads(result.output)
    assert data["planned"]["day"] == 1


def test_review_pair_and_failed_details(config_home, review_plan):
    import yaml
    from paicer.cli import cli

    plan = yaml.safe_load(review_plan.read_text(encoding="utf-8"))
    plan["phases"][0]["weeks"][0]["workouts"][1]["day"] = 1
    review_plan.write_text(yaml.safe_dump(plan), encoding="utf-8")
    garmin = _garmin_mock()
    garmin.client.get_activity_typed_splits.side_effect = RuntimeError("offline")
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=garmin):
        result = CliRunner().invoke(cli, ["review", "w1d1", "--plan", str(review_plan)])
    first, second = json.loads(result.stdout)["sessions"]
    assert first["activity"]["intervalsStatus"] == "fetch_failed"
    assert second["status"] == "not_synced"


def planned(name, day, synced=True):
    return {"name": name, "day": day, "type": "run", "garmin_sync": synced}


def test_duplicate_activity_names_are_ambiguous():
    from paicer.review_data import match_sessions
    result, = match_sessions(1, [planned("Easy Run", 1)],
                            [MOCK_ACTIVITY, dict(MOCK_ACTIVITY, activityId=2)])
    assert result["status"] == "ambiguous"
    assert result["candidateIds"] == [1234, 2]
    assert result["activity"] is None


def test_review_distinguishes_excluded_and_unmatched():
    from paicer.review_data import match_sessions
    workouts = [planned("Rest", 1), planned("Easy Run", 2, False), planned("Tempo", 3)]
    rows = match_sessions(1, workouts, [MOCK_ACTIVITY])
    assert [row["status"] for row in rows] == ["not_synced", "not_synced", "unmatched"]
    assert all(row["activity"] is None for row in rows)


def test_review_only_counts_syncable_duplicates():
    from paicer.review_data import match_sessions

    run = planned("Easy Run", 3)
    rows = match_sessions(1, [planned("Easy Run", 1, False), run], [MOCK_ACTIVITY])
    assert [r["status"] for r in rows] == ["not_synced", "matched"]
    assert rows[1]["activity"] == MOCK_ACTIVITY
    assert match_sessions(1, [run, run], [MOCK_ACTIVITY], 3)[0]["status"] == "ambiguous"


def test_review_reports_sync_state_and_plan_units(config_home, review_plan):
    from paicer.cli import cli
    data = yaml.safe_load(review_plan.read_text(encoding="utf-8"))
    data["plan"]["units"] = "imperial"
    review_plan.write_text(yaml.dump(data), encoding="utf-8")
    lift = dict(MOCK_ACTIVITY, activityType="strength_training")
    garmin = _garmin_mock()
    garmin.client.get_activities_by_date.return_value = [lift]
    garmin.client.get_activity_exercise_sets.return_value = {"exerciseSets": [
        {"setType": "ACTIVE", "repetitionCount": 8, "weight": 22687.0,
         "exercises": [{"category": "SQUAT", "name": "BARBELL_BACK_SQUAT"}]}]}
    with patch("paicer.integrations.garmin.GarminIntegration", return_value=garmin):
        result = CliRunner().invoke(cli, ["review", "w1", "--plan", str(review_plan)])
    output = json.loads(result.stdout)
    assert [w["garmin_sync"] for w in output["planned"]] == [True, False]
    ids = ["easy-run", "tempo-5km"]
    assert [w["id"] for w in output["planned"]] == ids
    assert [m["id"] for m in output["matches"]] == ids
    (logged,) = output["activities"][0]["exerciseSets"]
    assert (logged["weight"], logged["weightUnit"]) == (50.0, "lb")


@pytest.mark.parametrize("forced", [{}, {"PYTHONIOENCODING": "cp1252"}], ids=["system", "cp1252"])
def test_piped_output_keeps_special_characters(tmp_path, forced):
    """Windows gives piped programs an older encoding, without ✓, → or emoji.

    On Windows the first case is exactly that. The second imitates it elsewhere.
    """
    data = make_plan(workout(id="easy", name="Easy → 🏃"))
    path = tmp_path / "plan.yaml"
    path.write_text(written(data), encoding="utf-8")
    env = {k: v for k, v in os.environ.items() if k not in ("PYTHONUTF8", "PYTHONIOENCODING")}
    env |= {"PAICER_HOME": str(tmp_path), **forced}
    command = [sys.executable, "-X", "utf8=0", "-c", "from paicer.cli import main; main()"]
    shown = subprocess.run(
        [*command, "plan", "show", "w1", "--plan", str(path)], env=env, capture_output=True
    )
    assert shown.returncode == 0, shown.stderr
    assert "Easy → 🏃" in shown.stdout.decode("utf-8")

    # Windows calls discarded output a terminal.
    discarded = subprocess.run(
        [*command, "plan", "show", "w1", "--plan", str(path)],
        env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    )  # fmt: skip
    assert discarded.returncode == 0, discarded.stderr


def test_piped_output_keeps_odd_file_names(monkeypatch):
    """Linux file names need not be text. Python's own error handling prints them."""
    from paicer.cli import main

    stream = io.TextIOWrapper(io.BytesIO(), encoding="cp1252", errors="surrogateescape")
    monkeypatch.setattr(sys, "stdout", stream)
    monkeypatch.setattr(sys, "argv", ["paicer", "version"])
    with pytest.raises(SystemExit) as stopped:
        main()
    assert not stopped.value.code
    assert (stream.encoding, stream.errors) == ("utf-8", "surrogateescape")


@pytest.mark.parametrize("stream", [None, io.StringIO()], ids=["none", "replaced"])
def test_output_may_be_missing_or_replaced(monkeypatch, stream):
    from paicer.cli import main

    monkeypatch.setattr(sys, "stdout", stream)
    monkeypatch.setattr(sys, "argv", ["paicer", "version"])
    with pytest.raises(SystemExit) as stopped:
        main()
    assert not stopped.value.code

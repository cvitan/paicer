"""Sync CLI output — what the user sees on stdout."""

import pytest
import yaml
from unittest.mock import MagicMock, patch

from tests.plans import m, plan, step, workout


RUN = workout(
    day=3, name="Marathon Pace 3x1.5 mi", steps=[step(target={"type": "hr_zone", "zone": 2})]
)
LIFT = workout(
    day=3, name="Upper A 3x8", type="strength",
    exercises=[{"exercise": "barbell_bench_press", "sets": 3, "reps": 8}],
)


@pytest.fixture
def run_sync(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))

    def _go(workouts, scope, no_schedule=False):
        path = tmp_path / "p.yaml"
        path.write_text(yaml.safe_dump(plan(*workouts)), encoding="utf-8")
        from paicer.sync import run_sync as rs
        integration = MagicMock()
        integration.build_workout.return_value = {}
        integration.upload_workout.return_value = "123"
        with patch("paicer.sync._get_integration", return_value=integration):
            rs(str(path), scope, no_schedule)
    return _go


def test_day_with_two_sessions_names_both(run_sync, capsys):
    """A run and a lift on the same day must both be listed."""
    run_sync([RUN, LIFT], "w1d3")
    out = capsys.readouterr().out
    assert "Syncing W1: Marathon Pace 3x1.5 mi" in out
    assert "Syncing W1: Upper A 3x8" in out


def test_day_with_two_sessions_reports_count(run_sync, capsys):
    run_sync([RUN, LIFT], "w1d3")
    out = capsys.readouterr().out
    assert "✓ Synced 2 workouts to Garmin Connect and scheduled for" in out


def test_single_session_day_output_unchanged(run_sync, capsys):
    """The common case must read exactly as it did before."""
    run_sync([RUN], "w1d3")
    out = capsys.readouterr().out
    assert "Syncing W1: Marathon Pace 3x1.5 mi" in out
    assert "✓ Synced to Garmin Connect and scheduled for" in out
    assert "1 workout" not in out


def test_no_schedule_day_with_two_sessions(run_sync, capsys):
    run_sync([RUN, LIFT], "w1d3", no_schedule=True)
    out = capsys.readouterr().out
    assert out.count("Syncing W1:") == 2
    assert "✓ Uploaded 2 workouts to Garmin Connect" in out


def test_week_scope_still_prints_one_header(run_sync, capsys):
    """Wider scopes keep the single header plus a count."""
    run_sync([RUN, LIFT], "w1")
    out = capsys.readouterr().out
    assert out.count("Syncing Week 1") == 1
    assert "Syncing W1: Upper A 3x8" not in out
    assert "✓ Synced 2 workouts to Garmin Connect" in out


@pytest.mark.parametrize("duplicate", [False, True])
def test_invalid_second_workout_stops_before_remote_calls(tmp_path, duplicate, capsys):
    from paicer.sync import run_sync

    path = tmp_path / "plan.yaml"
    path.write_text(yaml.safe_dump(plan(RUN, dict(RUN, id="again") if duplicate else LIFT)), encoding="utf-8")
    integration = MagicMock()
    if duplicate:
        integration.build_workout.return_value = {}
        expected_error = "Duplicate Garmin workout name"
    else:
        integration.build_workout.side_effect = [{}, ValueError("bad steps")]
        expected_error = "bad steps"
    with patch("paicer.sync._get_integration", return_value=integration):
        with pytest.raises(SystemExit) as exc:
            run_sync(str(path), "w1")
    assert exc.value.code == 1
    assert expected_error in (capsys.readouterr().err if duplicate else capsys.readouterr().out)
    integration.authenticate.assert_not_called()
    integration.delete_by_id.assert_not_called()
    integration.upload_workout.assert_not_called()
    integration.schedule_workout.assert_not_called()


@pytest.mark.parametrize("no_schedule", [False, True])
def test_offline_preview(tmp_path, monkeypatch, no_schedule):
    from click.testing import CliRunner
    from paicer.cli import cli

    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    path = tmp_path / "plan.yaml"
    path.write_text(yaml.safe_dump(plan(
        RUN,
        dict(LIFT, optional=True),
        dict(RUN, id="off", name="Off", delivery={"garmin": {"enabled": False}}),
        workout(name="Rest"),
    )), encoding="utf-8")
    args = ["sync", "w1", "--dry-run", "--plan", str(path)]
    if no_schedule:
        args.append("--no-schedule")
    with patch("paicer.integrations.garmin.GarminIntegration.authenticate") as auth:
        result = CliRunner().invoke(cli, args)
    auth.assert_not_called()
    assert result.exit_code == 0, result.output
    action = "library only" if no_schedule else "schedule for 2026-01-07"
    assert f"Upload W1: {RUN['name']} ({action})" in result.output
    assert f"Upload W1: {LIFT['name']} (library only)" in result.output
    assert "Skipped: Off" in result.output and "Skipped: Rest" in result.output
    assert not (tmp_path / "config").exists()


@pytest.mark.parametrize("failure", ["upload", "schedule", "delete", None])
def test_replace_by_snapshot_id_only_after_success(tmp_path, failure, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    from paicer.sync import run_sync
    from paicer.integrations.garmin import GarminIntegration

    path = tmp_path / "plan.yaml"
    path.write_text(yaml.safe_dump(plan(RUN)), encoding="utf-8")
    integration = GarminIntegration()
    client = integration.client = MagicMock()
    client.get_workouts.side_effect = [[{"workoutId": 11, "workoutName": f"W1: {RUN['name']}"}], []]
    client.upload_workout.return_value = {"workoutId": 12}
    if failure == "upload":
        client.upload_workout.return_value = {}
    if failure == "schedule":
        client.schedule_workout.side_effect = RuntimeError("offline")
    if failure == "delete":
        client.delete_workout.side_effect = RuntimeError("offline")
    with patch("paicer.sync._get_integration", return_value=integration), patch.object(integration, "authenticate"):
        if failure:
            with pytest.raises(SystemExit, match="Check Garmin"):
                run_sync(str(path), "w1")
        else:
            run_sync(str(path), "w1")
    if failure == "upload":
        client.schedule_workout.assert_not_called()
    else:
        client.schedule_workout.assert_called_once_with("12", "2026-01-07")
    if failure in ("upload", "schedule"):
        client.delete_workout.assert_not_called()
    else:
        client.delete_workout.assert_called_once_with("11")


def test_remote_duplicates_across_pages(monkeypatch, tmp_path):
    from paicer.integrations.garmin import GarminIntegration
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    integration = GarminIntegration()
    integration.client = MagicMock()
    integration.client.get_workouts.side_effect = [
        [{"workoutName": str(i), "workoutId": i} for i in range(1, 101)],
        [{"workoutName": "1", "workoutId": 101}], [],
    ]
    with pytest.raises(ValueError, match="IDs: 1, 101"):
        integration.existing_workouts({"1"})


def sync_lift(tmp_path, client, settings, load=True):
    from paicer.config import write_config
    from paicer.integrations.garmin import GarminIntegration
    from paicer.sync import run_sync

    # The Paicer setting disagrees with the account and must not matter.
    write_config({"units": "metric"})
    exercise = dict(LIFT["exercises"][0], **({"load": m(135, "lb")} if load else {}))
    path = tmp_path / "plan.yaml"
    path.write_text(yaml.safe_dump(plan(dict(LIFT, exercises=[exercise]))), encoding="utf-8")
    integration = GarminIntegration()
    integration.client = client
    client.get_workouts.return_value = []
    client.get_userprofile_settings.side_effect = settings
    client.upload_workout.return_value = {"workoutId": 12}
    with patch("paicer.sync._get_integration", return_value=integration), patch.object(integration, "authenticate"):
        for _ in settings or [None]:
            run_sync(str(path), "w1")
    return [
        call.args[0]["workoutSegments"][0]["workoutSteps"][0]["workoutSteps"][0]["weightValue"]
        for call in client.upload_workout.call_args_list
    ]


def test_every_sync_reads_the_account_weight_unit(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    settings = [{"measurementSystem": "statute_us"}, {"measurementSystem": "metric"}]
    assert sync_lift(tmp_path, MagicMock(), settings) == [135, 61.2]


def test_unreadable_account_unit_stops_before_upload(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    client = MagicMock()
    with pytest.raises(SystemExit, match="before upload"):
        sync_lift(tmp_path, client, [RuntimeError("offline")])
    client.upload_workout.assert_not_called()


def test_sync_without_weights_does_not_need_the_unit(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    client = MagicMock()
    assert sync_lift(tmp_path, client, [], load=False) == [None]
    client.get_userprofile_settings.assert_not_called()

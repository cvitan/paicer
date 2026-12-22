"""Exercise the installed Garmin client without network or personal credentials."""

from unittest.mock import MagicMock, patch

from click.testing import CliRunner
from garminconnect import Garmin
import pytest

from paicer.cli import cli
from paicer.integrations.garmin import GarminIntegration


@pytest.fixture
def integration(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    return GarminIntegration()


def test_workout_http_contract(integration):
    integration.client = Garmin()
    requests = []

    def http(method, path, **kwargs):
        requests.append((method, path, kwargs))
        response = MagicMock()
        response.json.return_value = [] if method == "GET" else {"workoutId": 42}
        return response

    with patch.object(integration.client.client, "_run_request", side_effect=http):
        assert integration.existing_workouts({"W1: Run"}) == {}
        identity = integration.upload_workout({"workoutName": "W1: Run"})
        integration.schedule_workout(identity, "2027-01-04")
        integration.delete_by_id(identity)

    assert [(method, path) for method, path, _ in requests] == [
        ("GET", "/workout-service/workouts"),
        ("POST", "/workout-service/workout"),
        ("POST", "/workout-service/schedule/42"),
        ("DELETE", "/workout-service/workout/42"),
    ]
    assert requests[2][2]["json"] == {"date": "2027-01-04"}


def test_missing_session_never_prompts(integration):
    with (
        patch("click.prompt", side_effect=AssertionError),
        pytest.raises(RuntimeError, match="paicer login"),
    ):
        integration.authenticate()


def test_only_store_verified_session(integration):
    with patch("paicer.integrations.garmin.GarminAPI", autospec=True) as factory:
        client = factory.return_value
        client.client = MagicMock()
        client.login.side_effect = [ValueError("bad credentials"), (None, None)]
        with pytest.raises(ValueError):
            integration.login("test@example.org", "wrong", None)
        client.client.dump.assert_not_called()
        integration.login("test@example.org", "correct", None)
        client.client.dump.assert_called_once_with(integration.tokenstore)
        assert client.login.call_args.kwargs["tokenstore"] != integration.tokenstore


def test_login_requires_a_terminal():
    result = CliRunner().invoke(cli, ["login"])
    assert result.exit_code == 1
    assert "interactive terminal" in result.output
    assert "password" not in result.output


@pytest.mark.parametrize("count", [0, 38, 100, 101, 200])
def test_library_pagination_uses_one_based_offsets(integration, count):
    rows = [{"workoutId": i, "workoutName": str(i)} for i in range(1, count + 1)]
    starts = []

    def page(start, limit):
        starts.append(start)
        index = max(0, start - 1)
        return rows[index : index + limit]

    integration.client = MagicMock()
    integration.client.get_workouts.side_effect = page
    matches = integration.existing_workouts({str(i) for i in range(1, count + 1)})
    assert matches == {str(i): str(i) for i in range(1, count + 1)}
    assert starts == [*range(1, count + 1, 100), count + 1]


def test_repeated_page_still_stops_before_writes(integration):
    integration.client = MagicMock()
    integration.client.get_workouts.return_value = [
        {"workoutId": 1, "workoutName": "Run"}
    ]
    with pytest.raises(ValueError, match="overlapping pages"):
        integration.existing_workouts({"Run"})

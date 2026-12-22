import json
from datetime import datetime
from unittest.mock import patch

import pytest

from click.testing import CliRunner
from paicer.cli import cli
from paicer.review_data import default_review_week


@pytest.mark.parametrize(
    "date,week,ended",
    [
        ("2026-01-05", 1, False),
        ("2026-01-17", 1, False),
        ("2026-01-18", 2, False),
        ("2026-01-19", 2, True),
        ("2026-12-22", 2, True),
    ],
)
def test_default_review_week(date, week, ended):
    plan = {
        "plan": {"start_date": "2026-01-04"},
        "phases": [{"weeks": [{"week": 1}]}, {"weeks": [{"week": 2}]}],
    }
    actual, note = default_review_week(plan, datetime.fromisoformat(date))
    assert actual == week
    assert bool(note) == ended


@pytest.mark.parametrize(
    "date,scope,expected",
    [
        ("2026-12-22", [], 2),
        ("2026-12-22", ["w1"], 1),
        ("2026-01-01", [], None),
    ],
)
def test_default_review_stdout_and_scope(date, scope, expected):
    data = {"plan": {"start_date": "2026-01-05"}, "phases": [{"weeks": [{"week": 2}]}]}
    with (
        patch("paicer.cli._checked_plan", return_value=data),
        patch("paicer.review_data.datetime") as clock,
        patch("paicer.review_data.build_review") as fetch,
    ):
        clock.now.return_value = datetime.fromisoformat(date)
        fetch.return_value = {"week": expected}
        result = CliRunner().invoke(cli, ["review", *scope])
    if expected is None:
        fetch.assert_not_called()
        assert result.exit_code == 1 and "starts on" in result.stderr
    else:
        fetch.assert_called_once_with(data, expected, None)
        assert result.exit_code == 0 and json.loads(result.stdout) == {"week": expected}
        assert ("plan has ended" in result.stderr) == (not scope)

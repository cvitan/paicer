import json
from pathlib import Path

import pytest
from click.testing import CliRunner

from paicer.cli import cli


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
        ("", "invalid_type"),
        ("plan: []", "invalid_type"),
        ("plan: {name: Old}", "old_format"),
        ("plan: {start_date: 2026-02-30}", "invalid_yaml"),
        ("schema_version: 1\nplan: {start_date: 2026-01-05}", "invalid_type"),
        ("schema_version: 2\nplan: {}\nphases: 4", "invalid_enum"),
    ],
)
def test_bad_input(tmp_path, text, code):
    path = tmp_path / "input.yaml"
    path.write_text(text, encoding="utf-8")
    (tmp_path / "config").write_text(f"plan = '{path}'", encoding="utf-8")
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


def test_malformed_config(tmp_path):
    (tmp_path / "config").write_text("plan = [", encoding="utf-8")
    result = CliRunner().invoke(cli, ["validate", "--json"])
    assert result.exit_code == 1
    assert json.loads(result.stdout)["errors"][0]["code"] == "config_error"


def test_explicit_empty_path_ignores_config(tmp_path):
    (tmp_path / "config").write_text('plan = "missing.yaml"', encoding="utf-8")
    result = CliRunner().invoke(cli, ["validate", "--plan", "", "--json"])
    assert json.loads(result.stdout)["errors"][0]["code"] == "missing_plan"

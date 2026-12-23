from pathlib import Path
from click.testing import CliRunner
from paicer.cli import cli


def test_preview_apply_and_stale_token(tmp_path):
    target = tmp_path / "plan.yaml"
    candidate = tmp_path / "edit.yaml"
    original = (
        Path(__file__).parents[1] / "examples/reference-metric.yaml"
    ).read_bytes()
    target.write_bytes(original)
    candidate.write_bytes(b"# preserve\n" + original)
    args = ["plan", "apply", str(candidate), "--plan", str(target)]
    runner = CliRunner()
    preview = runner.invoke(cli, args)
    assert preview.exit_code == 0 and "+# preserve" in preview.output
    assert len(list(tmp_path.iterdir())) == 2
    commit = args + ["--commit", preview.output.split()[-1]]
    target.write_bytes(original + b"\n")
    assert runner.invoke(cli, commit).exit_code == 1
    target.write_bytes(original)
    assert runner.invoke(cli, commit).exit_code == 0
    assert target.read_bytes() == candidate.read_bytes()
    assert next(tmp_path.glob("*.bak")).read_bytes() == original
    candidate.write_text("plan: [", encoding="utf-8")
    assert runner.invoke(cli, args).exit_code == 1
    assert target.read_bytes() == b"# preserve\n" + original


def test_existing_lock_is_preserved_with_recovery_hint(tmp_path):
    target = tmp_path / "plan.yaml"
    candidate = tmp_path / "edit.yaml"
    target.write_bytes(
        (Path(__file__).parents[1] / "examples/reference-metric.yaml").read_bytes()
    )
    candidate.write_bytes(b"# new\n" + target.read_bytes())
    lock = tmp_path / ".plan.yaml.lock"
    lock.touch()
    args = ["plan", "apply", str(candidate), "--plan", str(target)]
    runner = CliRunner()
    token = runner.invoke(cli, args).output.split()[-1]
    result = runner.invoke(cli, args + ["--commit", token])
    assert result.exit_code == 1
    assert str(lock) in result.output and "no other Paicer edit" in result.output
    assert lock.exists() and not list(tmp_path.glob("*.bak"))


def test_plan_mode_preserved_and_backup_private(tmp_path):
    import os
    import pytest
    from paicer.edits import update_plan

    if os.name != "posix":
        pytest.skip("POSIX file modes")
    target = tmp_path / "plan.yaml"
    target.write_bytes(
        (Path(__file__).parents[1] / "examples/reference-metric.yaml").read_bytes()
    )
    target.chmod(0o640)
    candidate = tmp_path / "candidate.yaml"
    candidate.write_bytes(target.read_bytes() + b"\n")
    token = update_plan(target, candidate).split()[-1]
    update_plan(target, candidate, token)
    assert target.stat().st_mode & 0o777 == 0o640
    assert next(tmp_path.glob("*.bak")).stat().st_mode & 0o077 == 0

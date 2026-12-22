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
    candidate.write_text("plan: [")
    assert runner.invoke(cli, args).exit_code == 1
    assert target.read_bytes() == b"# preserve\n" + original

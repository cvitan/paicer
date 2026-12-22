import re
import subprocess
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


def test_portable_suite(tmp_path):
    command = [sys.executable, str(ROOT / "scripts/build_skills.py"), str(tmp_path)]
    subprocess.run(command, check=True, cwd=tmp_path)
    for name in ("create-plan", "review-progress"):
        skill = tmp_path / name
        _, header, body = (skill / "SKILL.md").read_text().split("---", 2)
        metadata = yaml.safe_load(header)
        assert metadata["name"] == name
        assert 0 < len(metadata["description"]) <= 1024
        assert "paicer" in metadata["compatibility"]
        assert "../" not in body and "Claude Code" not in body
        paths = re.findall(r"references/[a-z-]+\.(?:md|yaml)", body)
        assert paths
        for path in paths:
            source = "guides" if path.endswith(".md") else "examples"
            assert (skill / path).read_bytes() == (
                ROOT / source / Path(path).name
            ).read_bytes()
    marker = tmp_path / "review-progress/SKILL.md"
    marker.write_text("local")
    assert subprocess.run(command, cwd=tmp_path).returncode != 0
    assert marker.read_text() == "local"


def test_second_install_failure_rolls_back(tmp_path, monkeypatch):
    import runpy
    import pytest

    build = runpy.run_path(str(ROOT / "scripts/build_skills.py"))["build"]
    rename = Path.rename

    def conflict(source, target):
        if target == tmp_path / "review-progress":
            target.mkdir()
            (target / "local").write_text("existing")
            raise FileExistsError("conflict")
        return rename(source, target)

    monkeypatch.setattr(Path, "rename", conflict)
    with pytest.raises(FileExistsError):
        build(tmp_path)
    assert not (tmp_path / "create-plan").exists()
    assert (tmp_path / "review-progress/local").read_text() == "existing"


def test_repository_guide_paths():
    instructions = (ROOT / "AGENTS.md").read_text()
    for path in [
        "guides/plan-authoring.md",
        "guides/strength-coaching.md",
        "examples/reference-metric.yaml",
        "examples/reference-imperial.yaml",
    ]:
        assert f"`{path}`" in instructions and (ROOT / path).is_file()

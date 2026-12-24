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
        _, header, body = (skill / "SKILL.md").read_text(encoding="utf-8").split("---", 2)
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
    marker.write_text("local", encoding="utf-8")
    assert subprocess.run(command, cwd=tmp_path).returncode != 0
    assert marker.read_text(encoding="utf-8") == "local"


def test_second_install_failure_rolls_back(tmp_path, monkeypatch):
    import runpy
    import pytest

    build = runpy.run_path(str(ROOT / "scripts/build_skills.py"))["build"]
    rename = Path.rename

    def conflict(source, target):
        if target == tmp_path / "review-progress":
            target.mkdir()
            (target / "local").write_text("existing", encoding="utf-8")
            raise FileExistsError("conflict")
        return rename(source, target)

    monkeypatch.setattr(Path, "rename", conflict)
    with pytest.raises(FileExistsError):
        build(tmp_path)
    assert not (tmp_path / "create-plan").exists()
    assert (tmp_path / "review-progress/local").read_text(encoding="utf-8") == "existing"


def test_repository_guide_paths():
    instructions = (ROOT / "AGENTS.md").read_text(encoding="utf-8")
    for path in [
        "guides/plan-authoring.md",
        "guides/strength-coaching.md",
        "examples/reference-metric.yaml",
        "examples/reference-imperial.yaml",
    ]:
        assert f"`{path}`" in instructions and (ROOT / path).is_file()


def test_marketplaces_ship_same_portable_suite(tmp_path):
    import json
    import tomllib

    plugin = ROOT / "plugins/paicer"
    claude = json.loads((ROOT / ".claude-plugin/marketplace.json").read_text(encoding="utf-8"))
    codex = json.loads((ROOT / ".agents/plugins/marketplace.json").read_text(encoding="utf-8"))
    assert claude["name"] == codex["name"] == "paicer"
    (entry,) = claude["plugins"]
    (other,) = codex["plugins"]
    assert entry["name"] == other["name"] == "paicer"
    assert entry["source"] == "./plugins/paicer"
    assert other["source"] == {"source": "local", "path": entry["source"]}
    assert other["policy"]["installation"] == "AVAILABLE"
    versions = set()
    for runtime in ("claude", "codex"):
        manifest = json.loads((plugin / f".{runtime}-plugin/plugin.json").read_text(encoding="utf-8"))
        assert manifest["name"] == "paicer"
        versions.add(manifest["version"])
        if runtime == "codex":
            assert manifest["skills"] == "./skills/"
    assert len(versions) == 1

    subprocess.run(
        [sys.executable, ROOT / "scripts/build_skills.py", tmp_path], check=True
    )

    def files(folder):
        return {
            p.relative_to(folder): p.read_bytes()
            for p in folder.rglob("*")
            if p.is_file()
        }

    assert files(plugin / "skills") == files(tmp_path), (
        "Run scripts/build_skills.py --refresh"
    )
    minimum = set()
    for skill in tmp_path.glob("*/SKILL.md"):
        match = re.search(
            r"^compatibility: .*paicer CLI >=(\d+\.\d+\.\d+)\b", skill.read_text(encoding="utf-8"), re.M
        )
        assert match
        minimum.add(match[1])
    version = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]["version"]
    assert len(minimum) == 1
    assert tuple(map(int, minimum.pop().split("."))) <= tuple(
        # A trial version such as 0.5.0rc1 counts as 0.5.0.
        map(int, re.match(r"\d+\.\d+\.\d+", version)[0].split("."))
    )

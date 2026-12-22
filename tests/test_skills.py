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

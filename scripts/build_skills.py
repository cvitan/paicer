"""Assemble both Paicer skills for a runtime's skills directory."""

import argparse
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
SKILLS = ("create-plan", "review-progress")


def build(destination):
    destination.mkdir(exist_ok=True, parents=True)
    for name in SKILLS:
        path = destination / name
        if path.exists() or path.is_symlink():
            raise FileExistsError(
                f"{path} already exists. Move it aside before installing."
            )
    with TemporaryDirectory(dir=destination) as temp:
        for name in SKILLS:
            skill = Path(temp) / name
            skill.mkdir()
            copyfile(ROOT / "skills" / name / "SKILL.md", skill / "SKILL.md")
            references = skill / "references"
            references.mkdir()
            for guide in (
                "plan-authoring.md",
                "strength-coaching.md",
                "working-with-plans.md",
            ):
                copyfile(ROOT / "guides" / guide, references / guide)
            if name == "create-plan":
                for unit in ("metric", "imperial"):
                    example = f"reference-{unit}.yaml"
                    copyfile(ROOT / "examples" / example, references / example)
        installed = []
        try:
            for name in SKILLS:
                source = Path(temp) / name
                target = destination / name
                if target.exists() or target.is_symlink():
                    raise FileExistsError(f"{target} appeared during installation.")
                source.rename(target)
                installed.append((source, target))
        except OSError:
            for source, target in reversed(installed):
                target.rename(source)
            raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    try:
        build(parser.parse_args().destination)
    except OSError as exc:
        parser.error(str(exc))

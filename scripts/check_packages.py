"""Exercise an installed wheel and inspect the actual npm tarball offline after installation."""

import argparse
import json
import re
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parents[1]


def check_sdist(package):
    """Require a clean, tracked CLI source tree and the packaging metadata."""
    version = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    tracked = subprocess.check_output(
        ["git", "ls-files", "--", "src/paicer"], cwd=ROOT, text=True
    ).splitlines()
    allowed = {path for path in tracked if path.endswith(".py")}
    allowed.update(
        {
            ".gitignore",
            "LICENSE",
            "README.md",
            "pyproject.toml",
            "PKG-INFO",
            "src/paicer/data/exercises.json",
        }
    )
    expected = {f"paicer-{version}/{path}" for path in allowed}
    with tarfile.open(package, "r:gz") as archive:
        files = [member.name for member in archive if member.isfile()]
        if any(not member.isfile() and not member.isdir() for member in archive):
            raise ValueError("Unexpected link or special file in source archive")
    if set(files) != expected or len(files) != len(expected):
        raise ValueError(
            f"Unexpected or missing source files: {sorted(set(files) ^ expected)}"
        )


def check_wheel(wheel):
    version = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, PAICER_HOME=str(Path(tmp) / "home"))
        env.pop("PYTHONPATH", None)
        env.pop("VIRTUAL_ENV", None)
        venv = Path(tmp) / "venv"
        python = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
        program = python.with_name("paicer.exe" if os.name == "nt" else "paicer")

        def run(*args):
            return subprocess.check_output(args, cwd=tmp, env=env, text=True).strip()

        run("uv", "venv", "--python", "3.12", venv)
        run("uv", "pip", "install", "--python", python, wheel.resolve())
        if run(program, "version") != f"paicer {version}":
            raise ValueError("Installed wheel version differs from pyproject.toml")
        run(program, "exercises", "--search", "bench")
        for command in (["plan", "apply"], ["plan", "show"], ["login"]):
            run(program, *command, "--help")
        for plan in (ROOT / "examples").glob("*.yaml"):
            run(program, "validate", "--plan", plan, "--json")
            run(program, "sync", "all", "--dry-run", "--plan", plan)


def check_plugin(package):
    with tarfile.open(package, "r:gz") as archive:

        def read(path):
            member = archive.getmember("package/" + path)
            if not member.isfile():
                raise ValueError(f"Expected regular file: {path}")
            return archive.extractfile(member).read()

        manifest = json.loads(read(".claude-plugin/plugin.json"))
        if json.loads(read("package.json"))["version"] != manifest["version"]:
            raise ValueError("Plugin version mismatch")
        if (
            manifest["version"]
            != json.loads((ROOT / "claude-plugin/package.json").read_text())["version"]
        ):
            raise ValueError("Packed version differs from package.json")
        for name in ("create-plan", "review-progress"):
            prefix = f"skills/{name}/"
            if read(prefix + "SKILL.md") != (ROOT / prefix / "SKILL.md").read_bytes():
                raise ValueError(f"Stale {name}")
            files = list((ROOT / "guides").glob("*.md"))
            if name == "create-plan":
                files += list((ROOT / "examples").glob("reference-*.yaml"))
            for source in files:
                if read(prefix + "references/" + source.name) != source.read_bytes():
                    raise ValueError(f"Stale {source.name}")


def minimum_cli():
    versions = set()
    for name in ("create-plan", "review-progress"):
        skill = (ROOT / "skills" / name / "SKILL.md").read_text()
        match = re.search(
            r"^compatibility: .*paicer CLI >=(\d+\.\d+\.\d+)\b", skill, re.MULTILINE
        )
        if not match:
            raise ValueError(f"Missing minimum CLI in {name}")
        versions.add(match.group(1))
    if len(versions) != 1:
        raise ValueError("Skill minimum CLI versions disagree")
    return versions.pop()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", type=Path, nargs="?")
    parser.add_argument("--minimum-cli", action="store_true")
    args = parser.parse_args()
    if args.minimum_cli:
        print(minimum_cli())
    elif args.artifact is None:
        parser.error("Expected one sdist, wheel or npm tarball")
    elif args.artifact.name.endswith(".tar.gz"):
        check_sdist(args.artifact)
    elif args.artifact.suffix == ".whl":
        check_wheel(args.artifact)
    elif args.artifact.suffix == ".tgz":
        minimum_cli()
        check_plugin(args.artifact)
    else:
        parser.error("Expected one sdist, wheel or npm tarball")

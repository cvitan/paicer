"""Exercise an installed wheel and inspect the CLI source archive offline after installation."""

import argparse
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parents[1]


def check_sdist(package):
    """Require a clean, tracked CLI source tree and the packaging metadata."""
    version = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]["version"]
    tracked = subprocess.check_output(
        ["git", "ls-files", "--", "src/paicer"], cwd=ROOT, text=True, encoding="utf-8"
    ).splitlines()
    allowed = {path for path in tracked if path.endswith((".py", ".json"))}
    allowed.update(
        {
            ".gitignore",
            "LICENSE",
            "README.md",
            "pyproject.toml",
            "PKG-INFO",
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
    version = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]["version"]
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, PAICER_HOME=str(Path(tmp) / "home"))
        env.pop("PYTHONPATH", None)
        env.pop("VIRTUAL_ENV", None)
        venv = Path(tmp) / "venv"
        python = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
        program = python.with_name("paicer.exe" if os.name == "nt" else "paicer")

        def run(*args):
            return subprocess.check_output(args, cwd=tmp, env=env, text=True, encoding="utf-8").strip()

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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", type=Path)
    args = parser.parse_args()
    if args.artifact.name.endswith(".tar.gz"):
        check_sdist(args.artifact)
    elif args.artifact.suffix == ".whl":
        check_wheel(args.artifact)
    else:
        parser.error("Expected a source archive or wheel")

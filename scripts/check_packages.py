"""Check a built wheel or source package before anyone installs it, offline after setup."""

import argparse
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import tomllib
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PROJECT = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]
VERSION = PROJECT["version"]


def tracked(*folders):
    command = ["git", "ls-files", "--", *folders]
    output = subprocess.check_output(command, cwd=ROOT, text=True, encoding="utf-8")
    return set(output.splitlines())


def compare(files, expected):
    if set(files) != expected or len(files) != len(expected):
        raise ValueError(f"Unexpected or missing files: {sorted(set(files) ^ expected)}")


def check_sdist(package):
    """Require the tracked sources of the CLI and the core, and nothing else.

    Local agent settings, athlete plans and other projects in a checkout must
    never enter a package.
    """
    sources = tracked("src/paicer", "core", "bindings/python")
    expected = {path for path in sources if not path.startswith("core/tests/")}
    expected |= {"LICENSE", "README.md", "pyproject.toml", "PKG-INFO"}
    expected |= {"Cargo.toml", "Cargo.lock"}
    with tarfile.open(package, "r:gz") as archive:
        members = archive.getmembers()
    if any(not member.isfile() and not member.isdir() for member in members):
        raise ValueError("Unexpected link or special file in source archive")
    files = [member.name for member in members if member.isfile()]
    compare(files, {f"paicer-{VERSION}/{path}" for path in expected})


def check_wheel(wheel):
    """Require the CLI, the core and package details, then install and use them."""
    if "-cp312-abi3-" not in wheel.name:
        raise ValueError("Expected one build for Python 3.12 and later")
    with zipfile.ZipFile(wheel) as archive:
        names = archive.namelist()
    details = f"paicer-{VERSION}.dist-info/"
    files = [name for name in names if not name.startswith(details)]
    core = "_core.pyd" if "-win" in wheel.name else "_core.abi3.so"
    expected = {path.removeprefix("src/") for path in tracked("src/paicer")}
    compare(files, expected | {f"paicer/{core}"})
    install_and_use(wheel)


def install_and_use(package):
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, PAICER_HOME=str(Path(tmp) / "home"))
        env.pop("PYTHONPATH", None)
        env.pop("VIRTUAL_ENV", None)
        venv = Path(tmp) / "venv"
        python = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
        program = python.with_name("paicer.exe" if os.name == "nt" else "paicer")

        def run(*args):
            # Only ASCII is compared, and Windows programs may write another encoding.
            output = subprocess.check_output(args, cwd=tmp, env=env)
            return output.decode("utf-8", errors="replace").strip()

        run("uv", "venv", "--python", "3.12", venv)
        run("uv", "pip", "install", "--python", python, package.resolve())
        if run(program, "version") != f"paicer {VERSION}":
            raise ValueError("Installed version differs from pyproject.toml")
        run(program, "exercises", "--search", "bench")
        for command in (["plan", "apply"], ["plan", "show"], ["login"]):
            run(program, *command, "--help")
        check = (
            "import sys; from pathlib import Path; from paicer import _core; "
            "print(_core.check(Path(sys.argv[1]).read_text(encoding='utf-8')))"
        )
        for plan in (ROOT / "examples").glob("*.yaml"):
            run(program, "validate", "--plan", plan, "--json")
            run(program, "sync", "all", "--dry-run", "--plan", plan)
            if run(python, "-c", check, plan) != "[]":
                raise ValueError(f"The core finds problems in {plan.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", type=Path)
    parser.add_argument(
        "--install", action="store_true", help="also build and install a source package"
    )
    args = parser.parse_args()
    if args.artifact.name.endswith(".tar.gz"):
        check_sdist(args.artifact)
        if args.install:
            install_and_use(args.artifact)
    elif args.artifact.suffix == ".whl":
        check_wheel(args.artifact)
    else:
        parser.error("Expected a source archive or wheel")

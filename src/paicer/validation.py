"""Read a plan file and check it. The rules live in the Rust core.

Problems are {code, path, message}. Paths use zero-based YAML array indexes.
"""

import json
from pathlib import Path
import sys

from . import _core


def check_text(text):
    """Return every problem in a plan. An empty list means it is valid."""
    return json.loads(_core.check(text))


def load_checked_plan(path):
    """Return the plan, or None, and its problems.

    The plan carries `computed` values, such as dates and step lines, wherever
    something has to be worked out. `docs/architecture.md` lists them.
    """
    text, errors = _read(path)
    if errors:
        return None, errors
    opened = json.loads(_core.open(text))
    return opened["plan"], opened["errors"]


def show_workouts(path, week, day=None):
    """Return the workouts of a week or slot, or None, and the plan's problems."""
    text, errors = _read(path)
    if errors:
        return None, errors
    # The core counts weeks in 64 bits. No plan has a week that high.
    largest = 2**64 - 1
    day = None if day is None else min(day, largest)
    shown = json.loads(_core.show(text, min(week, largest), day))
    return shown["result"], shown["errors"]


def require_plan(path):
    """Fail before formatting or contacting an external service."""
    data, errors = load_checked_plan(path)
    if errors:
        for error in errors:
            print(f"Error at {error['path']}: {error['message']}", file=sys.stderr)
        raise SystemExit(1)
    return data


def _read(path):
    try:
        return Path(path).read_text(encoding="utf-8"), []
    except UnicodeDecodeError as exc:
        return None, [{"code": "invalid_yaml", "path": "$", "message": str(exc)}]
    except OSError as exc:
        return None, [{"code": "read_error", "path": "$", "message": str(exc)}]

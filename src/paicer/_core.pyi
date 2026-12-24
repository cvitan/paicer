"""Paicer's plan rules, written in Rust in `core/`."""

def check(yaml: str) -> str:
    """Return a JSON list of {code, path, message}. Empty means valid."""

def open(yaml: str) -> str:
    """Return JSON: {"errors": [...], "plan": null | the plan with `computed` values}."""

def show(yaml: str, week: int, day: int | None = None) -> str:
    """Return JSON: {"errors": [...], "result": null | what `plan show --json` prints}."""

def drafted(yaml: str, complete: bool) -> str:
    """Return JSON: {"text": the plan up to its last finished week, "weeks": [{"week", "workouts"}]}."""

def expand(text: str, complete: bool) -> str:
    """Return JSON: a draft in Coach's short form as a plan, {"text", "yaml", "weeks", "errors"}."""

def search(term: str) -> list[str]:
    """Return exercise ids whose id or category contains the term."""

def categories() -> list[tuple[str, int]]:
    """Return every exercise category and its size, sorted by name."""

def in_category(name: str) -> list[str]:
    """Return the exercise ids in one category."""

def suggest(value: str, options: list[str]) -> str | None:
    """Return the closest option, if any is close."""

def convert(value: float, from_: str, to: str) -> float | None:
    """Convert a measure, or return None when the units do not belong together."""

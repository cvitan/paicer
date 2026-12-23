"""The shared cases must stay equal to what the Python code answers."""

import runpy
from pathlib import Path

SCRIPT = Path(__file__).parents[1] / "scripts/save_cases.py"
save_cases = runpy.run_path(str(SCRIPT))


def test_saved_cases_match_todays_python():
    built, saved = save_cases["build"](), save_cases["load"]()
    for name in ("checks.json", "opened.json"):
        rows = {case["name"]: case for case in saved[name]}
        changed = [c["name"] for c in built[name] if c != rows.get(c["name"])]
        assert not changed, f"Run scripts/save_cases.py. Changed in {name}: {changed}"
    assert built == saved


def test_only_the_accepted_difference_is_excused():
    refused = [c["name"] for c in save_cases["load"]()["checks.json"] if c["rust_refuses"]]
    assert refused == ["badly indented quoted text"]

"""The saved cases and documents must not change by accident."""

import runpy
from pathlib import Path

SCRIPT = Path(__file__).parents[1] / "scripts/save_cases.py"
save_cases = runpy.run_path(str(SCRIPT))


def test_answers_and_documents_have_not_changed():
    built, saved = save_cases["build"](), save_cases["load"]()
    for name in ("checks.json", "opened.json"):
        rows = {case["name"]: case for case in saved[name]}
        changed = [c["name"] for c in built[name] if c != rows.get(c["name"])]
        assert not changed, f"Run scripts/save_cases.py. Changed in {name}: {changed}"
    documents = built["documents"]
    changed = [n for n, text in documents.items() if text != saved["documents"].get(n)]
    assert not changed, f"Run scripts/save_cases.py. Changed: {changed}"
    assert built == saved

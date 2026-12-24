"""Save what the core answers, as cases every language must match.

The saved answers came from Paicer 0.4.1, before its rules moved to Rust. Run
this from the repository root after changing a rule on purpose, and check that
only the cases you meant to change did:

    uv run python scripts/save_cases.py && git diff --stat core/tests/cases
"""

import json
from pathlib import Path
import tempfile

from paicer import _core

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "core/tests/cases"

BASE = """\
schema_version: 1
plan:
  id: test
  name: Test
  start_date: "2026-01-05"
  training_days: [1, 3, 6]
  units: metric
  overview: Overview
phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: Build
        workouts:
          - id: easy
            day: 1
            type: swim
            name: Easy
            description: Session
            steps:
              - type: work
                distance: {value: 20, unit: m}
"""

# Dates that cross months, every kind of line, and optional slots.
RICH = """\
x-private: {when: 2026-01-05, odd: .inf}
x-warmup: &warmup
  type: warmup
  distance: {value: 200, unit: m}
schema_version: 1
plan:
  id: rich
  name: Tempo – café 🏃
  start_date: "2026-02-18"
  training_days: [1, 3, 6]
  units: metric
  overview: Overview
phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: Swim
        workouts:
          - id: swim
            day: 1
            type: swim
            name: Swim
            description: Session
            steps:
              - *warmup
              - <<: *warmup
                type: work
                rpe: {min: 7, max: 8.5}
              - repeat: 3
                steps:
                  - {type: work, duration: {value: 90, unit: s}, rpe: 7}
                  - {type: rest, duration: {value: 30, unit: s}, description: Hidden}
                  - repeat: 2
                    steps:
                      - {type: rest, manual: true}
              - {type: work, duration: {value: 59.5, unit: s}}
              - {type: work, duration: {value: 3725.9, unit: s}}
              - {type: work, duration: {value: 1.5, unit: h}}
              - {type: work, distance: {value: 5.0, unit: km}}
              - {type: work, distance: {value: 0.25, unit: mi}}
              - {type: work, distance: {value: 123456.7, unit: yd}}
              - {type: work, distance: {value: 0.00001, unit: km}}
              - {type: work, distance: {value: 999999.9, unit: m}}
              - {type: work, distance: {value: 1000000, unit: m}}
              - {type: work, distance: {value: 1234567.25, unit: m}}
              - {type: work, distance: {value: 1.0e+20, unit: m}}
              - {type: work, distance: {value: 99999999999999999999, unit: m}}
              - {type: cooldown, manual: true}
              - {type: cooldown, manual: true, description: Easy choice}
          - id: extra
            day: 5
            optional: true
            type: run
            name: Extra
            description: No date
          - id: lift
            day: 3
            type: strength
            name: Lift
            description: Session
            exercises:
              - {exercise: barbell_back_squat, sets: 3, reps: 8, rpe: 7}
              - {exercise: barbell_back_squat, sets: 1, reps: 1, load: {value: 62.5, unit: kg}, rpe: {min: 7, max: 8}}
              - sets: 2
                superset:
                  - {exercise: barbell_bench_press, reps: 5, load: {value: 135, unit: lb}}
                  - {exercise: barbell_back_squat, duration: {value: 90, unit: s}}
              - sets: 1
                superset:
                  - {exercise: barbell_bench_press, manual: true, rpe: 6.5}
                  - {exercise: barbell_back_squat, distance: {value: 40, unit: m}, description: Slow}
      - week: 2
        description: Race
        workouts:
          - id: brick
            day: 2
            type: multisport
            name: Brick
            description: Session
            delivery: {garmin: {enabled: false}}
            legs:
              - {sport: bike, steps: [{type: work, duration: {value: 1, unit: h}, rpe: 5}]}
              - {sport: run, steps: [{repeat: 2, steps: [{type: work, distance: {value: 1, unit: km}, rpe: 6}]}]}
          - id: race
            day: 3
            type: race
            name: Race
            description: Session
            race_strategy:
              hr_cap: 165
              cap_release: {value: 10, unit: mi}
              one_liner: Hold back
  - phase: 2
    name: Peak
    description: Peak
    training_days: [7]
    weeks:
      - week: 3
        description: Long
        workouts:
          - {id: long, day: 1, type: track, name: Long, description: Session, delivery: {}}
"""


# Every kind of target, some with equal ends or a description.
TARGETS = """\
              - {type: warmup, distance: {value: 2, unit: km}, target: {type: hr_zone, zone: 2}}
              - repeat: 2
                steps:
                  - {type: work, duration: {value: 15, unit: min}, target: {type: pace, min: 310, max: 340, unit: sec_per_km}}
                  - {type: recovery, duration: {value: 90, unit: s}}
              - {type: work, distance: {value: 1, unit: mi}, target: {type: pace, min: 480, max: 480, unit: sec_per_mi}}
              - {type: work, manual: true, target: {type: power, min: 180, max: 200, unit: W}, rpe: 7}
              - {type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 30, max: 32.5, unit: km_per_h}}
              - {type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 18, max: 20, unit: mi_per_h}}
              - {type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 3, max: 4, unit: m_per_s}, description: Strides}
              - {type: cooldown, duration: {value: 5, unit: min}, target: {type: cadence, min: 85, max: 95, unit: rpm}, description: easy spin}
"""


def _with(old, new, base=BASE):
    assert base.count(old) == 1, old
    return base.replace(old, new)


def _name(value):
    return _with("  name: Test\n", f"  name: {value}\n")


def handwritten():
    """Return {name: yaml} for YAML that readers often disagree about."""
    values = [
        "5:10", "2026-01-05", "2026-02-30", "yes", "010", "1_000", ".inf", "1e5",
        "Off", "0x1F", "1.0e+5", "~", "", "=", "'5:10'", "2026-01-05 10:00:00",
    ]
    cases = {f"value {value or 'empty'}": _name(value) for value in values}
    cases["thousands separator"] = _with("value: 20", "value: 1_000")
    cases["minutes and seconds as a number"] = _with("value: 20", "value: 5:10")
    step = "              - type: work\n                distance: {value: 20, unit: m}\n"
    shared = "x-a: &a {type: work}\nx-b: &b {type: rest, manual: true}\n"
    cases["merge one mapping"] = shared + _with(
        step, "              - <<: *a\n                distance: {value: 20, unit: m}\n"
    )
    cases["merge a list"] = shared + _with(step, "              - <<: [*a, *b]\n")
    cases["merge something else"] = shared + _with(step, "              - <<: 5\n")
    cases["repeated key"] = _with("  name: Test\n", "  name: Test\n  name: 5\n")
    cases["alias to itself"] = "x-loop: &a [*a]\n" + BASE
    cases["second document"] = BASE + "---\na: 1\n"
    cases["tab after a colon"] = _with("  name: Test\n", "  name:\tTest\n")
    cases["tab after a space"] = _name("\tTest")
    cases["repeated anchor name"] = "x-a: &a 1\nx-b: &a 2\n" + BASE
    cases["anchor touching a colon"] = _with("  name: Test", "  name: &n: Test")
    cases["only control characters"] = _name('"\\x1f"')
    cases["alias as a key"] = "x-k: &k name\n" + _with("  name: Test", "  *k : Test")
    cases["empty key"] = _with("  name: Test\n", "  name: Test\n  : 1\n")
    cases["bracket never closed"] = _with("{value: 20, unit: m}", "{value: 20,")
    cases["block marker in braces"] = _with("unit: m}", "unit: >in}")
    cases["comment touching a bracket"] = _with("[1, 3, 6]", "[1, 3, 6]#days")
    cases["lone exclamation mark"] = _with("[1, 3, 6]", "[1, 3, ! 6]")
    cases["exclamation mark touching a brace"] = _with("{value: 20", "!{value: 20")
    cases["key on two lines"] = _with("{value: 20", "{value\n : 20")
    cases["line separator"] = _with("overview: Overview", "overview: Over\u2028view")
    cases["byte order mark inside"] = _with("phases:\n", "phases:\n\ufeff")
    cases["bracket on its own line"] = _with("[1, 3, 6]", "[\n    1, 3, 6\n  ]")
    cases["badly indented brackets"] = _with("[1, 3, 6]", "[1,\n  3, 6]")
    cases["line separator in quotes"] = _with("overview: Overview", 'overview: "a\u2028b"')
    cases["badly indented quoted text"] = _with(
        "overview: Overview", "overview: 'Intro\ncontinued'"
    )
    cases["windows line endings"] = RICH.replace("\n", "\r\n")
    cases["byte order mark"] = "\ufeff" + RICH
    cases["many kinds of workout"] = RICH
    cases["starts on a wednesday"] = _with("2026-01-05", "2026-01-07")
    cases["every kind of target"] = _with(step, TARGETS).replace("type: swim", "type: run")
    cases["empty file"] = ""
    return cases


def example_plans():
    paths = sorted((ROOT / "examples").glob("*.yaml"))
    return {path.stem: path.read_text(encoding="utf-8") for path in paths}


def take_computed(node, path, found):
    """Remove every `computed` from an opened plan, noting where it was."""
    if isinstance(node, dict):
        if "computed" in node:
            found[path] = node.pop("computed")
        for key, value in node.items():
            take_computed(value, f"{path}.{key}", found)
    elif isinstance(node, list):
        for index, value in enumerate(node):
            take_computed(value, f"{path}[{index}]", found)
    return found


def shown(plan, text):
    """Return `plan show` results for every week, its first slot and a missing week."""
    weeks = [week["week"] for phase in plan["phases"] for week in phase["weeks"]]
    out = {}
    for week in [*weeks, weeks[-1] + 1]:
        out[f"w{week}"] = json.loads(_core.show(text, week))["result"]
        if week in weeks:
            out[f"w{week}d1"] = json.loads(_core.show(text, week, 1))["result"]
    return out


def drafts():
    """Plans that stop somewhere: how much is finished, and which weeks."""
    plans, out = example_plans(), []
    for name, end, complete in (
        ("first-5k", "- week: 1", False),
        ("first-5k", "- week: 2", False),
        ("first-5k", "- week: 3", False),
        ("first-5k", "id: w5-thu", False),
        ("first-5k", "id: w5-thu", True),
        ("first-5k", None, False),
        ("first-5k", None, True),
        ("hm-tri-combo", "- phase: 2", False),
        ("hm-tri-combo", "- week: 6", False),
        ("strength-8week", "- week: 7", False),
    ):
        text = plans[name]
        cut = text.index(end) + len(end) if end else len(text)
        found = json.loads(_core.drafted(text[:cut], complete))
        # Lengths count Unicode characters, as Python does.
        case = {"plan": f"example {name}", "cut": cut, "complete": complete}
        out.append({**case, "text": len(found["text"]), "weeks": found["weeks"]})
        assert text.startswith(found["text"])
    return out


def documents():
    """Return {file name: text} for every example plan."""
    from click.testing import CliRunner

    from paicer.cli import cli

    out = {}
    with tempfile.TemporaryDirectory() as folder:
        env = {"PAICER_HOME": folder, "WORKOUT_INTEGRATION": "garmin"}

        def run(*args):
            result = CliRunner().invoke(cli, args, env=env, catch_exceptions=False)
            assert result.exit_code == 0, result.output
            return result.output

        for name in example_plans():
            plan = str(ROOT / f"examples/{name}.yaml")
            for suffix, options in ((".html", ["--html"]), (".md", [])):
                target = Path(folder) / (name + suffix)
                run("render", *options, "-o", str(target), "--plan", plan)
                out[target.name] = target.read_text(encoding="utf-8")
            out[f"{name}.sync.txt"] = run("sync", "all", "--dry-run", "--plan", plan)
    return out


def _json(name):
    return json.loads((CASES / name).read_text(encoding="utf-8"))


def kept_plans():
    names = {case["name"]: case["yaml"] for case in _json("checks.json")}
    return {n: text for n, text in names.items() if n.startswith(("test ", "damaged "))}


def build():
    """Work out every case again."""
    plans = {
        **{f"example {name}": text for name, text in example_plans().items()},
        **handwritten(),
        **kept_plans(),
    }
    checks, opened = [], []
    for name, text in plans.items():
        errors = json.loads(_core.check(text))
        checks.append({"name": name, "yaml": text, "errors": errors})
        if not errors:
            plan = json.loads(_core.open(text))["plan"]
            case = {"computed": take_computed(plan, "$", {}), "show": shown(plan, text)}
            opened.append({"name": name, "yaml": text, **case})
    return {
        "checks.json": checks,
        "opened.json": opened,
        "drafted.json": drafts(),
        "documents": documents(),
    }


def load():
    folder = CASES / "documents"
    return {
        "checks.json": _json("checks.json"),
        "opened.json": _json("opened.json"),
        "drafted.json": _json("drafted.json"),
        "documents": {p.name: p.read_text(encoding="utf-8") for p in folder.iterdir()},
    }


def save(cases):
    folder = CASES / "documents"
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.iterdir():
        old.unlink()
    for name, text in cases["documents"].items():
        (folder / name).write_text(text, encoding="utf-8", newline="\n")
    for name in ("checks.json", "opened.json", "drafted.json"):
        text = json.dumps(cases[name], ensure_ascii=False, indent=1) + "\n"
        (CASES / name).write_text(text, encoding="utf-8", newline="\n")
        print(f"{name}: {len(cases[name])} cases, {len(text.encode()) // 1024} KB")


if __name__ == "__main__":
    save(build())

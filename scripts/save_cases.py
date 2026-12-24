"""Save what Paicer's Python code answers, as cases every language must match.

Run it from the repository root after changing a plan rule:

    uv run python scripts/save_cases.py

The plans come from the examples, the test suite, damaged copies of those and
the hand-written ones below. The first run collects them. Later runs keep the
saved plans and only work out the answers again. Pass --collect to read the
test suite and damage plans again.
"""

import argparse
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile

import yaml

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "core/tests/cases"
CAPTURE = "PAICER_CAPTURE_PLANS"
DAMAGED = 200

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
    cases["empty file"] = ""
    return cases


# Python accepts these. Rust refuses them and names the line.
RUST_REFUSES = {
    "badly indented brackets",
    "badly indented quoted text",
    "line separator in quotes",
}

ODD = [
    "5:10", "1:02:03", "2026-01-05", "2026-02-30", "2026-01-05 10:00:00", "yes", "No",
    "on", "~", "", "null", "0", "-1", "1.0", "1.5", "1e5", "1.0e+5", "010", "08", "0x1F",
    "0b11", "1_000", ".inf", ".nan", "[]", "{}", "[1, 1]", "[1, 1.0]", "{a: 1}", "'text'",
    "'  '", '"a\\nb"', '"it\'s"', "=", "<<", "!!str 5", "!!int '5'", "!x 5", "*nope",
    "true", "3000", "7", "barbell_squat", "Bench Press", "air_squats", "a: b", "- x", "é",
    "'Easy Run'", "99999999999999999999", "+5", "0.00001", "1.", ".5", "manual",
    "sec_per_km", "text # note", "x" * 400, "|\n  hi", "? a", "@x", "%x", "`x",
]
EXTRA_KEYS = [
    "extra", "5", "on", "min", "max", "zone", "repeat", "manual", "2026-01-01",
    "garmin", "superset", "x-note",
]
MARKS = [
    ":", " ", "'", '"', "-", "#", "\t", ",", "[", "}", "&a ", "*a", "0", "\u00a0", "|", ">",
]


def damage(rng, text):
    """Make one to three random mistakes, like a hurried edit."""
    lines = text.split("\n")
    for _ in range(rng.choice([1, 1, 1, 2, 3])):
        i = rng.randrange(len(lines))
        line = lines[i]
        kind = rng.randrange(8)
        found = re.match(r"^(\s*(?:- )?[\w-]+:)( .*)?$", line)
        if kind <= 3 and found:
            lines[i] = f"{found[1]} {rng.choice(ODD)}"
        elif kind == 4:
            del lines[i]
            lines = lines or [""]
        elif kind == 5:
            lines.insert(i, line)
        elif kind == 6 and found:
            pad = re.match(r"^\s*", line)[0]
            lines.insert(i, f"{pad}{rng.choice(EXTRA_KEYS)}: {rng.choice(ODD)}")
        else:
            at = rng.randrange(len(line) + 1)
            lines[i] = line[:at] + rng.choice(MARKS) + line[at + rng.choice([0, 1]) :]
    return "\n".join(lines)


def pytest_configure(config):
    """Record every plan the test suite checks. Used by collect_test_plans."""
    import paicer.validation as validation

    folder, real, count = Path(os.environ[CAPTURE]), validation.validate_plan, [0]

    def spy(data):
        try:
            text = yaml.safe_dump(data, allow_unicode=True, sort_keys=False)
        except (yaml.YAMLError, RecursionError):
            return real(data)  # YAML cannot hold it, so no other reader meets it.
        count[0] += 1
        (folder / f"{count[0]:05}.yaml").write_text(
            text, encoding="utf-8", newline="\n"
        )
        return real(data)

    validation.validate_plan = spy


def collect_test_plans():
    examples = [
        yaml.safe_dump(yaml.safe_load(text), allow_unicode=True, sort_keys=False)
        for text in example_plans().values()
    ]
    with tempfile.TemporaryDirectory() as folder:
        env = dict(os.environ, PYTHONPATH=str(ROOT / "scripts"), **{CAPTURE: folder})
        command = [sys.executable, "-m", "pytest", "-q", "-p", "save_cases"]
        ignored = ["--ignore=tests/test_cases.py", "--ignore=tests/test_core.py"]
        subprocess.run([*command, *ignored], cwd=ROOT, env=env, check=True)
        texts = [p.read_text(encoding="utf-8") for p in sorted(Path(folder).iterdir())]
    return [text for text in dict.fromkeys(texts) if text not in examples]


def example_plans():
    paths = sorted((ROOT / "examples").glob("*.yaml"))
    return {path.stem: path.read_text(encoding="utf-8") for path in paths}


def collect():
    """Return {name: yaml} for the plans that later runs keep."""
    tests = collect_test_plans()
    rng, broken = random.Random(1), []
    sources = tests + [t for n, t in example_plans().items() if "reference" in n]
    while len(broken) < DAMAGED:
        text = damage(rng, rng.choice(sources))
        if text not in broken:
            broken.append(text)
    return {
        **{f"test {n}": text for n, text in enumerate(tests, 1)},
        **{f"damaged {n}": text for n, text in enumerate(broken, 1)},
    }


def answer(text):
    """Return the parsed plan and its problems, read from a file as the CLI does."""
    from paicer.validation import load_checked_plan

    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "plan.yaml"
        path.write_bytes(text.encode())
        data, errors = load_checked_plan(path)
    # Each YAML reader words these in its own way.
    hidden = [{**e, "message": ""} if e["code"] == "invalid_yaml" else e for e in errors]
    return data, hidden


def computed(data):
    """Return {path: values} using the helpers the CLI uses today."""
    from paicer import plan_utils as utils
    from paicer.exercises import exercise_name

    out = {}
    start, days = data["plan"]["start_date"], data["plan"]["training_days"]

    def steps(rows, path):
        for i, step in enumerate(rows):
            if "repeat" in step:
                steps(step["steps"], f"{path}[{i}].steps")
            elif "rpe" in step:
                out[f"{path}[{i}]"] = {"effort": utils.format_rpe(step["rpe"])}

    for p, phase in enumerate(data["phases"]):
        path = f"$.phases[{p}]"
        out[path] = {"dates": utils.calculate_phase_dates(start, phase["weeks"])}
        slots = phase.get("training_days", days)
        for w, week in enumerate(phase["weeks"]):
            loc, number = f"{path}.weeks[{w}]", week["week"]
            out[loc] = {
                "start": utils.calculate_workout_date(start, number, 1, [1]),
                "end": utils.calculate_workout_date(start, number, 1, [7]),
                "dates": utils.calculate_week_dates(start, number),
            }
            for i, workout in enumerate(week["workouts"]):
                at, date = f"{loc}.workouts[{i}]", None
                if workout["day"] <= len(slots):
                    date = utils.calculate_workout_date(
                        start, number, workout["day"], slots
                    )
                out[at] = {
                    "date": date,
                    "date_text": utils.format_display_date(date) if date else None,
                    "lines": utils.extract_step_lines(workout),
                    "exercise_names": utils.strength_exercise_names(workout),
                    "sport": utils.SPORT_LABELS[workout["type"]],
                    "garmin_sync": utils.syncs_to_garmin(workout),
                }
                steps(workout.get("steps", []), f"{at}.steps")
                for n, leg in enumerate(workout.get("legs", [])):
                    steps(leg["steps"], f"{at}.legs[{n}].steps")
                for exercise, part in utils.iter_exercises(workout):
                    out[f"{at}.{part}"] = {
                        "name": exercise_name(exercise["exercise"]),
                        "text": utils.exercise_cue(exercise),
                    }
                if "race_strategy" in workout:
                    marker = utils.race_marker(workout["race_strategy"]["cap_release"])
                    out[f"{at}.race_strategy"] = {"cap_release": " ".join(marker)}
    return out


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


def shown(data):
    """Return `plan show` results for every week, its first slot and a missing week."""
    from paicer.inspection import select_workouts

    weeks = [week["week"] for phase in data["phases"] for week in phase["weeks"]]
    out = {}
    for week in weeks:
        out[f"w{week}"] = select_workouts(data, week)
        out[f"w{week}d1"] = select_workouts(data, week, 1)
    out[f"w{weeks[-1] + 1}"] = None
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


def build(kept=None):
    """Work out every case again. Plans in the repository are read afresh."""
    plans = {
        **{f"example {name}": text for name, text in example_plans().items()},
        **handwritten(),
        **(kept_plans() if kept is None else kept),
    }
    checks, opened = [], []
    for name, text in plans.items():
        data, errors = answer(text)
        checks.append(
            {
                "name": name,
                "yaml": text,
                "errors": errors,
                "rust_refuses": name in RUST_REFUSES,
            }
        )
        if not errors and name not in RUST_REFUSES:
            case = {"computed": computed(data), "show": shown(data)}
            opened.append({"name": name, "yaml": text, **case})
    # JSON has no tuples, so compare what a reader of the files would see.
    checks, opened = json.loads(json.dumps([checks, opened]))
    return {"checks.json": checks, "opened.json": opened, "documents": documents()}


def load():
    folder = CASES / "documents"
    return {
        "checks.json": _json("checks.json"),
        "opened.json": _json("opened.json"),
        "documents": {p.name: p.read_text(encoding="utf-8") for p in folder.iterdir()},
    }


def save(cases):
    folder = CASES / "documents"
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.iterdir():
        old.unlink()
    for name, text in cases["documents"].items():
        (folder / name).write_text(text, encoding="utf-8", newline="\n")
    for name in ("checks.json", "opened.json"):
        text = json.dumps(cases[name], ensure_ascii=False, indent=1) + "\n"
        (CASES / name).write_text(text, encoding="utf-8", newline="\n")
        print(f"{name}: {len(cases[name])} cases, {len(text.encode()) // 1024} KB")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--collect", action="store_true", help="find the plans again")
    fresh = parser.parse_args().collect or not (CASES / "checks.json").exists()
    save(build(collect() if fresh else None))

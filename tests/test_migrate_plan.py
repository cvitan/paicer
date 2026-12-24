"""Convert plans from Paicer 0.3 and earlier."""

import runpy
import subprocess
import sys
from pathlib import Path

import pytest
import yaml

from tests.plans import check

SCRIPT = Path(__file__).parents[1] / "scripts/migrate_plan.py"
module = runpy.run_path(str(SCRIPT))
migrate, MigrationError = module["migrate"], module["MigrationError"]



def convert(text, units, load_unit="lb"):
    return migrate(text, units, load_unit)


OLD = """\
# My plan

# Pool sessions
swim_sessions:
  - &drills
    steps:
      - stepType: "warmup"
        endCondition: "lap.button"
        targetType: "no.target"
        description: "200m easy"
      - {stepType: rest, endCondition: lap.button, targetType: no.target}

plan:
  name: "Spring Build"   # keep me
  start_date: "2026-01-05"
  overview: |
    Intro
    # not a comment

phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: First
        workouts:
          # Tuesday
          - day: 1
            type: run
            name: "Tempo 3x5 min"
            description: "Tempo"
            garmin:
              steps:
                - stepType: warmup
                  endCondition: distance
                  endConditionValue: 1609  # 1 mi
                  targetType: heart.rate.zone
                  zoneNumber: 2
                - numberOfIterations: 3
                  stepType: repeat
                  childStepId: 1
                  steps:
                    - stepType: interval
                      endCondition: time
                      endConditionValue: 300
                      targetType: pace.zone
                      targetValueOne: 280
                      targetValueTwo: 317
                    - stepType: recovery
                      endCondition: time
                      endConditionValue: 90
                      targetType: no.target

          # Wednesday
          - day: 2
            type: swim
            name: Pool
            garmin: *drills
            description: Swim
          - day: 3
            type: swim
            name: Pool
            skip_garmin: true
            garmin: *drills  # same again
            description: Swim
          - day: 4
            type: strength
            name: Lift
            description: Lift
            garmin:
              steps:
                # Main lift
                - numberOfIterations: 3
                  stepType: repeat
                  steps:
                    - {stepType: interval, endCondition: reps, endConditionValue: 8, targetType: no.target, category: SQUAT, exerciseName: BARBELL_BACK_SQUAT, description: "8 reps @ RPE 7-8"}
                    - {stepType: rest, endCondition: time, endConditionValue: 90}
                - numberOfIterations: 2
                  stepType: repeat
                  steps:
                    - {stepType: interval, endCondition: reps, endConditionValue: 10, targetType: no.target, category: ROW, exerciseName: DUMBBELL_ROW}
                    - {stepType: interval, endCondition: time, endConditionValue: 45, targetType: no.target, category: SUSPENSION, exerciseName: PLANK, description: "45s hold"}
                - {stepType: interval, endCondition: reps, endConditionValue: 5, targetType: no.target, category: SQUAT, exerciseName: LEG_PRESS, weightValue: 200}
          - day: 5
            name: "Race"
            description: Race
            skip_garmin: true
            race_strategy:
              hr_cap: 165
              cap_release_km: 16
              one_liner: Hold
          - day: 6
            type: multisport
            name: Brick
            description: Brick
            garmin:
              legs:
                - sport: bike
                  steps:
                    - {stepType: interval, endCondition: distance, endConditionValue: 9656, targetType: no.target}
                - sport: run
                  steps:
                    - {stepType: interval, endCondition: distance, endConditionValue: 400, targetType: no.target}
# end
"""


@pytest.fixture(scope="module")
def result():
    text, notes = convert(OLD, "imperial")
    return text, notes, yaml.safe_load(text)


def workouts(data):
    return data["phases"][0]["weeks"][0]["workouts"]


def test_result_is_valid(result):
    assert check(result[2]) == []


def test_plan_header(result):
    data = result[2]
    assert data["schema_version"] == 1
    assert data["plan"]["id"] == "spring-build"
    assert data["plan"]["units"] == "imperial"
    assert data["plan"]["training_days"] == [1, 2, 3, 4, 5, 6, 7]


def test_comments_and_layout_survive(result):
    text = result[0]
    for line in (
        "# My plan\n",
        "# Pool sessions\n",
        '"Spring Build"   # keep me',
        "    # not a comment\n",
        "          # Tuesday\n",
        "          # Wednesday\n",
        "# end\n",
    ):
        assert line in text
    assert text.index("# My plan") < text.index("schema_version") < text.index("# Pool")


def test_dropped_comments_are_reported(result):
    assert [n for n in result[1] if "Main lift" in n]
    # Inline unit notes are replaced by real units.
    assert not [n for n in result[1] if "1 mi" in n]


def test_units_follow_the_plan(result):
    tempo = workouts(result[2])[0]
    warmup, group = tempo["steps"]
    assert warmup == {
        "type": "warmup",
        "distance": {"value": 1, "unit": "mi"},
        "target": {"type": "hr_zone", "zone": 2},
    }
    work, recovery = group["steps"]
    assert group["repeat"] == 3
    assert work["duration"] == {"value": 5, "unit": "min"}
    assert work["target"] == {
        "type": "pace",
        "min": 450,
        "max": 510,
        "unit": "sec_per_mi",
    }
    assert recovery == {"type": "recovery", "duration": {"value": 90, "unit": "s"}}


@pytest.mark.parametrize("values", [(295, 325), (3.3898, 3.0769), (3.0769, 3.3898)])
def test_both_old_pace_conventions(values):
    old = OLD.replace("280", str(values[0])).replace("317", str(values[1]))
    data = yaml.safe_load(convert(old, "metric")[0])
    target = workouts(data)[0]["steps"][1]["steps"][0]["target"]
    assert target == {"type": "pace", "min": 295, "max": 325, "unit": "sec_per_km"}


def test_shared_sessions_stay_shared(result):
    text, _, data = result
    assert text.count("steps: *drills") == 2 and "&drills" in text
    assert "x-swim-sessions:" in text
    _, first, second, *_ = workouts(data)
    assert first["steps"] is second["steps"]
    assert first["steps"] == [
        {"type": "warmup", "manual": True, "description": "200m easy"},
        {"type": "rest", "manual": True},
    ]
    assert "delivery" not in first
    assert second["delivery"] == {"garmin": {"enabled": False}}


def test_strength(result):
    squat, group, press = workouts(result[2])[3]["exercises"]
    assert squat == {
        "exercise": "barbell_back_squat",
        "sets": 3,
        "reps": 8,
        "rpe": {"min": 7, "max": 8},
        "rest": {"value": 90, "unit": "s"},
    }
    assert group == {
        "sets": 2,
        "superset": [
            {"exercise": "dumbbell_row", "reps": 10},
            {
                "exercise": "suspension_plank",
                "duration": {"value": 45, "unit": "s"},
                "description": "45s hold",
            },
        ],
    }
    assert press["load"] == {"value": 200, "unit": "lb"} and press["sets"] == 1


def test_superset_reads_before_its_rounds(result):
    text = result[0]
    group = text[text.index("- superset:") :]
    assert group.index("dumbbell_row") < group.index("\n                sets: 2\n")


def test_race_and_multisport(result):
    race, brick = workouts(result[2])[4:]
    assert race["type"] == "run" and "delivery" not in race
    assert race["race_strategy"]["cap_release"] == {"value": 16, "unit": "km"}
    bike, run = brick["legs"]
    assert bike["steps"][0]["distance"] == {"value": 6, "unit": "mi"}
    assert run["steps"][0]["distance"] == {"value": 400, "unit": "m"}


def test_ids_are_unique(result):
    ids = [w["id"] for w in workouts(result[2])]
    assert ids[:3] == ["w1-tempo-3x5-min", "w1-pool", "w1-pool-2"]


@pytest.mark.parametrize(
    "old,new,message",
    [
        ("endCondition: time", "endCondition: calories", "calories"),
        ("exerciseName: BARBELL_BACK_SQUAT", "exerciseName: NOPE", "NOPE"),
        ("            garmin: *drills\n", "            <<: *drills\n", "merge"),
    ],
)
def test_unsupported_input_names_the_line(old, new, message):
    with pytest.raises(MigrationError, match=rf"[Ll]ine \d+.*{message}"):
        convert(OLD.replace(old, new, 1), "metric")


def run(*args):
    command = [sys.executable, str(SCRIPT), "--load-unit", "lb", *map(str, args)]
    return subprocess.run(command, capture_output=True, text=True, encoding="utf-8")


def test_command_never_overwrites(tmp_path):
    source = tmp_path / "plan.yaml"
    source.write_text(OLD, encoding="utf-8")
    done = run(source, "--units", "imperial")
    assert done.returncode == 0, done.stderr
    output = tmp_path / "plan.v1.yaml"
    assert check(yaml.safe_load(output.read_text(encoding="utf-8"))) == []
    assert source.read_text(encoding="utf-8") == OLD
    assert str(output) in done.stdout
    output.write_text("mine", encoding="utf-8")
    assert run(source, "--units", "imperial").returncode == 1
    assert output.read_text(encoding="utf-8") == "mine"
    assert run(source, "--units", "imperial", "-o", source).returncode == 1
    assert source.read_text(encoding="utf-8") == OLD


def test_command_writes_nothing_when_the_result_is_invalid(tmp_path):
    source = tmp_path / "plan.yaml"
    source.write_text(OLD.replace("week: 1", "week: 2"), encoding="utf-8")
    done = run(source, "--units", "metric")
    assert done.returncode == 1 and "Expected week 1" in done.stderr
    assert list(tmp_path.iterdir()) == [source]


def test_already_migrated(tmp_path, result):
    with pytest.raises(MigrationError, match="already"):
        convert(result[0], "metric")


SMALL = """\
plan:
  name: Small
  start_date: "2026-01-05"
  overview: x
phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: First
        workouts:
          - day: 1
            type: SPORT
            name: A
            description: d
BODY"""


def small(body, sport="run", units="metric"):
    text, notes = convert(SMALL.replace("SPORT", sport).replace("BODY", body), units)
    data = yaml.safe_load(text)
    assert check(data) == []
    return workouts(data)[0], notes


def garmin(*steps):
    lines = "".join(f"                - {{{step}}}\n" for step in steps)
    return "            garmin:\n              steps:\n" + lines


RUN = "stepType: interval, endCondition: time, endConditionValue: 60, targetType: no.target"
CARRY = "stepType: interval, targetType: no.target, category: CARRY, exerciseName: FARMERS_WALK"


def test_lap_button_and_distance_strength_steps():
    body = garmin(
        CARRY + ", endCondition: distance, endConditionValue: 40",
        "stepType: rest, endCondition: lap.button",
        CARRY + ", endCondition: lap.button",
    )
    first, second = small(body, "strength")[0]["exercises"]
    assert first["distance"] == {"value": 40, "unit": "m"}
    assert first["rest"] == {"manual": True}
    assert second["manual"] is True


@pytest.mark.parametrize("word", ["Yes", "no", "null", "On"])
def test_notes_that_are_yaml_keywords(word):
    workout, _ = small(garmin(f'{RUN}, description: "{word}"'))
    assert workout["steps"][0]["description"] == word


def test_every_personal_comment_is_reported():
    body = (
        "            skip_garmin: true  # travelling\n"
        "            garmin:\n"
        "              steps:\n"
        "                - stepType: interval  # sore knee\n"
        "                  endCondition: distance\n"
        "                  endConditionValue: 5000  # 5 km\n"
        "                  targetType: pace.zone\n"
        "                  targetValueOne: 3.2258  # 5:10/km in m/s (faster)\n"
        "                  targetValueTwo: 2.9412  # 5:40/km\n"
        '                  description: "Rep #1"\n'
    )
    _, notes = small(body)
    assert [n.split("comment ")[1] for n in notes] == ["# sore knee"]
    _, notes = small("            skip_garmin: true  # travelling\n")
    assert [n.split("comment ")[1] for n in notes] == ["# travelling"]


def test_comment_beside_kept_skip_flag_survives():
    body = "            skip_garmin: true  # travelling\n" + garmin(RUN)
    text, notes = convert(SMALL.replace("SPORT", "run").replace("BODY", body), "metric")
    assert "garmin: {enabled: false}  # travelling" in text and notes == []


@pytest.mark.parametrize(
    "body,sport,message",
    [
        (garmin(RUN.replace(", endConditionValue: 60", "")), "run", "endConditionValue"),
        ("            skip_garmin: true\n" + garmin(RUN), "race", "race"),
    ],
)
def test_problems_in_the_original_name_the_line(body, sport, message):
    with pytest.raises(MigrationError, match=rf"^Line \d+: .*{message}"):
        small(body, sport)


@pytest.mark.parametrize("meters,km", [(14000, 14), (5000, 5), (1500, 1.5)])
def test_round_metric_distances_stay_metric_in_imperial_plans(meters, km):
    step = f"stepType: interval, endCondition: distance, endConditionValue: {meters}, targetType: no.target"
    workout, _ = small(garmin(step), units="imperial")
    assert workout["steps"][0]["distance"] == {"value": km, "unit": "km"}


@pytest.mark.parametrize("target", ["heart.rate.zone", "pace.zone", "grade"])
def test_unused_swim_targets_do_not_stop_the_migration(target):
    """0.3 ignored targets on swim steps, so incomplete ones were valid."""
    step = f"stepType: interval, endCondition: lap.button, targetType: {target}"
    swim, _ = small(garmin(step), "swim")
    assert swim["steps"] == [{"type": "work", "manual": True}]


@pytest.mark.parametrize(
    "target,field",
    [("heart.rate.zone", "zoneNumber"), ("pace.zone", "targetValueOne")],
)
def test_incomplete_target_names_the_line(target, field):
    step = RUN.replace("no.target", target)
    with pytest.raises(MigrationError, match=rf"^Line \d+: {field}"):
        small(garmin(step))


@pytest.mark.parametrize("meters", [1005, 2125, 4828, 6437])
def test_metric_distances_keep_every_meter(meters):
    step = f"stepType: interval, endCondition: distance, endConditionValue: {meters}, targetType: no.target"
    workout, _ = small(garmin(step))
    assert workout["steps"][0]["distance"] == {"value": meters / 1000, "unit": "km"}


LOADED = "stepType: interval, endCondition: reps, endConditionValue: 5, targetType: no.target, category: SQUAT, exerciseName: LEG_PRESS, weightValue: 135"


def loaded_plan():
    return SMALL.replace("SPORT", "strength").replace("BODY", garmin(LOADED))


@pytest.mark.parametrize("unit", ["lb", "kg"])
def test_weight_unit_is_the_one_given_not_the_plan_units(unit):
    """0.3 sent the bare number, shown in the Garmin account's own unit."""
    data = yaml.safe_load(convert(loaded_plan(), "metric", unit)[0])
    load = workouts(data)[0]["exercises"][0]["load"]
    assert load == {"value": 135, "unit": unit}


def test_weight_unit_is_never_guessed():
    with pytest.raises(MigrationError, match=r"^Line \d+: .*--load-unit"):
        convert(loaded_plan(), "metric", None)
    convert(SMALL.replace("SPORT", "run").replace("BODY", garmin(RUN)), "metric", None)


@pytest.mark.parametrize(
    "layout",
    [
        "garmin: *easy",
        "garmin:\n              *easy",
        "garmin: {steps: *inner}",
        "garmin: { steps: *inner }  # same again",
        "garmin:\n              steps: *inner",
        "garmin:\n              steps:\n                *inner",
    ],
)
def test_alias_layouts(layout):
    anchor = "&inner" if "inner" in layout else ""
    outer = "" if anchor else "&easy"
    shared = (
        f"sessions:\n  - {outer}\n    steps: {anchor}\n"
        f"      - {{{RUN}}}\n"
    )
    body = f"            {layout}\n            optional: false\n"
    text = shared + SMALL.replace("SPORT", "run").replace("BODY", body)
    data = yaml.safe_load(convert(text, "metric")[0])
    assert check(data) == []
    (session,) = workouts(data)
    assert session["steps"][0]["duration"] == {"value": 1, "unit": "min"}
    assert session["optional"] is False


@pytest.mark.parametrize("name", ["2027", "2027-01-05", "1e3", "Null"])
def test_plan_id_stays_text(name):
    text = SMALL.replace("name: Small", f'name: "{name}"')
    text = text.replace("SPORT", "run").replace("BODY", garmin(RUN))
    data = yaml.safe_load(convert(text, "metric")[0])
    assert check(data) == [] and data["plan"]["id"] == name.lower()


@pytest.mark.parametrize(
    "comment,reported",
    [
        ("# 1 mi", False),
        ("# 7:55/mi", False),
        ("# ~5 km", False),
        ("# 5:10/km in m/s (faster)", False),
        ("# 1 mi only if recovered, otherwise walk", True),
        ("# 5 km (skip if knee hurts)", True),
    ],
)
def test_only_pure_unit_notes_go_unreported(comment, reported):
    body = (
        "            garmin:\n              steps:\n"
        "                - stepType: interval\n"
        "                  endCondition: distance\n"
        f"                  endConditionValue: 1609  {comment}\n"
        "                  targetType: no.target\n"
    )
    assert bool(small(body)[1]) is reported


def test_byte_order_mark(tmp_path):
    source = tmp_path / "plan.yaml"
    source.write_text(OLD, encoding="utf-8-sig")
    assert run(source, "--units", "metric").returncode == 0


def test_outside_a_checkout_it_says_what_to_run():
    # -S hides every installed package, as in a Python without Paicer.
    command = [sys.executable, "-I", "-S", str(SCRIPT), "plan.yaml"]
    result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8")
    assert result.returncode == 1
    assert "--with paicer==0.4.1" in result.stderr and "Traceback" not in result.stderr

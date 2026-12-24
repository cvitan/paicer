"""Step lines for plan documents."""

import pytest

from paicer.formatters.html import HTMLFormatter, _markdown
from paicer.formatters.markdown import MarkdownFormatter
from tests.plans import m, opened, opened_workout, plan, step, workout


def cue(text, kind="work"):
    return {"type": kind, "manual": True, "description": text}


def lines(session):
    return opened_workout(session)["computed"]["lines"]


def names(session):
    return opened_workout(session)["computed"]["exercise_names"]


def html_of(data):
    return HTMLFormatter().render(opened(data))


REST = {"type": "rest", "manual": True}
SWIM = workout(
    type="swim",
    name="Swim",
    steps=[
        cue("200m easy freestyle", "warmup"),
        REST,
        cue("4x50m catch-up drill"),
        REST,
        {"repeat": 4, "steps": [cue("100m freestyle @ RPE 6"), REST]},
        cue("100m easy", "cooldown"),
    ],
)
BENCH = {"exercise": "barbell_bench_press", "reps": 8, "rest": m(90, "s")}
STRENGTH = workout(
    type="strength",
    name="Lift",
    exercises=[
        {"sets": 3, "superset": [BENCH, dict(BENCH, exercise="dumbbell_flye", reps=10)]},
        dict(BENCH, exercise="barbell_biceps_curl", sets=1, reps=12),
        dict(BENCH, sets=2),
    ],
)


def test_swim_lines():
    assert lines(SWIM) == [
        "200m easy freestyle",
        "4x50m catch-up drill",
        [4, ["100m freestyle @ RPE 6"]],
        "100m easy",
    ]


def test_swim_line_without_description_uses_the_measure():
    swim = workout(type="swim", steps=[step(distance=m(100, "yd"))])
    assert lines(swim) == ["100 yd"]


def test_strength_lines():
    assert lines(STRENGTH) == [
        [3, ["Barbell Bench Press — 8 reps", "Dumbbell Flye — 10 reps"]],
        "Barbell Biceps Curl — 12 reps",
        [2, ["Barbell Bench Press — 8 reps"]],
    ]


@pytest.mark.parametrize(
    "fields,text",
    [
        ({"duration": m(45, "s")}, "45s"),
        ({"reps": 1, "rpe": 9}, "1 rep @ RPE 9"),
        ({"reps": 5, "load": m(135, "lb"), "rpe": 8}, "5 reps @ 135 lb, RPE 8"),
        ({"reps": 5, "rpe": {"min": 7, "max": 8}}, "5 reps @ RPE 7-8"),
        ({"reps": 5, "rpe": 8, "description": "Pause low"}, "Pause low"),
    ],
)
def test_strength_cues(fields, text):
    lift = workout(type="strength", exercises=[{"exercise": "plank", "sets": 1, **fields}])
    assert lines(lift) == [f"Plank — {text}"]


@pytest.mark.parametrize("sport", ["run", "bike", "track", "race"])
def test_other_sports_produce_no_lines(sport):
    session = workout(type=sport) if sport == "race" else dict(SWIM, type=sport)
    assert lines(session) == []


def test_unstructured_workouts_produce_no_lines():
    assert lines(workout(type="strength")) == []
    assert lines(workout(type="swim")) == []


def test_strength_inventory_lists_each_exercise_once():
    assert names(STRENGTH) == [
        "Barbell Bench Press",
        "Dumbbell Flye",
        "Barbell Biceps Curl",
    ]
    assert names(SWIM) == []


def test_html_collapses_strength_but_lists_swim_steps():
    lift = HTMLFormatter("a4").render(opened(plan(STRENGTH)))
    assert (
        "Exercises:</span> Barbell Bench Press, Dumbbell Flye, Barbell Biceps Curl"
        in lift
    )
    assert "8 reps" not in lift and "workout-steps'>" not in lift
    swim = HTMLFormatter("a4").render(opened(plan(SWIM))).split("</style>")[1]
    assert "workout-steps'>" in swim and "200m easy freestyle" in swim
    assert "exercise-list" not in swim


@pytest.mark.parametrize("unit,word", [("km", "km"), ("mi", "mile")])
def test_race_strategy_uses_the_plan_unit(unit, word):
    race = workout(
        type="race",
        race_strategy={"hr_cap": 165, "cap_release": m(10, unit), "one_liner": "Hold"},
    )
    assert f"until {word} **10**" in MarkdownFormatter().render(opened(plan(race)))
    assert f"until {word} <strong>10</strong>" in html_of(plan(race))


def test_html_links_to_every_week():
    data = plan(SWIM)
    html = html_of(data)
    weeks = [week["week"] for phase in data["phases"] for week in phase["weeks"]]
    for week in weeks:
        assert f"<a href='#week-{week}' aria-label='Week {week}'>{week}</a>" in html
        assert html.count(f"id='week-{week}'") == 1


def test_html_renders_markdown_in_descriptions():
    data = plan(SWIM)
    data["plan"]["overview"] = "Two races:\n- **Half**: May\n- Tri: July\n| A | B |\n|---|---|\n| 1 | 2 |"
    data["phases"][0]["description"] = "**Format:** four runs,\nthen one ride"
    data["phases"][0]["weeks"][0]["description"] = "Build gently.\n- Sleep\n- Eat"
    html = html_of(data)
    assert "**" not in html.split("</style>")[1]
    assert "<li><strong>Half</strong>: May</li>" in html
    assert "<strong>Format:</strong> four runs,\nthen one ride</p>" in html
    assert "<li>Sleep</li>" in html


def test_html_race_notes_keep_lines_after_a_list_separate():
    notes = "By leg:\n- Bike: cap 160. Save legs\n  for the run.\n- Run: push\nFuel: 2 gels\nWater: 1"
    race = workout(
        type="race",
        race_strategy={"hr_cap": 165, "cap_release": m(10, "km"), "one_liner": "Hold", "notes": notes},
    )
    html = html_of(plan(race))
    assert "<li>Run: push</li>" in html
    assert "<p>Fuel: 2 gels<br />\nWater: 1</p>" in html


@pytest.mark.parametrize(
    "text,expected",
    [
        ("**Paces**\n| A | B |\n|---|---|\n| 1 | 2 |", "<td>1</td>"),
        ("- x\n| A | B |\n|---|---|\n| 1 | 2 |", "<li>x</li>\n</ul>\n<table>"),
        ("**Focus**\n- a\n- b", "<li>a</li>\n<li>b</li>"),
        ("Order:\n1. Swim\n2. Bike", "<li>Swim</li>\n<li>Bike</li>"),
        ("- a long\nitem", "<li>a long\nitem</li>"),
        ("#1 priority: sleep", "<p>#1 priority: sleep</p>"),
        ("Goals:\n- #1 finish", "<li>#1 finish</li>"),
        ("Build.\n**Volume:** 39 km", "<p>Build.</p>\n<p><strong>Volume:</strong>"),
        ("Key:\n  - easy\n  - tempo", "<li>easy</li>\n<li>tempo</li>"),
        ("- a\n  - nested\n- b", "<li>a<ul>\n<li>nested</li>"),
    ],
)
def test_markdown_works_without_blank_lines(text, expected):
    assert expected in _markdown(text)


def test_markdown_keeps_a_bold_line_out_of_the_list_above():
    html = _markdown("- Run: push\n**Fuel:** 2 gels", keep_line_breaks=True)
    assert "<li>Run: push</li>" in html
    assert "<p><strong>Fuel:</strong> 2 gels</p>" in html


@pytest.mark.parametrize(
    "kind,name,title",
    [
        ("run", "Easy 8 km", "Run: Easy 8 km"),
        ("bike", "Bike Intervals", "Bike Intervals"),
        ("run", "RACE: Brooklyn Half", "RACE: Brooklyn Half"),
        ("bike", "Race simulation", "Bike: Race simulation"),
    ],
)
def test_html_titles_name_the_sport_once(kind, name, title):
    html = html_of(plan(workout(id="titled", type=kind, name=name)))
    assert f"<div class='workout-day'>{title}</div>" in html

//! Drafts in the short form the iPhone app's Coach writes.
use serde_json::{json, Value};

const TEN_K: &str = include_str!("recipes/10k.yaml");
const TEN_K_PLAN: &str = include_str!("recipes/10k-plan.yaml");
const TWO_RACES: &str = include_str!("../../examples/hm-tri-combo.yaml");

/// A short draft with a change of training days in its second phase.
const SHORT: &str = r#"recipe: 1
plan: {id: short, name: Short, start_date: "2026-01-05", training_days: [2, 4, 5, 7], units: metric, overview: "Dates like 2026-01-05 stay text"}
phases:
- phase: 1
  name: Base
  description: Base
  weeks:
  - week: 1
    description: Three sessions
    templates:
      easy: {params: [day, km], day: $day, type: run, name: "Easy $km km", description: "Run $km km, about 6:45/km.", steps: [{type: work, distance: {value: $km, unit: km}, target: {type: hr_zone, zone: 2}}]}
      lift: {params: [sets, extra], day: 2, type: strength, name: Full body, description: Lift, optional: $extra, exercises: [{exercise: goblet_squat, sets: $sets, reps: 8}]}
    workouts:
    - [easy, 1, 5]
    - [lift, 2, false]
    - [easy, 4, 7.5]
  - week: 2
    description: Four sessions, and nothing in slot 2
    workouts:
    - [easy, 1, 5]
    - [easy, 3, 5]
    - {id: w2-swim, day: 4, type: swim, name: Swim, description: "Costs $km"}
    - [lift, 3, true]
- phase: 2
  name: Build
  description: Build
  training_days: [1, 2, 3, 5, 6, 7]
  weeks:
  - week: 3
    description: Slot 4 is Friday now
    workouts:
    - [easy, 1, 6]
    - {id: w3-ride, day: 4, type: bike, name: Ride, description: Ride}
    - [easy, 4, 3]
"#;

fn parsed(text: &str) -> Value {
    serde_json::from_str(text).unwrap()
}

fn expand(text: &str) -> Value {
    parsed(&paicer_core::expand(text, true))
}

/// The plan a draft stands for, opened.
fn opened(text: &str) -> Value {
    let answer = expand(text);
    assert_eq!(answer["errors"], json!([]), "{}", answer["yaml"].as_str().unwrap());
    let yaml = answer["yaml"].as_str().unwrap();
    assert_eq!(paicer_core::check(yaml), "[]");
    parsed(&paicer_core::open(yaml))["plan"].clone()
}

fn errors(text: &str) -> Vec<(String, String)> {
    let answer = expand(text);
    let field = |row: &Value, name: &str| row[name].as_str().unwrap().to_string();
    let rows = answer["errors"].as_array().unwrap().iter();
    rows.map(|row| (field(row, "path"), field(row, "message"))).collect()
}

fn numbers(answer: &Value) -> Vec<(u64, u64)> {
    let rows = answer["weeks"].as_array().unwrap().iter();
    rows.map(|row| (row["week"].as_u64().unwrap(), row["workouts"].as_u64().unwrap())).collect()
}

fn workouts(plan: &Value) -> Vec<Vec<&Value>> {
    let weeks = plan["phases"].as_array().unwrap().iter();
    let weeks = weeks.flat_map(|phase| phase["weeks"].as_array().unwrap());
    weeks.map(|week| week["workouts"].as_array().unwrap().iter().collect()).collect()
}

fn values<'a>(week: &[&'a Value], pointer: &str) -> Vec<&'a Value> {
    week.iter().map(|workout| workout.pointer(pointer).unwrap()).collect()
}

#[test]
fn the_10k_gives_the_plan_chatgpt_wrote_in_full() {
    let plan = opened(TEN_K);
    assert_eq!(workouts(&plan).iter().map(Vec::len).sum::<usize>(), 41);
    assert_eq!(plan, parsed(&paicer_core::open(TEN_K_PLAN))["plan"]);
}

#[test]
fn every_example_survives_being_written_again() {
    let examples = concat!(env!("CARGO_MANIFEST_DIR"), "/../examples");
    for file in std::fs::read_dir(examples).unwrap() {
        let path = file.unwrap().path();
        if path.extension().is_none_or(|kind| kind != "yaml") {
            continue;
        }
        let plan = std::fs::read_to_string(&path).unwrap();
        let recipe = plan.replacen("schema_version: 1", "recipe: 1", 1);
        assert_ne!(recipe, plan);
        assert_eq!(opened(&recipe), parsed(&paicer_core::open(&plan))["plan"], "{path:?}");
    }
}

#[test]
fn phases_keep_their_own_days() {
    let plan = opened(&TWO_RACES.replacen("schema_version: 1", "recipe: 1", 1));
    let weeks = workouts(&plan);
    let count = |weeks: &[Vec<&Value>]| weeks.iter().map(Vec::len).sum::<usize>();
    assert_eq!([count(&weeks[..5]), count(&weeks[5..12]), count(&weeks[12..])], [25, 44, 54]);
    // Slot 5 of the first phase does not exist, so its optional ride has no date.
    for week in &weeks[..5] {
        let outside: Vec<_> = week.iter().filter(|workout| workout["day"] == 5).collect();
        assert!(outside.iter().all(|w| w["optional"] == true && w["computed"]["date"].is_null()));
        assert_eq!(outside.len(), 1);
    }
    let on = |week: usize, slot: u64| -> Vec<&Value> {
        let rows = weeks[week - 1].iter().filter(|workout| workout["day"] == slot);
        rows.map(|workout| &workout["computed"]["date"]).collect()
    };
    assert_eq!(on(1, 4), ["2026-03-01"], "Sunday");
    assert_eq!(on(6, 4), ["2026-04-02", "2026-04-02"], "two on Thursday");
    assert_eq!(on(6, 6).len(), 0);
    assert_eq!(weeks[12].len(), 3);
    assert_eq!(on(14, 4), ["2026-05-29"], "Friday");
    assert_eq!(weeks[20].last().unwrap()["type"], "race");
}

#[test]
fn templates_reach_over_weeks_and_phases() {
    let plan = opened(SHORT);
    let weeks = workouts(&plan);
    assert_eq!(weeks.iter().map(Vec::len).collect::<Vec<_>>(), [3, 4, 3]);
    assert_eq!(values(&weeks[0], "/computed/date"), ["2026-01-06", "2026-01-08", "2026-01-11"]);
    assert_eq!(values(&weeks[2], "/computed/date"), ["2026-01-19", "2026-01-23", "2026-01-23"]);
    assert_eq!(values(&weeks[0], "/name"), ["Easy 5 km", "Full body", "Easy 7.5 km"]);
    assert_eq!(weeks[0][2]["steps"][0]["distance"], json!({"value": 7.5, "unit": "km"}));
    assert_eq!(weeks[0][2]["description"], "Run 7.5 km, about 6:45/km.");
    assert_eq!([&weeks[0][1]["optional"], &weeks[1][3]["optional"]], [false, true]);
    assert_eq!(plan["plan"]["overview"], "Dates like 2026-01-05 stay text");
    assert_eq!(weeks[1][2]["description"], "Costs $km", "only templates have parameters");
}

#[test]
fn ids_and_names_that_repeat_get_a_number() {
    let plan = opened(SHORT);
    let weeks = workouts(&plan);
    assert_eq!(values(&weeks[0], "/id"), ["w1-easy", "w1-lift", "w1-easy-2"]);
    assert_eq!(values(&weeks[1], "/id"), ["w2-easy", "w2-easy-2", "w2-swim", "w2-lift"]);
    assert_eq!(values(&weeks[1], "/name"), ["Easy 5 km", "Easy 5 km (2)", "Swim", "Full body"]);

    // What was written in full keeps its id and name, also when it comes later.
    let ride = "{id: w3-ride, day: 4, type: bike, name: Ride, description: Ride}";
    let run = r#"{id: w3-easy, day: 4, type: run, name: "Easy 6 km", description: R, steps: [{type: work, manual: true}]}"#;
    let plan = opened(&SHORT.replace(ride, run));
    let weeks = workouts(&plan);
    assert_eq!(values(&weeks[2], "/id"), ["w3-easy-2", "w3-easy", "w3-easy-3"]);
    assert_eq!(values(&weeks[2], "/name"), ["Easy 6 km (2)", "Easy 6 km", "Easy 3 km"]);

    // An id in the template counts as written.
    let fixed = SHORT.replace("lift: {params", "lift: {id: \"my-$sets\", params");
    assert_eq!(workouts(&opened(&fixed))[0][1]["id"], "my-2");
}

#[test]
fn mistakes_name_the_template_and_the_place() {
    let week = "$.phases[0].weeks[0]";
    for (old, new, path, message) in [
        (
            "[easy, 1, 5]\n    - [lift, 2",
            "[easy, 1]\n    - [lift, 2",
            format!("{week}.workouts[0]"),
            "easy needs 2 values (day, km), not 1.",
        ),
        (
            "[lift, 2, false]",
            "[lift, 2, false, 3]",
            format!("{week}.workouts[1]"),
            "lift needs 2 values (sets, extra), not 3.",
        ),
        (
            "[lift, 2, false]",
            "[lifts, 2, false]",
            format!("{week}.workouts[1]"),
            "There is no template lifts here. Define it in this week or an earlier one.",
        ),
        (
            "[lift, 2, false]",
            "[lift, [2], false]",
            format!("{week}.workouts[1]"),
            "sets of lift has to be a single value.",
        ),
        (
            "[lift, 2, false]",
            "[]",
            format!("{week}.workouts[1]"),
            "Start with the name of a template.",
        ),
        (
            "Run $km km",
            "Run $miles km",
            format!("{week}.templates.easy.description"),
            "easy has no parameter miles.",
        ),
        (
            "params: [day, km]",
            "params: [day, day]",
            format!("{week}.templates.easy.params"),
            "List each parameter once, as a word such as km.",
        ),
        (
            "params: [day, km]",
            "params: day",
            format!("{week}.templates.easy.params"),
            "List each parameter once, as a word such as km.",
        ),
        (
            "      lift:",
            "      Long Run: {day: 1}\n      lift:",
            format!("{week}.templates"),
            "Name a template with lowercase letters, digits, - and _, not 'Long Run'.",
        ),
        (
            "nothing in slot 2\n",
            "nothing in slot 2\n    templates: {easy: {day: 1}}\n",
            "$.phases[0].weeks[1].templates.easy".into(),
            "easy is defined already. Use another name.",
        ),
        ("recipe: 1", "recipe: 2", "$.recipe".into(), "Use recipe: 1."),
    ] {
        assert!(SHORT.contains(old), "{old}");
        let found = errors(&SHORT.replacen(old, new, 1));
        assert_eq!(found, [(path, message.to_string())], "{new}");
    }
}

#[test]
fn a_template_cannot_be_used_before_its_week() {
    let start = SHORT.find("    templates:").unwrap();
    let end = SHORT.find("    workouts:").unwrap();
    let moved = SHORT[..start].to_string()
        + &SHORT[end..].replacen("slot 2\n", &format!("slot 2\n{}", &SHORT[start..end]), 1);
    let found = errors(&moved);
    assert_eq!(found.len(), 3);
    assert!(found.iter().all(|(path, _)| path.starts_with("$.phases[0].weeks[0].workouts")));
}

#[test]
fn values_are_put_in_once() {
    let plan = opened(&SHORT.replace("[lift, 2, false]", "[note, \"$km ${km} $5\", 3]").replace(
        "      lift:",
        "      note: {params: [text, n], day: 2, type: run, name: \"${n}x: $text\", description: $text}\n      lift:",
    ));
    let workout = workouts(&plan)[0][1];
    assert_eq!(workout["name"], "3x: $km ${km} $5");
    assert_eq!(workout["description"], "$km ${km} $5");
}

#[test]
fn the_plan_check_still_applies() {
    let week = "$.phases[0].weeks[0].workouts";
    for (old, new, path) in [
        ("goblet_squat", "goblet_squats", format!("{week}[1].exercises[0].exercise")),
        ("[easy, 4, 7.5]", "[easy, 5, 7.5]", format!("{week}[2].day")),
        ("[easy, 4, 7.5]", "[easy, 4, far]", format!("{week}[2].steps[0].distance.value")),
        ("[easy, 4, 7.5]", "7", format!("{week}[2]")),
        ("\"2026-01-05\", training", "2026-01-05, training", "$.plan.start_date".into()),
        ("  - week: 3", "  - week: 4", "$.phases[1].weeks[0].week".into()),
    ] {
        assert!(SHORT.contains(old), "{old}");
        let found = errors(&SHORT.replacen(old, new, 1));
        assert_eq!(found[0].0, path, "{new}: {found:?}");
    }
}

#[test]
fn weeks_appear_one_by_one() {
    let lines: Vec<usize> = TEN_K.match_indices('\n').map(|(at, _)| at + 1).collect();
    let mut seen = vec![];
    for at in lines {
        let answer = parsed(&paicer_core::expand(&TEN_K[..at], false));
        assert_eq!(answer["errors"], json!([]));
        let text = answer["text"].as_str().unwrap();
        assert!(TEN_K.starts_with(text));
        let count = numbers(&answer).len();
        if seen.last() != Some(&count) {
            seen.push(count);
            if count > 0 {
                let yaml = answer["yaml"].as_str().unwrap();
                assert_eq!(paicer_core::check(yaml), "[]", "{yaml}");
                assert_eq!(numbers(&answer)[0], (1, 5));
                // What is kept can be continued.
                assert_eq!(opened(&(text.to_string() + &TEN_K[text.len()..])), opened(TEN_K));
            }
        }
    }
    assert_eq!(seen, (0..=8).collect::<Vec<_>>());
    assert_eq!(numbers(&expand(TEN_K)).len(), 9);
}

#[test]
fn a_draft_can_stop_anywhere() {
    let mut before = 0;
    for (at, _) in SHORT.char_indices() {
        let answer = parsed(&paicer_core::expand(&SHORT[..at], false));
        let count = numbers(&answer).len();
        assert!(count >= before, "{at}");
        before = count;
        let yaml = answer["yaml"].as_str().unwrap();
        assert_eq!(yaml.is_empty(), count == 0);
        assert!(yaml.is_empty() || paicer_core::check(yaml) == "[]", "{yaml}");
    }
    assert_eq!(before, 2);
}

#[test]
fn a_later_mistake_keeps_the_weeks_before_it_but_is_no_plan() {
    let broken = SHORT.replace("[easy, 1, 6]", "[easy, 1]");
    let answer = expand(&broken);
    assert_eq!(numbers(&answer), [(1, 3), (2, 4)]);
    assert_eq!(answer["errors"].as_array().unwrap().len(), 1);
    assert_eq!(answer["text"], broken[..broken.find("- phase: 2").unwrap()]);
    // A mistake for the plan check hides nothing.
    let answer = expand(&SHORT.replace("goblet_squat", "goblet_squats"));
    assert_eq!(numbers(&answer).len(), 3);
    assert_eq!(answer["errors"].as_array().unwrap().len(), 2);
}

#[test]
fn an_ordinary_plan_stays_as_it_is() {
    for complete in [false, true] {
        let answer = parsed(&paicer_core::expand(TWO_RACES, complete));
        let mut want = parsed(&paicer_core::drafted(TWO_RACES, complete));
        want["yaml"] = want["text"].clone();
        want["errors"] = json!([]);
        assert_eq!(answer, want);
    }
    let broken = TWO_RACES.replacen("- week: 2", "- week: 3", 1);
    assert_eq!(expand(&broken)["errors"], parsed(&paicer_core::check(&broken)));
    assert_eq!(expand("a: [")["errors"], parsed(&paicer_core::check("a: [")));
}

#[test]
fn nothing_in_a_recipe_can_grow_without_limit() {
    let call = "    - [easy, 1, 5]\n";
    let long = "x".repeat(50_000);
    let texts = SHORT.replace("Run $km km", &"$km ".repeat(200)).replacen(
        call,
        &format!("    - [easy, 1, {long}]\n").repeat(50),
        1,
    );
    let start = std::time::Instant::now();
    assert_eq!(errors(&texts), [("$".to_string(), "The plan is too large.".to_string())]);
    assert!(start.elapsed() < std::time::Duration::from_secs(5), "{:?}", start.elapsed());

    let own = SHORT.replace("lift: {params", "lift: &me {again: *me, params");
    assert_eq!(expand(&own)["errors"][0]["code"], "recursive_alias");
    let deep = SHORT.replace("steps: [", &("steps: ".to_string() + &"[".repeat(120)));
    assert_ne!(expand(&deep)["errors"], json!([]));
}

#[test]
fn the_written_plan_is_easy_to_read() {
    let answer = expand(SHORT);
    let yaml = answer["yaml"].as_str().unwrap();
    let start = r#"schema_version: 1
plan:
  id: short
  name: Short
  start_date: "2026-01-05"
  training_days: [2, 4, 5, 7]
  units: metric
  overview: Dates like 2026-01-05 stay text
phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: Three sessions
        workouts:
          - id: w1-easy
            day: 1
            type: run
            name: Easy 5 km
            description: "Run 5 km, about 6:45/km."
            steps:
              - type: work
                distance: {value: 5, unit: km}
                target: {type: hr_zone, zone: 2}
          - id: w1-lift
"#;
    assert!(yaml.starts_with(start), "{yaml}");
    assert!(!yaml.contains("recipe") && !yaml.contains("templates") && !yaml.contains("params"));
}

//! The answers every language must give. `scripts/save_cases.py` writes them.
use serde_json::{json, Value};

fn read(name: &str) -> Vec<Value> {
    let path = format!("{}/tests/cases/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

/// Run every case and report all names that differ, not only the first.
fn compare(cases: &[Value], answer: impl Fn(&Value) -> (Value, Value)) {
    let mut different = vec![];
    for case in cases {
        let (got, want) = answer(case);
        if got != want {
            different.push(format!("{}\n    got  {got}\n    want {want}", case["name"]));
        }
    }
    let total = cases.len();
    assert!(different.is_empty(), "{} of {total}:\n{}", different.len(), different.join("\n"));
}

#[test]
fn every_saved_check_matches() {
    compare(&read("checks.json"), |case| {
        (parsed(paicer_core::check(case["yaml"].as_str().unwrap())), case["errors"].clone())
    });
}

/// The value at a problem path such as `$.phases[0].weeks[1]`.
fn at<'a>(plan: &'a Value, path: &str) -> &'a Value {
    let pointer = path.trim_start_matches('$').replace('[', "/").replace(['.', ']'], "/");
    pointer.split('/').filter(|part| !part.is_empty()).fold(plan, |node, part| {
        part.parse::<usize>().map_or_else(|_| &node[part], |index| &node[index])
    })
}

/// Take every `computed` out of a plan, noting where it was.
fn split(node: &mut Value, path: String, found: &mut serde_json::Map<String, Value>) {
    match node {
        Value::Object(rows) => {
            if let Some(computed) = rows.remove("computed") {
                found.insert(path.clone(), computed);
            }
            rows.iter_mut().for_each(|(key, value)| split(value, format!("{path}.{key}"), found));
        }
        Value::Array(rows) => {
            let rows = rows.iter_mut().enumerate();
            rows.for_each(|(index, value)| split(value, format!("{path}[{index}]"), found));
        }
        _ => {}
    }
}

fn parsed(text: String) -> Value {
    serde_json::from_str(&text).unwrap()
}

#[test]
fn every_saved_plan_opens_the_same() {
    compare(&read("opened.json"), |case| {
        let mut opened = parsed(paicer_core::open(case["yaml"].as_str().unwrap()));
        assert_eq!(opened["errors"], json!([]), "{}", case["name"]);
        let mut computed = serde_json::Map::new();
        split(&mut opened["plan"], "$".into(), &mut computed);
        (Value::Object(computed), case["computed"].clone())
    });
}

#[test]
fn every_saved_draft_has_the_same_weeks() {
    let plans = read("opened.json");
    for case in read("drafted.json") {
        let plan = plans.iter().find(|plan| plan["name"] == case["plan"]).unwrap();
        let start = |count: &Value| -> String {
            plan["yaml"].as_str().unwrap().chars().take(count.as_u64().unwrap() as usize).collect()
        };
        let complete = case["complete"].as_bool().unwrap();
        let got = parsed(paicer_core::drafted(&start(&case["cut"]), complete));
        assert_eq!(got, json!({"text": start(&case["text"]), "weeks": case["weeks"]}), "{case}");
    }
}

#[test]
fn every_saved_week_shows_the_same() {
    compare(&read("opened.json"), |case| {
        let mut shown = serde_json::Map::new();
        for scope in case["show"].as_object().unwrap().keys() {
            let (week, day) = scope[1..].split_once('d').unwrap_or((&scope[1..], ""));
            let yaml = case["yaml"].as_str().unwrap();
            let answer = parsed(paicer_core::show(yaml, week.parse().unwrap(), day.parse().ok()));
            assert_eq!(answer["errors"], json!([]), "{} {scope}", case["name"]);
            // Text, because the order of the fields matters too.
            shown.insert(scope.clone(), json!(answer["result"].to_string()));
        }
        let want = case["show"].as_object().unwrap().iter();
        let want = want.map(|(scope, result)| (scope.clone(), json!(result.to_string())));
        (Value::Object(shown), Value::Object(want.collect()))
    });
}

const PLAN: &str = r#"
x-note: {when: 2026-01-05, odd: .nan}
schema_version: 1
plan: {id: a, name: A, start_date: "START", training_days: [1, 3, 5], units: metric, overview: O}
phases:
  - phase: 1
    name: Base
    description: Base
    weeks:
      - week: 1
        description: Week
        workouts:
          - {id: b, day: 1, type: run, name: B, description: D}
          - {id: c, day: 5, optional: true, type: run, name: C, description: D}
"#;
const WEEK: &str = "$.phases[0].weeks[0]";

fn opened(start: &str) -> Value {
    parsed(paicer_core::open(&PLAN.replace("START", start)))
}

#[test]
fn a_plan_opens_as_written_without_private_notes() {
    let plan = &opened("2026-01-05")["plan"];
    let keys: Vec<_> = plan.as_object().unwrap().keys().collect();
    assert_eq!(keys, ["schema_version", "plan", "phases"]);
    assert_eq!(at(plan, WEEK)["description"], "Week");
}

#[test]
fn weeks_start_on_the_monday_on_or_after_the_start_date() {
    for (start, monday) in [("2026-01-05", "2026-01-05"), ("2026-01-07", "2026-01-12")] {
        assert_eq!(at(&opened(start)["plan"], WEEK)["computed"]["start"], monday);
    }
    assert_eq!(at(&opened("2024-02-20")["plan"], WEEK)["computed"]["end"], "2024-03-03");
}

#[test]
fn an_optional_workout_in_a_slot_the_week_lacks_has_no_date() {
    let plan = &opened("2026-01-05")["plan"];
    let computed = &at(plan, "$.phases[0].weeks[0].workouts[1]")["computed"];
    assert_eq!((&computed["date"], &computed["date_text"]), (&Value::Null, &Value::Null));
}

#[test]
fn a_plan_that_runs_past_the_last_date_is_a_problem() {
    for start in ["9999-12-31", "9999-12-27"] {
        let yaml = PLAN.replace("START", start);
        let shown = parsed(paicer_core::show(&yaml, 1, None));
        assert_eq!(parsed(paicer_core::check(&yaml)), shown["errors"]);
        for (answer, field) in [(opened(start), "plan"), (shown, "result")] {
            assert_eq!(answer[field], Value::Null);
            let errors = answer["errors"].as_array().unwrap();
            assert_eq!(errors.len(), 1);
            assert_eq!(errors[0]["code"], "invalid_plan_value");
            assert_eq!(errors[0]["path"], "$.plan.start_date");
        }
    }
    assert_eq!(opened("9999-12-20")["errors"], json!([]));
}

#[test]
fn an_invalid_plan_does_not_open() {
    let yaml = PLAN.replace("START", "2026-01-05").replace("version: 1", "version: 2");
    let want: Value = parsed(paicer_core::check(&yaml));
    assert_eq!(want.as_array().unwrap().len(), 1);
    assert_eq!(parsed(paicer_core::open(&yaml)), json!({"errors": want, "plan": null}));
    assert_eq!(parsed(paicer_core::show(&yaml, 1, None)), json!({"errors": want, "result": null}));
}

#[test]
fn units_convert_with_the_factors_python_uses() {
    use paicer_core::convert;
    for (value, from, to, want) in [
        (1.0, "mi", "m", Some(1609.344)),
        (1609.344, "m", "mi", Some(1.0)),
        (100.0, "yd", "m", Some(91.44)),
        (2.0, "h", "min", Some(120.0)),
        (135.0, "lb", "kg", Some(135.0 * 0.45359237)),
        (300.0, "sec_per_km", "m_per_s", Some(1000.0 / 300.0)),
        (480.0, "sec_per_mi", "m_per_s", Some(1609.344 / 480.0)),
        (36.0, "km_per_h", "m_per_s", Some(36.0 * (1000.0 / 3600.0))),
        (1.0, "kg", "m", None),
        (1.0, "m_per_s", "sec_per_km", None),
        (1.0, "nope", "m", None),
    ] {
        assert_eq!(convert(value, from, to), want, "{value} {from} to {to}");
    }
}

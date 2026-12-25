use paicer_core::compare;
use serde_json::Value;

const PLAN: &str = include_str!("../../examples/first-5k.yaml");

fn preview(next: &str, day: &str, ticks: &[&str]) -> Value {
    let ticks = ticks.iter().map(|id| id.to_string()).collect::<Vec<_>>();
    serde_json::from_str(&compare(PLAN, next, day, &ticks)).unwrap()
}

/// The changes as the athlete reads them. A star marks a description.
fn lines(answer: &Value) -> Vec<String> {
    let mut out = vec![];
    for change in answer["changes"].as_array().unwrap() {
        out.push(format!(
            "{} {}",
            change["kind"].as_str().unwrap(),
            change["title"].as_str().unwrap()
        ));
        for row in change["rows"].as_array().unwrap() {
            let side = |key: &str| row[key].as_str().unwrap_or("none").to_string();
            let star = if row["wording"] == true { "*" } else { "" };
            let label = row["label"].as_str().unwrap();
            out.push(format!("{star}{label}: {} -> {}", side("current"), side("proposed")));
        }
    }
    out
}

const WEEK: &str = r#"schema_version: 1
plan: {id: small, units: metric, name: Small, start_date: "2027-01-04", training_days: [2, 4, 6], overview: Short.}
phases:
  - phase: 1
    name: Base
    description: Short.
    weeks:
      - week: 1
        description: Easy.
        workouts:
          - id: easy
            day: 1
            type: run
            name: Easy run
            description: Run 20 minutes, easy.
            steps:
              - {type: work, duration: {value: 20, unit: min}, rpe: 3, description: "Run 20 min, easy"}
          - id: tempo
            day: 2
            type: run
            name: Tempo
            description: Three times five minutes.
            steps:
              - {type: warmup, distance: {value: 1.5, unit: km}}
              - repeat: 3
                steps:
                  - {type: work, duration: {value: 5, unit: min}, target: {type: pace, min: 295, max: 325, unit: sec_per_km}}
                  - {type: recovery, duration: {value: 90, unit: s}}
              - {type: cooldown, distance: {value: 1.5, unit: km}}
          - id: gym
            day: 3
            type: strength
            name: Gym
            description: Two lifts.
            exercises:
              - {exercise: barbell_back_squat, sets: 3, reps: 8, load: {value: 60, unit: kg}}
              - {exercise: barbell_row, sets: 3, reps: 8}
"#;

fn read(edits: &[(&str, &str)]) -> Vec<String> {
    let mut next = WEEK.to_string();
    for (old, new) in edits {
        assert_eq!(next.matches(old).count(), 1, "{old}");
        next = next.replace(old, new);
    }
    let answer: Value = serde_json::from_str(&compare(WEEK, &next, "2027-01-04", &[])).unwrap();
    assert_eq!(answer["errors"], serde_json::json!([]));
    lines(&answer)
}

#[test]
fn changes_read_like_the_app() {
    let longer = [
        ("Run 20 minutes", "Run 25 minutes"),
        ("{value: 20, unit: min}, rpe: 3", "{value: 25, unit: min}, rpe: 4"),
        ("Run 20 min,", "Run 25 min,"),
    ];
    assert_eq!(
        read(&longer),
        [
            "changed Jan 5 · Easy run",
            "*Description: Run 20 minutes, easy. -> Run 25 minutes, easy.",
            "Duration: 20 min -> 25 min",
            "Effort: RPE 3 -> RPE 4",
            "*Description: Run 20 min, easy -> Run 25 min, easy",
        ]
    );
    assert_eq!(
        read(&[("repeat: 3", "repeat: 4"), ("min: 295, max: 325", "min: 290, max: 320")]),
        [
            "changed Jan 7 · Tempo",
            "Step 2 · repeats: 3 -> 4",
            "Step 2 · Step 1 · target: 4:55–5:25 per km -> 4:50–5:20 per km",
        ]
    );
    assert_eq!(
        read(&[("value: 60, unit: kg", "value: 65, unit: kg")]),
        ["changed Jan 9 · Gym", "Barbell Back Squat · load: 60 kg -> 65 kg"]
    );
    assert_eq!(
        read(&[("id: easy\n            day: 1", "id: easy\n            day: 2")])[..2],
        ["changed Jan 5 · Easy run", "Date: Jan 5 -> Jan 7"]
    );
}

#[test]
fn a_new_workout_reads_like_the_week() {
    let new =
        "          - {id: walk, day: 3, type: run, name: Walk, description: Walk a little.}\n";
    let next = format!("{WEEK}{new}");
    let answer: Value = serde_json::from_str(&compare(WEEK, &next, "2027-01-04", &[])).unwrap();
    assert_eq!(lines(&answer), ["added Jan 9 · Walk", ": none -> Walk a little."]);
}

#[test]
fn nothing_is_hidden_by_rounding() {
    let rows = read(&[("min: 295,", "min: 295.2,")]);
    assert_eq!(rows[1..], ["Step 2 · Step 1 · target · min: 295 -> 295.2"]);
}

#[test]
fn exercises_can_be_swapped_and_reordered() {
    let squat = "{exercise: barbell_back_squat, sets: 3, reps: 8, load: {value: 60, unit: kg}}";
    let row = "{exercise: barbell_row, sets: 3, reps: 8}";
    let next = WEEK.replace(squat, "OTHER").replace(row, squat).replace("OTHER", row);
    let answer: Value = serde_json::from_str(&compare(WEEK, &next, "2027-01-04", &[])).unwrap();
    assert_eq!(
        lines(&answer)[1..],
        ["Order: Barbell Back Squat 8 reps @ 60 kg, Barbell Row 8 reps \
          -> Barbell Row 8 reps, Barbell Back Squat 8 reps @ 60 kg"]
    );
    let lighter = squat.replace("back_squat", "front_squat").replace("60", "40");
    assert_eq!(
        read(&[(squat, &lighter)])[1..],
        [
            "Exercise: Barbell Back Squat -> Barbell Front Squat",
            "Barbell Front Squat · load: 60 kg -> 40 kg",
        ]
    );
}

#[test]
fn a_new_order_shows_beside_a_removed_workout() {
    let double = WEEK.replace("id: tempo\n            day: 2", "id: tempo\n            day: 1");
    let (start, rest) = double.split_once("          - id: easy").unwrap();
    let (easy, rest) = rest.split_once("          - id: tempo").unwrap();
    let (tempo, _) = rest.split_once("          - id: gym").unwrap();
    let next = format!("{start}          - id: tempo{tempo}          - id: easy{easy}");
    let answer: Value = serde_json::from_str(&compare(&double, &next, "2027-01-04", &[])).unwrap();
    let lines = lines(&answer);
    assert!(
        lines.contains(&"Session order: Easy run, Tempo, Gym -> Tempo, Easy run".into()),
        "{lines:?}"
    );
    assert!(lines.contains(&"removed Jan 9 · Gym".into()), "{lines:?}");
}

#[test]
fn an_effort_that_reads_the_same_shows_its_exact_number() {
    assert_eq!(read(&[("rpe: 3,", "rpe: 3.0000001,")])[1..], ["Effort: 3 -> 3.0000001"]);
}

#[test]
fn an_added_step_leaves_the_others_out() {
    let warmup = "              - {type: warmup, distance: {value: 1.5, unit: km}}\n";
    let strides =
        format!("{warmup}              - {{type: work, duration: {{value: 20, unit: s}}}}\n");
    assert_eq!(read(&[(warmup, &strides)])[1..], ["Step: none -> 20s"]);
    assert_eq!(read(&[(warmup, "")])[1..], ["Step: Warm-up 1.5 km -> none"]);
}

#[test]
fn protects_both_sides_of_a_move_and_expanded_anchors() {
    for next in [
        PLAN.replace("w1-tue", "new-id"),
        PLAN.replace("Walk 5 min", "Walk further"),
        PLAN.replace("[2, 4, 7]", "[3, 4, 7]"),
        PLAN.replace("2027-01-04", "2027-01-11"),
        PLAN.replace("units: metric", "units: imperial"),
        PLAN.replace("w1-thu\n            day: 2", "w1-thu\n            day: 1"),
    ] {
        let answer = preview(&next, "2027-01-06", &[]);
        assert_eq!(answer["errors"][0]["code"], "protected_history", "{answer}");
        assert_eq!(answer["changes"], serde_json::json!([]));
    }
}

#[test]
fn today_and_future_are_editable_until_ticked() {
    let next = PLAN.replace("6 x 1 min run again", "6 x 1 min run slowly");
    for day in ["2027-01-04", "2027-01-07"] {
        let answer = preview(&next, day, &["w1-tue"]);
        assert_eq!(answer["changes"][0]["week"], 1, "{answer}");
        assert_eq!(
            lines(&answer),
            [
                "changed Jan 7 · 6 x 1 min run again",
                "Name: 6 x 1 min run again -> 6 x 1 min run slowly"
            ]
        );
        assert_eq!(preview(&next, day, &["w1-thu"])["errors"][0]["code"], "protected_history");
    }
    assert_eq!(preview(&next, "2027-01-08", &[])["errors"][0]["code"], "protected_history");
}

#[test]
fn keeps_past_weeks_and_rejects_invalid_or_empty_proposals() {
    let next = PLAN.replace("Your first week", "Updated");
    assert_eq!(preview(&next, "2027-01-11", &[])["errors"][0]["code"], "protected_history");
    assert_eq!(preview(PLAN, "2027-01-04", &[])["errors"][0]["code"], "unchanged");
    assert!(!preview("bad", "2027-01-04", &[])["errors"].as_array().unwrap().is_empty());
}

#[test]
fn replacement_shows_the_new_and_removed_sessions() {
    let next = PLAN.replace("w1-thu", "new-session");
    let answer = preview(&next, "2027-01-06", &[]);
    let rows = answer["changes"].as_array().unwrap();
    assert!(rows.iter().any(|r| r["kind"] == "added" && r["rows"][0]["current"].is_null()));
    assert!(rows.iter().any(|r| r["kind"] == "removed" && r["rows"][0]["proposed"].is_null()));
}

#[test]
fn includes_every_changed_week_and_allows_notes_about_history() {
    let next = PLAN.replace("Walk 5 min", "Take a five-minute walk");
    let result = preview(&next, "2027-01-01", &[]);
    assert_eq!(result["changes"].as_array().unwrap().len(), 23);
    assert_eq!(result["changes"][22]["week"], 8);
    let note =
        format!("{PLAN}\nreviews:\n  - week: 1\n    date: \"2027-01-12\"\n    notes: Easy\n");
    let result = preview(&note, "2027-01-12", &["w1-thu"]);
    assert_eq!(result["changes"][0]["week"], 1);
    assert_eq!(result["changes"][0]["title"], "Review");
}

#[test]
fn any_day_is_protected_when_ticked_or_in_a_past_week() {
    let optional = PLAN.replace(
        "w1-thu\n            day: 2",
        "w1-thu\n            optional: true\n            day: 4",
    );
    let next = optional.replace("6 x 1 min run again", "Any day");
    for (day, ticks, allowed) in [
        ("2027-01-10", vec![], true),
        ("2027-01-10", vec!["w1-thu".into()], false),
        ("2027-01-11", vec![], false),
    ] {
        let result: Value = serde_json::from_str(&compare(&optional, &next, day, &ticks)).unwrap();
        assert_eq!(result["errors"].as_array().unwrap().is_empty(), allowed, "{result}");
    }
}

#[test]
fn inserting_a_review_leaves_other_weeks_alone() {
    let later = "  - {week: 2, date: \"2027-01-17\", notes: Easy}\n";
    let before = format!("{PLAN}\nreviews:\n{later}");
    let after =
        format!("{PLAN}\nreviews:\n  - {{week: 1, date: \"2027-01-10\", notes: Hard}}\n{later}");
    let result: Value = serde_json::from_str(&compare(&before, &after, "2027-01-20", &[])).unwrap();
    assert_eq!(result["changes"].as_array().unwrap().len(), 1);
    assert_eq!(result["changes"][0]["week"], 1);
    assert_eq!(result["changes"][0]["kind"], "added");
}

fn conflicts(before: &str, after: &str, ticks: &[&str], checked_in: &[u32]) -> Vec<String> {
    let ticks = ticks.iter().map(|id| id.to_string()).collect::<Vec<_>>();
    let answer = paicer_core::history_conflicts(before, after, &ticks, checked_in);
    let problems: Vec<Value> = serde_json::from_str(&answer).unwrap();
    problems.iter().map(|p| p["path"].as_str().unwrap().to_owned()).collect()
}

#[test]
fn edits_in_files_may_change_everything_but_recorded_training() {
    let renamed = PLAN.replace("6 x 1 min run again", "Walked instead");
    let nothing: [&str; 0] = [];
    assert_eq!(conflicts(PLAN, &renamed, &[], &[]), nothing);
    assert_eq!(conflicts(PLAN, &renamed, &["w1-tue"], &[1]), nothing);
    assert_eq!(
        conflicts(PLAN, &renamed, &["w1-thu"], &[]),
        ["Week 1 · Jan 7 · 6 x 1 min run again"]
    );
    let moved = PLAN.replace("2027-01-04", "2027-01-11");
    assert_eq!(conflicts(PLAN, &moved, &[], &[]), nothing);
    assert_eq!(conflicts(PLAN, &moved, &[], &[2]), ["Week 2"]);
    let short = PLAN.split("      - week: 3").next().unwrap();
    assert_eq!(conflicts(PLAN, short, &[], &[2]), nothing);
    assert_eq!(conflicts(PLAN, short, &[], &[2, 3]), ["Week 3"]);
}

#[test]
fn an_older_copy_that_proves_nothing_is_no_conflict() {
    let renamed = PLAN.replace("6 x 1 min run again", "Walked instead");
    for old in ["bad".into(), PLAN.replace("id: first-5k", "id: other")] {
        assert!(conflicts(&old, &renamed, &["w1-thu"], &[1]).is_empty());
    }
}

#[test]
fn outline_dates_need_a_monday_and_real_days() {
    let dates = paicer_core::outline_dates;
    assert_eq!(dates("2027-01-04", 8).as_deref(), Some("Jan 4 – Feb 28"));
    for (start, weeks) in [
        ("2027-01-05", 8),
        ("2027-1-4", 8),
        ("soon", 8),
        ("2027-01-04", 0),
        ("2027-01-04", u32::MAX),
    ] {
        assert_eq!(dates(start, weeks), None, "{start} {weeks}");
    }
}

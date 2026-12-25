use paicer_core::compare;
use serde_json::Value;

const PLAN: &str = include_str!("../../examples/first-5k.yaml");

fn preview(next: &str, day: &str, ticks: &[&str]) -> Value {
    let ticks = ticks.iter().map(|id| id.to_string()).collect::<Vec<_>>();
    serde_json::from_str(&compare(PLAN, next, day, &ticks)).unwrap()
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
        assert_eq!(answer["changes"][0]["current"], "Name: 6 x 1 min run again");
        assert_eq!(answer["changes"][0]["proposed"], "Name: 6 x 1 min run slowly");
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
    assert!(
        rows.iter()
            .any(|r| r["current"].is_null()
                && r["proposed"].as_str().unwrap().contains("new-session"))
    );
    assert!(rows
        .iter()
        .any(|r| r["proposed"].is_null() && r["current"].as_str().unwrap().contains("w1-thu")));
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
    assert!(result["changes"][0]["current"].is_null());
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

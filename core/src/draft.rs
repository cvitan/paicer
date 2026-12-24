//! What can already be shown of a plan that is still being written.
use crate::checks::rows;
use crate::value::V;
use crate::yaml;
use serde_json::{json, Value};

/// The weeks that are finished, and the text up to the last of them. The text
/// may stop anywhere, and mistakes the plan check would find do not matter. A
/// week is finished when something follows it, or when the text is `complete`.
pub fn drafted(text: &str, complete: bool) -> Value {
    let read = |text: &str| yaml::load(text).map(|data| weeks(&data)).unwrap_or_default();
    let (end, weeks) = finished(text, complete, read);
    json!({"text": &text[..end], "weeks": weeks})
}

/// Where the last finished week ends, and the weeks up to there. `read` returns
/// the weeks of a text, or none if it cannot be read.
pub fn finished(
    text: &str,
    complete: bool,
    read: impl Fn(&str) -> Vec<Value>,
) -> (usize, Vec<Value>) {
    let read = |end: usize| read(&text[..end]);
    let mut ends = finished_ends(text);
    ends.extend(complete.then_some(text.len()));
    let found = ends.last().map(|end| (*end, read(*end))).unwrap_or_default();
    if !found.1.is_empty() {
        return found;
    }
    // A mistake in the YAML hides the weeks after it, not the ones before.
    let readable = ends.partition_point(|end| !read(*end).is_empty());
    readable.checked_sub(1).map(|last| (ends[last], read(ends[last]))).unwrap_or_default()
}

/// Where the text can end after each finished week.
fn finished_ends(text: &str) -> Vec<usize> {
    let (mut ends, mut at) = (vec![], 0);
    // Where the current phase starts, until it has a week.
    let mut empty_phase = None;
    let mut has_week = false;
    for line in text.split_inclusive('\n') {
        if starts(line, "- phase:") {
            if has_week && empty_phase.is_none() {
                ends.push(at);
            }
            empty_phase = empty_phase.or(Some(at));
        } else if starts(line, "- week:") {
            // The first week of a phase finishes none: the phase line did.
            if empty_phase.take().is_none() && has_week {
                ends.push(at);
            }
            has_week = true;
        }
        at += line.len();
    }
    ends
}

/// Whether a line starts a numbered week or phase, and is not a sentence.
fn starts(line: &str, key: &str) -> bool {
    let Some(rest) = line.trim_start().strip_prefix(key) else { return false };
    let rest = rest.split(" #").next().unwrap_or_default().trim();
    !rest.is_empty() && rest.bytes().all(|byte| byte.is_ascii_digit())
}

pub fn weeks(data: &V) -> Vec<Value> {
    let weeks = rows(data, "phases").into_iter().flat_map(|phase| rows(phase, "weeks"));
    let numbered = weeks.filter_map(|week| match week.get("week").map(|number| &**number) {
        Some(V::Int(number)) => Some((u32::try_from(*number).ok()?, week)),
        _ => None,
    });
    numbered
        .map(|(number, week)| json!({"week": number, "workouts": rows(week, "workouts").len()}))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIRST_5K: &str = include_str!("../../examples/first-5k.yaml");
    const TWO_RACES: &str = include_str!("../../examples/hm-tri-combo.yaml");
    const STRENGTH: &str = include_str!("../../examples/strength-8week.yaml");

    fn read(text: &str, complete: bool) -> (String, Vec<u64>) {
        let answer = drafted(text, complete);
        let weeks = answer["weeks"].as_array().unwrap();
        let numbers = weeks.iter().map(|week| week["week"].as_u64().unwrap()).collect();
        (answer["text"].as_str().unwrap().to_string(), numbers)
    }

    /// The start of a plan, up to and including the first `end`.
    fn until<'a>(plan: &'a str, end: &str) -> &'a str {
        &plan[..plan.find(end).unwrap() + end.len()]
    }

    fn is_valid(text: &str) -> bool {
        crate::check(text) == "[]"
    }

    #[test]
    fn a_week_is_finished_when_the_next_one_starts() {
        for end in ["- week: 3", "- week: 3\n", "id: w3-tue"] {
            let (text, weeks) = read(until(FIRST_5K, end), false);
            assert_eq!(weeks, [1, 2], "{end}");
            assert!(is_valid(&text), "{end}");
        }
        assert_eq!(drafted(until(FIRST_5K, "- week: 2"), false)["weeks"][0]["workouts"], 3);
    }

    #[test]
    fn without_a_finished_week_there_is_nothing() {
        let nothing = (String::new(), vec![]);
        assert_eq!(read(until(FIRST_5K, "id: w1-thu"), false), nothing);
        for text in ["", "schema_version: 1\n", "[", "week: 1", "- week: 1\n- week: 2", "\0"] {
            assert_eq!(read(text, false), nothing, "{text}");
            assert_eq!(read(text, true), nothing, "{text}");
        }
    }

    #[test]
    fn the_last_week_is_finished_when_the_plan_is_complete() {
        assert_eq!(read(FIRST_5K, false).1, (1..=7).collect::<Vec<_>>());
        assert_eq!(read(FIRST_5K, true), (FIRST_5K.to_string(), (1..=8).collect()));
    }

    #[test]
    fn a_phase_without_a_finished_week_is_left_out() {
        for end in ["- phase: 2", "- week: 6"] {
            let (text, weeks) = read(until(TWO_RACES, end), false);
            assert_eq!(weeks, [1, 2, 3, 4, 5], "{end}");
            assert!(!text.contains("- phase: 2"), "{end}");
            assert!(is_valid(&text), "{end}");
        }
    }

    #[test]
    fn mistakes_in_the_plan_do_not_hide_weeks() {
        let plan = STRENGTH.replacen("exercise: ", "exercise: not_", 3);
        assert_ne!(crate::check(&plan), "[]");
        assert_eq!(read(until(&plan, "- week: 3"), false).1, [1, 2]);
    }

    #[test]
    fn a_later_mistake_in_the_yaml_keeps_the_weeks_before_it() {
        let plan = FIRST_5K.replacen("id: w3-tue", "id: \"w3-tue", 1);
        for complete in [false, true] {
            let (text, weeks) = read(&plan, complete);
            assert_eq!(weeks, [1, 2], "{complete}");
            assert!(is_valid(&text));
        }
    }

    #[test]
    fn an_early_mistake_in_a_very_long_plan_keeps_the_weeks_before_it() {
        let start = FIRST_5K.find("      - week: 1").unwrap();
        let week = &FIRST_5K[start..FIRST_5K.find("      - week: 2").unwrap()];
        let mut plan = FIRST_5K[..start].to_string();
        for number in 1..=120 {
            let ids = week.replace("id: w1-", &format!("id: w{number}-"));
            plan += &ids.replace("- week: 1", &format!("- week: {number}"));
        }
        assert_eq!(read(&plan, true).1.len(), 120);
        for (broken, left) in [(2, 1), (3, 2), (60, 59), (120, 119)] {
            let plan = plan.replacen(&format!("id: w{broken}-"), &format!("id: \"w{broken}-"), 1);
            assert_eq!(read(&plan, true).1.len(), left, "{broken}");
        }
    }

    #[test]
    fn a_sentence_about_a_week_does_not_start_one() {
        let plan = FIRST_5K.replacen(
            "    description: |\n",
            "    description: |\n      - week: 3 is the first long one.\n",
            1,
        );
        assert_ne!(plan, FIRST_5K);
        assert_eq!(read(until(&plan, "id: w1-tue"), false).1, [0; 0]);
        assert_eq!(read(until(&plan, "id: w2-tue"), false).1, [1]);
    }

    #[test]
    fn weeks_only_ever_become_more() {
        let starts: Vec<usize> = STRENGTH.char_indices().map(|(at, _)| at).step_by(50).collect();
        let mut before = 0;
        for at in starts {
            let count = read(&STRENGTH[..at], false).1.len();
            assert!(count >= before, "{count} weeks after {before} at {at}");
            before = count;
        }
        assert_eq!(before, 7);
    }
}

//! Paicer's plan rules, shared by the CLI and the apps.
//!
//! Everything takes text and returns results. Nothing here reads files, the
//! network or settings.
mod checks;
mod compare;
mod dates;
mod draft;
mod exercises;
mod open;
mod recipe;
mod schema;
mod text;
mod value;
mod yaml;

pub use exercises::{categories, in_category, search, suggest};
use serde_json::{json, Value};
pub use text::convert;

/// Something the athlete or an agent has to fix in a plan.
#[derive(Debug, PartialEq)]
pub(crate) struct Problem {
    pub code: &'static str,
    pub path: String,
    pub message: String,
}

impl Problem {
    pub fn new(code: &'static str, path: impl Into<String>, message: impl Into<String>) -> Self {
        Problem { code, path: path.into(), message: message.into() }
    }
}

/// Run `work`, turning a bug in the core into a problem. A panic must never
/// reach the program that called it.
fn safely<T>(work: impl FnOnce() -> Result<T, Vec<Problem>>) -> Result<T, Vec<Problem>> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(work)).unwrap_or_else(|_| {
        let message = "Paicer could not read this plan because of a bug. Please report it.";
        Err(vec![Problem::new("internal_error", "$", message)])
    })
}

fn listed(problems: Vec<Problem>) -> Value {
    let row = |p: Problem| json!({"code": p.code, "path": p.path, "message": p.message});
    problems.into_iter().map(row).collect()
}

/// Every problem in a plan, as a JSON list of {code, path, message}.
/// An empty list means the plan is valid.
pub fn check(yaml: &str) -> String {
    listed(problems(yaml)).to_string()
}

fn problems(yaml: &str) -> Vec<Problem> {
    let plan = safely(|| {
        checks::valid_plan(yaml).and_then(|data| open::fits(&data).map_err(|problem| vec![problem]))
    });
    plan.err().unwrap_or_default()
}

/// The problems, or the whole plan with `computed` values added:
/// `{"errors": [...], "plan": null | {...}}`.
pub fn open(yaml: &str) -> String {
    let plan = safely(|| {
        checks::valid_plan(yaml).and_then(|data| open::open(&data).map_err(|problem| vec![problem]))
    });
    answer("plan", plan.map(Some))
}

/// What `paicer plan show --json` prints for a week or one of its slots:
/// `{"errors": [...], "result": null | {...}}`. Null without errors means
/// there are no such workouts.
pub fn show(yaml: &str, week: u64, day: Option<u64>) -> String {
    let result = safely(|| {
        checks::valid_plan(yaml)
            .and_then(|data| open::show(&data, week, day).map_err(|problem| vec![problem]))
    });
    answer("result", result)
}

/// The finished weeks of a plan that is still being written, and the text up to
/// the last of them: `{"text": "...", "weeks": [{"week": 1, "workouts": 4}]}`.
/// `complete` means that nothing follows, so the last week is finished too.
pub fn drafted(yaml: &str, complete: bool) -> String {
    let found = safely(|| Ok(draft::drafted(yaml, complete)));
    found.unwrap_or_else(|_| json!({"text": "", "weeks": []})).to_string()
}

/// A draft as Coach writes it in the iPhone app, in the short form or as an
/// ordinary plan: `{"text": "...", "yaml": "...", "weeks": [...], "errors": [...]}`.
/// `text` and `weeks` are what `drafted` returns, and `yaml` is `text` as an
/// ordinary plan. Only a `complete` draft is checked, and it is a plan only
/// without errors: with them, `yaml` may hold just its first weeks.
pub fn expand(text: &str, complete: bool) -> String {
    let answer = safely(|| {
        let (text_end, weeks) = draft::finished(text, complete, recipe::finished);
        let kept = &text[..text_end];
        let yaml = recipe::expand(kept).map(|(yaml, _)| yaml).unwrap_or_default();
        let errors = match recipe::expand(text) {
            _ if !complete => vec![],
            Ok((yaml, _)) => problems(&yaml),
            Err(errors) => errors,
        };
        Ok(json!({"text": kept, "yaml": yaml, "weeks": weeks, "errors": listed(errors)}))
    });
    answer
        .unwrap_or_else(|bug| json!({"text": "", "yaml": "", "weeks": [], "errors": listed(bug)}))
        .to_string()
}

fn answer(name: &str, result: Result<Option<value::V>, Vec<Problem>>) -> String {
    let (errors, value) = match result {
        Ok(value) => (vec![], value),
        Err(errors) => (errors, None),
    };
    let mut out = format!("{{\"errors\":{},\"{name}\":", listed(errors));
    open::json(value.as_ref().unwrap_or(&value::V::Null), &mut out);
    out + "}"
}

/// Validate both plans and return the differences or history violations.
pub fn compare(current: &str, proposed: &str, today: &str, ticks: &[String]) -> String {
    let result = safely(|| compare::changes(current, proposed, today, ticks));
    match result {
        Ok(changes) => json!({"changes":changes,"errors":[]}),
        Err(errors) => json!({"changes":[],"errors":listed(errors)}),
    }
    .to_string()
}

/// The recorded training a plan edited in Files would change, if any.
pub fn history_conflicts(
    current: &str,
    proposed: &str,
    ticks: &[String],
    checked_in: &[u32],
) -> String {
    let result = safely(|| Ok(compare::conflicts(current, proposed, ticks, checked_in)));
    listed(result.unwrap_or_else(|bug| bug)).to_string()
}

/// `Jan 4 – Feb 28`, the first and last day of a plan that isn't written yet.
/// Nothing unless it starts on a Monday and has weeks.
pub fn outline_dates(start: &str, weeks: u32) -> Option<String> {
    let first = dates::Day::read(start)?;
    if weeks == 0 || first.next_monday().iso() != start {
        return None;
    }
    let last = first.plus(i64::from(weeks) * 7 - 1);
    last.exists().then(|| dates::phase_range(first, last))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_bug_becomes_a_problem_not_a_crash() {
        let answer = safely::<()>(|| panic!("a bug"));
        let problem = answer.unwrap_err();
        assert_eq!((problem[0].code, problem[0].path.as_str()), ("internal_error", "$"));
        assert_eq!(safely(|| Ok(5)).unwrap(), 5);
    }
}

/// Additional checks for a new plan made from an accepted Coach outline.
/// Ordinary plans have no fixed length or weekly schedule.
pub fn check_outline(yaml: &str, weeks: u32, start: &str, days: &[u32], units: &str) -> String {
    let result = safely(|| {
        let data = checks::valid_plan(yaml)?;
        let plan = data.get("plan").unwrap();
        let phases = checks::rows(&data, "phases");
        let count: usize = phases.iter().map(|p| checks::rows(p, "weeks").len()).sum();
        let mut errors = Vec::new();
        let mut mismatch = |path: &str, message: String| {
            errors.push(Problem::new("outline_mismatch", path, message));
        };
        if count != weeks as usize {
            mismatch("$.phases", format!("The agreed plan has {weeks} weeks. Found {count}."));
        }
        if dates::Day::read(plan.get("start_date").unwrap().str()).unwrap().next_monday().iso()
            != start
        {
            mismatch("$.plan.start_date", format!("Start week 1 on {start}."));
        }
        if plan.get("units").unwrap().str() != units {
            mismatch("$.plan.units", format!("Use the agreed {units} units."));
        }
        for (i, node) in
            std::iter::once(plan.as_ref()).chain(phases.iter().map(|p| p.as_ref())).enumerate()
        {
            if let Some(slots) = node.get("training_days") {
                if !slots.list().iter().map(|d| d.int()).eq(days.iter().copied().map(i128::from)) {
                    let path =
                        if i == 0 { "$.plan".into() } else { format!("$.phases[{}]", i - 1) };
                    mismatch(
                        &format!("{path}.training_days"),
                        format!("Keep the agreed slots {days:?}. Leave unused slots empty."),
                    );
                }
            }
        }
        Ok(errors)
    });
    listed(result.unwrap_or_else(|errors| errors)).to_string()
}

#[test]
fn outline_checks_the_whole_schedule_including_overrides() {
    let yaml = include_str!("../../examples/first-5k.yaml");
    let check = |text: &str| check_outline(text, 8, "2027-01-04", &[2, 4, 7], "metric");
    assert_eq!(check(yaml), "[]");
    assert_eq!(check(&yaml.replace("2027-01-04", "2027-01-02")), "[]");
    assert!(check(yaml.split("      - week: 3").next().unwrap()).contains("Found 2"));
    assert!(check(&yaml.replace("phase: 1", "phase: 1\n    training_days: [1, 4, 7]"))
        .contains("$.phases[0].training_days"));
    let wrong = check_outline(yaml, 8, "2027-02-01", &[1, 4, 7], "imperial");
    for field in ["start_date", "training_days", "units"] {
        assert!(wrong.contains(field));
    }
}

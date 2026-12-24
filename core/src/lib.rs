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

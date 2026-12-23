//! Paicer's plan rules, shared by the CLI and the apps.
//!
//! Everything takes text and returns results. Nothing here reads files, the
//! network or settings.
mod checks;
mod dates;
mod exercises;
mod open;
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

fn listed(problems: Vec<Problem>) -> Value {
    let row = |p: Problem| json!({"code": p.code, "path": p.path, "message": p.message});
    problems.into_iter().map(row).collect()
}

/// Every problem in a plan, as a JSON list of {code, path, message}.
/// An empty list means the plan is valid.
pub fn check(yaml: &str) -> String {
    listed(checks::valid_plan(yaml).err().unwrap_or_default()).to_string()
}

/// The problems, or the whole plan with `computed` values added:
/// `{"errors": [...], "plan": null | {...}}`.
pub fn open(yaml: &str) -> String {
    let plan = checks::valid_plan(yaml)
        .and_then(|data| open::open(&data).map_err(|problem| vec![problem]));
    answer("plan", plan.map(Some))
}

/// What `paicer plan show --json` prints for a week or one of its slots:
/// `{"errors": [...], "result": null | {...}}`. Null without errors means
/// there are no such workouts.
pub fn show(yaml: &str, week: u64, day: Option<u64>) -> String {
    let result = checks::valid_plan(yaml)
        .and_then(|data| open::show(&data, week, day).map_err(|problem| vec![problem]));
    answer("result", result)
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

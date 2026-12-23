//! Paicer's plan rules, shared by the CLI and the apps.
//!
//! Everything takes text and returns results. Nothing here reads files, the
//! network or settings.
mod checks;
mod exercises;
mod schema;
mod value;
mod yaml;

pub use exercises::{categories, in_category, search, suggest};
use serde_json::{json, Value};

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

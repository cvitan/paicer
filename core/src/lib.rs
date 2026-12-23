//! Paicer's plan rules, shared by the CLI and the apps.
//!
//! Everything takes text and returns results. Nothing here reads files, the
//! network or settings.
mod value;
mod yaml;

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

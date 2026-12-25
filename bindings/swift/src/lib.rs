//! Makes the core usable from Swift. It holds no logic of its own.
//!
//! Plans and problems cross as JSON text. `docs/architecture.md` describes it.
uniffi::setup_scaffolding!();

#[derive(uniffi::Record)]
pub struct ExerciseCategory {
    pub name: String,
    /// How many exercises it holds.
    pub count: u64,
}

/// Every problem in a plan: a JSON list of {code, path, message}. An empty
/// list means the plan is valid.
#[uniffi::export]
fn check_plan(yaml: String) -> String {
    paicer_core::check(&yaml)
}

/// `{"errors": [...], "plan": null | the plan with "computed" values}`
#[uniffi::export]
fn open_plan(yaml: String) -> String {
    paicer_core::open(&yaml)
}

/// `{"errors": [...], "result": null | the workouts of a week or one slot}`
#[uniffi::export(default(day = None))]
fn show_plan(yaml: String, week: u64, day: Option<u64>) -> String {
    paicer_core::show(&yaml, week, day)
}

/// The finished weeks of a plan that is still being written, and its text up to
/// the last of them: `{"text": "...", "weeks": [{"week": 1, "workouts": 4}]}`.
/// `complete` means that nothing follows, so the last week is finished too.
#[uniffi::export]
fn drafted_plan(yaml: String, complete: bool) -> String {
    paicer_core::drafted(&yaml, complete)
}

/// A draft in Coach's short form, or an ordinary plan, as an ordinary plan:
/// `{"text": "...", "yaml": "...", "weeks": [...], "errors": [...]}`. `text` and
/// `weeks` are what `draftedPlan` returns, and `yaml` is that text written out.
/// Only a `complete` draft is checked. With errors it is no plan.
#[uniffi::export]
fn expand_draft(text: String, complete: bool) -> String {
    paicer_core::expand(&text, complete)
}

/// Exercise ids whose id or category contains the term.
#[uniffi::export]
fn search_exercises(term: String) -> Vec<String> {
    paicer_core::search(&term)
}

/// Every exercise category, sorted by name.
#[uniffi::export]
fn exercise_categories() -> Vec<ExerciseCategory> {
    let rows = paicer_core::categories().into_iter();
    rows.map(|(name, count)| ExerciseCategory { name, count: count as u64 }).collect()
}

/// The exercise ids in one category.
#[uniffi::export]
fn exercises_in(category: String) -> Vec<String> {
    paicer_core::in_category(&category)
}

/// The closest option, if any is close.
#[uniffi::export]
fn suggest(value: String, options: Vec<String>) -> Option<String> {
    paicer_core::suggest(&value, &options)
}

/// A measure in another unit, or nil when the units do not belong together.
#[uniffi::export]
fn convert(value: f64, from: String, to: String) -> Option<f64> {
    paicer_core::convert(value, &from, &to)
}

/// Checked differences for an athlete's private preview.
#[uniffi::export]
fn compare_plans(current: String, proposed: String, today: String, ticks: Vec<String>) -> String {
    paicer_core::compare(&current, &proposed, &today, &ticks)
}

/// Compare a new plan with the outline the athlete saw.
#[uniffi::export]
fn check_outline(yaml: String, weeks: u32, start: String, days: Vec<u32>, units: String) -> String {
    paicer_core::check_outline(&yaml, weeks, &start, &days, &units)
}

/// Recorded training that a plan edited in Files would change.
#[uniffi::export]
fn history_conflicts(
    current: String,
    proposed: String,
    ticks: Vec<String>,
    checked_in: Vec<u32>,
) -> String {
    paicer_core::history_conflicts(&current, &proposed, &ticks, &checked_in)
}

/// The first and last day of an outline, or nothing if its start or length is wrong.
#[uniffi::export]
fn outline_dates(start: String, weeks: u32) -> Option<String> {
    paicer_core::outline_dates(&start, weeks)
}

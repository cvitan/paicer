//! Makes the core importable from Python as `paicer._core`.
//! `src/paicer/_core.pyi` describes the same functions to Python tools.
use pyo3::prelude::*;

#[pymodule]
mod _core {
    use super::*;

    #[pyfunction]
    fn check(yaml: &str) -> String {
        paicer_core::check(yaml)
    }

    #[pyfunction]
    fn open(yaml: &str) -> String {
        paicer_core::open(yaml)
    }

    #[pyfunction]
    #[pyo3(signature = (yaml, week, day=None))]
    fn show(yaml: &str, week: u64, day: Option<u64>) -> String {
        paicer_core::show(yaml, week, day)
    }

    #[pyfunction]
    fn drafted(yaml: &str, complete: bool) -> String {
        paicer_core::drafted(yaml, complete)
    }

    #[pyfunction]
    fn expand(text: &str, complete: bool) -> String {
        paicer_core::expand(text, complete)
    }

    #[pyfunction]
    fn search(term: &str) -> Vec<String> {
        paicer_core::search(term)
    }

    #[pyfunction]
    fn categories() -> Vec<(String, usize)> {
        paicer_core::categories()
    }

    #[pyfunction]
    fn in_category(name: &str) -> Vec<String> {
        paicer_core::in_category(name)
    }

    #[pyfunction]
    fn suggest(value: &str, options: Vec<String>) -> Option<String> {
        paicer_core::suggest(value, &options)
    }

    #[pyfunction]
    #[pyo3(signature = (value, from_, to))]
    fn convert(value: f64, from_: &str, to: &str) -> Option<f64> {
        paicer_core::convert(value, from_, to)
    }
}

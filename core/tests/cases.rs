//! The answers every language must give. `scripts/save_cases.py` writes them.
use serde_json::{json, Value};

fn read(name: &str) -> Vec<Value> {
    let path = format!("{}/tests/cases/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

/// Run every case and report all names that differ, not only the first.
fn compare(cases: &[Value], answer: impl Fn(&Value) -> (Value, Value)) {
    let mut different = vec![];
    for case in cases {
        let (got, want) = answer(case);
        if got != want {
            different.push(format!("{}\n    got  {got}\n    want {want}", case["name"]));
        }
    }
    let total = cases.len();
    assert!(different.is_empty(), "{} of {total}:\n{}", different.len(), different.join("\n"));
}

#[test]
fn every_saved_check_matches() {
    compare(&read("checks.json"), |case| {
        let mut errors: Value =
            serde_json::from_str(&paicer_core::check(case["yaml"].as_str().unwrap())).unwrap();
        for error in errors.as_array_mut().unwrap() {
            if error["code"] == "invalid_yaml" {
                error["message"] = json!("");
            }
        }
        let refused = json!([{"code": "invalid_yaml", "path": "$", "message": ""}]);
        let want = if case["rust_refuses"] == true { refused } else { case["errors"].clone() };
        (errors, want)
    });
}

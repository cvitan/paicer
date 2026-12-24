//! Checks a plan against plan-v1.schema.json, the file every app shares.
//! It knows only the keywords that file uses and stops on any other.
use crate::checks::{path_text, Part};
use crate::value::{quote, V};
use crate::yaml::real_date;
use crate::{exercises, Problem};
use regex::Regex;
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use std::sync::OnceLock;

const TYPES: [&str; 6] = ["object", "array", "string", "boolean", "integer", "number"];
/// Fields whose schema describes the fix better than the raw error does.
const DESCRIBED: [&str; 6] = ["oneOf", "not", "enum", "const", "pattern", "format"];

struct Schema {
    root: Value,
    patterns: HashMap<String, Regex>,
}

fn schema() -> &'static Schema {
    static SCHEMA: OnceLock<Schema> = OnceLock::new();
    SCHEMA.get_or_init(|| {
        let root: Value =
            serde_json::from_str(include_str!("../../src/paicer/data/plan-v1.schema.json"))
                .unwrap();
        known(&root);
        let mut patterns = HashMap::new();
        collect(&root, &mut patterns);
        Schema { root, patterns }
    })
}

/// Stop on a keyword this file cannot check, so a new rule is never ignored.
/// A test runs this on the whole schema, long before an athlete could.
fn known(rule: &Value) {
    let Value::Object(rules) = rule else {
        assert!(rule.is_boolean(), "the plan schema has a rule that is not an object: {rule}");
        return;
    };
    for (key, want) in rules {
        let ok = match key.as_str() {
            "$schema" | "title" | "description" | "enum" | "const" | "pattern" | "required"
            | "minItems" | "uniqueItems" | "minimum" | "maximum" | "exclusiveMinimum" => true,
            "$ref" => want.as_str().is_some_and(|name| name.starts_with("#/$defs/")),
            "type" => want.as_str().is_some_and(|name| TYPES.contains(&name)),
            "format" => want == "date",
            "additionalProperties" => want == false,
            "patternProperties" => want.as_object().is_some_and(|r| r.values().all(|v| v == true)),
            "properties" | "dependentSchemas" | "$defs" => {
                want.as_object().unwrap().values().for_each(known);
                true
            }
            "allOf" | "oneOf" => {
                want.as_array().unwrap().iter().for_each(known);
                true
            }
            "items" | "not" | "if" | "then" | "else" => {
                known(want);
                true
            }
            _ => false,
        };
        assert!(ok, "the plan schema uses {key}: {want}, which this checker does not know");
    }
}

/// Python also counts four control characters as space.
fn pattern(rule: &str) -> Regex {
    Regex::new(&rule.replace("\\S", r"[^\s\x1c-\x1f]")).unwrap()
}

fn collect(node: &Value, out: &mut HashMap<String, Regex>) {
    match node {
        Value::Object(rows) => {
            for (key, value) in rows {
                if let ("pattern", Value::String(rule)) = (key.as_str(), value) {
                    out.insert(rule.clone(), pattern(rule));
                }
                if let ("patternProperties", Value::Object(rules)) = (key.as_str(), value) {
                    for rule in rules.keys() {
                        out.insert(rule.clone(), pattern(rule));
                    }
                }
                collect(value, out);
            }
        }
        Value::Array(rows) => rows.iter().for_each(|v| collect(v, out)),
        _ => {}
    }
}

pub fn errors(plan: &V) -> Vec<Problem> {
    let mut run = Run::default();
    run.check(plan, &schema().root);
    run.out
}

#[derive(Default)]
struct Run {
    names: exercises::Names,
    path: Vec<Part>,
    out: Vec<Problem>,
}

fn matches(rule: &str, text: &str) -> bool {
    let found = &schema().patterns[rule];
    // Python's $ also matches just before a final newline.
    found.is_match(text)
        || (rule.ends_with('$') && text.strip_suffix('\n').is_some_and(|t| found.is_match(t)))
}

fn valid(value: &V, rule: &Value) -> bool {
    let mut run = Run::default();
    run.check(value, rule);
    run.out.is_empty()
}

fn convert(json: &Value) -> V {
    match json {
        Value::Null => V::Null,
        Value::Bool(b) => V::Bool(*b),
        Value::Number(n) => match n.as_i64() {
            Some(n) => V::Int(n as i128),
            None => V::Float(n.as_f64().unwrap()),
        },
        Value::String(s) => V::Str(s.clone()),
        Value::Array(rows) => V::List(rows.iter().map(|v| Rc::new(convert(v))).collect()),
        Value::Object(_) => unreachable!("the schema has no object constants"),
    }
}

/// The schema only lists plain values, so a list or mapping never matches.
fn same(want: &V, value: &V) -> bool {
    !matches!(value, V::List(_) | V::Map(_)) && want.identity() == value.identity()
}

fn is_type(value: &V, name: &str) -> bool {
    match name {
        "object" => matches!(value, V::Map(_)),
        "array" => matches!(value, V::List(_)),
        "string" => matches!(value, V::Str(_)),
        "boolean" => matches!(value, V::Bool(_)),
        "integer" => matches!(value, V::Int(_)),
        "number" => value.number().is_some(),
        _ => unreachable!("known() checked the types"),
    }
}

impl Run {
    fn at(&mut self, part: Part, value: &V, rule: &Value) {
        self.path.push(part);
        self.check(value, rule);
        self.path.pop();
    }

    fn check(&mut self, value: &V, rule: &Value) {
        let Value::Object(rules) = rule else { return };
        for (key, want) in rules {
            let fail = |run: &mut Run, raw: String| run.fail(key, raw, value, rule, want);
            match key.as_str() {
                "$schema" | "title" | "description" | "$defs" | "then" | "else"
                | "patternProperties" => {}
                "$ref" => {
                    let name = want.as_str().unwrap().strip_prefix("#/$defs/").unwrap();
                    self.check(value, &schema().root["$defs"][name]);
                }
                "type" => {
                    if !is_type(value, want.as_str().unwrap()) {
                        fail(self, String::new());
                    }
                }
                "enum" => {
                    let want = convert(want);
                    if !want.list().iter().any(|each| same(each, value)) {
                        fail(self, format!("{} is not one of {}", value.repr(), want.repr()));
                    }
                }
                "const" => {
                    let want = convert(want);
                    if !same(&want, value) {
                        fail(self, format!("{} was expected", want.repr()));
                    }
                }
                "pattern" => {
                    if let V::Str(text) = value {
                        let want = want.as_str().unwrap();
                        if !matches(want, text) {
                            fail(self, format!("{} does not match {}", quote(text), quote(want)));
                        }
                    }
                }
                "format" => {
                    if let V::Str(text) = value {
                        if !is_date(text) {
                            fail(self, format!("{} is not a 'date'", quote(text)));
                        }
                    }
                }
                "required" => {
                    if let V::Map(_) = value {
                        for name in want.as_array().unwrap() {
                            let name = name.as_str().unwrap();
                            if value.get(name).is_none() {
                                fail(self, format!("{} is a required property", quote(name)));
                            }
                        }
                    }
                }
                "properties" => {
                    for (name, rule) in want.as_object().unwrap() {
                        if let Some(inner) = value.get(name) {
                            self.at(Part::Key(name.clone()), &inner.clone(), rule);
                        }
                    }
                }
                "additionalProperties" => self.additional(value, rule, want),
                "items" => {
                    for (index, inner) in value.list().iter().enumerate() {
                        self.at(Part::Index(index), inner, want);
                    }
                }
                "minItems" => {
                    if matches!(value, V::List(rows) if (rows.len() as u64) < want.as_u64().unwrap())
                    {
                        fail(self, String::new());
                    }
                }
                "uniqueItems" => {
                    let mut seen = HashSet::new();
                    if !value.list().iter().all(|row| seen.insert(row.identity())) {
                        fail(self, format!("{} has non-unique elements", value.repr()));
                    }
                }
                "minimum" | "maximum" | "exclusiveMinimum" => {
                    let Some(number) = value.number() else { continue };
                    let limit = want.as_f64().unwrap();
                    let (broken, text) = match key.as_str() {
                        "minimum" => (number < limit, "less than the minimum"),
                        "maximum" => (number > limit, "greater than the maximum"),
                        _ => (number <= limit, "less than or equal to the minimum"),
                    };
                    if broken {
                        fail(self, format!("{} is {text} of {want}", value.repr()));
                    }
                }
                "allOf" => want.as_array().unwrap().iter().for_each(|rule| self.check(value, rule)),
                "oneOf" => {
                    let rules = want.as_array().unwrap();
                    if rules.iter().filter(|rule| valid(value, rule)).count() != 1 {
                        fail(self, String::new());
                    }
                }
                "not" => {
                    if valid(value, want) {
                        fail(self, String::new());
                    }
                }
                "if" => {
                    let branch = if valid(value, want) { "then" } else { "else" };
                    if let Some(rule) = rules.get(branch) {
                        self.check(value, rule);
                    }
                }
                "dependentSchemas" => {
                    for (name, rule) in want.as_object().unwrap() {
                        if value.get(name).is_some() {
                            self.check(value, rule);
                        }
                    }
                }
                _ => unreachable!("known() checked the keywords"),
            }
        }
    }

    fn additional(&mut self, value: &V, rule: &Value, want: &Value) {
        let V::Map(rows) = value else { return };
        let known = rule.get("properties").and_then(Value::as_object);
        let allowed = rule.get("patternProperties").and_then(Value::as_object);
        let mut extra: Vec<&str> = rows
            .iter()
            .map(|(k, _)| k.str())
            .filter(|k| !known.is_some_and(|p| p.contains_key(*k)))
            .filter(|k| !allowed.is_some_and(|p| p.keys().any(|rule| matches(rule, k))))
            .collect();
        if extra.is_empty() {
            return;
        }
        extra.sort();
        let names = extra.iter().map(|k| quote(k)).collect::<Vec<_>>().join(", ");
        let one = extra.len() == 1;
        let raw = match allowed {
            Some(rules) => format!(
                "{names} {} not match any of the regexes: {}",
                if one { "does" } else { "do" },
                rules.keys().map(|r| quote(r)).collect::<Vec<_>>().join(", ")
            ),
            None => format!(
                "Additional properties are not allowed ({names} {} unexpected)",
                if one { "was" } else { "were" }
            ),
        };
        self.fail("additionalProperties", raw, value, rule, want);
    }

    /// Turn a broken rule into the message an athlete or an agent reads.
    fn fail(&mut self, key: &str, raw: String, value: &V, rule: &Value, want: &Value) {
        let exercise = key == "pattern"
            && matches!(self.path.last(), Some(Part::Key(name)) if name == "exercise");
        let described = rule.get("description").filter(|_| DESCRIBED.contains(&key));
        let message = if key == "required" && raw.contains("'schema_version'") {
            "Add schema_version: 1 at the top.".into()
        } else if exercise {
            self.names.unknown(value.str()).unwrap_or_default()
        } else if let Some(text) = described {
            text.as_str().unwrap().into()
        } else if let ("type", V::Date(_)) = (key, value) {
            "YAML read this as a date. Use quoted text like \"2026-01-05\".".into()
        } else if key == "type" {
            let kind = match want.as_str().unwrap() {
                "object" => "a mapping (object)".into(),
                "array" => "a list".into(),
                other => format!("type {}", quote(other)),
            };
            let start: String = value.text().chars().take(60).collect();
            format!("Expected {kind}, got {}.", quote(&start))
        } else if key == "minItems" {
            format!("Expected at least {want} item(s).")
        } else if raw.chars().count() > 300 {
            format!("Invalid value ({key}).")
        } else {
            raw
        };
        let code = match key {
            _ if exercise => "invalid_exercise",
            "additionalProperties" => "unknown_field",
            "required" => "missing_field",
            "type" => "invalid_type",
            "enum" | "const" => "invalid_enum",
            "format" => "invalid_date",
            _ => "invalid_value",
        };
        self.out.push(Problem::new(code, path_text(&self.path), message));
    }
}

fn is_date(text: &str) -> bool {
    let parts: Vec<&str> = text.split('-').collect();
    text.len() == 10
        && parts.iter().map(|p| p.len()).eq([4, 2, 2])
        && text.bytes().all(|b| b == b'-' || b.is_ascii_digit())
        && real_date(
            parts[0].parse().unwrap(),
            parts[1].parse().unwrap(),
            parts[2].parse().unwrap(),
        )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_checker_knows_every_rule_in_the_plan_schema() {
        schema();
    }

    #[test]
    #[should_panic(expected = "uses maxLength")]
    fn an_unknown_rule_stops_the_tests() {
        known(&serde_json::json!({"properties": {"name": {"maxLength": 5}}}));
    }

    #[test]
    fn space_means_what_it_means_in_python() {
        for text in ["", " \t", "\u{1f}", "\u{1c}\u{85}\u{a0}"] {
            assert!(!matches("\\S", text), "{text:?}");
        }
        assert!(matches("\\S", " x"));
    }

    #[test]
    fn dates_must_exist() {
        assert!(is_date("2024-02-29"));
        for text in
            ["2026-02-29", "2026-1-05", "2026-01-05\n", "0000-01-01", "20260105", "é026-01-0"]
        {
            assert!(!is_date(text), "{text}");
        }
    }
}

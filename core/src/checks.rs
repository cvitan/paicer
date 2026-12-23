//! The plan check: the same rules and messages as `paicer validate`.
//! `schema` holds the rules every app can read. This file adds the rest.
use crate::value::V;
use crate::{exercises, schema, yaml, Problem};
use std::collections::HashSet;
use std::rc::Rc;

const OLD_FORMAT: &str = "This plan uses the format from Paicer 0.3 and earlier. Convert it with \
scripts/migrate_plan.py from the Paicer repository.";

#[derive(Clone)]
pub enum Part {
    Key(String),
    Index(usize),
}

pub fn path_text(path: &[Part]) -> String {
    path.iter().fold("$".into(), |text, part| match part {
        Part::Key(key) => format!("{text}.{key}"),
        Part::Index(index) => format!("{text}[{index}]"),
    })
}

/// A plan that follows every rule, or its problems.
pub fn valid_plan(text: &str) -> Result<Rc<V>, Vec<Problem>> {
    let data = yaml::load(text).map_err(|problem| vec![problem])?;
    let errors = problems(&data);
    if errors.is_empty() {
        Ok(data)
    } else {
        Err(errors)
    }
}

fn problems(data: &Rc<V>) -> Vec<Problem> {
    if matches!(data.get("plan").map(|p| &**p), Some(V::Map(_)))
        && data.get("schema_version").is_none()
        && looks_old(data)
    {
        return vec![Problem::new("old_format", "$", OLD_FORMAT)];
    }
    if let Some(problem) = structure(data, "$", &mut HashSet::new()) {
        return vec![problem];
    }
    let errors = schema::errors(data);
    if errors.is_empty() {
        plan_errors(data)
    } else {
        errors
    }
}

pub fn rows<'a>(parent: &'a V, key: &str) -> Vec<&'a Rc<V>> {
    let rows = parent.get(key).map_or(&[][..], |v| v.list());
    rows.iter().filter(|v| matches!(***v, V::Map(_))).collect()
}

fn looks_old(data: &V) -> bool {
    let workouts: Vec<_> = rows(data, "phases")
        .into_iter()
        .flat_map(|phase| rows(phase, "weeks"))
        .flat_map(|week| rows(week, "workouts"))
        .collect();
    if workouts.iter().any(|w| w.get("garmin").is_some() || w.get("skip_garmin").is_some()) {
        return true;
    }
    data.get("plan").is_some_and(|p| p.get("id").is_none())
        && !workouts.iter().any(|w| w.get("id").is_some())
}

/// YAML shapes that JSON cannot represent.
fn structure(node: &Rc<V>, path: &str, done: &mut HashSet<*const V>) -> Option<Problem> {
    if done.contains(&Rc::as_ptr(node)) {
        return None;
    }
    match &**node {
        V::Recursive => {
            return Some(Problem::new("recursive_alias", path, "This YAML alias contains itself."))
        }
        V::Map(rows) => {
            if let Some((key, _)) = rows.iter().find(|(k, _)| !matches!(**k, V::Str(_))) {
                return Some(Problem::new(
                    "invalid_key",
                    path,
                    format!("Quote the key {}.", key.repr()),
                ));
            }
            for (key, value) in rows {
                let found = structure(value, &format!("{path}.{}", key.str()), done);
                if found.is_some() {
                    return found;
                }
            }
        }
        V::List(rows) => {
            for (index, value) in rows.iter().enumerate() {
                let found = structure(value, &format!("{path}[{index}]"), done);
                if found.is_some() {
                    return found;
                }
            }
        }
        _ => return None,
    }
    done.insert(Rc::as_ptr(node));
    None
}

/// Numbering, training slots, ids, ranges and exercise names.
/// The schema has already passed, so every required field is here.
fn plan_errors(data: &V) -> Vec<Problem> {
    let mut out = vec![];
    let (mut next_phase, mut next_week) = (1, 1);
    let mut ids = HashSet::new();
    let days = data.get("plan").and_then(|p| p.get("training_days"));
    for (p, phase) in rows(data, "phases").into_iter().enumerate() {
        let path = format!("$.phases[{p}]");
        let number = phase.get("phase").unwrap().int();
        if number != next_phase {
            out.push(Problem::new(
                "invalid_phase",
                format!("{path}.phase"),
                format!("Expected phase {next_phase}."),
            ));
        }
        next_phase = next_phase.max(number) + 1;
        let slots = phase.get("training_days").or(days).unwrap().list().len();
        for (w, week) in rows(phase, "weeks").into_iter().enumerate() {
            let path = format!("{path}.weeks[{w}]");
            let number = week.get("week").unwrap().int();
            if number != next_week {
                out.push(Problem::new(
                    "invalid_week",
                    format!("{path}.week"),
                    format!("Expected week {next_week}."),
                ));
            }
            next_week = next_week.max(number) + 1;
            workout_errors(week, &path, slots, &mut ids, &mut out);
        }
    }
    out
}

fn workout_errors(
    week: &V,
    path: &str,
    slots: usize,
    ids: &mut HashSet<String>,
    out: &mut Vec<Problem>,
) {
    let mut names = HashSet::new();
    for (index, workout) in rows(week, "workouts").into_iter().enumerate() {
        let path = format!("{path}.workouts[{index}]");
        let id = workout.get("id").unwrap();
        if !ids.insert(id.str().to_string()) {
            let text = format!(
                "Another workout already uses {}. Ids are unique across the plan.",
                id.repr()
            );
            out.push(Problem::new("duplicate_id", format!("{path}.id"), text));
        }
        let optional = matches!(workout.get("optional").map(|v| &**v), Some(V::Bool(true)));
        if workout.get("day").unwrap().int() > slots as i128 && !optional {
            let text = format!("Expected a training slot from 1 to {slots}.");
            out.push(Problem::new("invalid_day", format!("{path}.day"), text));
        }
        if syncs(workout) && !names.insert(workout.get("name").unwrap().str().to_string()) {
            let text = "Duplicate Garmin workout name in this week.";
            out.push(Problem::new("duplicate_name", format!("{path}.name"), text));
        }
        range_errors(workout, &path, out);
        for (block, place) in exercises_in(workout) {
            if let Some(text) = exercises::unknown(block.get("exercise").unwrap().str()) {
                out.push(Problem::new(
                    "invalid_exercise",
                    format!("{path}.{place}.exercise"),
                    text,
                ));
            }
        }
    }
}

/// Structured workouts sync unless the plan turns that off.
pub fn syncs(workout: &V) -> bool {
    let off = workout.get("delivery").and_then(|d| d.get("garmin")).and_then(|g| g.get("enabled"));
    ["steps", "exercises", "legs"].iter().any(|k| workout.get(k).is_some())
        && !matches!(off.map(|v| &**v), Some(V::Bool(false)))
}

/// Every exercise and where it is, including those in supersets.
pub fn exercises_in(workout: &V) -> Vec<(&Rc<V>, String)> {
    let mut out = vec![];
    for (index, block) in rows(workout, "exercises").into_iter().enumerate() {
        match block.get("superset") {
            Some(group) => out.extend(
                group
                    .list()
                    .iter()
                    .enumerate()
                    .map(|(i, e)| (e, format!("exercises[{index}].superset[{i}]"))),
            ),
            None => out.push((block, format!("exercises[{index}]"))),
        }
    }
    out
}

fn range_errors(node: &V, path: &str, out: &mut Vec<Problem>) {
    match node {
        V::Map(rows) => {
            let number = |key| node.get(key).and_then(|v| v.number());
            let pace = node.get("type").is_some_and(|t| t.str() == "pace");
            if let (Some(min), Some(max)) = (number("min"), number("max")) {
                if min > max {
                    let hint = if pace { " A faster pace is the smaller number." } else { "" };
                    out.push(Problem::new(
                        "invalid_range",
                        path,
                        format!("min is greater than max.{hint}"),
                    ));
                }
            }
            // No athlete covers a kilometre in a minute, so less means minutes were used.
            if pace && number("min").is_some_and(|min| min < 60.0) {
                let example = match node.get("unit").unwrap().str() {
                    "sec_per_km" => "5:10 per km is 310, not 5.1.",
                    _ => "8:00 per mile is 480, not 8.",
                };
                out.push(Problem::new(
                    "invalid_range",
                    path,
                    format!("Write pace in seconds. {example}"),
                ));
            }
            for (key, value) in rows {
                range_errors(value, &format!("{path}.{}", key.str()), out);
            }
        }
        V::List(rows) => {
            for (index, value) in rows.iter().enumerate() {
                range_errors(value, &format!("{path}[{index}]"), out);
            }
        }
        _ => {}
    }
}

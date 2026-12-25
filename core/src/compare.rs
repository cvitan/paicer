//! Compare checked, expanded plans. A session can move without its YAML changing.
use crate::{
    checks::{rows, valid_plan},
    dates::Day,
    open,
    value::V,
    Problem,
};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

fn opened(yaml: &str) -> Result<V, Vec<Problem>> {
    open::open(valid_plan(yaml)?.as_ref()).map_err(|problem| vec![problem])
}

type Key = (usize, String);

struct Entry {
    title: String,
    fields: BTreeMap<String, String>,
    protected: bool,
}

// Keep the full precision of YAML numbers. Computed labels can round a target,
// and the visible summary alone cannot distinguish all changes.
fn fields(node: &V, path: &str, result: &mut BTreeMap<String, String>) {
    match node {
        V::Map(items) => {
            for (key, value) in items {
                if key.str() != "computed" {
                    let name = key.str().replace('_', " ");
                    let label = if path.is_empty() { name } else { format!("{path} · {name}") };
                    fields(value, &label, result);
                }
            }
        }
        V::List(items) if !items.is_empty() => {
            for (i, value) in items.iter().enumerate() {
                fields(value, &format!("{path} {}", i + 1), result);
            }
        }
        _ => {
            result.insert(path.to_owned(), node.text());
        }
    }
}

fn entry(title: &str, node: &V, skip: &str, protected: bool) -> Entry {
    let mut values = BTreeMap::new();
    if let V::Map(items) = node {
        for (key, value) in items {
            if key.str() != skip && key.str() != "computed" {
                fields(value, &key.str().replace('_', " "), &mut values);
            }
        }
    }
    Entry { title: title.into(), fields: values, protected }
}

fn computed<'a>(node: &'a V, key: &str) -> &'a str {
    node.get("computed").unwrap().get(key).unwrap().str()
}

fn index(data: &V, today: &str, ticks: &[String]) -> BTreeMap<Key, Entry> {
    let mut entries = BTreeMap::new();
    let plan = data.get("plan").unwrap();
    entries.insert((0, "plan".into()), entry("Plan", plan, "", false));
    for (i, phase) in rows(data, "phases").iter().enumerate() {
        let weeks = rows(phase, "weeks");
        let past = computed(weeks.last().unwrap(), "end") < today;
        entries.insert(
            (0, format!("phase {i}")),
            entry(&format!("Phase {}", i + 1), phase, "weeks", past),
        );
        for week in weeks {
            let number = week.get("week").unwrap().int() as usize;
            let past = computed(week, "end") < today;
            let mut details = entry("Week", week, "workouts", past);
            details.fields.insert("phase".into(), (i + 1).to_string());
            details.fields.insert("starts".into(), computed(week, "start").into());
            let workouts = rows(week, "workouts");
            let ids = workouts.iter().map(|w| w.get("id").unwrap().str()).collect::<Vec<_>>();
            details.fields.insert("session order".into(), ids.join(", "));
            entries.insert((number, String::new()), details);
            for (workout, id) in workouts.into_iter().zip(ids) {
                let date = computed(workout, "date");
                let locked =
                    past || (!date.is_empty() && date < today) || ticks.iter().any(|t| t == id);
                let name = workout.get("name").unwrap().str();
                let day = if date.is_empty() { "Any day" } else { computed(workout, "date_text") };
                let mut session = entry(&format!("{day} · {name}"), workout, "", locked);
                let when = if date.is_empty() {
                    format!("Any day · {}", computed(week, "start"))
                } else {
                    date.into()
                };
                session.fields.insert("date".into(), when);
                session.fields.insert("units".into(), plan.get("units").unwrap().text());
                entries.insert((number, format!("workout {id}")), session);
            }
        }
    }
    // Inserting a note for one week must not renumber another week's notes.
    let mut counts = BTreeMap::new();
    for review in rows(data, "reviews") {
        let week = usize::try_from(review.get("week").unwrap().int()).unwrap_or_default();
        let i = counts.entry(week).or_insert(0);
        entries.insert((week, format!("review {i}")), entry("Review", review, "", false));
        *i += 1;
    }
    entries
}

/// Recorded training that a plan edited outside the app would change. The athlete
/// may correct earlier days there, so only ticked workouts are protected, and
/// weeks with a check-in have to stay the same calendar weeks.
pub(super) fn conflicts(
    current: &str,
    proposed: &str,
    ticks: &[String],
    checked_in: &[u32],
) -> Vec<Problem> {
    // An older copy that no longer validates, or is another plan, proves nothing.
    let (Ok(current), Ok(proposed)) = (opened(current), opened(proposed)) else { return vec![] };
    let id = |data: &V| data.get("plan").unwrap().get("id").unwrap().text();
    if id(&current) != id(&proposed) {
        return vec![];
    }
    // No day is before an empty date, so only ticks protect anything.
    let before = index(&current, "", ticks);
    let after = index(&proposed, "", ticks);
    let mut errors = vec![];
    for key in before.keys().chain(after.keys()).collect::<BTreeSet<_>>() {
        let (a, b) = (before.get(key), after.get(key));
        let either = a.or(b).unwrap();
        let start = |entry: Option<&Entry>| entry.and_then(|e| e.fields.get("starts").cloned());
        let (location, message) =
            if either.protected && a.map(|e| &e.fields) != b.map(|e| &e.fields) {
                let location = format!("Week {} · {}", key.0, either.title);
                (location, "This workout is marked done, but the file changes it.")
            } else if key.1.is_empty()
                && checked_in.iter().any(|week| *week as usize == key.0)
                && start(a) != start(b)
            {
                let message = "This week has a check-in, but the file moves or removes it.";
                (format!("Week {}", key.0), message)
            } else {
                continue;
            };
        errors.push(Problem::new("protected_history", location, message));
    }
    errors
}

pub(super) fn changes(
    current: &str,
    proposed: &str,
    today: &str,
    ticks: &[String],
) -> Result<Vec<Value>, Vec<Problem>> {
    if Day::read(today).is_none_or(|day| day.iso() != today) {
        return Err(vec![Problem::new(
            "invalid_date",
            "$",
            "Use today's date in YYYY-MM-DD form.",
        )]);
    }
    let before = index(&opened(current)?, today, ticks);
    let after = index(&opened(proposed)?, today, ticks);
    let mut changes = vec![];
    let mut errors = vec![];
    for key in before.keys().chain(after.keys()).collect::<BTreeSet<_>>() {
        let a = before.get(key);
        let b = after.get(key);
        let empty = BTreeMap::new();
        let left = a.map_or(&empty, |e| &e.fields);
        let right = b.map_or(&empty, |e| &e.fields);
        let names = left
            .keys()
            .chain(right.keys())
            .filter(|k| left.get(*k) != right.get(*k))
            .collect::<BTreeSet<_>>();
        if names.is_empty() {
            continue;
        }
        let title = &a.or(b).unwrap().title;
        if a.is_some_and(|e| e.protected) || b.is_some_and(|e| e.protected) {
            let location =
                if key.0 == 0 { title.clone() } else { format!("Week {} · {title}", key.0) };
            errors.push(Problem::new(
                "protected_history",
                location,
                "Earlier days, past weeks and workouts marked done are part of your history. \
                 Only unfinished training today or later can change.",
            ));
            continue;
        }
        if key.1 == "plan" && left.get("id") != right.get("id") {
            errors.push(Problem::new("plan_identity", "$.plan.id", "Keep the same plan id."));
        }
        let side = |entry: Option<&Entry>| {
            entry.map(|e| {
                names
                    .iter()
                    .map(|name| {
                        let value = e.fields.get(*name).map_or("Not set", String::as_str);
                        // Labels are schema keys, always ASCII.
                        let mut label = name.to_string();
                        label[..1].make_ascii_uppercase();
                        format!("{label}: {value}")
                    })
                    .collect::<Vec<_>>()
                    .join("\n")
            })
        };
        changes.push(json!({"week":key.0,"title":title,"current":side(a),"proposed":side(b)}));
    }
    if !errors.is_empty() {
        return Err(errors);
    }
    if changes.is_empty() {
        return Err(vec![Problem::new("unchanged", "$", "No plan changes to show.")]);
    }
    Ok(changes)
}

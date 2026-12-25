//! Compare checked, expanded plans. A session can move without its YAML changing.
use crate::{
    checks::{rows, valid_plan},
    dates::Day,
    open, text,
    value::V,
    Problem,
};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

fn opened(yaml: &str) -> Result<V, Vec<Problem>> {
    open::open(valid_plan(yaml)?.as_ref()).map_err(|problem| vec![problem])
}

type Key = (usize, String);

struct Entry<'a> {
    title: String,
    /// Everything that counts as a change, in the full precision of the YAML.
    fields: BTreeMap<String, String>,
    protected: bool,
    node: &'a V,
    /// A key with entries of its own.
    skip: &'static str,
    /// What the YAML leaves to the calendar or the order: a label, the exact
    /// value and what to show.
    extra: Vec<(&'static str, String, String)>,
}

impl Entry<'_> {
    fn add(&mut self, label: &'static str, exact: String, shown: String) {
        self.fields.insert(label.into(), exact.clone());
        self.extra.push((label, exact, shown));
    }
}

/// One difference as the athlete reads it.
struct Row {
    label: String,
    current: Option<String>,
    proposed: Option<String>,
    /// Only a description. It often repeats what another row says.
    wording: bool,
}

/// Every leaf of a node, by its path.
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

fn entry<'a>(title: &str, node: &'a V, skip: &'static str, protected: bool) -> Entry<'a> {
    let mut values = BTreeMap::new();
    if let V::Map(items) = node {
        for (key, value) in items {
            if key.str() != skip && key.str() != "computed" {
                fields(value, &key.str().replace('_', " "), &mut values);
            }
        }
    }
    Entry { title: title.into(), fields: values, protected, node, skip, extra: vec![] }
}

fn computed<'a>(node: &'a V, key: &str) -> &'a str {
    node.get("computed").unwrap().get(key).unwrap().str()
}

fn same(a: Option<&V>, b: Option<&V>) -> bool {
    let exact = |node: Option<&V>| {
        let mut leaves = BTreeMap::new();
        node.map(|node| fields(node, "", &mut leaves)).map(|()| leaves)
    };
    exact(a) == exact(b)
}

/// A value the way the app writes it, such as `20 min` or `4 times: 3 min, Recovery 2 min`.
fn phrase(key: &str, node: &V) -> String {
    let joined = |items: &[Rc<V>], key: &str| {
        items.iter().map(|item| phrase(key, item)).collect::<Vec<_>>().join(", ")
    };
    match node {
        V::Bool(yes) => if *yes { "Yes" } else { "No" }.into(),
        V::List(items) => joined(items, ""),
        _ if key == "rpe" => text::effort(node),
        _ if key == "target" => text::capital(&text::target(node)),
        V::Map(_) if node.get("value").is_some() && node.get("unit").is_some() => {
            text::measure(node)
        }
        V::Map(items) => {
            if let Some(times) = node.get("repeat") {
                return format!(
                    "{} times: {}",
                    times.text(),
                    joined(node.get("steps").map_or(&[], |s| s.list()), "")
                );
            }
            if let Some(known) = node.get("computed") {
                let part = |key: &str| known.get(key).map_or("", |text| text.str());
                let name = if part("name").is_empty() { part("label") } else { part("name") };
                let parts = [name, part("text")];
                return parts.into_iter().filter(|p| !p.is_empty()).collect::<Vec<_>>().join(" ");
            }
            let parts = items.iter().map(|(key, value)| phrase(key.str(), value));
            parts.collect::<Vec<_>>().join(", ")
        }
        _ => node.text(),
    }
}

/// What to call an item of a list. The only one needs no number.
fn item_label(list: &str, item: &V, i: usize, count: usize) -> String {
    if let Some(name) = item.get("computed").and_then(|known| known.get("name")) {
        return name.text();
    }
    match list {
        _ if count == 1 => String::new(),
        "steps" => format!("Step {}", i + 1),
        "legs" => format!("Leg {}", i + 1),
        "exercises" => format!("Exercise {}", i + 1),
        _ => format!("{} {}", list.replace('_', " "), i + 1),
    }
}

fn within(path: &str, label: &str) -> String {
    [path, label].into_iter().filter(|part| !part.is_empty()).collect::<Vec<_>>().join(" · ")
}

fn differences(path: &str, key: &str, a: Option<&V>, b: Option<&V>, out: &mut Vec<Row>) {
    if same(a, b) {
        return;
    }
    let mut row = |current: Option<String>, proposed: Option<String>| {
        let label = text::capital(path);
        out.push(Row { label, current, proposed, wording: key == "description" });
    };
    let (Some(from), Some(to)) = (a, b) else {
        return row(a.map(|node| phrase(key, node)), b.map(|node| phrase(key, node)));
    };
    let is_whole = |node: &V| {
        matches!(key, "rpe" | "target") || node.get("value").is_some() && node.get("unit").is_some()
    };
    if is_whole(from) && is_whole(to) {
        let (current, proposed) = (phrase(key, from), phrase(key, to));
        // The text can round a number. Then the exact ones follow below.
        if current != proposed {
            return row(Some(current), Some(proposed));
        }
    }
    match (from, to) {
        (V::Map(old), V::Map(new)) => {
            // The path has the new name of an exercise. Say first which one it replaces.
            let named =
                |node: &V| node.get("computed").and_then(|c| c.get("name")).map(|n| n.text());
            let replaced =
                !same(from.get("exercise").map(|v| &**v), to.get("exercise").map(|v| &**v));
            if replaced {
                let label = "Exercise".to_string();
                let (current, proposed) = (named(from), named(to));
                out.push(Row { label, current, proposed, wording: false });
            }
            let names = new.iter().chain(old.iter().filter(|(key, _)| to.get(key.str()).is_none()));
            for (name, _) in names.filter(|(key, _)| {
                key.str() != "computed" && !(replaced && key.str() == "exercise")
            }) {
                let name = name.str();
                let label = match name {
                    "rpe" => "effort".into(),
                    "repeat" => "repeats".into(),
                    "steps" | "legs" | "exercises" | "superset" => String::new(),
                    _ => name.replace('_', " "),
                };
                let side = |node: &V| node.get(name).cloned();
                let (a, b) = (side(from), side(to));
                differences(&within(path, &label), name, a.as_deref(), b.as_deref(), out);
            }
        }
        (V::List(old), V::List(new)) if old.iter().chain(new).all(|v| matches!(**v, V::Map(_))) => {
            let has = |items: &[Rc<V>], item: &V| items.iter().any(|v| same(Some(v), Some(item)));
            if old.len() == new.len()
                && old.iter().all(|v| has(new, v))
                && new.iter().all(|v| has(old, v))
            {
                let text = |items: &[Rc<V>]| {
                    Some(items.iter().map(|v| phrase("", v)).collect::<Vec<_>>().join(", "))
                };
                let label = text::capital(&within(path, "order"));
                out.push(Row { label, current: text(old), proposed: text(new), wording: false });
                return;
            }
            if old.len() == new.len() {
                for (i, (a, b)) in old.iter().zip(new).enumerate() {
                    let label = within(path, &item_label(key, b, i, new.len()));
                    differences(&label, "", Some(a), Some(b), out);
                }
                return;
            }
            // Only what is between the equal items at both ends was replaced.
            let equal = |(a, b): &(&Rc<V>, &Rc<V>)| same(Some(a), Some(b));
            let start = old.iter().zip(new).take_while(equal).count();
            let rest = old.len().min(new.len()) - start;
            let end = old.iter().rev().zip(new.iter().rev()).take(rest).take_while(equal).count();
            let label = match key {
                "steps" => "step",
                "legs" => "leg",
                "exercises" | "superset" => "exercise",
                _ => key,
            };
            let label = text::capital(&within(path, label));
            let mut add = |current, proposed| {
                out.push(Row { label: label.clone(), current, proposed, wording: false })
            };
            old[start..old.len() - end].iter().for_each(|item| add(Some(phrase("", item)), None));
            new[start..new.len() - end].iter().for_each(|item| add(None, Some(phrase("", item))));
        }
        _ => {
            let (current, proposed) = (phrase(key, from), phrase(key, to));
            if current == proposed {
                return row(Some(from.text()), Some(to.text()));
            }
            row(Some(current), Some(proposed));
        }
    }
}

/// What the athlete reads about one entry.
fn shown(a: Option<&Entry>, b: Option<&Entry>) -> Vec<Row> {
    let mut out = vec![];
    let whole = a.or(b).unwrap();
    // A workout as a whole reads like its row in the week.
    if let (true, Some(summary)) =
        (a.is_none() || b.is_none(), whole.node.get("computed").and_then(|c| c.get("summary")))
    {
        let text = |entry: Option<&Entry>| entry.map(|_| summary.text());
        out.push(Row { label: String::new(), current: text(a), proposed: text(b), wording: false });
        return out;
    }
    let extra = |entry: Option<&Entry>, label: &str| {
        entry.and_then(|e| e.extra.iter().find(|(name, ..)| *name == label).cloned())
    };
    for (label, ..) in &whole.extra {
        let (from, to) = (extra(a, label), extra(b, label));
        // An added or removed workout has a change of its own, so only the order
        // of the others counts.
        let ids = |side: &Option<(&str, String, String)>| {
            side.iter().flat_map(|e| e.1.split(", ").map(str::to_string)).collect::<Vec<_>>()
        };
        let (old, new) = (ids(&from), ids(&to));
        let kept = |ids: &[String], others: &[String]| {
            ids.iter().filter(|id| others.contains(id)).cloned().collect::<Vec<_>>()
        };
        if *label == "session order" && kept(&old, &new) == kept(&new, &old) {
            continue;
        }
        if from.as_ref().map(|e| &e.1) != to.as_ref().map(|e| &e.1) {
            let text = |side: Option<(&str, String, String)>| side.map(|(_, _, shown)| shown);
            let label = text::capital(label);
            out.push(Row { label, current: text(from), proposed: text(to), wording: false });
        }
    }
    let has_date = out.iter().any(|row| row.label == "Date");
    let empty = V::Null;
    let part =
        |entry: Option<&Entry>, key: &str| entry.map_or(&empty, |e| e.node).get(key).cloned();
    let mut keys: Vec<&str> = vec![];
    for entry in [b, a].into_iter().flatten() {
        if let V::Map(items) = entry.node {
            let names = items.iter().map(|(key, _)| key.str());
            keys.extend(names.filter(|key| ![entry.skip, "computed"].contains(key)));
        }
    }
    let mut seen = BTreeSet::new();
    keys.retain(|key| seen.insert(*key) && !(has_date && *key == "day"));
    for key in keys {
        let label = match key {
            "steps" | "legs" | "exercises" => String::new(),
            _ => key.replace('_', " "),
        };
        differences(&label, key, part(a, key).as_deref(), part(b, key).as_deref(), &mut out);
    }
    out
}

fn index<'a>(data: &'a V, today: &str, ticks: &[String]) -> BTreeMap<Key, Entry<'a>> {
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
            details.add("phase", (i + 1).to_string(), (i + 1).to_string());
            details.add("starts", computed(week, "start").into(), computed(week, "start").into());
            let workouts = rows(week, "workouts");
            let ids = workouts.iter().map(|w| w.get("id").unwrap().str()).collect::<Vec<_>>();
            let names = workouts.iter().map(|w| w.get("name").unwrap().str()).collect::<Vec<_>>();
            details.add("session order", ids.join(", "), names.join(", "));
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
                session.add("date", when, day.into());
                let units = plan.get("units").unwrap().text();
                session.add("units", units.clone(), units);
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
    let (current, proposed) = (opened(current)?, opened(proposed)?);
    let before = index(&current, today, ticks);
    let after = index(&proposed, today, ticks);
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
        let rows = shown(a, b).into_iter().map(|row| {
            json!({"label": row.label, "current": row.current, "proposed": row.proposed,
                "wording": row.wording})
        });
        let rows = rows.collect::<Vec<_>>();
        if rows.is_empty() && key.1.is_empty() {
            continue;
        }
        let kind = match (a, b) {
            (None, _) => "added",
            (_, None) => "removed",
            _ => "changed",
        };
        changes.push(json!({"week": key.0, "title": title, "kind": kind, "rows": rows}));
    }
    if !errors.is_empty() {
        return Err(errors);
    }
    if changes.is_empty() {
        return Err(vec![Problem::new("unchanged", "$", "No plan changes to show.")]);
    }
    Ok(changes)
}

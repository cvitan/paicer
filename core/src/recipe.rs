//! The short form Coach writes in the iPhone app: a plan that starts with
//! `recipe: 1` and names each workout that comes back only once. It becomes an
//! ordinary plan here, and only that is checked, shown and saved.
use crate::checks::{structure, syncs};
use crate::draft::weeks;
use crate::value::{float, V};
use crate::{yaml, Problem};
use regex::{Captures, Regex};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use std::sync::OnceLock;

/// Characters of a plan. The longest example has 103,000.
const MOST: usize = 3_000_000;
/// Longer mappings and lists take a line for each value.
const WIDTH: usize = 80;

type Row = (Rc<V>, Rc<V>);

struct Template {
    /// Nothing if they are wrong. That is one problem, not one for each use.
    params: Option<Vec<String>>,
    workout: Vec<Row>,
}

struct TooLarge;

/// The text and values of the plan a draft stands for. An ordinary plan is its own.
pub fn expand(text: &str) -> Result<(String, Rc<V>), Vec<Problem>> {
    let data = yaml::load(text).map_err(|problem| vec![problem])?;
    let Some(recipe) = data.get("recipe") else { return Ok((text.to_string(), data)) };
    if **recipe != V::Int(1) {
        return Err(vec![Problem::new("invalid_recipe", "$.recipe", "Use recipe: 1.")]);
    }
    if let Some(problem) = structure(&data, "$", &mut HashSet::new()) {
        return Err(vec![problem]);
    }
    let too_large = |_| vec![Problem::new("too_large", "$", "The plan is too large.")];
    let mut expansion = Expansion::default();
    let plan = expansion.plan(&data).map_err(too_large)?;
    if !expansion.problems.is_empty() {
        return Err(expansion.problems);
    }
    let mut out = String::new();
    block(&plan, 0, &mut out).map_err(too_large)?;
    out.push('\n');
    Ok((out, Rc::new(plan)))
}

#[derive(Default)]
struct Expansion {
    templates: HashMap<String, Template>,
    problems: Vec<Problem>,
    /// How much text the templates gave.
    size: usize,
}

impl Expansion {
    fn problem(&mut self, path: &str, message: impl Into<String>) {
        self.problems.push(Problem::new("invalid_recipe", path, message));
    }

    fn plan(&mut self, data: &V) -> Result<V, TooLarge> {
        let version = data.get("schema_version").cloned().unwrap_or(Rc::new(V::Int(1)));
        let mut rows = vec![row("schema_version", version)];
        for (key, value) in mapping(data) {
            match key.str() {
                "recipe" | "schema_version" => {}
                // Shared pieces and notes. Every alias is written out.
                name if name.starts_with("x-") => {}
                "phases" => rows.push((key.clone(), self.phases(value)?)),
                _ => rows.push((key.clone(), value.clone())),
            }
        }
        Ok(V::Map(rows))
    }

    fn phases(&mut self, phases: &Rc<V>) -> Result<Rc<V>, TooLarge> {
        each(phases, |index, phase| {
            replace(phase, "weeks", |weeks| {
                each(weeks, |number, week| {
                    self.week(week, &format!("$.phases[{index}].weeks[{number}]"))
                })
            })
        })
    }

    fn week(&mut self, week: &Rc<V>, path: &str) -> Result<Rc<V>, TooLarge> {
        if let Some(templates) = week.get("templates") {
            self.define(templates, &format!("{path}.templates"));
        }
        let number = week.get("week").map_or(0, |number| number.int());
        let week = replace(week, "workouts", |workouts| {
            if !matches!(**workouts, V::List(_)) {
                return Ok(workouts.clone());
            }
            self.workouts(workouts.list(), number, &format!("{path}.workouts"))
        })?;
        let rows = mapping(&week).iter().filter(|(key, _)| key.str() != "templates");
        Ok(match *week {
            V::Map(_) => Rc::new(V::Map(rows.cloned().collect())),
            _ => week,
        })
    }

    fn define(&mut self, templates: &V, path: &str) {
        let V::Map(rows) = templates else {
            return self.problem(path, "Give each template a name.");
        };
        for (key, workout) in rows {
            let name = key.str();
            let place = format!("{path}.{name}");
            let is_id = |c: char| matches!(c, 'a'..='z' | '0'..='9' | '-' | '_');
            if name.is_empty() || !name.chars().all(is_id) || name.starts_with(['-', '_']) {
                let rule = "Name a template with lowercase letters, digits, - and _";
                self.problem(path, format!("{rule}, not {}.", key.repr()));
                continue;
            }
            if self.templates.contains_key(name) {
                self.problem(&place, format!("{name} is defined already. Use another name."));
                continue;
            }
            let params = params(workout.get("params").map(|params| &**params));
            match &params {
                Some(params) if matches!(**workout, V::Map(_)) => {
                    self.unknown(workout, params, name, &place)
                }
                Some(_) => self.problem(&place, format!("Write {name} as a workout.")),
                None => {
                    let message = "List each parameter once, as a word such as km.";
                    self.problem(&format!("{place}.params"), message);
                }
            }
            let rows = mapping(workout).iter().filter(|(key, _)| key.str() != "params");
            let template = Template { params, workout: rows.cloned().collect() };
            self.templates.insert(name.to_string(), template);
        }
    }

    /// Report what a template mentions but does not list as a parameter.
    fn unknown(&mut self, node: &V, params: &[String], name: &str, path: &str) {
        match node {
            V::Str(text) => {
                for found in mentions().captures_iter(text) {
                    let param = mentioned(&found);
                    if !params.iter().any(|known| known == param) {
                        self.problem(path, format!("{name} has no parameter {param}."));
                    }
                }
            }
            V::List(rows) => {
                for (index, value) in rows.iter().enumerate() {
                    self.unknown(value, params, name, &format!("{path}[{index}]"));
                }
            }
            V::Map(rows) => {
                for (key, value) in rows {
                    self.unknown(value, params, name, &format!("{path}.{}", key.str()));
                }
            }
            _ => {}
        }
    }

    fn workouts(&mut self, rows: &[Rc<V>], week: i128, path: &str) -> Result<Rc<V>, TooLarge> {
        let mut out = vec![];
        for (index, workout) in rows.iter().enumerate() {
            match &**workout {
                V::List(call) => {
                    if let Some(rows) = self.call(call, &format!("{path}[{index}]"))? {
                        out.push((Some(call[0].str()), Rc::new(V::Map(rows))));
                    }
                }
                // If this is no workout, the plan check says so.
                _ => out.push((None, workout.clone())),
            }
        }
        // What is written in full keeps its id and name.
        let mut ids: HashSet<String> = out.iter().filter_map(|(_, row)| text(row, "id")).collect();
        let mut names: HashSet<String> = out
            .iter()
            .filter(|(template, workout)| template.is_none() && syncs(workout))
            .filter_map(|(_, workout)| text(workout, "name"))
            .collect();
        let done = out.into_iter().map(|(template, workout)| {
            let Some(template) = template else { return workout };
            let mut rows = mapping(&workout).to_vec();
            if workout.get("id").is_none() {
                let id = unused(&mut ids, |count| match count {
                    1 => format!("w{week}-{template}"),
                    _ => format!("w{week}-{template}-{count}"),
                });
                rows.insert(0, row("id", V::Str(id)));
            }
            if let Some(name) = text(&workout, "name").filter(|_| syncs(&workout)) {
                let name = unused(&mut names, |count| match count {
                    1 => name.clone(),
                    _ => format!("{name} ({count})"),
                });
                let place = rows.iter().position(|(key, _)| key.str() == "name").unwrap();
                rows[place].1 = Rc::new(V::Str(name));
            }
            Rc::new(V::Map(rows))
        });
        Ok(Rc::new(V::List(done.collect())))
    }

    /// The workout a call such as `[easy, 8]` stands for.
    fn call(&mut self, call: &[Rc<V>], path: &str) -> Result<Option<Vec<Row>>, TooLarge> {
        let Some(V::Str(name)) = call.first().map(|name| &**name) else {
            self.problem(path, "Start with the name of a template.");
            return Ok(None);
        };
        let Some(template) = self.templates.get(name) else {
            let hint = "Define it in this week or an earlier one.";
            self.problem(path, format!("There is no template {name} here. {hint}"));
            return Ok(None);
        };
        let Some(params) = &template.params else { return Ok(None) };
        let given = &call[1..];
        if given.len() != params.len() {
            let values = if params.len() == 1 { "value" } else { "values" };
            let list =
                if params.is_empty() { String::new() } else { format!(" ({})", params.join(", ")) };
            let message =
                format!("{name} needs {} {values}{list}, not {}.", params.len(), given.len());
            self.problem(path, message);
            return Ok(None);
        }
        let nested = |value: &Rc<V>| matches!(**value, V::List(_) | V::Map(_));
        if let Some(at) = given.iter().position(nested) {
            let message = format!("{} of {name} has to be a single value.", params[at]);
            self.problem(path, message);
            return Ok(None);
        }
        let values = params.iter().map(String::as_str).zip(given).collect();
        let size = &mut self.size;
        let rows = template.workout.iter();
        rows.map(|(key, value)| Ok((key.clone(), fill(value, &values, size)?)))
            .collect::<Result<_, _>>()
            .map(Some)
    }
}

/// A copy with the values in place of the parameters. Values are not read again.
fn fill(node: &Rc<V>, values: &HashMap<&str, &Rc<V>>, size: &mut usize) -> Result<Rc<V>, TooLarge> {
    *size += 1;
    let filled = match &**node {
        V::Str(text) => {
            let whole = mentions().captures(text).filter(|found| found[0].len() == text.len());
            if let Some(value) = whole.and_then(|found| values.get(mentioned(&found))) {
                *size += value.str().len();
                (*value).clone()
            } else {
                let (mut out, mut from) = (String::new(), 0);
                for found in mentions().captures_iter(text) {
                    let place = found.get(0).unwrap();
                    out += &text[from..place.start()];
                    out += &values.get(mentioned(&found)).map_or(String::new(), |v| in_text(v));
                    from = place.end();
                    if *size + out.len() > MOST {
                        return Err(TooLarge);
                    }
                }
                out += &text[from..];
                *size += out.len();
                Rc::new(V::Str(out))
            }
        }
        V::List(rows) => {
            let rows = rows.iter().map(|value| fill(value, values, size));
            Rc::new(V::List(rows.collect::<Result<_, _>>()?))
        }
        V::Map(rows) => {
            let rows =
                rows.iter().map(|(key, value)| Ok((key.clone(), fill(value, values, size)?)));
            Rc::new(V::Map(rows.collect::<Result<_, _>>()?))
        }
        _ => node.clone(),
    };
    if *size > MOST {
        return Err(TooLarge);
    }
    Ok(filled)
}

/// `$km` and `${km}`.
fn mentions() -> &'static Regex {
    static RULE: OnceLock<Regex> = OnceLock::new();
    RULE.get_or_init(|| {
        Regex::new(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})").unwrap()
    })
}

fn mentioned<'a>(found: &Captures<'a>) -> &'a str {
    found.get(1).or(found.get(2)).unwrap().as_str()
}

/// The parameters of a template, or nothing when the list is wrong.
fn params(list: Option<&V>) -> Option<Vec<String>> {
    let Some(list) = list else { return Some(vec![]) };
    let V::List(rows) = list else { return None };
    let names: Vec<String> = rows.iter().map(|name| name.str().to_string()).collect();
    let is_word = |name: &String| {
        mentions().find(&format!("${name}")).is_some_and(|found| found.len() == name.len() + 1)
    };
    let different: HashSet<&String> = names.iter().collect();
    (different.len() == names.len() && names.iter().all(is_word)).then_some(names)
}

/// The first text that is not taken, trying 1, 2, 3 and so on.
fn unused(taken: &mut HashSet<String>, text: impl Fn(usize) -> String) -> String {
    let free = (1..).map(text).find(|text| !taken.contains(text)).unwrap();
    taken.insert(free.clone());
    free
}

fn mapping(node: &V) -> &[Row] {
    if let V::Map(rows) = node {
        rows
    } else {
        &[]
    }
}

fn row(key: &str, value: impl Into<Rc<V>>) -> Row {
    (Rc::new(V::Str(key.into())), value.into())
}

fn text(node: &V, key: &str) -> Option<String> {
    match &**node.get(key)? {
        V::Str(text) => Some(text.clone()),
        _ => None,
    }
}

/// Change every value of a list. Anything else stays, for the plan check.
fn each(
    node: &Rc<V>,
    mut change: impl FnMut(usize, &Rc<V>) -> Result<Rc<V>, TooLarge>,
) -> Result<Rc<V>, TooLarge> {
    let V::List(rows) = &**node else { return Ok(node.clone()) };
    let rows = rows.iter().enumerate().map(|(index, value)| change(index, value));
    Ok(Rc::new(V::List(rows.collect::<Result<_, _>>()?)))
}

/// Change one value of a mapping.
fn replace(
    node: &Rc<V>,
    key: &str,
    mut change: impl FnMut(&Rc<V>) -> Result<Rc<V>, TooLarge>,
) -> Result<Rc<V>, TooLarge> {
    let V::Map(rows) = &**node else { return Ok(node.clone()) };
    let rows = rows.iter().map(|(name, value)| {
        let value = if name.str() == key { change(value)? } else { value.clone() };
        Ok((name.clone(), value))
    });
    Ok(Rc::new(V::Map(rows.collect::<Result<_, _>>()?)))
}

// The plan as text.

/// Write the lines of a mapping or list. The first one is indented already.
fn block(node: &V, indent: usize, out: &mut String) -> Result<(), TooLarge> {
    let line = |out: &mut String, indent: usize| {
        out.push('\n');
        out.push_str(&" ".repeat(indent));
    };
    match node {
        V::Map(rows) => {
            for (index, (key, value)) in rows.iter().enumerate() {
                if index > 0 {
                    line(out, indent);
                }
                out.push_str(&scalar(key));
                out.push(':');
                if let Some(short) = short(value) {
                    out.push(' ');
                    out.push_str(&short);
                } else if let Some((header, lines)) = paragraphs(value.str()) {
                    out.push(' ');
                    out.push_str(header);
                    for text in lines {
                        match text {
                            "" => out.push('\n'),
                            text => {
                                line(out, indent + 2);
                                out.push_str(text);
                            }
                        }
                    }
                } else {
                    line(out, indent + 2);
                    block(value, indent + 2, out)?;
                }
                if out.len() > MOST {
                    return Err(TooLarge);
                }
            }
        }
        V::List(rows) => {
            for (index, value) in rows.iter().enumerate() {
                if index > 0 {
                    line(out, indent);
                }
                out.push_str("- ");
                block(value, indent + 2, out)?;
                if out.len() > MOST {
                    return Err(TooLarge);
                }
            }
        }
        value => out.push_str(&scalar(value)),
    }
    Ok(())
}

/// A value that fits on the line of its key.
fn short(node: &V) -> Option<String> {
    let nested = |value: &V| matches!(value, V::List(_) | V::Map(_));
    let (mut out, end) = match node {
        V::Str(text) if paragraphs(text).is_some() => return None,
        V::List(_) => (String::from("["), ']'),
        V::Map(_) => (String::from("{"), '}'),
        value => return Some(scalar(value)),
    };
    let rows = node.list().iter().map(|value| (None, value));
    for (key, value) in rows.chain(mapping(node).iter().map(|(key, value)| (Some(key), value))) {
        if nested(value) || value.str().len() > WIDTH {
            return None;
        }
        if out.len() > 1 {
            out.push_str(", ");
        }
        if let Some(key) = key {
            out.push_str(&scalar(key));
            out.push_str(": ");
        }
        out.push_str(&scalar(value));
        if out.len() > WIDTH {
            return None;
        }
    }
    out.push(end);
    Some(out)
}

/// The header and lines of longer text, where it can be written as it is.
fn paragraphs(text: &str) -> Option<(&'static str, std::str::Split<'_, char>)> {
    let (header, body) = match text.strip_suffix('\n') {
        Some(body) => ("|", body),
        None => ("|-", text),
    };
    let is_blank = |line: &str| !line.is_empty() && line.trim().is_empty();
    let fits = text.contains('\n')
        && !body.starts_with([' ', '\n'])
        && !body.ends_with('\n')
        && !body.is_empty()
        && body.chars().all(|c| yaml::allowed(c) && c != '\t')
        && !body.split('\n').any(is_blank);
    fits.then(|| (header, body.split('\n')))
}

fn scalar(value: &V) -> String {
    match value {
        V::Null => "null".into(),
        V::Bool(b) => b.to_string(),
        V::Float(f) if f.is_nan() => ".nan".into(),
        V::Float(f) if f.is_infinite() => if *f > 0.0 { ".inf" } else { "-.inf" }.into(),
        // Without a point, `1e-05` would be text.
        V::Float(f) => match float(*f).split_once('e') {
            Some((digits, power)) if !digits.contains('.') => format!("{digits}.0e{power}"),
            _ => float(*f),
        },
        V::Str(text) if is_plain(text) => text.clone(),
        V::Str(text) => quoted(text),
        V::Date(printed) => date(printed),
        V::Int(_) | V::List(_) | V::Map(_) | V::Recursive => value.repr(),
    }
}

/// A value the way someone would write it in a sentence.
fn in_text(value: &V) -> String {
    match value {
        V::Str(text) => text.clone(),
        V::Float(f) if f.fract() == 0.0 && f.abs() < 1e15 => format!("{f:.0}"),
        value => scalar(value),
    }
}

/// The day in `datetime.date(2026, 1, 5)`. No part of a plan may be a date, so
/// this only has to stay one for the plan check.
fn date(printed: &str) -> String {
    let numbers = printed.split(|c: char| !c.is_ascii_digit()).filter(|part| !part.is_empty());
    let parts: Vec<&str> = numbers.take(3).collect();
    format!("{:0>4}-{:0>2}-{:0>2}", parts[0], parts[1], parts[2])
}

/// Whether text keeps its meaning without quotes, also inside brackets.
fn is_plain(text: &str) -> bool {
    text.starts_with(char::is_alphabetic)
        && !text.ends_with(' ')
        && text.chars().all(|c| c.is_alphanumeric() || " _-/().+%".contains(c))
        && yaml::guess(text) == "str"
}

fn quoted(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            c if yaml::allowed(c) => out.push(c),
            c => out.push_str(&format!("\\u{:04X}", c as u32)),
        }
    }
    out + "\""
}

/// The finished weeks of a draft, or none while it cannot be expanded.
pub fn finished(text: &str) -> Vec<serde_json::Value> {
    expand(text).map(|(_, plan)| weeks(&plan)).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_value_is_read_back_as_it_was() {
        let texts = [
            "",
            " ",
            "yes",
            "No",
            "null",
            "~",
            "5:10",
            "2026-01-05",
            "1e5",
            "1.5",
            "0x1F",
            "=",
            "<<",
            "a: b",
            "a #b",
            "- a",
            "it's",
            "say \"hi\"",
            "back\\slash",
            "a, b",
            "[a]",
            "{a}",
            "&a",
            "*a",
            "!a",
            "|",
            ">",
            "%a",
            "@a",
            "`a",
            "?",
            ":",
            "a?",
            "a ",
            " a",
            "é – 🏃",
            "Über",
            "a\tb",
            "one\ntwo",
            "one\ntwo\n",
            "one\n\ntwo\n\n",
            "\none",
            " one\ntwo",
            "one\n  two\n",
            "one\n \ntwo",
            "one\r\ntwo",
            "\n",
            "\u{85}\u{2028}\u{feff}\u{7}\0",
            "- week: 3\n# no\n",
            "one\t\ntwo",
            "\u{fffe}",
            "N",
            "y",
            "true",
            "a\u{a0}b",
            "x".repeat(200).as_str(),
        ]
        .map(|text| V::Str(text.into()));
        let numbers = [
            V::Null,
            V::Bool(true),
            V::Int(-5),
            V::Int(10i128.pow(37)),
            V::Float(1e-5),
            V::Float(1.5e-7),
            V::Float(1e16),
            V::Float(-1.25e100),
            V::Float(4.0),
            V::Float(0.1),
            V::Float(f64::INFINITY),
            V::Float(f64::NEG_INFINITY),
        ];
        let values: Vec<Rc<V>> = texts.into_iter().chain(numbers).map(Rc::new).collect();
        let keys = values.iter().filter(|value| matches!(***value, V::Str(_)));
        let list = Rc::new(V::List(values.clone()));
        let map = Rc::new(V::Map(keys.map(|key| (key.clone(), key.clone())).collect()));
        let small = values.iter().map(|value| {
            Rc::new(V::Map(vec![row("a", value.clone()), row("b", V::List(vec![value.clone()]))]))
        });
        let small = Rc::new(V::List(small.collect()));
        let none = |empty| V::Map(vec![row("a", empty)]);
        let empty = V::List(vec![none(V::List(vec![])).into(), none(V::Map(vec![])).into()]);
        let all = V::Map(vec![row("l", list), row("m", map), row("s", small), row("e", empty)]);
        let mut out = String::new();
        assert!(block(&all, 0, &mut out).is_ok());
        assert_eq!(*yaml::load(&out).unwrap(), all, "{out}");
    }

    #[test]
    fn a_plan_never_grows_past_the_limit() {
        let long = Rc::new(V::Str("x".repeat(MOST / 10)));
        let plan = V::Map(vec![row("a", V::List(vec![long; 20]))]);
        assert!(block(&plan, 0, &mut String::new()).is_err());
    }
}

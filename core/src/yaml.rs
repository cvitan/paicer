//! Reads YAML the way PyYAML's safe_load does (YAML 1.1 values).
//!
//! saphyr-parser handles the syntax. This file decides what each value means,
//! and `syntax` refuses the few things that parser accepts and PyYAML does not.
use crate::value::V;
use crate::Problem;
use regex::Regex;
use saphyr_parser::{Event, Marker, Parser, ScalarStyle, Tag};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use std::sync::OnceLock;

/// Deeper than any plan, shallow enough for a phone's small thread stacks.
const MAX_DEPTH: usize = 100;
/// Aliases can multiply a short file into more values than memory holds.
const MAX_VALUES: usize = 1_000_000;
/// Each comment that touches a bracket means reading the plan again. This many
/// characters take about a second, which allows hundreds of them in a long plan.
const MAX_REREAD: usize = 50_000_000;
const CORE: &str = "tag:yaml.org,2002:";

type Result<T> = std::result::Result<T, Problem>;

/// A line and a column, both counted from 1.
type Place = (usize, usize);

struct Node {
    kind: Kind,
    place: Place,
    /// How many values and levels this holds with every alias written out.
    values: usize,
    depth: usize,
}

enum Kind {
    /// Text and the name of its type.
    Scalar(String, String),
    Seq(Vec<Rc<Node>>),
    Map(Vec<(Rc<Node>, Rc<Node>)>),
    Recursive,
}

/// Text in the file: where it starts and ends, counted in characters.
struct Text {
    start: usize,
    end: usize,
    style: ScalarStyle,
}

pub fn load(text: &str) -> Result<Rc<V>> {
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let text = text.replace("\r\n", "\n").replace('\r', "\n");
    let mut chars: Vec<char> = text.chars().collect();
    if let Some(at) = chars.iter().position(|c| !allowed(*c)) {
        let message = format!("Remove the hidden character U+{:04X}", chars[at] as u32);
        return Err(invalid(message, place(&chars, at)));
    }
    let mut texts = vec![];
    let mut found = compose(&text, &mut texts);
    // PyYAML lets a comment touch a bracket or quote, as in `[1, 2]#note`.
    for _ in 0..MAX_REREAD / chars.len().max(1) {
        let Err(Stop::Comment(at, _)) = found else { break };
        let touches = |c: &char| "[]{},'\"".contains(*c);
        if chars.get(at) != Some(&'#') || !chars[..at].last().is_some_and(touches) {
            break;
        }
        chars.insert(at, ' ');
        texts.clear();
        found = compose(&chars.iter().collect::<String>(), &mut texts);
    }
    let root = found.map_err(|stop| match stop {
        Stop::Comment(_, problem) | Stop::Problem(problem) => problem,
    })?;
    syntax(&chars, &texts)?;
    match root {
        Some(node) => build(&node, &mut HashMap::new()),
        None => Ok(Rc::new(V::Null)),
    }
}

/// PyYAML starts a new line at U+0085, U+2028 and U+2029 and the parser does
/// not. Nobody types those, so refusing them is safer than guessing.
pub fn allowed(c: char) -> bool {
    !matches!(c, '\u{85}' | '\u{2028}' | '\u{2029}' | '\u{feff}')
        && matches!(c, '\t' | '\n' | ' '..='~' | '\u{a0}'..='\u{d7ff}'
        | '\u{e000}'..='\u{fffd}' | '\u{10000}'..)
}

fn invalid(message: impl std::fmt::Display, (line, column): Place) -> Problem {
    let message = format!("{message} (line {line}, column {column})");
    Problem::new("invalid_yaml", "$", message)
}

fn too_deep() -> Problem {
    Problem::new("too_deep", "$", "The plan is nested too deeply.")
}

fn place(chars: &[char], at: usize) -> Place {
    let before = &chars[..at.min(chars.len())];
    let line = before.iter().filter(|c| **c == '\n').count();
    let column = before.iter().rev().take_while(|c| **c != '\n').count();
    (line + 1, column + 1)
}

fn marked(mark: &Marker) -> Place {
    (mark.line(), mark.col() + 1)
}

/// Why reading stopped. A comment without a space before it can be repaired.
enum Stop {
    Comment(usize, Problem),
    Problem(Problem),
}

impl From<Problem> for Stop {
    fn from(problem: Problem) -> Self {
        Stop::Problem(problem)
    }
}

enum Open {
    Seq(Vec<Rc<Node>>),
    Map(Vec<(Rc<Node>, Rc<Node>)>, Option<Rc<Node>>),
}

/// Turn the parser's events into a tree. An alias shares the node it names.
fn compose(text: &str, texts: &mut Vec<Text>) -> std::result::Result<Option<Rc<Node>>, Stop> {
    let mut stack: Vec<(Open, usize, Place)> = Vec::new();
    let mut anchors: HashMap<usize, Option<Rc<Node>>> = HashMap::new();
    let mut root = None;
    let mut documents = 0;
    // After an error the parser repeats it forever, so `?` must end this loop.
    for event in Parser::new_from_str(text) {
        let (event, span) = event.map_err(|e| match e.info() {
            // The parser has a limit of its own, above ours, and reads ahead.
            "recursion limit exceeded" => Stop::Problem(too_deep()),
            // The parser points near a tab, not at it.
            info if info.contains("tab") || info.contains("Tab") => {
                let near = e.marker().index().saturating_sub(1);
                let tab = text.chars().skip(near).position(|c| c == '\t');
                let at = tab.map(|after| place(&text.chars().collect::<Vec<_>>(), near + after));
                Stop::Problem(match at {
                    Some(at) => invalid(TABS, at),
                    None => invalid(capital(info), marked(e.marker())),
                })
            }
            info => {
                let problem = invalid(capital(info), marked(e.marker()));
                if info.starts_with("comments must be separated") {
                    return Stop::Comment(e.marker().index(), problem);
                }
                Stop::Problem(problem)
            }
        })?;
        let place = marked(&span.start);
        let mut plain_empty = false;
        let done = match event {
            Event::DocumentStart(_) => {
                documents += 1;
                if documents > 1 {
                    return Err(invalid("A plan is a single YAML document", place).into());
                }
                continue;
            }
            Event::Alias(id) => match anchors.get(&id) {
                Some(Some(node)) => node.clone(),
                Some(None) => Rc::new(Node { kind: Kind::Recursive, place, values: 1, depth: 1 }),
                None => return Err(invalid("Unknown alias", place).into()),
            },
            Event::Scalar(text, style, anchor, tag) => {
                plain_empty = style == ScalarStyle::Plain && text.is_empty();
                if !plain_empty {
                    let (start, end) = (span.start.index(), span.end.index());
                    texts.push(Text { start, end, style });
                }
                plain_empty &= tag.is_none() && anchor == 0;
                let tag = scalar_tag(&text, style, tag, place)?;
                // Long text counts for more, so aliases cannot multiply it either.
                let values = 1 + text.len() / 100;
                let kind = Kind::Scalar(text.into_owned(), tag);
                let node = Rc::new(Node { kind, place, values, depth: 0 });
                anchors.insert(anchor, Some(node.clone()));
                node
            }
            Event::SequenceStart(anchor, tag) => {
                collection_tag(tag, "seq", place)?;
                anchors.insert(anchor, None);
                stack.push((Open::Seq(vec![]), anchor, place));
                if stack.len() > MAX_DEPTH {
                    return Err(too_deep().into());
                }
                continue;
            }
            Event::MappingStart(anchor, tag) => {
                collection_tag(tag, "map", place)?;
                anchors.insert(anchor, None);
                stack.push((Open::Map(vec![], None), anchor, place));
                if stack.len() > MAX_DEPTH {
                    return Err(too_deep().into());
                }
                continue;
            }
            Event::SequenceEnd | Event::MappingEnd => {
                let (open, anchor, start) =
                    stack.pop().ok_or_else(|| invalid("Unexpected end", place))?;
                let node = Rc::new(finish(open, start)?);
                anchors.insert(anchor, Some(node.clone()));
                node
            }
            _ => continue,
        };
        match stack.last_mut() {
            None => root = Some(done),
            Some((Open::Seq(rows), ..)) => rows.push(done),
            Some((Open::Map(rows, key), ..)) => match key.take() {
                None if plain_empty => return Err(invalid("This key has no name", place).into()),
                None => *key = Some(done),
                Some(k) => rows.push((k, done)),
            },
        }
    }
    Ok(root)
}

fn finish(open: Open, place: Place) -> Result<Node> {
    let (mut values, mut depth) = (1usize, 0);
    let mut add = |node: &Node| {
        values = values.saturating_add(node.values);
        depth = depth.max(node.depth);
    };
    let kind = match open {
        Open::Seq(rows) => {
            rows.iter().for_each(|node| add(node));
            Kind::Seq(rows)
        }
        Open::Map(rows, _) => {
            rows.iter().for_each(|(key, value)| {
                add(key);
                add(value)
            });
            Kind::Map(rows)
        }
    };
    if values > MAX_VALUES {
        return Err(Problem::new("too_large", "$", "The plan is too large."));
    }
    if depth >= MAX_DEPTH {
        return Err(too_deep());
    }
    Ok(Node { kind, place, values, depth: depth + 1 })
}

fn capital(text: &str) -> String {
    let mut rest = text.chars();
    rest.next()
        .map_or(String::new(), |first| first.to_uppercase().collect::<String>() + rest.as_str())
}

/// Refuse what PyYAML refuses and the parser lets through: tabs between
/// values, repeated anchors, brackets that never close, keys that span lines
/// and a few characters at the start of unquoted text.
///
/// Walks everything outside the texts. Their start is reliable, but includes
/// an anchor or a tag. The end is reliable for all but quoted text.
fn syntax(chars: &[char], texts: &[Text]) -> Result<()> {
    let bad = |message: &str, at: usize| Err(invalid(message, place(chars, at)));
    let peek = |at: usize| chars.get(at).copied().unwrap_or('\n');
    let mut texts = texts.iter().peekable();
    let mut anchors = HashSet::new();
    let mut brackets: Vec<(char, usize)> = vec![];
    // The last text, which is a key if a colon follows, and whether `?` marked it.
    let (mut key, mut marked) = (None, false);
    let mut at = 0;
    while at < chars.len() {
        let c = chars[at];
        match c {
            ' ' | '\n' => at += 1,
            '\t' => return bad(TABS, at),
            '#' => at += chars[at..].iter().take_while(|c| **c != '\n').count(),
            '&' | '*' => {
                let start = at;
                at += 1;
                while matches!(peek(at), 'a'..='z' | 'A'..='Z' | '0'..='9' | '-' | '_') {
                    at += 1;
                }
                // An alias can be a key, as in `*a: 1`. An anchor alone cannot.
                let ends = if c == '&' { " \t\n,]}" } else { " \t\n:,]}" };
                if at == start + 1 || !ends.contains(peek(at)) {
                    return bad("Use only letters, digits, - and _ in this name", at);
                }
                if c == '&' && !anchors.insert(&chars[start..at]) {
                    return bad("Another anchor already has this name", start);
                }
                key = (c == '*').then_some(start);
            }
            '!' => {
                at += chars[at..].iter().take_while(|c| !" \t\n,[]{}".contains(**c)).count();
                if !" \t\n".contains(peek(at)) {
                    return bad("Put a space after this type", at);
                }
            }
            _ => match texts.next_if(|text| text.start <= at) {
                Some(text) => {
                    key = Some(at);
                    // Always move on, even if the parser reports an end before the start.
                    at = inside(chars, at, text, !brackets.is_empty())?.max(at + 1);
                }
                None => {
                    match c {
                        '[' => brackets.push((']', at)),
                        '{' => brackets.push(('}', at)),
                        ']' | '}' if brackets.pop().is_none_or(|(close, _)| close != c) => {
                            return bad("This bracket closes nothing", at)
                        }
                        '?' => marked = true,
                        ':' => {
                            if let Some(start) = key.filter(|_| !marked) {
                                if chars.get(start..at).is_some_and(|text| text.contains(&'\n')) {
                                    return bad("Keep a key and its colon on one line", start);
                                }
                            }
                            marked = false;
                        }
                        _ => {}
                    }
                    key = None;
                    at += 1;
                }
            },
        }
    }
    match brackets.pop() {
        Some((_, open)) => bad("This bracket is never closed", open),
        None => Ok(()),
    }
}

const TABS: &str = "Use spaces here. Tabs only work inside quotes and comments";

/// Check one text and return where it ends.
fn inside(chars: &[char], start: usize, text: &Text, in_brackets: bool) -> Result<usize> {
    let bad = |message: &str, at: usize| Err(invalid(message, place(chars, at)));
    // The parser miscounts after some directives and can point past the end.
    let end = text.end.min(chars.len());
    let find = |from: usize, to: usize, wrong: &str| (from..to).find(|i| wrong.contains(chars[*i]));
    match text.style {
        ScalarStyle::Plain => {
            if "|>@%`".contains(chars[start]) || (in_brackets && chars[start] == ':') {
                return bad("Put quotes around text that starts with this character", start);
            }
            if let Some(at) = find(start, end, "\t") {
                return bad(TABS, at);
            }
            if let Some(at) = find(start, end, "?").filter(|_| in_brackets) {
                return bad("Put quotes around text with a question mark inside brackets", at);
            }
            Ok(end)
        }
        ScalarStyle::SingleQuoted | ScalarStyle::DoubleQuoted => {
            let mut at = start + 1;
            while at < chars.len() {
                match (chars[at], chars[start]) {
                    ('\\', '"') => at += 1,
                    ('\'', '\'') if chars.get(at + 1) == Some(&'\'') => at += 1,
                    (c, quote) if c == quote => break,
                    _ => {}
                }
                at += 1;
            }
            Ok(at + 1)
        }
        ScalarStyle::Literal | ScalarStyle::Folded => {
            let header = (start..end).take_while(|i| !"#\n".contains(chars[*i])).count();
            match find(start, start + header, "\t") {
                Some(at) => bad(TABS, at),
                None => Ok(end),
            }
        }
    }
}

fn named(tag: &Tag, place: Place) -> Result<Option<&str>> {
    if tag.handle == CORE {
        return Ok(Some(&tag.suffix));
    }
    // PyYAML treats a lone "!" as no tag.
    if tag.suffix.is_empty() || (tag.handle.is_empty() && tag.suffix == "!") {
        return Ok(None);
    }
    Err(invalid(format!("Unknown type {tag}"), place))
}

fn collection_tag(tag: Option<Cow<Tag>>, expected: &str, place: Place) -> Result<()> {
    match tag.as_deref().map(|tag| named(tag, place)).transpose()?.flatten() {
        Some(name) if name != expected => Err(invalid(format!("Unexpected type {name}"), place)),
        _ => Ok(()),
    }
}

fn scalar_tag(
    text: &str,
    style: ScalarStyle,
    tag: Option<Cow<Tag>>,
    place: Place,
) -> Result<String> {
    if let Some(tag) = &tag {
        return Ok(named(tag, place)?.unwrap_or_else(|| guess(text)).to_string());
    }
    Ok(if style == ScalarStyle::Plain { guess(text) } else { "str" }.to_string())
}

/// PyYAML's implicit types, in its order.
pub fn guess(text: &str) -> &'static str {
    static RULES: OnceLock<Vec<(&str, Regex)>> = OnceLock::new();
    let rules = RULES.get_or_init(|| {
        [
            ("bool", r"yes|Yes|YES|no|No|NO|true|True|TRUE|false|False|FALSE|on|On|ON|off|Off|OFF"),
            ("float", r"[-+]?(?:[0-9][0-9_]*)\.[0-9_]*(?:[eE][-+][0-9]+)?|\.[0-9][0-9_]*(?:[eE][-+][0-9]+)?|[-+]?[0-9][0-9_]*(?::[0-5]?[0-9])+\.[0-9_]*|[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN)"),
            ("int", r"[-+]?0b[0-1_]+|[-+]?0[0-7_]+|[-+]?(?:0|[1-9][0-9_]*)|[-+]?0x[0-9a-fA-F_]+|[-+]?[1-9][0-9_]*(?::[0-5]?[0-9])+"),
            ("merge", "<<"),
            ("null", "~|null|Null|NULL|"),
            ("timestamp", r"[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{4}-[0-9][0-9]?-[0-9][0-9]?(?:[Tt]|[ \t]+)[0-9][0-9]?:[0-9]{2}:[0-9]{2}(?:\.[0-9]*)?(?:[ \t]*(?:Z|[-+][0-9][0-9]?(?::[0-9]{2})?))?"),
            ("value", "="),
        ]
        .into_iter()
        .map(|(name, rule)| (name, Regex::new(&format!("^(?:{rule})$")).unwrap()))
        .collect()
    });
    // Most text in a plan is prose. Only numbers and dates can be longer than this.
    if text.len() > 5 && !text.starts_with(|c: char| c.is_ascii_digit() || "+-.".contains(c)) {
        return "str";
    }
    rules.iter().find(|(_, rule)| rule.is_match(text)).map_or("str", |(name, _)| name)
}

type Built = HashMap<*const Node, Rc<V>>;

fn build(node: &Rc<Node>, built: &mut Built) -> Result<Rc<V>> {
    if let Some(value) = built.get(&Rc::as_ptr(node)) {
        return Ok(value.clone());
    }
    let value = Rc::new(match &node.kind {
        Kind::Recursive => V::Recursive,
        Kind::Scalar(text, tag) => scalar(text, tag, node.place)?,
        Kind::Seq(rows) => {
            V::List(rows.iter().map(|row| build(row, built)).collect::<Result<_>>()?)
        }
        Kind::Map(_) => {
            let mut out: Vec<(Rc<V>, Rc<V>)> = Vec::new();
            let mut index: HashMap<String, usize> = HashMap::new();
            for (key, value) in flatten(node)? {
                let place = key.place;
                let key = match &key.kind {
                    Kind::Scalar(text, tag) if tag == "value" => Rc::new(V::Str(text.clone())),
                    _ => build(&key, built)?,
                };
                if matches!(*key, V::List(_) | V::Map(_) | V::Recursive) {
                    return Err(invalid("A list or mapping cannot be a key", place));
                }
                let value = build(&value, built)?;
                // A repeated key keeps its first position and its last value.
                match index.get(&key.key_identity()) {
                    Some(at) => out[*at].1 = value,
                    None => {
                        index.insert(key.key_identity(), out.len());
                        out.push((key, value));
                    }
                }
            }
            V::Map(out)
        }
    });
    built.insert(Rc::as_ptr(node), value.clone());
    Ok(value)
}

/// Expand `<<` merge keys. Merged pairs come first, so local ones win.
fn flatten(node: &Rc<Node>) -> Result<Vec<(Rc<Node>, Rc<Node>)>> {
    let Kind::Map(rows) = &node.kind else {
        return Err(invalid("Only a mapping or a list of mappings can be merged", node.place));
    };
    let (mut merged, mut own) = (vec![], vec![]);
    for (key, value) in rows {
        if !matches!(&key.kind, Kind::Scalar(_, tag) if tag == "merge") {
            own.push((key.clone(), value.clone()));
        } else if let Kind::Seq(sources) = &value.kind {
            for source in sources.iter().rev() {
                merged.extend(flatten(source)?);
            }
        } else {
            merged.extend(flatten(value)?);
        }
    }
    merged.extend(own);
    Ok(merged)
}

fn scalar(text: &str, tag: &str, place: Place) -> Result<V> {
    let read = |kind: &str, value: Option<V>| {
        value.ok_or_else(|| invalid(format!("'{text}' is not a valid {kind}"), place))
    };
    match tag {
        "str" => Ok(V::Str(text.into())),
        "null" => Ok(V::Null),
        "bool" => {
            let value = match text.to_lowercase().as_str() {
                "yes" | "true" | "on" => Some(true),
                "no" | "false" | "off" => Some(false),
                _ => None,
            };
            read("yes or no", value.map(V::Bool))
        }
        "int" => read("whole number", int(text).map(V::Int)),
        "float" => read("number", float(text).map(V::Float)),
        "timestamp" => read("date", date(text).map(V::Date)),
        _ => Err(invalid(format!("'{text}' has an unknown type"), place)),
    }
}

fn signed(text: &str) -> (bool, String) {
    let text = text.replace('_', "").to_lowercase();
    match text.strip_prefix(['-', '+']) {
        Some(rest) => (text.starts_with('-'), rest.to_string()),
        None => (false, text),
    }
}

/// Up to 38 digits. Python has no limit, but no plan needs more.
fn int(text: &str) -> Option<i128> {
    let (minus, text) = signed(text);
    let value = if text == "0" {
        0
    } else if let Some(digits) = text.strip_prefix("0b") {
        i128::from_str_radix(digits, 2).ok()?
    } else if let Some(digits) = text.strip_prefix("0x") {
        i128::from_str_radix(digits, 16).ok()?
    } else if text.starts_with('0') {
        i128::from_str_radix(&text, 8).ok()?
    } else {
        let mut total: i128 = 0;
        for part in text.split(':') {
            total = total.checked_mul(60)?.checked_add(part.parse().ok()?)?;
        }
        total
    };
    // Leaves room to count on from the largest number.
    (value.unsigned_abs() < 10u128.pow(38)).then(|| if minus { -value } else { value })
}

fn float(text: &str) -> Option<f64> {
    let (minus, text) = signed(text);
    let value = match text.as_str() {
        ".inf" => f64::INFINITY,
        ".nan" => f64::NAN,
        _ => {
            // From the seconds up, as PyYAML adds them, so rounding is the same.
            let (mut total, mut base) = (0.0, 1.0);
            for part in text.rsplit(':') {
                total += part.parse::<f64>().ok()? * base;
                base *= 60.0;
            }
            total
        }
    };
    Some(if minus { -value } else { value })
}

/// Return what Python's repr() prints for a date, or for a date and time.
fn date(text: &str) -> Option<String> {
    static RULE: OnceLock<Regex> = OnceLock::new();
    let rule = RULE.get_or_init(|| {
        Regex::new(concat!(
            r"^([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})",
            r"(?:(?:[Tt]|[ \t]+)([0-9]{1,2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]*))?",
            r"(?:[ \t]*(?:(Z)|([-+])([0-9]{1,2})(?::([0-9]{2}))?))?)?$"
        ))
        .unwrap()
    });
    let found = rule.captures(text)?;
    let number =
        |at: usize| found.get(at).map_or(Some(0), |part| part.as_str().parse::<i64>().ok());
    let (year, month, day) = (number(1)?, number(2)?, number(3)?);
    if !real_date(year, month, day) {
        return None;
    }
    if found.get(4).is_none() {
        return Some(format!("datetime.date({year}, {month}, {day})"));
    }
    let (hour, minute, second) = (number(4)?, number(5)?, number(6)?);
    if hour > 23 || minute > 59 || second > 59 {
        return None;
    }
    let fraction = found.get(7).map_or("", |part| part.as_str());
    let micro: i64 = format!("{fraction:0<6}")[..6].parse().ok()?;
    let mut parts = vec![year, month, day, hour, minute];
    if second > 0 || micro > 0 {
        parts.push(second);
    }
    if micro > 0 {
        parts.push(micro);
    }
    let mut parts: Vec<String> = parts.iter().map(i64::to_string).collect();
    let offset = number(10)? * 3600 + number(11)? * 60;
    if offset >= 86400 {
        return None;
    }
    if found.get(8).is_some() || (found.get(9).is_some() && offset == 0) {
        parts.push("tzinfo=datetime.timezone.utc".into());
    } else if let Some(sign) = found.get(9) {
        let delta = match sign.as_str() {
            "-" => format!("days=-1, seconds={}", 86400 - offset),
            _ => format!("seconds={offset}"),
        };
        parts.push(format!("tzinfo=datetime.timezone(datetime.timedelta({delta}))"));
    }
    Some(format!("datetime.datetime({})", parts.join(", ")))
}

pub fn real_date(year: i64, month: i64, day: i64) -> bool {
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let days = match month {
        2 => 28 + leap as i64,
        4 | 6 | 9 | 11 => 30,
        1..=12 => 31,
        _ => return false,
    };
    (1..=9999).contains(&year) && (1..=days).contains(&day)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    fn text(value: &str) -> V {
        V::Str(value.into())
    }

    fn refused(yaml: &str) -> Problem {
        load(yaml).expect_err(yaml)
    }

    #[test]
    fn values_follow_the_older_yaml_rules() {
        let cases = [
            ("5:10", V::Int(310)),
            ("1:02:03", V::Int(3723)),
            ("010", V::Int(8)),
            ("08", text("08")),
            ("0x1F", V::Int(31)),
            ("0b11", V::Int(3)),
            ("1_000", V::Int(1000)),
            ("-5", V::Int(-5)),
            ("99999999999999999999", V::Int(99_999_999_999_999_999_999)),
            ("1.5", V::Float(1.5)),
            (".5", V::Float(0.5)),
            ("1.", V::Float(1.0)),
            ("1:30.5", V::Float(90.5)),
            ("-.inf", V::Float(f64::NEG_INFINITY)),
            ("0.00000000000000000000000000000000000000000000001", V::Float(1e-47)),
            ("1e5", text("1e5")),
            ("'5:10'", text("5:10")),
            ("yes", V::Bool(true)),
            ("Off", V::Bool(false)),
            ("~", V::Null),
            ("", V::Null),
            ("!!str 5", text("5")),
            ("!!int '5'", V::Int(5)),
            ("! 5", V::Int(5)),
            ("! '5'", V::Int(5)),
            ("8 reps at an easy effort", text("8 reps at an easy effort")),
        ];
        for (yaml, value) in cases {
            assert_eq!(*load(yaml).unwrap(), value, "{yaml}");
        }
    }

    #[test]
    fn dates_are_not_text() {
        let cases = [
            ("2026-01-05", "datetime.date(2026, 1, 5)"),
            ("2026-01-05 10:00:00", "datetime.datetime(2026, 1, 5, 10, 0)"),
            ("2026-1-5T10:00:09.5", "datetime.datetime(2026, 1, 5, 10, 0, 9, 500000)"),
            (
                "2026-01-05 10:00:00Z",
                "datetime.datetime(2026, 1, 5, 10, 0, tzinfo=datetime.timezone.utc)",
            ),
            (
                "2026-01-05 10:00:00 -05:30",
                "datetime.datetime(2026, 1, 5, 10, 0, tzinfo=datetime.timezone(\
                 datetime.timedelta(days=-1, seconds=66600)))",
            ),
        ];
        for (yaml, printed) in cases {
            assert_eq!(*load(yaml).unwrap(), V::Date(printed.into()), "{yaml}");
        }
        for yaml in ["2026-02-30", "2026-01-05 24:00:00", "2026-01-05 10:00:00 +24:00"] {
            assert_eq!(refused(yaml).code, "invalid_yaml", "{yaml}");
        }
    }

    #[test]
    fn line_endings_and_byte_order_marks_do_not_matter() {
        let plain = "a: 1\nb: |\n  one\n\n  two\nc: \"x\n  y\"\n";
        let value = load(plain).unwrap();
        assert_eq!(value.get("b").unwrap().str(), "one\n\ntwo\n");
        assert_eq!(load(&plain.replace('\n', "\r\n")).unwrap(), value);
        assert_eq!(load(&format!("\u{feff}{plain}")).unwrap(), value);
    }

    #[test]
    fn mistakes_python_refuses_are_refused_with_a_place() {
        let cases = [
            ("a:\t1", 1, 3),
            ("a: 1\n\tb: 2\n", 2, 1),
            ("a: 1\nc:\n\tb: 2\n", 3, 1),
            ("a: 1\t# note", 1, 5),
            ("a: b\tc", 1, 5),
            ("a: 'b'\t# note", 1, 7),
            ("a: |\t\n  b", 1, 5),
            ("- &x 1\n- &x 2", 2, 3),
            (": 1", 1, 1),
            ("{value: 20,", 2, 1),
            ("a: {value: 20", 2, 1),
            ("{unit: >in}", 1, 8),
            ("{unit: |in}", 1, 8),
            ("a: @x", 1, 4),
            ("a: `x", 1, 4),
            ("a: %x", 1, 4),
            ("[what?]", 1, 6),
            ("a: *nope", 1, 4),
            ("a: &b.c 1", 1, 6),
            ("a: &b: x", 1, 6),
            ("[&a? 1]", 1, 4),
            ("a: &b: \"x\"\nc: 1\nd: 2", 1, 6),
            ("a: 1\nb: 2026-02-30", 2, 4),
            ("a: 1\nb: \u{7}", 2, 4),
            ("a: 1\n---\nb: 1", 2, 1),
            ("a: !x 5", 1, 4),
            ("{a: !{b: 1}}", 1, 6),
            ("a:\n  <<: 5", 2, 7),
            ("? [a]\n: 1", 1, 3),
            ("a: 'open", 1, 4),
            ("a: 1 # x\u{2028}y", 1, 9),
            ("a: 'x\u{85}y'", 1, 6),
            ("a: 1\n\u{feff}b: 2", 2, 1),
            ("{a\n: 1}", 1, 2),
            ("{'a' # note\n: 1}", 1, 2),
            ("{a\n b: 1}", 1, 2),
            ("{\"a\n b\": 1}", 1, 2),
        ];
        for (yaml, line, column) in cases {
            let problem = refused(yaml);
            assert_eq!((problem.code, problem.path.as_str()), ("invalid_yaml", "$"), "{yaml}");
            let place = format!("(line {line}, column {column})");
            assert!(problem.message.ends_with(&place), "{yaml:?}: {}", problem.message);
        }
    }

    #[test]
    fn tabs_are_fine_inside_text_and_comments() {
        for yaml in [
            "a: 1 # one\ttwo",
            "#\tnote\na: 1",
            "a: 'one\ttwo' # it's\there",
            "a: \"say \\\"hi\\\"\tnow\"",
            "a: 'it''s\there'",
            "a: |\n  one\ttwo\n",
            "a: &x !!str 'b\tc' # note\nb: *x",
        ] {
            assert!(load(yaml).is_ok(), "{yaml:?}");
        }
    }

    #[test]
    fn a_key_marked_with_a_question_mark_may_span_lines() {
        for yaml in ["? a\n: 1", "{? a\n : 1}", "{a\n}"] {
            assert!(load(yaml).unwrap().get("a").is_some(), "{yaml}");
        }
        assert!(load("? \"a\n  b\"\n: 1").unwrap().get("a b").is_some());
    }

    #[test]
    fn places_outside_the_text_do_not_panic() {
        // The parser reports positions past the end for some directives.
        assert_eq!(refused("\"%\u{a0}\n--- .2").code, "invalid_yaml");
        for yaml in
            ["%\u{a0}\n--- .2", "%\u{a0}\u{a0}é\n--- 'x'", "%é\n--- |\n  x", "%.5🏃\t`\n\"=\"#\n"]
        {
            let _ = load(yaml);
        }
    }

    #[test]
    fn hundreds_of_comments_may_touch_brackets() {
        let rows: String =
            (0..400).map(|n| format!("- {{value: {n}, unit: m}}#row {n}\n")).collect();
        assert_eq!(load(&rows).unwrap().list().len(), 400);
    }

    #[test]
    fn an_alias_can_be_a_key() {
        for yaml in ["*k : 1\nb: 2", "a: 1\n*k : 2", "a: x\n*k : y\nb: z", "{a: 1, *k : 2}"] {
            let yaml = format!("- &k name\n- {}", yaml.replace('\n', "\n  "));
            assert!(load(&yaml).unwrap().list()[1].get("name").is_some(), "{yaml}");
        }
        assert_eq!(refused("- &k name\n- {*k\n  : 1}").code, "invalid_yaml");
    }

    #[test]
    fn a_comment_may_touch_a_bracket_or_quote() {
        let value = load("a: [1, 2]#one\nb: 'é'#two\nc: [3,#three\n  4]\nd: x#y").unwrap();
        assert_eq!(value.repr(), "{'a': [1, 2], 'b': 'é', 'c': [3, 4], 'd': 'x#y'}");
        for yaml in ["a: |#c\n  x", "a: &b#c 1", "a: ]#c"] {
            assert_eq!(refused(yaml).code, "invalid_yaml", "{yaml}");
        }
    }

    #[test]
    fn merged_keys_give_way_to_local_ones() {
        let both = load("a: &a {x: 1, y: 1}\nb: &b {y: 2, z: 2}\nc: {<<: [*a, *b], z: 3}").unwrap();
        let merged = both.get("c").unwrap();
        let numbers = ["x", "y", "z"].map(|key| merged.get(key).unwrap().int());
        assert_eq!(numbers, [1, 1, 3]);
    }

    #[test]
    fn a_repeated_key_keeps_its_place_and_its_last_value() {
        let value = load("a: 1\nb: 2\na: 3\n1: x\ntrue: y").unwrap();
        assert_eq!(value.repr(), "{'a': 3, 'b': 2, 1: 'y'}");
    }

    #[test]
    fn deep_plans_are_refused() {
        let nested = |n: usize| "[".repeat(n) + &"]".repeat(n);
        assert!(load(&nested(100)).is_ok());
        let deep = Problem::new("too_deep", "$", "The plan is nested too deeply.");
        assert_eq!(refused(&nested(101)), deep);
        assert_eq!(refused(&nested(100_000)), deep);
        // Aliases can nest without any nesting in the text.
        let chain: String =
            (1..500).map(|n| format!("- &a{n} [*a{}]\n", n - 1)).collect::<Vec<_>>().concat();
        assert_eq!(refused(&format!("- &a0 []\n{chain}")), deep);
    }

    #[test]
    fn aliases_cannot_multiply_without_limit() {
        let mut yaml = String::from("a0: &a0 [1, 1, 1, 1, 1, 1, 1, 1, 1, 1]\n");
        for n in 1..9 {
            let row = vec![format!("*a{}", n - 1); 10].join(", ");
            yaml += &format!("a{n}: &a{n} [{row}]\n");
        }
        let start = Instant::now();
        assert_eq!(refused(&yaml), Problem::new("too_large", "$", "The plan is too large."));
        assert!(start.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn aliases_to_long_text_count_by_its_length() {
        let yaml = format!("- &a {}\n{}", "x".repeat(100_000), "- *a\n".repeat(2_000));
        assert!(load(&yaml).is_err_and(|problem| problem.code == "too_large"));
        assert!(load(&format!("- &a {}\n- *a", "x".repeat(100_000))).is_ok());
    }

    #[test]
    fn an_alias_to_itself_is_kept_for_the_plan_check() {
        assert_eq!(load("&a [*a]").unwrap().repr(), "[...]");
        assert_eq!(refused("&a {<<: *a}").code, "invalid_yaml");
    }
}

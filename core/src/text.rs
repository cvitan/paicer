//! Units, and the short texts that describe steps and exercises.
use crate::checks::rows;
use crate::exercises;
use crate::value::{exponent, float, V};

const METERS: [(&str, f64); 4] = [("m", 1.0), ("km", 1000.0), ("mi", 1609.344), ("yd", 0.9144)];
const SECONDS: [(&str, f64); 3] = [("s", 1.0), ("min", 60.0), ("h", 3600.0)];
const KILOGRAMS: [(&str, f64); 2] = [("kg", 1.0), ("lb", 0.45359237)];
const SPEED: [(&str, f64); 3] =
    [("m_per_s", 1.0), ("km_per_h", 1000.0 / 3600.0), ("mi_per_h", 1609.344 / 3600.0)];
/// Metres covered in the seconds a pace counts.
const PACE: [(&str, f64); 2] = [("sec_per_km", 1000.0), ("sec_per_mi", 1609.344)];

fn factor(units: &[(&str, f64)], name: &str) -> Option<f64> {
    units.iter().find(|(unit, _)| *unit == name).map(|(_, factor)| *factor)
}

/// Convert a distance, time, weight or speed, or a pace to `m_per_s`.
/// None when the units do not belong together or a pace is zero.
pub fn convert(value: f64, from: &str, to: &str) -> Option<f64> {
    if let ("m_per_s", Some(meters)) = (to, factor(&PACE, from)) {
        return (value != 0.0).then(|| meters / value);
    }
    [&METERS[..], &SECONDS, &KILOGRAMS, &SPEED]
        .iter()
        .find_map(|units| Some(value * factor(units, from)? / factor(units, to)?))
}

/// Python's `f"{value:g}"`: six digits, without trailing zeros.
fn short(value: f64) -> String {
    let text = format!("{value:.5e}");
    let (digits, power) = text.split_once('e').unwrap();
    let power: i32 = power.parse().unwrap();
    let trim = |text: &str| match text.contains('.') {
        true => text.trim_end_matches('0').trim_end_matches('.').to_string(),
        false => text.to_string(),
    };
    if (-4..6).contains(&power) {
        trim(&format!("{value:.*}", (5 - power) as usize))
    } else {
        exponent(&trim(digits), power)
    }
}

/// A number without a trailing .0.
fn number(value: &V) -> String {
    match value {
        V::Int(n) if n.unsigned_abs() >= 1_000_000 => n.to_string(),
        V::Float(f) if f.abs() >= 1e6 => float(*f),
        _ => short(value.number().unwrap_or_default()),
    }
}

/// `5 km`, `45s` or `1:30`
fn measure(measure: &V) -> String {
    let Some(value) = measure.get("value") else { return String::new() };
    let unit = measure.get("unit").map_or("", |unit| unit.str());
    if unit != "s" {
        return format!("{} {unit}", number(value));
    }
    let seconds = match **value {
        V::Float(f) => f as i128,
        _ => value.int(),
    };
    if seconds < 60 {
        return format!("{}s", number(value));
    }
    format!("{}:{:02}", seconds / 60, seconds % 60)
}

/// `RPE 7` or `RPE 7-8`
pub fn effort(rpe: &V) -> String {
    match (rpe.get("min"), rpe.get("max")) {
        (Some(min), Some(max)) => format!("RPE {}-{}", number(min), number(max)),
        _ => format!("RPE {}", number(rpe)),
    }
}

/// `km 16` or `mile 10`, for "until km 16".
pub fn marker(distance: &V) -> String {
    let unit = match distance.get("unit").map_or("", |unit| unit.str()) {
        "mi" => "mile",
        "m" => "meter",
        "yd" => "yard",
        other => other,
    };
    format!("{unit} {}", distance.get("value").map_or(String::new(), |value| number(value)))
}

/// `8 reps @ RPE 7` or `5 reps @ 135 lb, RPE 8`.
/// The athlete's own description replaces it.
pub fn cue(exercise: &V) -> String {
    if let Some(text) = exercise.get("description") {
        return text.str().into();
    }
    let amount = if let Some(reps) = exercise.get("reps") {
        format!("{} rep{}", reps.int(), if reps.int() == 1 { "" } else { "s" })
    } else if exercise.get("manual").is_some() {
        "Until done".into()
    } else {
        let size = exercise.get("duration").or(exercise.get("distance"));
        size.map_or(String::new(), |size| measure(size))
    };
    let load = exercise.get("load").map(|load| measure(load));
    let effort = exercise.get("rpe").map(|rpe| effort(rpe));
    let effort: Vec<String> = load.into_iter().chain(effort).collect();
    if effort.is_empty() {
        amount
    } else {
        format!("{amount} @ {}", effort.join(", "))
    }
}

pub fn exercise_name(exercise: &V) -> &'static str {
    exercises::name(exercise.get("exercise").map_or("", |id| id.str()))
}

pub fn sport(kind: &str) -> &'static str {
    match kind {
        "run" => "Run",
        "track" => "Track",
        "bike" => "Bike",
        "swim" => "Swim",
        "strength" => "Strength",
        "multisport" => "Brick",
        _ => "Race",
    }
}

pub enum Line {
    One(String),
    Repeat(i128, Vec<Line>),
}

/// The lines that spell out a swim or strength workout. Other sports have
/// none, because their description says it all. Rest is left to the watch.
pub fn lines(workout: &V) -> Vec<Line> {
    match workout.get("type").map_or("", |kind| kind.str()) {
        "strength" => strength_lines(workout),
        "swim" => swim_lines(workout),
        _ => vec![],
    }
}

fn swim_lines(parent: &V) -> Vec<Line> {
    let mut out = vec![];
    for step in rows(parent, "steps") {
        if let Some(count) = step.get("repeat") {
            let nested = swim_lines(step);
            if !nested.is_empty() {
                out.push(Line::Repeat(count.int(), nested));
            }
        } else if step.get("type").is_some_and(|kind| kind.str() != "rest") {
            let size = step.get("distance").or(step.get("duration"));
            let text = step.get("description").map(|text| text.str().to_string());
            out.extend(text.or(size.map(|size| measure(size))).map(Line::One));
        }
    }
    out
}

fn strength_lines(workout: &V) -> Vec<Line> {
    let mut out = vec![];
    for block in rows(workout, "exercises") {
        let group = match block.get("superset") {
            Some(_) => rows(block, "superset"),
            None => vec![block],
        };
        let labels =
            group.iter().map(|e| Line::One(format!("{} — {}", exercise_name(e), cue(e)))).collect();
        match block.get("sets").map_or(1, |sets| sets.int()) {
            1 => out.extend(labels),
            sets => out.push(Line::Repeat(sets, labels)),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers_drop_what_python_drops() {
        for (value, text) in [
            (5.0, "5"),
            (0.25, "0.25"),
            (62.5, "62.5"),
            (100.0, "100"),
            (123456.7, "123457"),
            (999999.9, "1e+06"),
            (0.0001, "0.0001"),
            (0.00001, "1e-05"),
            (0.000012345678, "1.23457e-05"),
            (1234567.25, "1234567.25"),
            (1e20, "1e+20"),
        ] {
            assert_eq!(number(&V::Float(value)), text);
        }
        assert_eq!(number(&V::Int(100_000)), "100000");
        assert_eq!(number(&V::Int(12_345_678)), "12345678");
    }

    #[test]
    fn seconds_become_minutes_from_sixty() {
        let seconds = |value| {
            let row = |key: &str, value| (V::Str(key.into()).into(), std::rc::Rc::new(value));
            measure(&V::Map(vec![row("value", value), row("unit", V::Str("s".into()))]))
        };
        assert_eq!(seconds(V::Int(90)), "1:30");
        assert_eq!(seconds(V::Int(3725)), "62:05");
        assert_eq!(seconds(V::Float(59.5)), "59.5s");
        assert_eq!(seconds(V::Float(60.9)), "1:00");
    }
}

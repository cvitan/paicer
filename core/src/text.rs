//! Units, and the short texts that describe steps and exercises.
use crate::checks::{exercises_in, rows};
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
pub fn measure(measure: &V) -> String {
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

pub fn capital(text: &str) -> String {
    let mut letters = text.chars();
    letters.next().map_or(String::new(), |first| first.to_uppercase().chain(letters).collect())
}

/// `heart rate zone 2`, `5:10–5:40 per km` or `180–200 W`
pub fn target(target: &V) -> String {
    let field = |key: &str| target.get(key).map(|value| &**value);
    if let Some(zone) = field("zone") {
        return format!("heart rate zone {}", number(zone));
    }
    let unit = field("unit").map_or("", |unit| unit.str());
    let pace = unit.starts_with("sec_per_");
    let end = |key: &str| match field(key) {
        Some(value) if pace => {
            let seconds = value.number().unwrap_or_default().round() as i128;
            format!("{}:{:02}", seconds / 60, seconds % 60)
        }
        Some(value) => number(value),
        None => String::new(),
    };
    let (min, max) = (end("min"), end("max"));
    let range = if min == max { min } else { format!("{min}–{max}") };
    let unit = match unit {
        "sec_per_km" => "per km",
        "sec_per_mi" => "per mi",
        "km_per_h" => "km/h",
        "mi_per_h" => "mph",
        "m_per_s" => "m/s",
        other => other,
    };
    format!("{range} {unit}")
}

/// The athlete's own description, or how long the step is.
fn describe(step: &V) -> String {
    if let Some(text) = step.get("description") {
        return text.str().into();
    }
    let size = step.get("duration").or(step.get("distance"));
    size.map_or("Until done".into(), |size| measure(size))
}

/// The ways people write each unit, besides a plural "s".
const SPELLINGS: [(&str, &[&str]); 7] = [
    ("s", &["s", "sec", "second"]),
    ("min", &["min", "minute"]),
    ("h", &["h", "hr", "hour"]),
    ("m", &["m", "meter", "metre"]),
    ("km", &["km", "k", "kilometer", "kilometre"]),
    ("mi", &["mi", "mile"]),
    ("yd", &["yd", "yard"]),
];

/// How long a step is, when its own description leaves that out.
fn missing_size(step: &V) -> Option<String> {
    let text = step.get("description")?.str().to_lowercase();
    let size = step.get("duration").or(step.get("distance"))?;
    let (value, unit) = (size.get("value")?.number()?, size.get("unit")?.str());
    // "5 min" or "100 yds", but not the end of "15 min", nor the start of "5 mind" or "5 km/h".
    let says = |size: &str| {
        text.match_indices(size).any(|(start, _)| {
            let after = &text[start + size.len()..];
            let after = after.strip_prefix('s').unwrap_or(after);
            !text[..start].ends_with(|c: char| c.is_ascii_digit() || c == '.')
                && !after.starts_with(|c: char| c.is_alphanumeric() || c == '/')
        })
    };
    // The description may use another unit: "90 min" for 1.5 h.
    let written = SPELLINGS.iter().any(|(other, names)| {
        let Some(value) = convert(value, unit, other).map(short) else { return false };
        names
            .iter()
            .any(|name| [" ", "", "-"].iter().any(|gap| says(&format!("{value}{gap}{name}"))))
    });
    let size = measure(size);
    (!written && !says(&size)).then_some(size)
}

fn is_work(step: &V) -> bool {
    step.get("type").is_some_and(|kind| kind.str() == "work")
}

/// What a step is: `Warm-up`, or `15 min` for the work itself.
pub fn step_label(step: &V) -> String {
    match step.get("type").map_or("", |kind| kind.str()) {
        "warmup" => "Warm-up".into(),
        "recovery" => "Recovery".into(),
        "rest" => "Rest".into(),
        "cooldown" => "Cool-down".into(),
        _ => describe(step),
    }
}

/// Whether a text names an effort, such as "@ RPE 7". "Sharpen" holds the same letters.
fn gives_effort(text: &str) -> bool {
    let text = text.to_lowercase();
    text.match_indices("rpe").any(|(start, word)| {
        let after = text[start + word.len()..].trim_start_matches([' ', ':', '~']);
        !text[..start].ends_with(char::is_alphanumeric)
            && after.starts_with(|c: char| c.is_ascii_digit())
    })
}

/// What the label leaves out, such as `2 km · heart rate zone 2`. May be empty.
pub fn step_text(step: &V) -> String {
    let note = (!is_work(step)).then(|| describe(step));
    let aim = step.get("target").map(|aim| target(aim));
    let says_effort = step.get("description").is_some_and(|text| gives_effort(text.str()));
    let effort = step.get("rpe").filter(|_| !says_effort).map(|rpe| effort(rpe));
    let parts: Vec<String> =
        missing_size(step).into_iter().chain(note).chain(aim).chain(effort).collect();
    capital(&parts.join(" · "))
}

fn first_work(parent: &V) -> Option<&V> {
    rows(parent, "steps").into_iter().find_map(|step| match step.get("repeat") {
        Some(_) => first_work(step),
        None => is_work(step).then_some(&**step),
    })
}

/// A line of Markdown without the start of a quote, heading or list item.
fn without_marker(line: &str) -> &str {
    let Some((marker, text)) = line.split_once(char::is_whitespace) else { return line };
    if marker == ">" {
        return without_marker(text.trim_start());
    }
    let number = marker.strip_suffix(['.', ')']).unwrap_or_default();
    let is_marker = matches!(marker, "-" | "*" | "+")
        || (marker.len() <= 6 && marker.chars().all(|c| c == '#'))
        || (!number.is_empty() && number.chars().all(|c| c.is_ascii_digit()));
    if is_marker {
        text.trim_start()
    } else {
        line
    }
}

/// One short line that says what a workout is about.
pub fn summary(workout: &V) -> String {
    key_fact(workout).unwrap_or_else(|| {
        let text = workout.get("description").map_or("", |text| text.str());
        let is_rule = |line: &str| {
            let marks = line.chars().filter(|c| !c.is_whitespace());
            line.starts_with("```")
                || (marks.clone().count() >= 3 && marks.clone().all(|c| "-*_".contains(c)))
        };
        let mut lines = text.lines().map(str::trim).filter(|line| !line.is_empty());
        without_marker(lines.find(|line| !is_rule(line)).unwrap_or_default()).to_string()
    })
}

/// What matters most in a workout, such as its pace. None when only the
/// description says what it is about.
pub fn key_fact(workout: &V) -> Option<String> {
    match workout.get("type").map_or("", |kind| kind.str()) {
        "strength" => {
            return match exercise_names(workout).len() {
                0 => None,
                1 => Some("1 exercise".into()),
                count => Some(format!("{count} exercises")),
            };
        }
        "multisport" => {
            let legs = rows(workout, "legs");
            let sports =
                legs.iter().filter_map(|leg| leg.get("sport")).map(|kind| sport(kind.str()));
            let sports: Vec<&str> = sports.collect();
            return (!sports.is_empty()).then(|| sports.join(" + "));
        }
        _ => {}
    }
    if let Some(rule) = workout.get("race_strategy").and_then(|strategy| strategy.get("one_liner"))
    {
        return Some(rule.str().into());
    }
    let step = first_work(workout)?;
    let aim = step.get("target").map(|aim| target(aim));
    aim.or(step.get("rpe").map(|rpe| effort(rpe))).map(|aim| capital(&aim))
}

/// The names of a workout's exercises, each once.
pub fn exercise_names(workout: &V) -> Vec<&'static str> {
    let mut names = vec![];
    for (exercise, _) in exercises_in(workout) {
        let name = exercise_name(exercise);
        if !names.contains(&name) {
            names.push(name);
        }
    }
    names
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

    fn yaml(text: &str) -> std::rc::Rc<V> {
        crate::yaml::load(text).unwrap_or_else(|_| panic!("{text}"))
    }

    #[test]
    fn steps_have_a_label_and_a_text() {
        for (step, label, text) in [
            (
                "{type: work, distance: {value: 9, unit: km}, target: {type: hr_zone, zone: 2}}",
                "9 km",
                "Heart rate zone 2",
            ),
            (
                "{type: work, duration: {value: 15, unit: min}, target: {type: pace, min: 310, max: 340, unit: sec_per_km}}",
                "15 min",
                "5:10–5:40 per km",
            ),
            (
                "{type: work, distance: {value: 1, unit: mi}, target: {type: pace, min: 480, max: 480, unit: sec_per_mi}}",
                "1 mi",
                "8:00 per mi",
            ),
            (
                "{type: work, distance: {value: 1, unit: km}, target: {type: pace, min: 299.6, max: 300.4, unit: sec_per_km}}",
                "1 km",
                "5:00 per km",
            ),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: power, min: 180, max: 200, unit: W}, rpe: 7}",
                "3 min",
                "180–200 W · RPE 7",
            ),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 30, max: 32.5, unit: km_per_h}}",
                "3 min",
                "30–32.5 km/h",
            ),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 20, max: 20.0, unit: mi_per_h}}",
                "3 min",
                "20 mph",
            ),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: speed, min: 3, max: 4, unit: m_per_s}}",
                "3 min",
                "3–4 m/s",
            ),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: cadence, min: 85, max: 95, unit: rpm}}",
                "3 min",
                "85–95 rpm",
            ),
            (
                "{type: work, distance: {value: 400, unit: m}, description: 400m fast @ RPE 8-9, rpe: 8}",
                "400m fast @ RPE 8-9",
                "",
            ),
            (
                "{type: warmup, distance: {value: 2, unit: km}, target: {type: hr_zone, zone: 2}}",
                "Warm-up",
                "2 km · heart rate zone 2",
            ),
            (
                "{type: cooldown, distance: {value: 1, unit: km}, description: easy jog}",
                "Cool-down",
                "1 km · easy jog",
            ),
            ("{type: warmup, duration: {value: 5, unit: min}, description: Walk 5 min}", "Warm-up", "Walk 5 min"),
            ("{type: warmup, duration: {value: 5, unit: min}, description: walk 15 min}", "Warm-up", "5 min · walk 15 min"),
            ("{type: warmup, distance: {value: 5, unit: m}, description: walk 5 min}", "Warm-up", "5 m · walk 5 min"),
            ("{type: warmup, distance: {value: 100, unit: yd}, description: 100 yds easy}", "Warm-up", "100 yds easy"),
            ("{type: recovery, duration: {value: 90, unit: s}, description: 90 s jog}", "Recovery", "90 s jog"),
            ("{type: recovery, duration: {value: 90, unit: s}, description: easy jog}", "Recovery", "1:30 · easy jog"),
            ("{type: work, duration: {value: 1, unit: min}, rpe: 4, description: Run easy}", "Run easy", "1 min · RPE 4"),
            ("{type: work, duration: {value: 1, unit: min}, rpe: 4, description: 1 min at rpe 4}", "1 min at rpe 4", ""),
            ("{type: recovery, duration: {value: 2, unit: min}, rpe: 2, description: Walk 2 min}", "Recovery", "Walk 2 min · RPE 2"),
            ("{type: warmup, duration: {value: 300, unit: s}, description: Walk 5 min}", "Warm-up", "Walk 5 min"),
            ("{type: work, duration: {value: 1.5, unit: h}, description: Long run 90 min}", "Long run 90 min", ""),
            ("{type: warmup, distance: {value: 100, unit: yd}, description: 100 yards easy}", "Warm-up", "100 yards easy"),
            ("{type: warmup, distance: {value: 1000, unit: m}, description: 1 kilometre easy}", "Warm-up", "1 kilometre easy"),
            ("{type: warmup, duration: {value: 5, unit: min}, description: a 5-minute walk}", "Warm-up", "A 5-minute walk"),
            ("{type: warmup, duration: {value: 5, unit: min}, description: 5 km/h walk}", "Warm-up", "5 min · 5 km/h walk"),
            ("{type: work, duration: {value: 1, unit: min}, rpe: 8, description: Sharpening strides}", "Sharpening strides", "1 min · RPE 8"),
            ("{type: work, duration: {value: 1, unit: min}, rpe: 8, description: Know your RPE}", "Know your RPE", "1 min · RPE 8"),
            ("{type: work, duration: {value: 1, unit: min}, rpe: 8, description: '1 min @RPE: 8'}", "1 min @RPE: 8", ""),
            ("{type: rest, manual: true, description: until ready}", "Rest", "Until ready"),
            (
                "{type: work, duration: {value: 3, unit: min}, target: {type: cadence, min: 85, max: 95, unit: rpm}, description: Spin}",
                "Spin",
                "3 min · 85–95 rpm",
            ),
            ("{type: recovery, duration: {value: 90, unit: s}}", "Recovery", "1:30"),
            ("{type: rest, manual: true}", "Rest", "Until done"),
            ("{type: work, manual: true}", "Until done", ""),
        ] {
            let step = yaml(step);
            assert_eq!((step_label(&step).as_str(), step_text(&step).as_str()), (label, text));
        }
    }

    #[test]
    fn workouts_have_a_summary() {
        let squat = "{exercise: barbell_back_squat, sets: 3, reps: 8}";
        let press = "{exercise: barbell_bench_press, reps: 5}";
        let paced = "target: {type: pace, min: 310, max: 340, unit: sec_per_km}";
        for (workout, want) in [
            (format!("{{type: strength, exercises: [{squat}, {squat}]}}"), "1 exercise"),
            (
                format!("{{type: strength, exercises: [{squat}, {{sets: 2, superset: [{press}, {squat}]}}]}}"),
                "2 exercises",
            ),
            (
                "{type: multisport, legs: [{sport: bike, steps: []}, {sport: run, steps: []}]}".into(),
                "Bike + Run",
            ),
            (
                "{type: race, description: D, race_strategy: {hr_cap: 165, one_liner: Hold back}}".into(),
                "Hold back",
            ),
            (
                format!("{{type: run, description: D, steps: [{{type: warmup, rpe: 2}}, {{repeat: 2, steps: [{{type: rest}}, {{type: work, rpe: 7, {paced}}}]}}, {{type: work, rpe: 9}}]}}"),
                "5:10–5:40 per km",
            ),
            (
                "{type: run, description: D, steps: [{type: work, target: {type: hr_zone, zone: 2}}]}".into(),
                "Heart rate zone 2",
            ),
            (
                "{type: run, description: D, steps: [{type: work, description: Fast, rpe: {min: 7, max: 8}}]}".into(),
                "RPE 7-8",
            ),
            (
                "{type: run, description: \"\\n Easy run. \\nThen rest.\", steps: [{type: work}, {type: work, rpe: 9}]}".into(),
                "Easy run.",
            ),
            ("{type: swim, description: Just swim}".into(), "Just swim"),
            ("{type: run, description: \"## Tempo\\nHold it\"}".into(), "Tempo"),
            ("{type: run, description: \"- Easy 30 min\\n- strides\"}".into(), "Easy 30 min"),
            ("{type: run, description: \"1. Easy first\"}".into(), "Easy first"),
            ("{type: run, description: \"---\\n\\n**Key:** easy\"}".into(), "**Key:** easy"),
            ("{type: run, description: \"5.5 km easy\"}".into(), "5.5 km easy"),
            ("{type: run, description: \"* * *\\nEasy run\"}".into(), "Easy run"),
            ("{type: run, description: \"- - -\\nEasy run\"}".into(), "Easy run"),
            ("{type: run, description: \"-\\tEasy 30\"}".into(), "Easy 30"),
            ("{type: run, description: \"> Key session: tempo\"}".into(), "Key session: tempo"),
            ("{type: run, description: \"> - Easy\"}".into(), "Easy"),
            ("{type: run, description: \"```\\ncode\\n```\"}".into(), "code"),
            ("{type: run, description: \">160 bpm at the end\"}".into(), ">160 bpm at the end"),
            ("{type: run, description: \"#1 goal: finish\"}".into(), "#1 goal: finish"),
            ("{type: run, description: \"- \"}".into(), "-"),
            ("{type: strength, description: Free lifting}".into(), "Free lifting"),
            ("{type: multisport, description: Both sports}".into(), "Both sports"),
        ] {
            assert_eq!(summary(&yaml(&workout)), want, "{workout}");
        }
    }

    #[test]
    fn a_key_fact_never_comes_from_the_description() {
        for (workout, want) in [
            ("{type: run, description: Easy, steps: [{type: work, rpe: 4}]}", Some("RPE 4")),
            (
                "{type: run, description: Easy, race_strategy: {one_liner: Hold back}}",
                Some("Hold back"),
            ),
            (
                "{type: multisport, description: Both, legs: [{sport: bike, steps: []}]}",
                Some("Bike"),
            ),
            ("{type: swim, description: 2 km, steps: [{type: work}]}", None),
            ("{type: strength, description: Free lifting}", None),
            ("{type: multisport, description: Both sports}", None),
        ] {
            assert_eq!(key_fact(&yaml(workout)).as_deref(), want, "{workout}");
        }
    }
}

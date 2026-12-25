//! Plans with their dates and texts worked out, and the `plan show` result.
use crate::checks::{rows, syncs};
use crate::dates::{phase_range, week_range, Day};
use crate::text::{
    cue, effort, exercise_name, exercise_names, key_fact, lines, marker, sport, step_label,
    step_text, summary, Line,
};
use crate::value::V;
use crate::Problem;
use std::rc::Rc;

type Rows = Vec<(Rc<V>, Rc<V>)>;

fn text(value: impl Into<String>) -> V {
    V::Str(value.into())
}

fn list(rows: impl IntoIterator<Item = V>) -> V {
    V::List(rows.into_iter().map(Rc::new).collect())
}

fn row(key: &str, value: impl Into<Rc<V>>) -> (Rc<V>, Rc<V>) {
    (text(key).into(), value.into())
}

fn computed(values: Vec<(&str, V)>) -> (Rc<V>, Rc<V>) {
    row("computed", V::Map(values.into_iter().map(|(key, value)| row(key, value)).collect()))
}

/// Copy a mapping, replacing some values by key and then adding `extra`.
fn copy(node: &V, extra: Rows, change: impl Fn(&str, &Rc<V>) -> Option<V>) -> V {
    let V::Map(rows) = node else { return V::Null };
    let changed = rows.iter().map(|(key, value)| {
        (key.clone(), change(key.str(), value).map_or_else(|| value.clone(), Rc::new))
    });
    V::Map(changed.chain(extra).collect())
}

fn each(node: &V, change: impl Fn(&Rc<V>) -> V) -> Option<V> {
    Some(list(node.list().iter().map(change)))
}

/// When the training weeks and slots of a valid plan fall.
struct Calendar<'a> {
    monday: Day,
    days: &'a [Rc<V>],
}

impl<'a> Calendar<'a> {
    fn new(data: &'a V) -> Result<Self, Problem> {
        let plan = data.get("plan").unwrap();
        let start = Day::read(plan.get("start_date").unwrap().str());
        let days = plan.get("training_days").unwrap().list();
        let last = rows(data, "phases").into_iter().flat_map(|phase| rows(phase, "weeks")).last();
        start
            .map(|start| Calendar { monday: start.next_monday(), days })
            .filter(|calendar| calendar.week(last.unwrap()).1.exists())
            .ok_or_else(|| {
                let message = "The plan runs past the year 9999. Use an earlier start date.";
                Problem::new("invalid_plan_value", "$.plan.start_date", message)
            })
    }

    /// The Monday and Sunday of a week. A valid plan numbers its weeks one by one.
    fn week(&self, week: &V) -> (Day, Day) {
        let start = self.monday.plus((week.get("week").unwrap().int() as i64 - 1) * 7);
        (start, start.plus(6))
    }

    fn slots(&self, phase: &'a V) -> &'a [Rc<V>] {
        phase.get("training_days").map_or(self.days, |days| days.list())
    }

    /// None when an optional workout sits in a slot the week does not have.
    fn day(&self, phase: &'a V, week: &V, workout: &V) -> Option<Day> {
        let slot = usize::try_from(workout.get("day").unwrap().int()).ok()?;
        let weekday = self.slots(phase).get(slot.checked_sub(1)?)?.int() as i64;
        Some(self.week(week).0.plus(weekday - 1))
    }
}

/// Whether every date of a valid plan exists.
pub fn fits(data: &V) -> Result<(), Problem> {
    Calendar::new(data).map(|_| ())
}

/// The whole plan with `computed` added wherever a value has to be worked out.
/// Private `x-` notes are left out: they may hold values JSON cannot.
pub fn open(data: &V) -> Result<V, Problem> {
    let calendar = Calendar::new(data)?;
    let V::Map(rows) = data else { unreachable!("a valid plan is a mapping") };
    let public = rows.iter().filter(|(key, _)| !key.str().starts_with("x-")).cloned();
    Ok(copy(&V::Map(public.collect()), vec![], |key, value| match key {
        "phases" => each(value, |phase| open_phase(&calendar, phase)),
        _ => None,
    }))
}

fn open_phase(calendar: &Calendar, phase: &V) -> V {
    let weeks = rows(phase, "weeks");
    let start = calendar.week(weeks[0]).0;
    let end = calendar.week(weeks[weeks.len() - 1]).1;
    let extra = computed(vec![("dates", text(phase_range(start, end)))]);
    copy(phase, vec![extra], |key, value| match key {
        "weeks" => each(value, |week| open_week(calendar, phase, week)),
        _ => None,
    })
}

fn open_week(calendar: &Calendar, phase: &V, week: &V) -> V {
    let (start, end) = calendar.week(week);
    let extra = computed(vec![
        ("start", text(start.iso())),
        ("end", text(end.iso())),
        ("dates", text(week_range(start, end))),
    ]);
    copy(week, vec![extra], |key, value| match key {
        "workouts" => {
            each(value, |workout| open_workout(workout, calendar.day(phase, week, workout)))
        }
        _ => None,
    })
}

fn open_workout(workout: &V, day: Option<Day>) -> V {
    let extra = computed(vec![
        ("date", day.map_or(V::Null, |day| text(day.iso()))),
        ("date_text", day.map_or(V::Null, |day| text(day.short()))),
        ("lines", list(lines(workout).into_iter().map(line))),
        ("exercise_names", list(exercise_names(workout).into_iter().map(text))),
        ("summary", text(summary(workout))),
        ("key_fact", key_fact(workout).map_or(V::Null, text)),
        ("sport", text(sport(workout.get("type").unwrap().str()))),
        ("garmin_sync", V::Bool(syncs(workout))),
    ]);
    copy(workout, vec![extra], |key, value| match key {
        "steps" => each(value, |step| open_step(step)),
        "legs" => each(value, |leg| {
            copy(leg, vec![], |key, value| match key {
                "steps" => each(value, |step| open_step(step)),
                _ => None,
            })
        }),
        "exercises" => each(value, |block| open_exercise(block)),
        "race_strategy" => {
            let release = marker(value.get("cap_release").unwrap());
            let extra = computed(vec![("cap_release", text(release))]);
            Some(copy(value, vec![extra], |_, _| None))
        }
        _ => None,
    })
}

fn line(line: Line) -> V {
    match line {
        Line::One(line) => text(line),
        Line::Repeat(count, nested) => {
            list([V::Int(count), list(nested.into_iter().map(self::line))])
        }
    }
}

fn open_step(step: &V) -> V {
    let mut texts = vec![];
    if step.get("repeat").is_none() {
        texts.push(("label", text(step_label(step))));
        texts.push(("text", text(step_text(step))));
    }
    texts.extend(step.get("rpe").map(|rpe| ("effort", text(effort(rpe)))));
    let extra = (!texts.is_empty()).then(|| computed(texts));
    copy(step, extra.into_iter().collect(), |key, value| match key {
        "steps" => each(value, |step| open_step(step)),
        _ => None,
    })
}

fn open_exercise(block: &V) -> V {
    if block.get("superset").is_some() {
        return copy(block, vec![], |key, value| match key {
            "superset" => each(value, |exercise| open_exercise(exercise)),
            _ => None,
        });
    }
    let extra = computed(vec![("name", text(exercise_name(block))), ("text", text(cue(block)))]);
    copy(block, vec![extra], |_, _| None)
}

/// Every session in a week, or in one of its slots, in plan order.
/// None when there are none.
pub fn show(data: &V, number: u64, slot: Option<u64>) -> Result<Option<V>, Problem> {
    let calendar = Calendar::new(data)?;
    let is = |row: &V, key: &str, number: u64| row.get(key).unwrap().int() == number as i128;
    let mut weeks = rows(data, "phases")
        .into_iter()
        .flat_map(|phase| rows(phase, "weeks").into_iter().map(move |week| (phase, week)));
    let Some((phase, week)) = weeks.find(|(_, week)| is(week, "week", number)) else {
        return Ok(None);
    };
    let workouts: Vec<V> = rows(week, "workouts")
        .into_iter()
        .filter(|workout| slot.is_none_or(|slot| is(workout, "day", slot)))
        .map(|workout| {
            let date = calendar.day(phase, week, workout);
            let mut extra = vec![row("date", date.map_or(V::Null, |day| text(day.iso())))];
            if workout.get("optional").is_none() {
                extra.push(row("optional", V::Bool(false)));
            }
            extra.push(row("garmin_sync", V::Bool(syncs(workout))));
            copy(workout, extra, |_, _| None)
        })
        .collect();
    if workouts.is_empty() {
        return Ok(None);
    }
    let plan = data.get("plan").unwrap();
    let field = |node: &V, key: &str| node.get(key).unwrap().clone();
    Ok(Some(V::Map(vec![
        row("plan", field(plan, "name")),
        row("units", field(plan, "units")),
        row("phase", field(phase, "phase")),
        row("phase_name", field(phase, "name")),
        row("week", field(week, "week")),
        row("description", field(week, "description")),
        row("training_days", V::List(calendar.slots(phase).to_vec())),
        row("workouts", list(workouts)),
    ])))
}

/// Write a value as JSON. Whole numbers keep every digit.
pub fn json(value: &V, out: &mut String) {
    let quoted = |text: &str| serde_json::Value::from(text).to_string();
    match value {
        V::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        V::Int(n) => out.push_str(&n.to_string()),
        V::Float(f) if f.is_finite() => out.push_str(&format!("{f:?}")),
        V::Str(text) => out.push_str(&quoted(text)),
        V::List(rows) => {
            out.push('[');
            for (index, value) in rows.iter().enumerate() {
                out.push_str(if index > 0 { "," } else { "" });
                json(value, out);
            }
            out.push(']');
        }
        V::Map(rows) => {
            out.push('{');
            for (index, (key, value)) in rows.iter().enumerate() {
                out.push_str(if index > 0 { "," } else { "" });
                out.push_str(&quoted(key.str()));
                out.push(':');
                json(value, out);
            }
            out.push('}');
        }
        // JSON has no other values, and a valid plan has none outside its notes.
        V::Null | V::Float(_) | V::Date(_) | V::Recursive => out.push_str("null"),
    }
}

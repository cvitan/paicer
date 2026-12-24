# The short form

Write the plan in this form. It is a normal plan with two differences: it starts with `recipe: 1` instead of `schema_version: 1`, and a kind of session that comes back is described once, as a template. The app writes the full plan from it. Where this differs from `plan-authoring.md`, this counts. All fields, units and coaching rules there stay the same.

```yaml
recipe: 1
plan: {id: first-half, name: First half marathon, units: metric, start_date: "2026-06-01", training_days: [1, 3, 5, 7], overview: "Running comes first. Easy means you can speak in full sentences."}
phases:
- phase: 1
  name: Base
  description: Build easy distance and a strength routine.
  weeks:
  - week: 1
    description: 21 km. Settle into the rhythm.
    templates:
      easy: {params: [day, name, km, cue], day: $day, type: run, name: "$name $km km", description: "Keep it conversational. $cue", steps: [{type: work, distance: {value: $km, unit: km}, target: {type: hr_zone, zone: 2}}]}
      reps: {params: [n, m, jog, cue], day: 2, type: run, name: "$n x $m m", description: "Jog $jog m after each rep. $cue", steps: [{type: warmup, distance: {value: 2, unit: km}}, {repeat: $n, steps: [{type: work, distance: {value: $m, unit: m}, target: {type: pace, min: 310, max: 330, unit: sec_per_km}}, {type: recovery, distance: {value: $jog, unit: m}}]}, {type: cooldown, distance: {value: 1, unit: km}}]}
      lift: {params: [name, sets, reps], day: 1, type: strength, name: "$name ${sets}x$reps", description: Warm up with light sets. Keep 3 reps in reserve., exercises: [{exercise: goblet_squat, sets: $sets, reps: $reps, rpe: 7, rest: {value: 90, unit: s}}, {exercise: dumbbell_row, sets: $sets, reps: $reps, rpe: 7, rest: {value: 90, unit: s}}]}
    workouts: [[lift, Full body, 2, 8], [reps, 5, 400, 200, "Stay relaxed, not fast."], [easy, 3, Easy, 6, Stop fresh.], [easy, 4, Long, 9, "Walk a minute if you need to."]]
  - week: 2
    description: 24 km. One more rep and a longer long run.
    workouts: [[lift, Full body, 2, 10], [reps, 6, 400, 200, Even pace from first to last.], [easy, 3, Easy, 7, Stop fresh.], [easy, 4, Long, 11, Drink on the way.]]
- phase: 2
  name: Race
  description: Rest, then race.
  weeks:
  - week: 3
    description: 5 km before the race. No lifting.
    workouts: [[easy, 2, Easy, 5, Finish wanting more.], {id: w3-race, day: 4, type: race, name: Half marathon, description: "Start easy. From 16 km, push if you feel strong."}]
```

- `params` names what changes. `$km` or `${km}` puts it in: alone it keeps its type, inside text it becomes text. A session is then `[template, value, value]`, with every value in the order of `params`.
- A template belongs in the first week that uses it, and works in that week and all later ones. Names are never used twice. A template cannot use another template. For a small variation, merge an anchor in the same week: `long: {<<: *easy, day: 4}`.
- Write a session in full, with its own `id`, when it happens once or differs in structure: races, tests, bricks. Leave out sessions that a week doesn't have. Never force different training into one template to save text.
- Sessions from a template get their `id` by themselves. Don't write one.
- Quote text with `, `, `: `, `#`, `?`, brackets or quotes in it, and dates.
- Put the part of a description that stays the same in the template. Pass a cue only where a week needs its own, and keep it to one short sentence.
- Use the same spacing as here: one line for each template and one for all the sessions of a week.


# Plan Authoring

Reference for writing correct training plan YAML. Used by `create-plan`, `review-progress`, and ad-hoc plan edits.

> For full real-world examples, see [`examples/hm-tri-combo.yaml`](https://github.com/cvitan-dev/paicer/blob/main/examples/hm-tri-combo.yaml) (half marathon + triathlon) and [`examples/strength-8week.yaml`](https://github.com/cvitan-dev/paicer/blob/main/examples/strength-8week.yaml) (strength-primary block) in the paicer repo.

## Format and Units

A plan describes training in Paicer's own terms. The optional `delivery` setting is the only place a service is named. [`plan-v1.schema.json`](https://github.com/cvitan-dev/paicer/blob/main/src/paicer/data/plan-v1.schema.json) is the exact definition.

Every measure carries its unit, so write what the athlete would say. Paicer converts when it syncs. A plan can mix units: a 2 mi warmup, then 400 m repeats.

| Measure | Form | Units |
|---------|------|-------|
| Distance | `{value: 5, unit: mi}` | `m`, `km`, `mi`, `yd` |
| Duration | `{value: 8, unit: min}` | `s`, `min`, `h` |
| Load | `{value: 135, unit: lb}` | `kg`, `lb` |

`plan.units` is `metric` or `imperial`. It sets the paper size and the units used in reviews. Match the units in `name` and `description` to it. Read the athlete's default with `paicer config show`.

**Imperial conventions** — use clean round numbers, not conversions:
- Runs: 3, 4, 5, 6, 8, 10, 13, 16, 20 miles
- Bikes: 10, 15, 20, 25, 40 miles
- Paces: round to nearest :15 (7:30, 7:45, 8:00/mi)
- Swim: yards for US pools (200, 500, 1000 yd)
- Track: stays in meters (400m tracks are universal)

## YAML Structure Rules

- Start with `schema_version: 1`.
- `plan` needs `id`, `name`, `start_date`, `training_days`, `units` and `overview`.
- Every workout needs `id`, `day`, `type`, `name` and `description`.
- Workout ids are unique across the plan, such as `w3-tempo`. Apps can link completed training to them, so never change one, even when the workout moves to another week.
- Single `start_date` — all dates calculated from it
- Day numbers = 1-based positions in `training_days`, not weekday names
- Slots can be empty or hold multiple sessions. With `training_days: [2, 4, 6]`, Thursday is always day 2, even if Tuesday is empty.
- Non-optional workouts must not exceed `training_days` slots
- Number weeks consecutively from 1 across phase boundaries.
- `name`: descriptive with distance/workout info (e.g., "Easy 8km", "Tempo 3x8min"). Week prefix added at Garmin sync time. Two sessions in one week can't share a name. A session that merges an anchor (`<<: *lift`) needs its own `id` and `name`.
- Unknown fields are errors. Shared YAML anchors and private notes go under top-level keys that start with `x-`, such as `x-swim-sessions`.

## Workout Types

| Type | Structure | Notes |
|------|-----------|-------|
| `run` | `steps` | HR zone for easy, pace targets for tempo/intervals |
| `track` | `steps` | Often shared via YAML anchors |
| `bike` | `steps` | See cycling target rules below |
| `swim` | `steps` | Cue cards: `manual: true` + `description` per step |
| `strength` | `exercises` | Sets, reps, rest. See [strength-coaching.md](strength-coaching.md) |
| `multisport` | `legs` | Two or more legs, each with `sport` + `steps` |
| `race` | none | Race day entry. Never syncs |

The structure is optional. A workout without it appears in documents and never syncs.

## Flags

- **`optional: true`** — shows as "Optional:" in docs, doesn't count against training_days. If it has structure, it uploads to the Garmin library without scheduling.
- **`delivery: {garmin: {enabled: false}}`** — keeps a structured workout off Garmin.

## Cycling Target Rules

Garmin evaluates power zone targets against 3-second average power. On undulating outdoor terrain, this causes constant out-of-zone alerts regardless of actual effort — and the visual deviation banners obscure the data screens you actually want to see. The Garmin Connect API does not support configuring a longer averaging window.

Power is still the right measurement for hard cycling intervals when a power meter is present. The fix is to keep the structured workout shape but stop letting Garmin enforce target zones on the bike. The user paces by feel + lap-average power on the data screen, and gets clean post-ride power data for analysis.

**Use an `hr_zone` target for:**
- All steady-state / endurance cycling (single-interval rides at zone 2–3)
- Warmup and cooldown steps in steady rides
- Brick workout bike legs that are steady-state at Z2/Z3

**Omit `target` and write a `description` for:**
- Any step that would otherwise have a `power` target (threshold, VO2, surge intervals, hard brick blocks)
- Warmup/cooldown of structured power workouts (so the entire workout is banner-free, not just the work intervals)

**Description format (Fenix/Edge display fits ~30–40 chars cleanly):**
```
"<duration> @ Z<n> (RPE <n>)"
```
Examples: `"5 km @ Z2 (RPE 5)"`, `"6 min @ Z3 (RPE 6)"`, `"1 min @ Z5 (RPE 9)"`.

Don't include explicit watt numbers — FTP changes over time and the zone label remains correct as long as zones are kept current.

**Why HR works for steady cycling:** HR naturally smooths terrain-induced fluctuations. On a hilly loop, power spikes uphill and drops downhill, but HR stays in zone if effort is consistent. Same logic as running easy runs with HR targets. HR-targeted bike steps don't trigger banner spam because heart rate physiologically lags terrain.

**Roadmap:** for users without a power meter, the right pattern is to use `hr_zone` targets across all bike steps including hard intervals. Not yet implemented — current plans assume a power meter for the bike.

## Steps

```yaml
steps:
  - type: warmup
    distance: {value: 2, unit: km}
    target: {type: hr_zone, zone: 2}
  - repeat: 3
    steps:
      - type: work
        duration: {value: 8, unit: min}
        target: {type: pace, min: 310, max: 340, unit: sec_per_km}
        rpe: 7
      - type: recovery
        duration: {value: 2, unit: min}
  - type: cooldown
    distance: {value: 2, unit: km}
```

- **`type`** — `warmup`, `work`, `recovery`, `rest` or `cooldown`.
- **Ending** — exactly one of `duration`, `distance` or `manual: true`. A manual step ends when the athlete presses the lap button.
- **`target`** — optional. Omit it to run by feel.
- **`rpe`** — optional effort from 1 to 10, or a range: `{min: 7, max: 8}`.
- **`description`** — optional note shown on the watch. Without one the watch shows the RPE.

| Target | Form |
|--------|------|
| Heart rate zone | `{type: hr_zone, zone: 2}` |
| Pace | `{type: pace, min: 310, max: 340, unit: sec_per_km}` or `sec_per_mi` |
| Power | `{type: power, min: 200, max: 220, unit: W}` |
| Speed | `{type: speed, min: 28, max: 32, unit: km_per_h}`, `mi_per_h` or `m_per_s` |
| Cadence | `{type: cadence, min: 85, max: 95, unit: rpm}` |

`min` is always the smaller number. For pace that is the faster end. 5:10/km is 310 and 8:00/mi is 480. Use about 15 seconds either side of the goal pace.

**Common patterns:**
- Easy run: one `work` step + `hr_zone` 2
- Steady bike: one `work` step + `hr_zone` 2–3
- Bike intervals: warmup, repeat group and cooldown, each with a `description` and no target
- Tempo: warmup + repeat group (work + recovery) + cooldown
- Swim: `manual: true` + `description` per step, `rest` steps between sections. Garmin pool workouts ignore targets.

The metric and imperial examples bundled in the create-plan skill’s references directory show each pattern.

## Strength Sessions

Programming — splits, set/rep schemes, equipment substitutions, and how
lifting interacts with endurance training — lives in
[strength-coaching.md](strength-coaching.md). Read it whenever a plan
includes `type: strength`.

```yaml
- id: w1-full-body
  day: 6
  type: strength
  name: "Full Body 3x8"
  description: "Compound lifts, 3 sets of 8. Leave 2 reps in reserve."
  exercises:
    - exercise: barbell_back_squat
      sets: 3
      reps: 8
      rpe: 7
      rest: {value: 3, unit: min}
    - superset:
        - exercise: dumbbell_row
          reps: 10
          rest: {value: 30, unit: s}
        - exercise: push_up
          reps: 12
          rest: {value: 90, unit: s}
      sets: 3
    - exercise: plank
      sets: 3
      duration: {value: 45, unit: s}
```

1. `exercise` is an exact id. Never guess one — run
   `paicer exercises --search <term>`. Validation rejects unknown ids.
2. Each exercise ends on exactly one of `reps`, `duration`, `distance` or
   `manual: true`, which waits for the lap button.
3. `rest` follows every set. Use a duration, or `{manual: true}` to rest
   until ready. In a superset it follows that exercise, and
   the superset's `sets`, written below it, counts the rounds.
4. Prescribe effort as `rpe`. Use `load` only when a known weight is
   genuinely wanted.
5. **No warmup exercise.** The watch prompts for reps and weight on every
   exercise, so a warmup becomes a phantom set to edit past. Put warmup
   guidance in the workout `description`.
6. `description` on an exercise replaces the generated note, such as
   "8 reps @ RPE 7". Leave it out unless there is a cue to add.

## Periodization Principles

These are endurance examples. Adjust them to the athlete’s history, goals and available recovery. Use the strength guide for lifting blocks.

- **Progressive overload:** +5-10% volume/week, recovery week every 3-4 weeks
- **Polarized intensity:** ~80% easy (RPE 4-5), ~20% hard (RPE 7-9), minimal grey zone
- **Specificity:** Training mirrors race demands as plan progresses
- **Taper:** 2-3 weeks before race, -30-50% volume, maintain intensity
- **Rest sequencing:** Rest day after long/hard sessions. Easy before hard, rest after hard/long.
- **Phase structure:** Base (aerobic) -> Build (race-specific) -> Peak (sharpening) -> Taper

## Race Strategy and Execution Priorities

Use agreed pacing and effort cues that fit the event and the athlete's own experience. Ask what they have practiced. Do not invent a threshold, promise time savings or prescribe an HR cap without supporting information. Discuss fueling, weather, equipment and route when relevant.

### `race_strategy` YAML field

Include an optional `race_strategy:` block only when the athlete has agreed on a heart rate cap and release distance. Otherwise describe the strategy in prose. Renderers display this prominently for race week:

```yaml
- id: brooklyn-half
  day: 6
  type: "race"
  name: "RACE: Brooklyn Half Marathon"
  description: "Race description, course notes, etc."
  race_strategy:
    hr_cap: 165
    cap_release: {value: 16, unit: km}
    one_liner: "Stay below HR 165 until km 16. Then push."
    notes: |
      Hilly first 5 km (Prospect Park). Don't chase corral pace.
      Race-day HR runs 5-8 bpm above training HR — recalibrate in moment.
      Fueling: 2 SiS gels at aid stations after km 5 and km 14.
```

**Required fields:** `hr_cap` (bpm), `cap_release`, `one_liner`
**Optional fields:** `notes`, `target_time`, `target_pace`

## Validation

Run `paicer validate --plan PATH --json` on the draft. Rendering writes a document. An `old_format` error means the plan predates Paicer 0.4. The athlete can convert it with `uv run --no-project --with paicer==0.4.1 https://raw.githubusercontent.com/cvitan-dev/paicer/0.4.1/scripts/migrate_plan.py my-plan.yaml`, which writes a new file. [Convert an older plan](https://github.com/cvitan-dev/paicer/blob/main/docs/cli.md#convert-an-older-plan) explains the options.


# Plan Authoring

Reference for writing correct training plan YAML. Used by `create-plan`, `review-progress`, and ad-hoc plan edits.

> For full real-world examples, see [`examples/hm-tri-combo.yaml`](https://github.com/cvitan/paicer/blob/main/examples/hm-tri-combo.yaml) (half marathon + triathlon) and [`examples/strength-8week.yaml`](https://github.com/cvitan/paicer/blob/main/examples/strength-8week.yaml) (strength-primary block) in the paicer repo.

## Unit System

Read `units` using `paicer config show` (default: `metric`). Use for all text fields (`name`, `description`) and YAML comments on Garmin values.

Garmin steps always use metric (meters, sec/km). Add comments in the user's system: `endConditionValue: 6437  # 4 mi`.

**Imperial conventions** — use clean round numbers, not conversions:
- Runs: 3, 4, 5, 6, 8, 10, 13, 16, 20 miles
- Bikes: 10, 15, 20, 25, 40 miles
- Paces: round to nearest :15 (7:30, 7:45, 8:00/mi)
- Swim: yards for US pools (200, 500, 1000 yds)
- Track: stays in meters (400m tracks are universal)

## YAML Structure Rules

- Single `start_date` — all dates calculated from it
- Day numbers = 1-based positions in `training_days`, not weekday names
- Slots can be empty or hold multiple sessions. With `training_days: [2, 4, 6]`, Thursday is always day 2, even if Tuesday is empty.
- Non-optional workouts must not exceed `training_days` slots
- Number weeks consecutively from 1 across phase boundaries.
- `name`: descriptive with distance/workout info (e.g., "Easy 8km", "Tempo 3x8min"). Week prefix added at Garmin sync time.

## Workout Types

| Type | Garmin Sport | Notes |
|------|-------------|-------|
| `run` | running (1) | HR zone for easy, pace targets for tempo/intervals |
| `track` | running (1) | Reusable via YAML anchors |
| `bike` | cycling (2) | See cycling target rules below |
| `swim` | swimming (4) | Lap-button cue cards with `description` per step |
| `strength` | strength_training (5) | `reps` end condition + `category`/`exerciseName`. See [strength-coaching.md](strength-coaching.md) |
| `multisport` | multi_sport (10) | `garmin.legs`, each with `sport` + `steps` |
| `race` | — | Race day entry, typically `skip_garmin: true` |

## Flags

- **`optional: true`** — shows as "Optional:" in docs, doesn't count against training_days. If it has a `garmin:` section, uploads to library without scheduling. Doesn't override `skip_garmin`.
- **`skip_garmin: true`** — no Garmin upload at all.

## Cycling Target Rules

Garmin evaluates power zone targets against 3-second average power. On undulating outdoor terrain, this causes constant out-of-zone alerts regardless of actual effort — and the visual deviation banners obscure the data screens you actually want to see. The Garmin Connect API does not support configuring a longer averaging window.

Power is still the right measurement for hard cycling intervals when a power meter is present. The fix is to keep the structured workout shape but stop letting Garmin enforce target zones on the bike. The user paces by feel + lap-average power on the data screen, and gets clean post-ride power data for analysis.

**Use `heart.rate.zone` for:**
- All steady-state / endurance cycling (single-interval rides at zone 2–3)
- Warmup and cooldown steps in steady rides
- Brick workout bike legs that are steady-state at Z2/Z3

**Use `no.target` with `description` for:**
- Any step that would otherwise have a `power.zone` target (threshold, VO2, surge intervals, hard brick blocks)
- Warmup/cooldown of structured power workouts (so the entire workout is banner-free, not just the work intervals)

**Description format (Fenix/Edge display fits ~30–40 chars cleanly):**
```
"<duration> @ Z<n> (RPE <n>)"
```
Examples: `"5 km @ Z2 (RPE 5)"`, `"6 min @ Z3 (RPE 6)"`, `"1 min @ Z5 (RPE 9)"`.

Don't include explicit watt numbers — FTP changes over time and the zone label remains correct as long as zones are kept current.

**Why HR works for steady cycling:** HR naturally smooths terrain-induced fluctuations. On a hilly loop, power spikes uphill and drops downhill, but HR stays in zone if effort is consistent. Same logic as running easy runs with HR targets. HR-targeted bike steps don't trigger banner spam because heart rate physiologically lags terrain.

**Roadmap:** for users without a power meter, the right pattern is to use `heart.rate.zone` targets across all bike steps including hard intervals. Not yet implemented — current plans assume a power meter for the bike.

## Garmin Step Patterns

When creating a plan, use the metric or imperial example bundled in the create-plan skill’s references directory. For the complete Garmin API reference, see [docs/garmin-api.md](https://github.com/cvitan/paicer/blob/main/docs/garmin-api.md).

**Common patterns:**
- Easy run: single `interval` step + `heart.rate.zone` zone 2
- Steady bike: single `interval` step + `heart.rate.zone` zone 2–3
- Bike intervals: `warmup` (`no.target` + description) + `repeat` group (`no.target` recovery + `no.target` work intervals) + `cooldown` (`no.target` + description)
- Tempo: `warmup` + `repeat` group (work + recovery) + `cooldown`
- Swim: `lap.button` + `description` per step, `rest` steps between sections
- Multisport: `garmin.legs` array, each leg has `sport` + `steps`
- Reusable sessions: YAML anchors in `swim_sessions:` / `track_sessions:` blocks

## Strength Sessions

Programming — splits, set/rep schemes, equipment substitutions, and how
lifting interacts with endurance training — lives in
[strength-coaching.md](strength-coaching.md). Read it whenever a plan
includes `type: strength`.

The YAML shape:

```yaml
- day: 6
  type: "strength"
  name: "Full Body 3x8"
  description: "Compound lifts, 3 sets of 8. Leave 2 reps in reserve."
  garmin:
    steps:
      - stepType: "repeat"
        numberOfIterations: 3
        childStepId: 1
        steps:
          - stepType: "interval"
            endCondition: "reps"
            endConditionValue: 8
            targetType: "no.target"
            childStepId: 1
            category: "SQUAT"
            exerciseName: "BARBELL_BACK_SQUAT"
            description: "8 reps @ RPE 7"
          # Rest steps omit targetType — the builder emits null
          - stepType: "rest"
            endCondition: "time"
            endConditionValue: 90
            childStepId: 1
```

**Three rules that differ from the other sports:**

1. Work steps need both `category` and `exerciseName`, as exact uppercase
   enum strings. Never guess them — run `paicer exercises --search <term>`.
   `paicer render` validates every pair and rejects unknown ones.
2. Rest steps omit `targetType` entirely. Connect uses `null` there rather
   than `no.target`, and paicer applies that automatically.
3. Prescribe load as RPE in `description`, not as `weightValue` — same
   reasoning as the cycling zone+RPE convention.
4. **No warmup step.** The watch prompts for reps and weight on every
   non-rest step, so a warmup becomes a phantom set to edit past. Put
   warmup guidance in the workout `description`.

Time-based exercises (planks, carries) use `endCondition: "time"` instead
of `"reps"`.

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
- day: 6
  type: "race"
  name: "RACE: Brooklyn Half Marathon"
  skip_garmin: true
  description: "Race description, course notes, etc."
  race_strategy:
    hr_cap: 165
    cap_release_km: 16
    one_liner: "Stay below HR 165 until km 16. Then push."
    notes: |
      Hilly first 5 km (Prospect Park). Don't chase corral pace.
      Race-day HR runs 5-8 bpm above training HR — recalibrate in moment.
      Fueling: 2 SiS gels at aid stations after km 5 and km 14.
```

**Required fields:** `hr_cap`, `cap_release_km`, `one_liner`
**Optional fields:** `notes`, `target_time`, `target_pace`

## Pace Conversion

Garmin pace values are sec/km. Convert: `5:25/km = 325 sec/km`.

To min/mi: multiply sec/km by 1.60934. Example: 325 sec/km = 523 sec/mi = 8:43/mi.

## Validation

Run `paicer validate --plan PATH --json` on the draft. Rendering writes a document.

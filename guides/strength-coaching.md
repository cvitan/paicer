# Strength Coaching

Programming reference for strength sessions in paicer plans. Read this
whenever a plan includes `type: strength` workouts.

For a full worked example, see
[`examples/strength-8week.yaml`](https://github.com/cvitan-dev/paicer/blob/main/examples/strength-8week.yaml)
in the paicer repo — an upper/lower block showing rep progression, a
deload week, phase structure, and endurance work kept subordinate to
lifting.

For YAML mechanics — sets, supersets, rest — see
[plan-authoring.md](plan-authoring.md).
This guide covers what to program, not how to encode it.

## Never guess exercise names

Plans need exact exercise ids. Choose the movement from your own
training knowledge, then look up its id:

```
paicer exercises --search bench      # substring search
paicer exercises --category squat    # everything in one category
paicer exercises                     # 51 categories with counts
```

Validation rejects an unknown id, but looking it up is cheaper than
fixing it. Ids are rarely what you'd guess — the overhead press is
`barbell_shoulder_press`, not `barbell_overhead_press`. Movements that
depend on equipment carry it in the id: `plank` is on the floor and
`suspension_plank` uses straps.

## Start with two questions

Programming is meaningless without these, so ask both before writing
anything:

**Goal** — determines sets, reps, rest, and progression:

| Goal | Reps | Sets | Rest | Load (RPE) | Progression |
|------|------|------|------|-----------|-------------|
| Strength | 3–6 | 3–5 | 2–5 min | 8–9 | Add load when top of rep range hit on all sets |
| Hypertrophy | 8–12 | 3–4 | 60–90 s | 7–8 | Add reps to top of range, then add load and reset |
| Endurance support | 6–10 | 2–3 | 60–90 s | 6–7 | Hold load; add reps sparingly. Volume stays low by design |
| Power | 3–5 | 3–5 | 2–3 min | 6–7 (speed, not grind) | Add load only when bar speed holds |

**Equipment** — determines what you can actually prescribe:

| Tier | Available | Squat pattern | Hinge | Push | Pull |
|------|-----------|--------------|-------|------|------|
| Full gym | Barbell, rack, machines, cables | `barbell_back_squat` | `barbell_deadlift` | `barbell_bench_press` | `barbell_row`, `pull_up` |
| Home weights | Dumbbells/kettlebells, bench | `goblet_squat` | `dumbbell_deadlift` | `dumbbell_bench_press` | `dumbbell_row` |
| Bodyweight | Nothing, or a bar | `air_squat` | `single_leg_hip_raise` | `push_up` | `pull_up`, `inverted_row` |

Verify any name from this table with `paicer exercises --search` before
writing it — the table is a starting point, not a substitute for lookup.
Plausible-sounding ids are frequently wrong: there is no
`bodyweight_squat` (it's `air_squat`), and `single_leg_deadlift` is a
suspension-trainer movement.

## Splits

Pick by days per week, not by preference:

| Days | Split | Structure |
|------|-------|-----------|
| 1 | Full body | Every session hits squat, hinge, push, pull |
| 2 | Full body, or upper/lower | Full body is the safer default at 2 days |
| 3 | Full body, or push/pull/legs | PPL only if the athlete has real training history |
| 4 | Upper/lower | Two of each per week |
| 5+ | PPL or body-part | Only for dedicated strength blocks, not alongside race training |

Every session should cover a **squat**, a **hinge**, a **push**, and a
**pull** unless the split deliberately isolates. Add core and unilateral
work as accessories.

## Session shape

1. **Compound lifts first** — heaviest and most technical while fresh
2. **Accessories** — isolation, unilateral, core
3. **Supersets** — pair non-competing movements (push with pull) in a
   `superset` to save time

**Do not write a warmup exercise.** The watch asks for reps and weight on
every exercise, so a warmup shows up as an extra
set the athlete has to edit past before saving. Garmin's own strength
workouts have none. Write the warmup into the workout `description`
instead — "Warm up first: 8 min bike + hip mobility" — and let the
athlete do it before starting the timer.

Set `rest` on each exercise. Rest length is
the load prescription's other half — 90 s for hypertrophy, 3 min for
strength.

## Interacting with endurance training

This is the part a general lifting reference will not tell you, and it
matters more than exercise selection when the plan also contains running,
cycling, or swimming.

**Placement:**

- **Never the day before** a long run or a quality session. Legs are the
  problem, so lower-body work is the constraint; an upper-body day is more
  forgiving.
- **Best placed same-day after an easy run**, several hours later, or on
  its own day.
- **Rest day after** heavy lower-body work, same as after a hard run.
- Upper-body-only sessions can sit almost anywhere.

**Volume across phases:**

| Phase | Strength emphasis |
|-------|------------------|
| Base | Highest — 2–3 sessions/week, real progression. This is when to build |
| Build | Maintain — 1–2 sessions/week, hold load, stop chasing PRs |
| Peak | Reduce — 1 session/week, lighter, keep the movement pattern |
| Taper | 1 short session early in the week, well below working load, or drop it. Never introduce a new exercise during taper |

**When the goal is general strength or hypertrophy and the plan also has
races**, the athlete has to choose which one is primary and say so. Running
hard endurance training and a genuine hypertrophy block at once produces
mediocre results in both. Flag this rather than quietly programming both at
full volume — but if the athlete has decided the lifting is primary, program
it that way and scale the endurance work instead.

**Injury history** overrides everything above. Existing knee, back, or
shoulder issues should narrow exercise selection before any other
consideration.

## Load prescription

Default to **`rpe`** rather than absolute weight:

```yaml
reps: 8
rpe: 7   # or {min: 7, max: 8}
```

Absolute loads go stale as the athlete gets stronger, and a plan written in
August is wrong by October. RPE stays correct. This mirrors the cycling
convention of prescribing zone + RPE rather than watts.

`load` is supported for cases where a prescribed weight is genuinely
wanted — a percentage-based strength block with known 1RMs. Write it in the
athlete's own unit: `load: {value: 135, unit: lb}`. Sync reads which unit
the athlete's Garmin account displays and converts to it.

## Progression across weeks

Progress **one variable at a time**, and only when the previous week's
prescription was actually completed:

1. Reps, up to the top of the range
2. Then load, resetting reps to the bottom of the range
3. Then sets, rarely, and only in a dedicated strength block

Recovery weeks cut strength volume alongside endurance volume — typically
by dropping a set from each exercise rather than removing the session.

**Stalling** — the same load and reps for two or three consecutive weeks —
means recovery, not programming, is the limiter. Look at endurance load
before adding more work.

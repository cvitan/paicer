# Garmin Workout API Reference

Technical reference for Garmin Connect workout JSON. Use when changing the Garmin adapter in `src/paicer/integrations/garmin.py`. Plans never contain any of this. For the plan format see [plan-authoring.md](../guides/plan-authoring.md).

## Sport Types

| sportTypeId | sportTypeKey | Sport |
|-------------|--------------|-------|
| 1 | running | Running (also used for track) |
| 2 | cycling | Cycling |
| 4 | swimming | Pool Swimming (cue card pattern) |
| 5 | strength_training | Strength (exercise catalog pattern) |
| 10 | multi_sport | Multisport/Brick (multiple legs) |

## Step Types

| Plan | Garmin key | ID |
|------|------------|----|
| `warmup` | `warmup` | 1 |
| `cooldown` | `cooldown` | 2 |
| `work` | `interval` | 3 |
| `recovery` | `recovery` | 4 |
| `rest` | `rest` | 5 |
| `repeat` | `repeat` | 6 |

## End Conditions

| Plan | Garmin key | ID | `endConditionValue` |
|------|------------|----|---------------------|
| `manual: true` | `lap.button` | 1 | omitted |
| `duration` | `time` | 2 | seconds |
| `distance` | `distance` | 3 | meters |
| `reps` | `reps` | 10 | count (strength only) |

Distances also carry `preferredEndConditionUnit`, which sets the unit Connect shows. It overrides the account setting, so the adapter sends the unit the plan uses: `meter` (1), `kilometer` (2), `mile` (4) or `yard` (230).

Garmin also has `calories` (4), `power` (5) and `iterations` (7), which Paicer does not use.

## Targets

| Plan | Garmin key | ID | Values |
|------|------------|----|--------|
| none | `no.target` | 1 | — |
| `power` | `power.zone` | 2 | `targetValueOne/Two`: watts |
| `cadence` | `cadence` | 3 | `targetValueOne/Two`: rpm |
| `hr_zone` | `heart.rate.zone` | 4 | `zoneNumber`: 1–5 |
| `speed` | `speed.zone` | 5 | `targetValueOne/Two`: m/s |
| `pace` | `pace.zone` | 6 | `targetValueOne/Two`: **m/s**, faster bound first |

### Pace is metres per second

Despite the name, `pace.zone` takes speeds: `1000 / seconds_per_km`. A 5:10–5:40/km target is `3.2258` and `2.9412`. Verified on 2026-12-22 against a completed workout that was uploaded with those values: the activity file recorded a watch target of 2.941–3.226 m/s.

Connect stores whatever it receives without checking it. Paicer 0.3 and earlier documented this field as seconds per kilometre and sent plan values unchanged, so plans written that way uploaded a target such as 332 m/s.

## Repeat Groups

A repeat is a `RepeatGroupDTO` with its own `childStepId`. Steps directly inside carry the same `childStepId`. The adapter assigns these.

Connect numbers `stepOrder` across the whole workout and corrects other numbering on upload.

## Swim Steps

Every swim step has a null `targetType`.

## Strength Workouts

Sets become a repeat group with a work step and a rest step per exercise. A single set needs no group. A superset puts all of its exercises in one group.

**Rest steps take `targetType: null`, not `no.target`.** This is a real asymmetry in Connect's own output.

**There is no warmup step.** The watch treats every non-rest step as a set and prompts for reps and weight on it at save time. Garmin's own strength workouts contain none. Confirmed on-watch, 2026-08-18.

### `category` and `exerciseName`

Both are uppercase enum strings from Garmin's catalog, and both must be
present on a work step. A wrong name uploads without error and then shows
as a generic exercise on the watch.

`src/paicer/data/garmin-exercises.json` maps each Paicer exercise id to its
Garmin pair. `scripts/generate_exercises.py` generates it, together with
Paicer's own `exercises.json`, from the FIT SDK profile (51 categories,
1,846 exercises). Connect does not expose the catalog over the API — every
candidate endpoint returns 404 or 410.

Garmin files 32 names under more than one category. The script records which
one owns the plain id.

### Weight

`weightValue` is null unless the exercise has a `load`. Garmin renders the
number in whatever unit the *Garmin account* is set to. Sending `60` displays
as "60 kg" on a metric account and "60 lb" on an imperial one. Sending
`27215.54` displays as "27,215.5 kg". Confirmed on-screen 2026-08-18.

Sync reads `measurementSystem` from the user settings each time a workout has
a load, then converts: `metric` to kilograms, `statute_us` to pounds. Any
other value stops the sync before anything uploads. The step note repeats
the load in the unit the plan uses.

Logged weight uses a different encoding. See [Logged Strength Sets](#logged-strength-sets).

`weightUnit` is a constant. Connect writes `{unitId: 9, unitKey: "pound", factor: 453.59237}` on
every strength step regardless of the Garmin account's measurement system —
verified against two user-authored workouts, one created while the account
was `statute_us` and one while it was `metric`. Garmin has never been observed
emitting a kilogram weight unit, so paicer emits Connect's constant rather
than inventing one.

Despite the name it does not control display. It is nonetheless **required**:
uploading a step without it makes Garmin silently discard `weightValue`.

## Logged Strength Sets

`get_activity_exercise_sets()` returns `{activityId, exerciseSets}` for a finished strength activity. Checked against a real session on 2026-08-18; `tests/test_strength.py` holds a part of that response.

- `setType: "REST"` entries sit between the sets.
- `repetitionCount` is the count, and `weight` is in **grams** (22687 is 50.0 lb). A weight of `0.0` means nothing was recorded.
- `exercises` is a list of guesses with a `probability`. Nothing documents its order, so take the most likely one.
- Warmup and trailing blocks have the category `UNKNOWN` and no name.
- `wktStepIndex` links a set to its step in the planned workout.

## Swim Distance Tracking (`SWIM_TRACKING`)

Set with `paicer config set swim_tracking`, or in `.env`. Controls how pool swim segments track distance:

| Value | Behavior |
|-------|----------|
| `auto` (default) | Watch measures distance via stroke detection. Accurate with consistent form. |
| `drill` | Every segment is a drill. Press lap button → enter distance manually. Works regardless of stroke or form. |

When `drill` is set, the script adds `drillType: {drillTypeId: 3, drillTypeKey: "drill"}` to every swim step.

Available drill types (for future use): `kick` (1), `pull` (2), `drill` (3).

Source: [python-garminconnect](https://github.com/cyberjunky/python-garminconnect/blob/master/garminconnect/workout.py)

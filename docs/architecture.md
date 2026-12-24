# Architecture

How Paicer works now. Update this file whenever the structure changes. It replaces separate design files, so it holds no history.

## From plan to watch

A plan is one YAML file that the athlete owns. Everything else is made from it.

```
plan.yaml ─→ check ─┬─→ Markdown or HTML document     paicer render
                    ├─→ workouts in Garmin Connect    paicer sync
                    ├─→ one week as text or JSON      paicer plan show
                    └─→ comparison with activities    paicer review
```

1. Every command that reads a plan checks all of it first and stops at any problem, before it writes a file or contacts Garmin. A problem has a `code`, a `path` such as `$.phases[0].weeks[1]` and a `message` that says how to fix it.
2. Dates are never stored. A workout names a week and a training slot. Week 1 starts on the first Monday on or after the plan's start date, and `training_days` turns the slot into a weekday.
3. `render` writes a document next to the plan. `sync` builds every selected workout before the first upload, then uploads, schedules and only then removes the workout it replaces. Garmin workouts are named `W7: Easy Run`, and that name is how sync and review find them again.

The Claude Code and Codex plugin contains no logic. Its two skills tell the assistant how to interview the athlete, write a plan and use the same commands. Plan changes go through `paicer plan apply`, which shows a preview and writes only what was previewed.

## Parts

| Part | Responsibility |
|---|---|
| `src/paicer/cli.py`, `config.py` | Commands and the settings in `~/.paicer/config` |
| `src/paicer/validation.py` | The plan check |
| `src/paicer/plan_utils.py`, `units.py`, `inspection.py` | Dates, short texts for steps and exercises, units, `plan show` |
| `src/paicer/exercises.py` | Finding exercises |
| `src/paicer/edits.py` | Replacing a plan file safely, with a backup |
| `src/paicer/formatters/`, `render.py` | Markdown and HTML documents |
| `src/paicer/sync.py`, `review_data.py` | Selecting workouts for Garmin, and collecting activities for a review |
| `src/paicer/integrations/` | Everything that is specific to Garmin |
| `src/paicer/data/` | The plan format and the exercise lists |
| `core/` | The plan rules in Rust. See [The Rust core](#the-rust-core) |
| `bindings/python/` | Makes the core importable as `paicer._core` |
| `plugins/paicer/` | The plugin, with copies of the guides made by `scripts/build_skills.py` |
| `guides/` | Coaching rules and plan authoring, the originals |
| `evals/` | Trials of the skills with a real assistant |

## Plans name no service

A plan describes training, not Garmin workouts. It keeps the athlete's own units and Paicer's own words, such as `work`, `rpe` and `sec_per_km`. The one exception is `delivery.garmin.enabled`, which only says whether to send a workout.

Garmin's field names, ids and unit rules live in `integrations/`. They change without notice and are full of surprises, listed in [garmin-api.md](garmin-api.md). Keeping them there means a plan never has to change because Garmin did, and an app without Garmin can read the same file.

`src/paicer/data/plan-v1.schema.json` defines the format. It is a public contract: other apps read it, and installed plugins link to that path, so the file does not move. A field that JSON Schema cannot check, such as week numbering, is checked in code.

## Strength exercises

Plans name exercises by id, such as `barbell_back_squat`. There are 1,846 of them. `exercises.json` gives each id a name and a category, and `garmin-exercises.json` gives its Garmin category and name.

- `scripts/generate_exercises.py` makes both files from Garmin's FIT SDK, because Garmin Connect does not offer the list. The SDK is only needed for that, so it is not installed with Paicer.
- An id never changes or disappears, because plans store it. The script refuses to write a file that would break one.
- A wrong name uploads without an error and shows as a generic exercise on the watch. That is why the check refuses unknown ids and suggests the closest one.
- Plans prescribe effort (`rpe`) by default. A fixed load goes out of date as the athlete gets stronger.

## The Rust core

`core/` contains the plan rules in Rust: reading YAML, the plan check, dates, exercise lookup, units and the short texts. It exists so the CLI and future phone apps can share one copy of those rules instead of each having their own.

**The CLI does not use it yet.** The Python code above still does the work. The core ships inside the package, and tests prove that both give the same answers. Until the CLI switches, change a rule in both places.

| Function | Returns |
|---|---|
| `check` | Every problem in a plan |
| `open` | The problems, or the plan with a `computed` object wherever a date or text has to be worked out |
| `show` | What `paicer plan show --json` prints |
| `search`, `categories`, `in_category`, `suggest` | Exercise ids and the closest match |
| `convert` | A distance, time, weight, speed or pace in another unit |

Text goes in, and plans and problems come out as JSON text, which keeps the connection to each language small. The core reads no files, network or settings. It builds in the plan format and exercise list from `src/paicer/data/`.

**Reading YAML** is the delicate part. Python's reader, PyYAML, follows YAML 1.1, where an unquoted `5:10` is the number 310. The `saphyr-parser` library follows YAML 1.2. `core/src/yaml.rs` uses the library for the syntax, applies the older rules for values and refuses what PyYAML refuses. It is written for one exact version of the library, so an update needs a full comparison.

The core refuses a few things PyYAML accepts, and names the line:

- quoted text or bracketed items that continue with too little indentation
- hidden characters: a Unicode line separator, or a byte order mark in the middle of a file
- plans nested more than 100 levels deep, or that aliases expand past a million values
- whole numbers over 38 digits
- an alias used as a key without a space before the colon: `*name: 1`. `*name : 1` works
- emoji written as pairs of codes, such as `"\ud83c\udfc3"`, which PyYAML reads but cannot save again

It also returns the problem `internal_error` for a bug of its own, so it cannot end the program that uses it, and stops suggesting names after 200 different unknown exercises in one plan, to stay fast.

**Two checks keep Rust and Python equal:**

- `core/tests/cases/` holds plans with the answers Python gives. Rust and Python tests both read them. `scripts/save_cases.py` writes them again after a rule changes.
- `scripts/compare_core.py` damages plans at random and compares both. It runs on every pull request.

## Packages and releases

`maturin` builds the package. PyPI gets one build per system, so nobody needs Rust on a Mac, on Windows (Intel/AMD) or on common Linux systems (Intel/AMD and ARM). Each build works on Python 3.12 and later. Other systems build from the source package, which needs Rust.

`scripts/check_packages.py` requires that a package contains the tracked source files and nothing else, so local settings and athletes' plans can never leak into a release. It then installs the package in an empty environment and uses it.

Pull requests run the Rust checks on Linux, and the Python tests and package checks on Linux, Mac and Windows. The job named `test` passes only if all of them do, and it protects `main`. A release builds and tries every package on its own system, then uploads all of them together or none. The steps are in [releasing.md](releasing.md).

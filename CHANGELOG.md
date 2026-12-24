# Changelog

## Unreleased

### Changed

- **New license.** Paicer is now published under the AGPL instead of the MIT license. Nothing changes for using it. Anyone who shares a changed version has to share its source code too. Versions up to 0.5.0 stay under the MIT license.

## 0.5.0 (2026-12-23)

Paicer's plan rules now run on a new, faster core. Your plans, commands and documents stay the same.

### What's new

- **Faster checks.** Reading and checking a long plan takes a fraction of the time.
- **Clearer YAML errors.** Messages give the line and column to fix.

### Changed

- **A few YAML mistakes are no longer accepted.** Paicer now asks you to fix quoted text or bracketed items that continue on a line with too little indentation, and hidden characters inside a plan. `docs/architecture.md` has the full list.
- **Less common systems need Rust to install.** Mac, Windows and common Linux systems don't. See the [installation notes](docs/installation.md#systems).

### Fixed

- **Special characters on Windows.** Dashes, accents and emoji in a plan are now read correctly.
- **Sync on Windows with an assistant.** `paicer sync` no longer reports an error after a successful upload when Claude Code, Codex or another program runs it.
- **Printing with your own margins.** The phase note now sits right under the week, so a larger margin no longer pushes it off a page with room for it.
- **Start dates near the year 9999.** They now give a clear problem instead of an error.

### Upgrading from 0.4.1

1. On a less common system, such as Alpine Linux, [install Rust](docs/installation.md#systems) first.
2. Upgrade the CLI with `uv tool upgrade paicer` or `python -m pip install --upgrade paicer`, depending on how you installed it.
3. Run `paicer validate` once and fix anything it reports. Most plans need no change.
4. [Update the plugin](docs/installation.md#updating-the-plugin) too, because it updates separately.

## 0.4.1 (2026-12-23)

The HTML version of your plan has a new look. It's easier to read on a phone and prints cleanly, in color or black and white.

### What's new

- **A cleaner design.** Plans now share the look of the Paicer website, on a light background.
- **Readable on a phone.** Workout details sit under each workout instead of in a narrow column.
- **Jump to any week.** Week numbers at the top take you straight there.
- **One week at a time on paper.** The week comes first, with the phase as a small note at the bottom of the page.
- **Sports in plain words.** Workouts read "Run: Easy 8 km" instead of using emoji.

### Fixed

- **Bold text and lists.** They now show properly in the overview, phase and week descriptions, and race notes.

### Upgrading from 0.4.0

1. Upgrade the CLI with `uv tool upgrade paicer` or `python -m pip install --upgrade paicer`, depending on how you installed it.
2. Run `paicer render --html` to create your plan in the new design. Your plan file doesn't change.

## 0.4.0 (2026-12-22)

Your training plan is now independent of Garmin. Plans describe workouts in Paicer's own terms, and Garmin is one place to send them.

### What's new

- **A readable workout format.** Steps, targets, sets and supersets in plain terms, with no Garmin codes.
- **Explicit units.** Write miles, kilometers, yards, pounds or kilograms, and mix them. Paicer converts when it syncs.
- **Stable workout ids.** A workout keeps its identity when it moves to another day.
- **A published format.** Other apps can read plans using the included JSON Schema.
- **Paicer's own exercise catalog.** Plans use ids such as `barbell_back_squat`, mapped to Garmin separately.

### Fixed

- **Pace targets on Garmin.** Plans with pace in seconds per kilometer, including the reference examples, sent Garmin a target it reads as meters per second. Paicer now sends the right value. Sync upcoming paced workouts again.
- **Distances in your own unit.** A 1 mile warmup now shows as 1 mi in Garmin Connect, not 1.61 km.
- **Weights in the right unit.** Sync checks which unit your Garmin account uses and converts prescribed weights to it.

### Upgrading from 0.3

1. Upgrade the CLI with `uv tool upgrade paicer` or `python -m pip install --upgrade paicer`, depending on how you installed it.
2. [Convert your plan](https://github.com/cvitan-dev/paicer#convert-an-older-plan). Plans in the old format no longer load. The script in the repository writes a new file and keeps the original.
3. Update the Codex or Claude Code plugin so its skills write the new format.

## 0.3.0 (2026-12-22)

Paicer now works with both Codex and Claude Code. Create a training plan around your schedule, review how the week went, and decide what to change before anything is saved.

### What's new

- **Plan around your goals.** Build a strength or endurance plan with or without a race date.
- **Review your week together.** Use Garmin activities or describe how the sessions felt. Keep the plan as written or agree on specific adjustments.
- **Preview changes before saving.** See exactly which workouts will change. Paicer backs up the previous plan when you apply an edit.
- **Check your Garmin schedule offline.** Run `paicer sync w1 --dry-run` to see what would upload and when, without touching your watch or calendar.

### Under the hood

Paicer now uses the open [Agent Skills standard](https://agentskills.io) to share workflows across assistants. We also rebuilt the Garmin integration, made plan validation consistent across commands, and expanded automated testing.

### Upgrading from 0.2.x

1. Upgrade the CLI with `uv tool upgrade paicer` or `python -m pip install --upgrade paicer`, depending on how you installed it. Python 3.12 or later is required.
2. Check your plan with `paicer validate --plan PATH`. Plans must start at phase 1 and week 1.
3. Run `paicer login` to sign in again before using Garmin.
4. [Install or update the GitHub plugin for Codex or Claude Code](https://github.com/cvitan-dev/paicer#get-started).

## 2026-03-15

- Add training status to review data (VO2max, load balance, acute-to-chronic ratio)
- Add HR time in zones and aerobic training effect to review data
- Add elevation gain/loss to review data and skill
- Update review skill to interpret all new metrics
- Fix inaccurate distance totals in tempo workout descriptions
- Smooth long run progression (12 → 14 → 15 → 17 → 16 → 18 → 19 → 18 → 20 → 19 → 16 → Race)
- Add strides to W4, W5, W8, W10, W11 (every non-race week now has strides)
- Add introductory comment to hm-tri-combo.yaml example

## 2026-03-14

- Fix advanced example plan (hm-tri-combo): remove duplicate workouts, correct step ordering

## 2026-03-12

- Fix plan formatting across all example plans (descriptions, date displays, en dashes)

## 2026-03-11

- Extract plan-authoring knowledge into shared skill (used by both create-plan and review-progress)
- Rename commands to `paicer/create-plan` and `paicer/review-progress`
- Fix hm-tri phase 1 training day assignments

## 2026-03-10

- Add imperial unit system support (pace in min/mile, paper format switches to letter)
- Add optional workout support (`skip_garmin: true` for strength/rest days)
- Add sport labels (emoji in HTML, text in Markdown) and plan validation
- Add imperial reference example plan
- Update README

## 2026-03-08

- Add coaching commands: `/paicer:create-plan` and `/paicer:review-progress`
- Add `review_data.py` for pulling Garmin activity data by plan week
- Add Garmin API reference docs
- Add CLAUDE.md project instructions
- Move plans to `examples/` directory

## 2026-03-04

- Add multisport (brick) workout support for Garmin
- Add track session support with reusable YAML anchors

## 2026-03-03

- Add cycling and swimming workout types
- Expand hm-tri-combo plan with full Phase 2 (swim/bike integration)

## 2026-02-22

- Initial release: YAML plan parser, Markdown/HTML renderers, Garmin workout sync
- Run-only support with tempo, interval, and easy run structures
- Scope filtering (phase, week, day)

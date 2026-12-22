# Changelog

## 0.3.0 (unreleased)

- Install both Agent Skills from the GitHub marketplace in Codex and Claude Code. Plugin 0.3.0 requires CLI 0.3.0 or later. Existing Claude Code users can [update their marketplace and plugin](README.md#claude-code) to switch from npm.
- Create strength and endurance blocks without a race. Discuss adjustments and review notes before writing.
- Inspect a week or training slot with `plan show`. Preview exact changes and save a backup with `plan apply`.
- Validate the full plan before rendering, review or sync. Plans must start at phase 1 and week 1. Fix validation errors before upgrading partial plans.
- Prevent rendering over the source. Keep optional labels and nested repetitions.
- **Sign in again** with `paicer login` after upgrading. Garmin sessions replace Garth tokens and password storage.
- Preview sync offline with `--dry-run`. Upload and schedule before replacing existing workouts by ID. A failed remote operation can still require manual cleanup.
- Match reviews by sport and name. Day reviews include all sessions and missing interval pace is null.
- Limit Python source archives to CLI code, the exercise catalog and package metadata.
- Add five evaluation scenarios and distribution smoke tests.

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

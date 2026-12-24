# Paicer CLI reference

Use `paicer --help` to list commands and `paicer COMMAND --help` for options. Set a default plan with `paicer config set plan my-plan.yaml` or pass `--plan PATH` to individual commands.

## Plan format

A plan is a YAML file in Paicer's own terms, with explicit units and no device details. Garmin is one place it can go.

```yaml
- id: w1-tempo
  day: 2
  type: run
  name: "Tempo 3x8 min"
  description: "Controlled, not hard."
  steps:
    - type: warmup
      distance: {value: 2, unit: km}
    - repeat: 3
      steps:
        - type: work
          duration: {value: 8, unit: min}
          target: {type: pace, min: 310, max: 340, unit: sec_per_km}
        - type: recovery
          duration: {value: 2, unit: min}
```

The [plan authoring guide](../guides/plan-authoring.md) covers every field. Other tools can validate plans against the [JSON Schema](../src/paicer/data/plan-v1.schema.json).

## Convert an older plan

Paicer 0.4 and later read only the new format. This runs the converter with the version it was made for, and leaves your installed Paicer alone:

```bash
uv run --no-project --with paicer==0.4.1 https://raw.githubusercontent.com/cvitan-dev/paicer/0.4.1/scripts/migrate_plan.py my-plan.yaml --units imperial
```

This writes `my-plan.v1.yaml` and leaves the original alone. Comments outside the workout steps, shared sessions and wording are kept. The script lists any comment it had to drop, apart from unit notes such as `# 5 mi`, and names the line of anything it cannot convert. If the plan sets weights with `weightValue`, also pass `--load-unit lb` or `--load-unit kg`, whichever your Garmin account shows, because older plans did not record it. Preview the result with `paicer sync all --dry-run --plan my-plan.v1.yaml`. Then replace the original, with a backup, through [`paicer plan apply`](#preview-and-save-an-edit).

## Inspect a week or day

Run `paicer plan show w7` for a dated list of sessions. Use `paicer plan show w7d2 --json` to get every session in the second training slot of week 7, including the structured steps. The slot follows the phase's training days, so day 2 may fall on a different weekday in another phase.

The command validates the complete plan offline. Use `--plan path/to/plan.yaml` to override the configured file. JSON includes the selected workouts in plan order, with YAML aliases resolved and repeat groups preserved. The date is the planned date, independent of Garmin scheduling. Optional sessions beyond the available slots have a null date. `garmin_sync` says whether a session would upload. A missing week or slot returns exit code 1 and a `scope_not_found` error. Scope errors omit `valid` because they describe the request, not the plan.

## Validate a plan

Run `paicer validate` to check the configured plan without writing files, prompting or contacting Garmin. Pass `--plan` to check another file. The command checks the plan against its schema, then consecutive phase and week numbers starting at 1, training slots, unique workout ids, duplicate Garmin names, target ranges and strength exercises. Render, sync and review run these checks on the entire plan before selecting sessions. Partial plans must include sequential phases and weeks starting at 1. It does not assess coaching quality or guarantee Garmin acceptance.

Use `paicer validate --json` for automation. Exit code 0 means all checks passed. Exit code 1 means the plan was unavailable or failed validation. Each error includes a code, a zero-based path and a message.

```json
{"valid":false,"errors":[{"code":"invalid_week","path":"$.phases[0].weeks[0].week","message":"Expected week 1."}]}
```

## Preview and save an edit

Copy the active plan to a separate candidate and edit only the copy. Run `paicer plan apply candidate.yaml` for validation, a diff and a preview token. After agreement, run `paicer plan apply candidate.yaml --commit TOKEN`. Both commands accept `--plan`. If either file changed, preview again. The command saves a unique sibling `.bak` before atomic replacement. To restore, preview the backup as a candidate. The replacement preserves standard permission bits. Backups are owner-only on POSIX and contain personal data. Keep them private.

## Garmin replacement and review

Run `paicer login` in your own terminal before the first sync or Garmin review, including after upgrading from 0.2.x. Repeat to replace an expired session or switch accounts. Sync and review never ask for Garmin credentials. Paicer stores session tokens under `~/.paicer/garmin-session` (or inside `PAICER_HOME`) and no longer saves passwords. Existing keyring entries and legacy Garth tokens remain untouched.

Sync checks the workout library for exact week-prefixed names and stops on ambiguous matches. It uploads and schedules before deleting the previous ID. Renaming a workout creates a new identity. A network failure can leave both copies. Check the reported IDs and calendar before retrying. The offline preview cannot check the remote library.

Using `--no-schedule` replaces matching scheduled workouts with unscheduled library copies. Preview before syncing.

Review requires a configured plan or an explicit `--plan`. Automatic matching requires both name and compatible sport. Missing pace is null. After the plan ends, `paicer review` selects its final week and prints a notice to stderr. Use `paicer review w13` to select another week explicitly. Before the plan starts, the default review stops without contacting Garmin.

Week reviews include `matches`, with the plan's workout id for each session. Day reviews include every session in `sessions` and retain the original fields for single sessions. Rest and skipped entries use `not_synced`. Ambiguous matches list candidate activity IDs. Inspect `intervalsStatus` or `exerciseSetsStatus` before interpreting empty details. A failed fetch does not imply missed training.

## Strength training

Strength sessions sync as structured Garmin workouts with the exercise, set and rep count, and rest timer on each step, so the watch guides you through the session and logs what you actually lifted. Plans can be strength-only or mix lifting with endurance work.

Paicer has its own catalog of 1,846 exercises, each mapped to its Garmin equivalent, and it works offline. Paicer validates every exercise before upload. Garmin would otherwise accept a wrong name and show a generic exercise on the watch. Look ids up with `paicer exercises --search bench`.

Paicer can help you choose exercises, plan sets and reps, and schedule lifting around key runs or rides.

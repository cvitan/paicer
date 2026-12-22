# p**ai**cer

AI-powered training plan manager for runtimes that support Agent Skills. Provide your training goals, schedule, and current experience to create a plan, with structured workouts that sync to your Garmin watch. After each training week, review your Garmin activity data against the plan and adjust targets based on how your body is responding — all through conversation.

**Disclaimer:** This tool is not a substitute for professional coaching or medical advice. Always listen to your body and consult a qualified professional for health or injury concerns.

## Get Started

Install the CLI with Python 3.12 or later. Both plugins require **Paicer CLI 0.4.0 or later**.

```sh
uv tool install 'paicer>=0.4.0'
paicer version
```

After upgrading from 0.3 or earlier, [convert your plan](#convert-an-older-plan). From 0.2.x, also sign in again with `paicer login` before using Garmin.

Choose one installation method per runtime. GitHub supplies both skills and their references. If you installed standalone copies before, move those aside to avoid duplicate skills.

### Codex

Run in your terminal, then start a new local session and ask Paicer to create a plan or review a training week.

```sh
codex plugin marketplace add cvitan/paicer
codex plugin add paicer@paicer
```

### Claude Code

If you already installed the npm-backed plugin, run `claude plugin marketplace update paicer` followed by `claude plugin update paicer@paicer` in your terminal. Restart Claude Code to load the GitHub version.

For a new installation, run these commands inside Claude Code.

```
/plugin marketplace add cvitan/paicer
/plugin install paicer@paicer
```

Then run `/paicer:create-plan` to create a training plan through a guided conversation. The interview adapts to your goals, including strength blocks without a race.

After each week of training, run `/paicer:review-progress` to review your plan progress and make any tweaks if needed. Review is read-only by default. Decide whether to keep training unchanged, save a review note or adjust future sessions. Garmin sync is a separate request.

### Other Agent Skills runtimes

The runtime needs local file and shell access. From a checkout, run `python3 scripts/build_skills.py PATH_TO_SKILLS_DIRECTORY`. Move previous `create-plan` and `review-progress` folders aside first. The installer refuses to overwrite them.

For repeatable checks across runtimes, see the [skill evaluation guide](evals/README.md).

### Plan output options
- **Markdown**
- **HTML** — set up to print 1 wk/page
- **Garmin** — sync scheduled structured workouts

## Strava Enrichment (optional)

Auto-label your Strava activities with your plan. When Garmin syncs a workout to Strava, a small Cloudflare Worker matches it to your plan by date and sport, renames it, and adds a planned-vs-actual description — turning "Afternoon Run" into "Tempo 2x15 min" with the week's targets and your actual stats.

See [`strava-enricher/`](strava-enricher/README.md) for setup.

## CLI Commands

If you prefer to run paicer directly without an agent:

```bash
paicer validate --plan my-plan.yaml            # Check a complete plan offline
paicer render --plan my-plan.yaml               # Generate Markdown
paicer render --html --plan my-plan.yaml        # Generate HTML
paicer sync w7 --dry-run --plan my-plan.yaml    # Preview uploads and dates offline
paicer sync w7 --plan my-plan.yaml              # Sync week 7 to Garmin
paicer sync w7d2 --plan my-plan.yaml            # Sync specific workout
paicer sync p2 --plan my-plan.yaml              # Sync entire phase
paicer exercises --search bench                 # Look up strength exercise ids
```

### Plan format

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

The [plan authoring guide](guides/plan-authoring.md) covers every field. Other tools can validate plans against the [JSON Schema](src/paicer/data/plan-v1.schema.json).

### Convert an older plan

Paicer 0.4 reads only the new format. From a checkout, run:

```bash
uv run python scripts/migrate_plan.py my-plan.yaml --units imperial
```

This writes `my-plan.v1.yaml` and leaves the original alone. Comments outside the workout steps, shared sessions and wording are kept. The script lists any comment it had to drop, apart from unit notes such as `# 5 mi`, and names the line of anything it cannot convert. If the plan sets weights with `weightValue`, also pass `--load-unit lb` or `--load-unit kg`, whichever your Garmin account shows, because older plans did not record it. Preview the result with `paicer sync all --dry-run --plan my-plan.v1.yaml`. Then replace the original, with a backup, through [`paicer plan apply`](#preview-and-save-an-edit).

### Inspect a week or day

Run `paicer plan show w7` for a dated list of sessions. Use `paicer plan show w7d2 --json` to get every session in the second training slot of week 7, including the structured steps. The slot follows the phase's training days, so day 2 may fall on a different weekday in another phase.

The command validates the complete plan offline. Use `--plan path/to/plan.yaml` to override the configured file. JSON includes the selected workouts in plan order, with YAML aliases resolved and repeat groups preserved. The date is the planned date, independent of Garmin scheduling. Optional sessions beyond the available slots have a null date. `garmin_sync` says whether a session would upload. A missing week or slot returns exit code 1 and a `scope_not_found` error. Scope errors omit `valid` because they describe the request, not the plan.

### Validate a plan

Run `paicer validate` to check the configured plan without writing files, prompting or contacting Garmin. Pass `--plan` to check another file. The command checks the plan against its schema, then consecutive phase and week numbers starting at 1, training slots, unique workout ids, duplicate Garmin names, target ranges and strength exercises. Render, sync and review run these checks on the entire plan before selecting sessions. Partial plans must include sequential phases and weeks starting at 1. It does not assess coaching quality or guarantee Garmin acceptance.

Use `paicer validate --json` for automation. Exit code 0 means all checks passed. Exit code 1 means the plan was unavailable or failed validation. Each error includes a code, a zero-based path and a message.

```json
{"valid":false,"errors":[{"code":"invalid_week","path":"$.phases[0].weeks[0].week","message":"Expected week 1."}]}
```

### Preview and save an edit

Copy the active plan to a separate candidate and edit only the copy. Run `paicer plan apply candidate.yaml` for validation, a diff and a preview token. After agreement, run `paicer plan apply candidate.yaml --commit TOKEN`. Both commands accept `--plan`. If either file changed, preview again. The command saves a unique sibling `.bak` before atomic replacement. To restore, preview the backup as a candidate. The replacement preserves standard permission bits. Backups are owner-only on POSIX and contain personal data. Keep them private.

### Garmin replacement and review

Run `paicer login` in your own terminal before the first sync or Garmin review, including after upgrading from 0.2.x. Repeat to replace an expired session or switch accounts. Sync and review never ask for Garmin credentials. Paicer stores session tokens under `~/.paicer/garmin-session` (or inside `PAICER_HOME`) and no longer saves passwords. Existing keyring entries and legacy Garth tokens remain untouched.

Sync checks the workout library for exact week-prefixed names and stops on ambiguous matches. It uploads and schedules before deleting the previous ID. Renaming a workout creates a new identity. A network failure can leave both copies. Check the reported IDs and calendar before retrying. The offline preview cannot check the remote library.

Using `--no-schedule` replaces matching scheduled workouts with unscheduled library copies. Preview before syncing.

Review requires a configured plan or an explicit `--plan`. Automatic matching requires both name and compatible sport. Missing pace is null. After the plan ends, `paicer review` selects its final week and prints a notice to stderr. Use `paicer review w13` to select another week explicitly. Before the plan starts, the default review stops without contacting Garmin.

Week reviews include `matches`, with the plan's workout id for each session. Day reviews include every session in `sessions` and retain the original fields for single sessions. Rest and skipped entries use `not_synced`. Ambiguous matches list candidate activity IDs. Inspect `intervalsStatus` or `exerciseSetsStatus` before interpreting empty details. A failed fetch does not imply missed training.

## Supported Sports

Running, cycling, swimming (pool and open water), track sessions, strength training, and multisport/brick workouts (bike + run with transition tracking). Requires a Garmin watch — multisport needs a compatible model (Fenix, Forerunner 570/970, Enduro).

### Strength training

Strength sessions sync as structured Garmin workouts with the exercise, set and rep count, and rest timer on each step, so the watch guides you through the session and logs what you actually lifted. Plans can be strength-only or mix lifting with endurance work.

Paicer has its own catalog of 1,846 exercises, each mapped to its Garmin equivalent, and it works offline. Paicer validates every exercise before upload — Garmin would otherwise accept a wrong name and show a generic exercise on the watch. Look ids up with `paicer exercises --search bench`.

Plans that include lifting get coaching guidance on splits, set and rep schemes, equipment substitutions, and — the part general lifting advice misses — how to place strength work so it doesn't compromise key runs or rides.



## Release checks

Both marketplaces serve `plugins/paicer` directly from the default branch. Merging changes makes them available to new installs. After editing `guides/` or the reference examples, run `python3 scripts/build_skills.py --refresh` and commit the updated copies. Bump both plugin manifest versions together for plugin updates. Keep the minimum CLI version in both skills aligned with the commands they use.

1. Run `uv sync --locked --group dev`, `uv run --locked pytest` and `uv run --locked ruff check src tests scripts evals`. CI checks the source archive against tracked CLI files, installs the built wheel in a clean Python 3.12 environment and checks both marketplace entries and the bundled skills.
2. Before publishing, run the [five trial scenarios](evals/README.md) with the assembled suite in each intended runtime. Record the runtime, model, commit and outcomes. Synthetic replays only test the grader.
3. On an authorized test account with a fresh session, verify sign-in, upload, scheduling, replacement and cleanup with a uniquely named throwaway workout. Confirm the calendar and library after each operation. Never use an athlete’s active plan for this check.
4. Publish one GitHub release with a tag matching the CLI version in `pyproject.toml` (e.g. `0.4.0`). The release workflow tests and publishes the CLI to PyPI. Verify installation from PyPI. Plugin updates require no additional release or registry. For future CLI dependencies, release the CLI before merging skills that require it.

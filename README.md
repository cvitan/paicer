# p**ai**cer

AI-powered training plan manager for runtimes that support Agent Skills. Provide your training goals, schedule, and current experience to create a plan, with structured workouts that sync to your Garmin watch. After each training week, review your Garmin activity data against the plan and adjust targets based on how your body is responding — all through conversation.

**Disclaimer:** This tool is not a substitute for professional coaching or medical advice. Always listen to your body and consult a qualified professional for health or injury concerns.

## Get Started

These skills require **Paicer CLI 0.3.0 or later** and Python 3.12 or later. Run `paicer version` to check your installation. Until 0.3.0 is published, install the CLI and skills from the same checkout. After upgrading from 0.2.x, run `paicer validate --plan PATH` and sign in again with `paicer login` before using Garmin.

### Portable Agent Skills suite

From the repository root, install the CLI with `uv tool install .`. Then run `python3 scripts/build_skills.py ~/.agents/skills` for Codex or substitute your runtime’s skills directory. This installs both workflows with local guides and examples. Restart your runtime and ask it to create a Paicer plan or review training progress. The runtime needs local file and shell access.

For upgrades, move the previous `create-plan` and `review-progress` folders aside first. The installer refuses to overwrite them. The source templates in `skills/` require assembly before use.

For repeatable checks across runtimes, see the [skill evaluation guide](evals/README.md).

### Claude Code plugin

Install the published suite via the marketplace:

```
/plugin marketplace add cvitan/paicer
/plugin install paicer@paicer
```

Then run `/paicer:create-plan` to create a training plan through a guided conversation. The interview adapts to your goals, including strength blocks without a race.

After each week of training, run `/paicer:review-progress` to review your plan progress and make any tweaks if needed. Review is read-only by default. Decide whether to keep training unchanged, save a review note or adjust future sessions. Garmin sync is a separate request.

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
paicer exercises --search bench                 # Look up Garmin strength exercise names
```

### Inspect a week or day

Run `paicer plan show w7` for a dated list of sessions. Use `paicer plan show w7d2 --json` to get every session in the second training slot of week 7, including the structured Garmin steps. The slot follows the phase's training days, so day 2 may fall on a different weekday in another phase.

The command validates the complete plan offline. Use `--plan path/to/plan.yaml` to override the configured file. JSON includes the selected workouts in plan order, with YAML aliases resolved and repeat groups preserved. The date is the planned date, independent of Garmin scheduling. Optional sessions beyond the available slots have a null date. YAML dates and timestamps appear as ISO 8601 strings. A missing week or slot returns exit code 1 and a `scope_not_found` error. Scope errors omit `valid` because they describe the request, not the plan.

### Validate a plan

Run `paicer validate` to check the configured plan without writing files, prompting or contacting Garmin. Pass `--plan` to check another file. The command checks required fields, consecutive phase and week numbers starting at 1, training slots, workout types, duplicate Garmin names, step identifiers, target ranges, HR zones, weights and strength exercises. Render, sync and review run these checks on the entire plan before selecting sessions. Partial plans must include sequential phases and weeks starting at 1. It does not assess coaching quality or guarantee Garmin acceptance.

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

Week reviews include `matches`. Day reviews include every session in `sessions` and retain the original fields for single sessions. Rest and skipped entries use `not_synced`. Ambiguous matches list candidate activity IDs. Inspect `intervalsStatus` or `exerciseSetsStatus` before interpreting empty details. A failed fetch does not imply missed training.

## Supported Sports

Running, cycling, swimming (pool and open water), track sessions, strength training, and multisport/brick workouts (bike + run with transition tracking). Requires a Garmin watch — multisport needs a compatible model (Fenix, Forerunner 570/970, Enduro).

### Strength training

Strength sessions sync as structured Garmin workouts with the exercise, set and rep count, and rest timer on each step, so the watch guides you through the session and logs what you actually lifted. Plans can be strength-only or mix lifting with endurance work.

Exercise names come from Garmin's own catalog (51 categories, 1,846 exercises), vendored so it works offline. Paicer validates every exercise before upload — a wrong name would otherwise upload without complaint and show as a generic exercise on the watch. Look names up with `paicer exercises --search bench`.

Plans that include lifting get coaching guidance on splits, set and rep schemes, equipment substitutions, and — the part general lifting advice misses — how to place strength work so it doesn't compromise key runs or rides.



## Release checks

1. Run `uv sync --locked --group dev`, `uv run --locked pytest` and `uv run --locked ruff check src tests scripts evals`. CI checks the source archive against tracked CLI files, installs the built wheel in a clean Python 3.12 environment and checks the packed npm archive against the sources.
2. Before publishing, run the [five trial scenarios](evals/README.md) with the assembled suite in each intended runtime. Record the runtime, model, commit and outcomes. Synthetic replays only test the grader.
3. On an authorized test account with a fresh session, verify sign-in, upload, scheduling, replacement and cleanup with a uniquely named throwaway workout. Confirm the calendar and library after each operation. Never use an athlete’s active plan for this check.
4. Publish the CLI release first (tag `0.3.0`). Verify that the CLI installs from PyPI. Then publish the plugin release (tag `plugin-0.3.0`). The plugin workflow checks the minimum CLI from PyPI before publishing the verified tarball.

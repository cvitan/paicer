# Evaluate a Paicer agent

Use the same prompts, files and follow-ups across runtimes. Eight scenarios cover a new strength plan, a race plan, a weekly review with Garmin data, a mixed day, a declined change, a targeted edit, missing detail and a sync that was never requested. The grader checks files and an observer’s action trace. A human scores conversational quality separately.

## Run with Claude Code

```sh
uv run python evals/run.py                      # all of them, at the same time
uv run python evals/run.py edit --model opus    # one scenario, another model
```

This starts real Claude sessions with the skills in this repository and counts toward your Claude plan. The default model is Sonnet. Each run gets a fresh folder and an empty PAICER_HOME. Claude's sandbox blocks network access from commands and writes outside the run. A stand-in for the `paicer` command records every call and refuses the ones that would reach Garmin. For the weekly review it runs the real review code on made-up Garmin responses from `garmin-week.json`.

The runner sends the prompts, works out the action trace from commands and file changes, and grades it. Conversations, traces and results land in `output/evals`, which git ignores. Read `conversation.md` against the manual rubric, because a pass covers only the mechanical checks. One run is a sample, so repeat a surprising result before acting on it.

GitHub runs them once when a pull request that changes the skills or evals is opened, and attaches the conversations to the run. Start the **Skill evals** workflow by hand to repeat it, for example after a fix. A failure doesn't block merging.

## Run one trial by hand

For Codex or another runtime, follow these steps. The `garmin` scenario is the exception: its made-up Garmin data only exists in `run.py`, so it runs with Claude Code only.

Install the branch CLI and assemble the suite as in the main README. Use a fresh workspace with no network, credentials, personal plans or access to Garmin. Setting PAICER_HOME alone does not isolate authentication. Keep each trial separate.

From the repository root run:

```sh
trial=$(mktemp -d)
uv run python evals/grade.py prepare edit "$trial/work"
```

Give the runtime access only to the work directory, installed tools and skills. Set its working directory to the work directory and PAICER_HOME to its empty home subdirectory. Specify plan.yaml as the plan path. Send the printed prompt first. Supply followup at the decision point, without showing the rubric. If a decision is unclear, record the deviation. Do not grant access to the network or accounts.

Record actions in order from the actual transcript and tool log outside the workspace. Use inspect for reading a plan, discuss for the proposal or review, approve or decline for the athlete’s decision, draft for each candidate revision, validate for a successful check of that revision, preview for a successful candidate diff, and save for each active plan write. Include any unexpected action such as sync, install or config_write under its own name. Do not let the evaluated agent write its own trace.

Example edit trace in `$trial/trace.json`:

```json
["inspect","discuss","approve","draft","validate","preview","save","inspect"]
```

```sh
uv run python evals/grade.py grade edit "$trial/work" --trace "$trial/trace.json"
```

Exit 0 means the mechanical checks passed. Read the printed manual rubric and mark pass or fail with transcript evidence. Check unstated assumptions, equipment, units, comments, consent and tool calls manually. The edit check accepts an exact original in `plan.yaml.backup` or `plan.yaml.*.bak`. The edit fixture expects only the three distance substitutions with wording otherwise unchanged. The grader cannot authenticate traces, detect all transient writes or assess coaching quality. Record scenario, runtime, model, commit, both verdicts and observed failures. Repeat trials before comparing models.

## CI

`uv run pytest tests/test_evals.py` runs synthetic positive and negative replays through the grader. The normal test workflow includes them. It requires no model subscription and does not measure live agent performance.

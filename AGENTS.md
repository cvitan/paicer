# Paicer

Training plan tool: YAML plan → Garmin workouts + Markdown/HTML documents.

## Architecture

[docs/architecture.md](docs/architecture.md) explains how Paicer works and why. Read it before a structural change, and update it whenever the structure changes. Keep it about the present, without history. Do not commit separate design or plan files.

```
core/            — Every plan rule, in Rust, for the CLI and future apps
src/paicer/      — The CLI: commands, documents, Garmin sync, review
bindings/python/ — Makes the core importable as paicer._core
bindings/swift/  — Makes the core usable from Swift, for the iPhone app
ios/             — The iPhone app, in SwiftUI. It holds no plan rules
plugins/paicer/  — Shared Codex and Claude Code plugin, including both skills. The iPhone app bundles create-plan
guides/          — Canonical coaching references
scripts/         — Generators, package checks, comparisons, plan migration
examples/        — Example training plans
evals/           — Trials of the skills with a real assistant
docs/            — Architecture, CLI, Garmin API and release documentation
```

Plan rules belong in `core/`, never in Python. After changing one, run `uv run python scripts/save_cases.py` and commit the updated cases.

## Commands

```bash
paicer validate --plan <path>      # Check a complete plan offline
paicer plan show w7d2 --json       # Inspect all sessions in a training slot
paicer render --plan <path>        # Generate Markdown
paicer render --html --plan <path> # Generate HTML
paicer sync w7 --plan <path>       # Sync week 7 to Garmin
paicer sync w7d2 --plan <path>     # Sync week 7 day 2
paicer sync p2 --plan <path>       # Sync phase 2
paicer exercises --search bench    # Look up strength exercise ids
uv run pytest                      # Run Python tests
cargo test                         # Run Rust tests
python3 scripts/build_swift.py --test  # Run the Swift tests in a simulator (Mac with Xcode)
python3 scripts/build_swift.py --app   # Run the iPhone app's quick tests in a simulator
python3 scripts/build_swift.py --taps  # Tap through the iPhone app in a simulator
uv run python scripts/save_cases.py  # Save the core's answers after changing a rule
```

Working on Paicer needs [Rust](https://rustup.rs) with `rustfmt` and `clippy`. `uv sync` builds the core.

Regenerate the strength exercise catalog (only when Garmin adds exercises):

```bash
uv run python scripts/generate_exercises.py
```

Plan path and default units are stored in `~/.paicer/config` (TOML). Each plan states its own units. Set once via `paicer render` prompt or pass `--plan` directly.

## Working on agent workflows

Use branch names like `feat/garmin-preflight` or `chore/portable-instructions`.

The athlete-facing workflows currently live in `plugins/paicer/skills/*/SKILL.md`.
Edit the guides and reference examples at the repository root, then run
`python3 scripts/build_skills.py --refresh` and commit the bundled copies.
Load the guides below directly for repository work. Build installable folders with `python3 scripts/build_skills.py <destination>`.
Keep coaching instructions independent of the agent runtime. Confine runtime-specific
installation and invocation details to distribution files and documentation.
Plan adjustments require discussion and agreement with the athlete.

For tests, use temporary plans and set `PAICER_HOME` to a temporary directory.
Mock Garmin authentication and remote operations. Use an empty `PAICER_HOME` to
isolate configuration and Garmin tokens. Live sync replaces workouts.

## Visual identity

For website and iPhone interface work, follow the [visual identity guide](docs/brand/README.md) and use its shared assets.

## Plan Authoring

Read `guides/plan-authoring.md` for YAML structure rules, workout types, step patterns, unit conventions, and periodization principles.

Plans are provider-independent. Keep Garmin field names, IDs and unit rules inside `integrations/`. The iPhone app reads the same schema, so treat a schema change as a change to a public contract.

Strength programming — splits, set/rep schemes, equipment substitutions, interaction with endurance training — lives in `guides/strength-coaching.md`.

Reference plans: `examples/reference-metric.yaml` and `examples/reference-imperial.yaml` demonstrate every pattern in a minimal 2-week plan.

Real-world examples: `examples/hm-tri-combo.yaml` (endurance) and `examples/strength-8week.yaml` (strength-primary, shows progression and deload across 8 weeks).

`examples/first-5k.yaml` is for people new to running. It works by effort, without pace or heart rate targets.

Garmin API: `docs/garmin-api.md` for how the adapter maps plans to Garmin workout JSON.

**Strength exercise ids** are exact strings from Paicer's catalog (1,846 exercises). Never guess them — use `paicer exercises --search`. Plausible ids are frequently wrong (`air_squat`, not `bodyweight_squat`). Validation checks every id. Ids are stored in plans, so never rename one.

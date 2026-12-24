# p**ai**cer

Paicer is an AI-powered training plan manager for Claude Code and Codex. Share your goals, schedule, and current fitness level to create a personalized plan with structured workouts you can sync to your Garmin watch.

After each training week, review your Garmin activity data against the plan and adjust your targets based on how your body is responding. If you train without Garmin, you can describe how your workouts went instead.

**Disclaimer:** This tool is not a substitute for professional coaching or medical advice. Always listen to your body and consult a qualified professional for health or injury concerns.

## Get started

Install the CLI with [uv](https://docs.astral.sh/uv/) and Python 3.12 or later, then add the plugin to your preferred assistant.

```sh
uv tool install paicer
```

### Claude Code

```sh
claude plugin marketplace add cvitan-dev/paicer
claude plugin install paicer@paicer
```

### Codex

```sh
codex plugin marketplace add cvitan-dev/paicer
codex plugin add paicer@paicer
```

## Usage

### Create a plan

> Use Paicer to help me train for a half marathon in October. I can run four days a week and want to keep lifting twice a week.

Paicer asks about your recent training and helps you fit the sessions into your week. Once you agree on a schedule, it saves your plan locally as a YAML file.

### Review progress

> Friday’s long run felt harder than expected. Can we review the week and talk about what to change?

Use Garmin activities or describe the sessions yourself. Paicer proposes adjustments and waits for your approval before changing the plan.

### Garmin Connect (optional)

To follow structured workouts on your Garmin watch, sign in from your terminal and preview the first week. Replace `my-plan.yaml` with the path to your plan.

```sh
paicer login
paicer sync w1 --dry-run --plan my-plan.yaml
```

Run `paicer sync w1 --plan my-plan.yaml` to upload and schedule the workouts. Sync replaces Garmin workouts with matching week-prefixed names.

### CLI

These commands use your active plan. Set it with `paicer config set plan my-plan.yaml` or pass `--plan` to select a file.

```sh
paicer validate                  # Check your plan
paicer plan show w3              # View week 3
paicer render                    # Generate Markdown
paicer render --html             # Generate HTML to read or print
paicer sync w3d2                 # Sync the second training day of week 3
paicer review w3                 # Review Garmin activities for week 3
paicer exercises --search squat  # Find strength exercises
```

## Supported sports

Running, track, cycling, swimming, strength training and multisport. Following a multisport workout on your watch requires a Garmin model that supports structured multisport workouts.

### Convert an older plan

If you used Paicer 0.3 or earlier, [convert your plan](docs/cli.md#convert-an-older-plan) before opening it in 0.4. The original file stays intact.

## Documentation

- [Example plans](examples/) and [plan format](guides/plan-authoring.md)
- [CLI reference](docs/cli.md) and [Garmin sync](docs/cli.md#garmin-replacement-and-review)
- [Upgrading and other installation options](docs/installation.md)
- [Changelog](CHANGELOG.md)

## License

Paicer is free and open source under the [GNU Affero General Public License, version 3](LICENSE). You may use, change and share it. If you share a changed version, or let people use one over a network, they must get its source code under the same license.

- Plans you make with Paicer are yours.
- The license doesn't cover the Paicer name, logo and icon. Please give your own version another name and look.
- Versions up to 0.5.0 were released under the MIT license, which still applies to them.

Copyright (c) 2026 Tome Cvitan. See [CONTRIBUTING.md](CONTRIBUTING.md) before you send a change.

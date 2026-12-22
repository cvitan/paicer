# paicer-claude-plugin

Claude Code skills for [paicer](https://github.com/cvitan/paicer) — create and sync training plans to Garmin Connect.

## Install

```
/plugin marketplace add cvitan/paicer
/plugin install paicer@paicer
```

## Skills

After installing, type `/create-plan` or `/review-progress` in Claude Code (skills appear without the `paicer:` prefix in the autocomplete list, but both forms work):

- `/create-plan` — Interview-driven plan creation; syncs workouts to Garmin Connect on request
- `/review-progress` — Compare Garmin activities or a self-report with the plan. Agree on changes before saving

Covers running, cycling, swimming, track, strength training, and multisport. Strength plans get programming guidance on splits, set and rep schemes, and how lifting interacts with endurance training.

## Requirements

- [Claude Code](https://claude.ai/code)
- [paicer CLI](https://pypi.org/project/paicer/) 0.3.0 or later with `validate`, `plan show`, `plan apply` and `sync --dry-run`. Check command help before use.
- Garmin Connect account (optional — for workout sync)

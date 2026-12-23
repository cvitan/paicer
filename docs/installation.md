# Installation notes

See [Get started](../README.md#get-started) for a fresh install. The current plugins require Paicer 0.4.0 or later. Run `paicer version` to check.

## Upgrading

If you installed the CLI with uv, run `uv tool upgrade paicer`. If you installed with pip, run `python -m pip install --upgrade paicer`.

For plans from 0.3 or earlier, [convert your plan](cli.md#convert-an-older-plan). From 0.2.x, also sign in again with `paicer login` before using Garmin.

If you already installed an earlier version of the Claude Code plugin, run `claude plugin marketplace update paicer` followed by `claude plugin update paicer@paicer` in your terminal. Restart Claude Code to load the GitHub version.

If you previously installed standalone skills, move those copies aside before installing a plugin to avoid duplicates.

## Other Agent Skills runtimes

Paicer follows the [Agent Skills standard](https://agentskills.io). Other runtimes need local file access and a shell that can run the Paicer CLI. We’ve tested Claude Code and Codex. From a checkout, run `python3 scripts/build_skills.py PATH_TO_SKILLS_DIRECTORY`. Move previous `create-plan` and `review-progress` folders aside first. The installer refuses to overwrite them.

For repeatable checks across runtimes, see the [skill evaluation guide](../evals/README.md).

# Installation notes

See [Get started](../README.md#get-started) for a fresh install. The current plugins require Paicer 0.4.0 or later. Run `paicer version` to check.

## Systems

Paicer comes ready to use on a Mac with an Apple chip, on Windows with an Intel or AMD processor, and on common Linux systems with an Intel, AMD or 64-bit ARM processor.

On other systems, such as a Mac with an Intel chip, Alpine Linux, Windows on ARM or a 32-bit Raspberry Pi, your computer builds Paicer while installing. That needs [Rust](https://rustup.rs). Install it first, then install Paicer as usual.

## Upgrading

If you installed the CLI with uv, run `uv tool upgrade paicer`. If you installed with pip, run `python -m pip install --upgrade paicer`.

For plans from 0.3 or earlier, [convert your plan](cli.md#convert-an-older-plan). From 0.2.x, also sign in again with `paicer login` before using Garmin.

The CLI and the plugin update separately, so [update the plugin](#updating-the-plugin) too.

If you previously installed standalone skills, move those copies aside before installing a plugin to avoid duplicates.

## Updating the plugin

**Claude Code** doesn't update this plugin on its own unless you turn that on. Run `/plugin`, open **Marketplaces**, select `paicer` and turn on auto-update. To update by hand, run these commands and restart Claude Code:

```bash
claude plugin marketplace update paicer
claude plugin update paicer@paicer
```

**Codex** gets the latest version when you refresh the marketplace. Start a new session afterwards:

```bash
codex plugin marketplace upgrade paicer
```

## Other Agent Skills runtimes

Paicer follows the [Agent Skills standard](https://agentskills.io). Other runtimes need local file access and a shell that can run the Paicer CLI. We’ve tested Claude Code and Codex. From a checkout, run `python3 scripts/build_skills.py PATH_TO_SKILLS_DIRECTORY`. Move previous `create-plan` and `review-progress` folders aside first. The installer refuses to overwrite them.

For repeatable checks across runtimes, see the [skill evaluation guide](../evals/README.md).

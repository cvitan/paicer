import io
import sys

import click
from . import __version__


VALID_KEYS = {
    "plan": (str, None),
    "units": (str, ["metric", "imperial"]),
    "format": (str, ["a4", "letter"]),
    "swim_tracking": (str, ["auto", "drill"]),
}


@click.group()
def cli():
    """Paicer — training plan tool."""
    pass


@cli.command()
def version():
    """Show paicer version."""
    click.echo(f"paicer {__version__}")


@cli.command()
def login():
    """Sign in to Garmin from a trusted terminal and save a session."""
    from .integrations.garmin import GarminIntegration

    if not sys.stdin.isatty():
        raise click.ClickException("Run paicer login in an interactive terminal.")
    email = click.prompt("Garmin email")
    password = click.prompt("Garmin password", hide_input=True)
    try:
        GarminIntegration().login(
            email, password, lambda: click.prompt("Garmin MFA code", hide_input=True)
        )
    except Exception as exc:
        raise click.ClickException(
            "Garmin sign-in or session storage failed. Check credentials, network and permissions."
        ) from exc
    click.echo("Garmin session saved.")


@cli.group()
def config():
    """View or update paicer configuration."""
    pass


@config.command("set")
@click.argument("key")
@click.argument("value")
def config_set(key, value):
    """Set a configuration value.

    Keys: plan, units (metric/imperial), format (a4/letter), swim_tracking (auto/drill)
    """
    from pathlib import Path
    from .config import read_config, write_config
    if key not in VALID_KEYS:
        raise click.BadParameter(f"Unknown key '{key}'. Valid keys: {', '.join(VALID_KEYS)}")
    _, allowed = VALID_KEYS[key]
    if allowed and value not in allowed:
        raise click.BadParameter(f"Invalid value '{value}' for '{key}'. Allowed: {', '.join(allowed)}")
    if key == "plan":
        p = Path(value).expanduser()
        if not p.exists() or p.is_dir():
            raise click.BadParameter(f"Not a valid file path: {value}")
        value = str(p.resolve())
    cfg = read_config()
    cfg[key] = value
    write_config(cfg)
    click.echo(f"{key} = {value}")


@config.command("show")
def config_show():
    """Show current configuration."""
    from .config import read_config, _config_path
    path = _config_path()
    if not path.exists():
        click.echo("No config file found.")
        return
    for k, v in read_config().items():
        if k in VALID_KEYS:
            click.echo(f"{k} = {v}")


@cli.command()
@click.option("--html", is_flag=True, help="Render as HTML instead of Markdown")
@click.option(
    "--format", "fmt",
    type=click.Choice(["a4", "letter"]),
    default=None,
    help="Paper format for HTML output (default: your configured format, else a4 for metric plans and letter for imperial)",
)
@click.option("-o", "--output", type=click.Path(), default=None, help="Output path (default: <plan_dir>/<plan_stem>.md/.html)")
@click.option("--plan", "plan_path", type=click.Path(exists=True), default=None, help="Path to plan YAML (overrides config)")
def render(html, fmt, output, plan_path):
    """Render training plan to Markdown or HTML. Writes next to the plan file by default; echoes the output path."""
    from .config import get_plan_path, prompt_and_save_plan_path
    from .render import render_plan

    if plan_path is None:
        plan_path = get_plan_path()
    if plan_path is None:
        plan_path = prompt_and_save_plan_path()

    result = render_plan(plan_path, html=html, paper_format=fmt)

    from pathlib import Path
    if output is None:
        stem = Path(plan_path).stem
        ext = ".html" if html else ".md"
        output = str(Path(plan_path).parent / (stem + ext))

    try:
        if Path(output).exists() and Path(output).samefile(plan_path):
            raise click.ClickException("Output would overwrite the source plan. Choose another path.")
        Path(output).write_text(result, encoding="utf-8")
    except OSError as exc:
        raise click.ClickException(str(exc)) from exc
    click.echo(output)


@cli.command()
@click.argument("scope")
@click.option("--dry-run", is_flag=True, help="Preview uploads and dates offline without contacting Garmin")
@click.option("--no-schedule", is_flag=True, help="Replace matching workouts with unscheduled library copies, even if previously scheduled")
@click.option("--plan", "plan_path", type=click.Path(exists=True), default=None, help="Path to plan YAML (overrides config)")
def sync(scope, no_schedule, plan_path, dry_run):
    """Sync workouts to Garmin Connect.

    SCOPE: p1 (phase 1), w7 (week 7), w7d2 (week 7 day 2), or all
    """
    from .config import get_plan_path, prompt_and_save_plan_path
    from .sync import run_sync

    if plan_path is None:
        plan_path = get_plan_path()
    if plan_path is None:
        if dry_run:
            raise click.UsageError("No plan configured. Pass --plan for an offline preview.")
        plan_path = prompt_and_save_plan_path()

    run_sync(plan_path, scope, no_schedule, dry_run=dry_run)


@cli.command()
@click.option("--search", "term", default=None, help="Find exercises matching a substring")
@click.option("--category", "category", default=None, help="List all exercises in one category")
def exercises(term, category):
    """Look up exercise ids for strength workouts.

    Plans need the exact id. With no options, lists every category and its
    exercise count.
    """
    from . import _core

    if term and category:
        raise click.BadParameter("Use --search or --category, not both.")

    if term:
        results = _core.search(term)
        if not results:
            raise click.ClickException(f"No exercises matching '{term}'.")
        click.echo("\n".join(results))
        return

    if category:
        names = _core.in_category(category)
        if not names:
            close = _core.suggest(category.lower(), [name for name, _ in _core.categories()])
            hint = f" — did you mean {close!r}" if close else ""
            raise click.ClickException(f"Unknown category '{category}'{hint}")
        click.echo("\n".join(names))
        return

    for name, count in _core.categories():
        click.echo(f"{name} ({count})")


@cli.command()
@click.argument("scope", required=False, default=None, metavar="[SCOPE]")
@click.option("--plan", "plan_path", type=click.Path(exists=True), default=None, help="Path to plan YAML (overrides config)")
def review(scope, plan_path):
    """Fetch Garmin activity data for a plan week or individual workout.

    SCOPE examples: w3 (week 3), w3d2 (week 3 day 2).
    Defaults to the most recently completed week, or the final week after the plan ends.
    Outputs JSON to stdout.
    """
    import json
    import re
    from .review_data import default_review_week, build_review
    plan_data = _checked_plan(plan_path, False)

    week_num = None
    day_num = None
    if scope:
        m = re.fullmatch(r"w(\d+)(?:d(\d+))?", scope, re.IGNORECASE)
        if not m:
            raise click.BadParameter(f"Invalid scope '{scope}'. Use w3 or w3d2.")
        week_num = int(m.group(1))
        if week_num < 1:
            raise click.BadParameter(f"Week number must be >= 1, got {week_num}.")
        day_num = int(m.group(2)) if m.group(2) else None

    try:
        if week_num is None:
            week_num, note = default_review_week(plan_data)
            if note:
                click.echo(note, err=True)
        output = build_review(plan_data, week_num, day_num)
    except (ValueError, OverflowError) as exc:
        raise click.ClickException(str(exc)) from exc
    click.echo(json.dumps(output, indent=2))


def main():
    # Windows gives output that another program reads, such as a coding agent,
    # an older encoding. Without this, printing ✓ or emoji ends in an error.
    for stream in (sys.stdout, sys.stderr):
        # A program that starts Paicer can also remove or replace them. Windows
        # calls discarded output (NUL) a terminal, and real ones use UTF-8 there.
        if isinstance(stream, io.TextIOWrapper) and (
            sys.platform == "win32" or not stream.isatty()
        ):
            stream.reconfigure(encoding="utf-8", errors=stream.errors)
    cli()


@cli.command()
@click.option("--plan", "plan_path", type=click.Path(), help="Plan YAML (defaults to configured plan)")
@click.option("--json", "as_json", is_flag=True, help="Print structured diagnostics")
def validate(plan_path, as_json):
    """Check a complete plan offline without saving files or prompting."""
    import json

    _checked_plan(plan_path, as_json)
    click.echo(
        json.dumps({"valid": True, "errors": []}) if as_json else "Plan is valid."
    )


def _fail_plan(errors, as_json, *, scope_error=False):
    import json

    if as_json:
        payload = {"errors": errors}
        if not scope_error:
            payload["valid"] = False
        click.echo(json.dumps(payload))
    else:
        for error in errors:
            click.echo(f"{error['path']}: {error['message']}", err=True)
    raise click.exceptions.Exit(1)


def _plan_path(plan_path, as_json):
    from .config import get_plan_path

    try:
        path = plan_path if plan_path is not None else get_plan_path()
    except (ValueError, OSError) as exc:
        _fail_plan(
            [{"code": "config_error", "path": "$", "message": str(exc)}], as_json
        )
    if not isinstance(path, str) or not path:
        _fail_plan(
            [
                {
                    "code": "missing_plan",
                    "path": "$",
                    "message": "Pass --plan or configure a plan.",
                }
            ],
            as_json,
        )
    return path


def _checked_plan(plan_path, as_json):
    from .validation import load_checked_plan

    data, errors = load_checked_plan(_plan_path(plan_path, as_json))
    if errors:
        _fail_plan(errors, as_json)
    return data


@cli.group()
def plan():
    """Inspect the local training plan."""


@plan.command()
@click.argument("scope")
@click.option(
    "--plan", "plan_path", type=click.Path(), help="Override the configured plan"
)
@click.option(
    "--json", "as_json", is_flag=True, help="Include structured workout details"
)
def show(scope, plan_path, as_json):
    """Show a week (w3) or all sessions in a training slot (w3d2) offline."""
    import json
    import re
    import textwrap
    from .validation import show_workouts

    match = re.fullmatch(r"w([1-9][0-9]*)(?:d([1-9][0-9]*))?", scope, re.IGNORECASE)
    if not match:
        _fail_plan(
            [
                {
                    "code": "invalid_scope",
                    "path": "scope",
                    "message": "Use w3 or w3d2 with positive numbers.",
                }
            ],
            as_json,
            scope_error=True,
        )
    week, day = (int(number) if number else None for number in match.groups())
    result, errors = show_workouts(_plan_path(plan_path, as_json), week, day)
    if errors:
        _fail_plan(errors, as_json)
    if result is None:
        _fail_plan(
            [
                {
                    "code": "scope_not_found",
                    "path": "scope",
                    "message": f"No workouts found for {scope}.",
                }
            ],
            as_json,
            scope_error=True,
        )
    if as_json:
        click.echo(json.dumps(result, indent=2))
        return
    click.echo(f"{result['plan']} — {result['phase_name']} — Week {result['week']}")
    for workout in result["workouts"]:
        optional = " (optional)" if workout["optional"] else ""
        click.echo(
            f"Day {workout['day']} | {workout['date'] or 'Unscheduled'} | {workout['name']}{optional}"
        )
        click.echo(textwrap.indent(workout["description"].rstrip(), "  "))


@plan.command("apply")
@click.argument("candidate", type=click.Path(exists=True, dir_okay=False))
@click.option("--plan", "plan_path", type=click.Path(exists=True, dir_okay=False))
@click.option("--commit", "approval", metavar="TOKEN", help="Apply the exact preview after agreement.")
def apply_plan(candidate, plan_path, approval):
    """Validate and preview a separate candidate. Only --commit writes the plan."""
    from .config import get_plan_path
    from .edits import update_plan

    try:
        path = plan_path if plan_path is not None else get_plan_path()
        if not path:
            raise ValueError("Pass --plan or configure a plan.")
        click.echo(update_plan(path, candidate, approval))
    except (OSError, ValueError) as exc:
        raise click.ClickException(str(exc)) from exc

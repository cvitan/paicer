"""HTML formatter."""

import re

import markdown

from ..plan_utils import (
    calculate_workout_date,
    calculate_week_dates,
    calculate_phase_dates,
    extract_step_lines,
    strength_exercise_names,
    format_display_date,
    race_marker,
    SPORT_LABELS,
)
from .base import DocumentFormatter

# Colors and type follow the website (site/style.css), on a light background.
STYLE = """
    :root { --bg: #f3f6fb; --panel: #fff; --line: #dfe6f0; --ink: #0f1b2e; --muted: #52627a; --link: #2b62b0; --coral: #ff6b57; --coral-ink: #c23a26; color-scheme: light; }
    * { box-sizing: border-box; }
    html { -webkit-text-size-adjust: 100%; }
    body { margin: 0 auto; max-width: 960px; padding: 40px 28px 64px; background: var(--bg); color: var(--ink); font: 15px/1.5 "Helvetica Neue",Helvetica,Arial,sans-serif; -webkit-font-smoothing: antialiased; }
    .plan-title { font-size: 2.3rem; font-weight: 700; letter-spacing: -.03em; line-height: 1.1; text-wrap: balance; }
    .subtitle { color: var(--muted); margin: 8px 0 28px; }
    .overview-section { background: var(--panel); border-radius: 18px; padding: 24px 28px; }
    h1, h2 { font-size: 1.3rem; letter-spacing: -.02em; line-height: 1.2; margin: 28px 0 8px; }
    .overview-section>:first-child { margin-top: 0; }
    .overview-section>:last-child { margin-bottom: 0; }
    .overview-section p { margin: 0 0 8px; }
    .overview-section ul { margin: 0 0 12px; padding-left: 20px; }
    .overview-section li::marker { color: var(--coral); }
    .overview-section table { border-collapse: collapse; }
    .overview-section th { text-align: left; color: var(--muted); font-weight: 600; padding: 6px 20px 6px 0; }
    .overview-section td { border-top: 1px solid var(--line); padding: 7px 20px 7px 0; }
    .week-page { margin-top: 44px; }
    .phase-note { margin-top: 14px; padding: 0 20px; color: var(--muted); font-size: .85rem; }
    .phase-title { font-weight: 600; }
    .phase-description p, .week-description p { margin: 0; }
    .phase-description ul, .phase-description ol, .week-description ul, .week-description ol { margin: 0; padding-left: 20px; }
    .week-header { padding: 0 20px 14px; }
    .week-title { font-size: 1.6rem; font-weight: 700; letter-spacing: -.025em; line-height: 1.2; margin-bottom: 4px; }
    .workout-table { width: 100%; border-collapse: separate; border-spacing: 0; background: var(--panel); border-radius: 18px; overflow: hidden; }
    .workout-table th { background: var(--ink); color: #fff; text-align: left; font-weight: 600; font-size: .9rem; padding: 10px 16px; }
    .workout-table td { vertical-align: top; padding: 14px 16px; border-top: 1px solid var(--line); }
    .workout-table tr:nth-child(2) td { border-top: 0; }
    .workout-table tr.same-day td { border-top: 0; padding-top: 0; }
    .workout-table th:first-child { width: 46px; text-align: center; }
    .workout-table th:nth-child(2) { width: 220px; }
    .workout-table td:first-child::before { content: ""; display: block; width: 16px; height: 16px; border: 1.5px solid #9fb0c9; border-radius: 5px; margin: 3px auto 0; }
    .workout-name { color: var(--muted); font-size: .9rem; }
    .workout-day { font-weight: 700; letter-spacing: -.01em; }
    .workout-steps { margin: 8px 0 0; padding-left: 20px; color: var(--muted); font-size: .93rem; }
    .workout-steps ul { padding-left: 16px; }
    .exercise-list { margin-top: 6px; color: var(--muted); font-size: .93rem; }
    .exercise-label { font-weight: 600; color: var(--ink); }
    .race-strategy { margin-top: 10px; background: #fff0ed; border: 1px solid #f3cfc8; border-radius: 12px; padding: 12px 16px; }
    .race-strategy-header { font-weight: 700; color: var(--coral-ink); }
    .race-strategy-notes p { margin: 0; }
    .race-strategy-notes ul, .race-strategy-notes ol { margin: 0; padding-left: 20px; }
    .race-strategy-target, .race-strategy-notes { color: var(--muted); font-size: .93rem; margin-top: 4px; }
    html { scroll-behavior: smooth; }
    .week-page { scroll-margin-top: 16px; }
    .jump { display: grid; grid-template-columns: max-content 1fr; gap: 4px 24px; align-items: baseline; margin: 0 0 24px; }
    .jump-phase { font-weight: 600; }
    .jump-weeks { color: var(--muted); }
    .jump-weeks a { display: inline-block; min-width: 32px; padding: 4px 2px; text-align: center; font-variant-numeric: tabular-nums; }
    .jump a, .to-top { color: var(--link); text-decoration: none; }
    .jump a:hover, .to-top:hover { text-decoration: underline; text-underline-offset: 3px; }
    a:focus-visible { outline: 3px solid var(--coral); outline-offset: 2px; border-radius: 6px; }
    .week-title { display: flex; justify-content: space-between; align-items: baseline; gap: 12px; }
    .to-top { font-size: .9rem; font-weight: 400; letter-spacing: 0; white-space: nowrap; }
    @media (prefers-reduced-motion:reduce) {
      html { scroll-behavior: auto; }
    }
    @media screen and (max-width:640px) {
      .jump { grid-template-columns: 1fr; gap: 0; }
      .jump-weeks { margin-bottom: 10px; }
      .jump-weeks a { min-width: 27px; }
      body { padding: 24px 14px 40px; font-size: 16px; }
      .plan-title { font-size: 1.9rem; }
      .overview-section { padding: 18px; }
      .phase-note { padding: 0 4px; }
      .week-header { padding: 0 4px 12px; }
      .workout-table, .workout-table tbody, .workout-table tr { display: block; }
      .workout-table tr:first-child { display: none; }
      .workout-table tr { padding: 14px 16px; border-top: 1px solid var(--line); }
      .workout-table tr:nth-child(2) { border-top: 0; }
      .workout-table tr.same-day { border-top: 0; padding-top: 0; }
      .workout-table td { display: block; padding: 0; border: 0; }
      .workout-table td:first-child { display: none; }
      .workout-table td+td+td { margin-top: 4px; }
    }
    @media print {
      html { font-size: 12px; }
      .jump, .to-top { display: none; }
      * { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
      body { background: #fff; max-width: none; padding: 0; font-size: 12px; line-height: 1.38; }
      .overview-page { break-after: page; }
      .overview-section { padding: 0; }
      .week-page { margin: 0; break-after: page; break-inside: avoid; display: flex; flex-direction: column; min-height: calc(var(--page-height) - .2in); }
      .week-page:last-child { break-after: auto; }
      .plan-title { font-size: 26px; }
      .subtitle { margin: 5px 0 18px; }
      .phase-note { margin-top: auto; padding: 8px 14px 0; font-size: 10.5px; color: #6b7685; }
      .week-header { padding: 0 14px 8px; }
      .week-title { font-size: 19px; }
      .workout-table { border: 1px solid #cdd7e5; border-radius: 10px; }
      .workout-table th { padding: 5px 12px; }
      .workout-table td { padding: 5.5px 12px; }
      .workout-table th:first-child { width: 36px; }
      .workout-table th:nth-child(2) { width: 175px; }
      .workout-table td:first-child::before { width: 12px; height: 12px; border-radius: 3.5px; border-color: var(--ink); margin-top: 2px; }
      .workout-table tr { break-inside: avoid; }
      .workout-steps, .exercise-list, .race-strategy { margin-top: 3px; }
      .workout-steps li { line-height: 1.28; }
      .race-strategy { padding: 6px 12px; border-radius: 8px; }
    }
"""


class HTMLFormatter(DocumentFormatter):
    """Renders a training plan as HTML for phones, computers and paper."""

    def __init__(self, paper_format: str = "letter"):
        """Initialize with paper format.

        Args:
            paper_format: 'letter' or 'a4'
        """
        self.paper_format = paper_format

        # Paper size settings
        if paper_format == "a4":
            self.page_size = "A4"
            self.margin = "1.5cm"
            self.page_height = "26.7cm"  # inside the margins
        else:  # letter
            self.page_size = "letter"
            self.margin = "0.5in"
            self.page_height = "10in"

    def render(self, plan_data: dict) -> str:
        """Generate HTML from plan data."""
        plan = plan_data["plan"]
        phases = plan_data["phases"]
        start_date = plan["start_date"]
        global_training_days = plan["training_days"]

        html = []

        # HTML header with CSS
        html.append("<!DOCTYPE html>")
        html.append("<html lang='en'>")
        html.append("<head>")
        html.append("  <meta charset='UTF-8'>")
        html.append(
            "  <meta name='viewport' content='width=device-width, initial-scale=1.0'>"
        )
        html.append(f"  <title>{plan['name']}</title>")
        html.append("  <style>")
        html.append(f"    @page {{ size: {self.page_size}; margin: {self.margin}; }}")
        html.append(f"    :root {{ --page-height: {self.page_height}; }}")
        html.append(STYLE)
        html.append("  </style>")
        html.append("</head>")
        html.append("<body>")

        # Overview page
        html.append("  <div class='overview-page'>")
        html.append(f"    <div class='plan-title'>{plan['name']}</div>")
        html.append(
            f"    <div class='subtitle'>Plan Start: {start_date} • Training Days: {', '.join([['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d - 1] for d in global_training_days])}</div>"
        )
        html.append(_week_links(phases))

        html.append("    <div class='overview-section'>")
        html.append(f"      {_markdown(plan['overview'])}")
        html.append("    </div>")
        html.append("  </div>")

        # Phases
        for phase in phases:
            phase_training_days = phase.get("training_days", global_training_days)
            phase_dates = calculate_phase_dates(start_date, phase["weeks"])

            # Weeks (one per page)
            for week in phase["weeks"]:
                week_num = week["week"]
                week_dates = calculate_week_dates(start_date, week_num)

                html.append(f"  <div class='week-page' id='week-{week_num}'>")

                # Week header
                html.append("    <div class='week-header'>")
                html.append(
                    f"      <div class='week-title'>Week {week_num}: {week_dates}<a class='to-top' href='#'>All weeks</a></div>"
                )
                html.append(
                    f"      <div class='week-description'>{_markdown(week['description'])}</div>"
                )
                html.append("    </div>")

                # Workouts table
                html.append("    <table class='workout-table'>")
                html.append("      <tr>")
                html.append("        <th>✓</th>")
                html.append("        <th>Workout</th>")
                html.append("        <th>Details</th>")
                html.append("      </tr>")

                weekday_names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                prev_day = None

                for workout in week["workouts"]:
                    day_num = workout.get("day")
                    is_optional = workout.get("optional", False)

                    # Skip non-optional workouts beyond training_days range
                    if day_num and day_num > len(phase_training_days) and not is_optional:
                        continue

                    # A second workout on the same day joins the row above
                    same_day = day_num is not None and day_num == prev_day
                    row_class = " class='same-day'" if same_day else ""

                    desc = workout["description"]
                    workout_title = _workout_title(workout)
                    if same_day and is_optional:
                        workout_title += " (Optional)"

                    html.append(f"      <tr{row_class}>")
                    html.append("        <td></td>")
                    if day_num and not same_day:
                        if day_num <= len(phase_training_days):
                            workout_date = calculate_workout_date(
                                start_date, week_num, day_num, phase_training_days
                            )
                            display_date = format_display_date(workout_date)
                            day_label = weekday_names[phase_training_days[day_num - 1] - 1]
                            title_display = (
                                f"{workout_title} (Optional)" if is_optional else workout_title
                            )
                            html.append(
                                f"        <td><div class='workout-name'>{day_label} ({display_date})</div><div class='workout-day'>{title_display}</div></td>"
                            )
                        else:
                            html.append(
                                f"        <td><div class='workout-name'>Optional</div><div class='workout-day'>{workout_title}</div></td>"
                            )
                    else:
                        html.append(
                            f"        <td><div class='workout-day'>{workout_title}</div></td>"
                        )
                    # Build description cell content
                    desc_html = desc

                    # Race strategy callout — prominent for race workouts
                    strategy = workout.get("race_strategy")
                    if strategy:
                        desc_html += "<div class='race-strategy'>"
                        desc_html += "<div class='race-strategy-header'>Race Strategy</div>"
                        one_liner = strategy.get("one_liner")
                        if one_liner:
                            desc_html += f"<div class='race-strategy-rule'><strong>The rule:</strong> {one_liner}</div>"
                        unit, value = race_marker(strategy["cap_release"])
                        desc_html += (
                            f"<div>HR cap <strong>{strategy['hr_cap']}</strong> until {unit} "
                            f"<strong>{value}</strong>, then lift and push.</div>"
                        )
                        target_time = strategy.get("target_time")
                        target_pace = strategy.get("target_pace")
                        if target_time or target_pace:
                            bits = []
                            if target_time:
                                bits.append(f"Target time: {target_time}")
                            if target_pace:
                                bits.append(f"goal pace: {target_pace}")
                            desc_html += (
                                f"<div class='race-strategy-target'>"
                                f"{' · '.join(bits)} (HR governs, not pace)</div>"
                            )
                        notes = strategy.get("notes")
                        if notes:
                            notes_html = _markdown(notes, keep_line_breaks=True)
                            desc_html += (
                                f"<div class='race-strategy-notes'>{notes_html}</div>"
                            )
                        desc_html += "</div>"

                    # Strength collapses to a single inventory line. Every
                    # set spelled out costs a dozen near-identical lines on
                    # a page that fits one week; the sets and reps are in
                    # the description already.
                    exercises = strength_exercise_names(workout)
                    if exercises:
                        desc_html += (
                            "<div class='exercise-list'>"
                            f"<span class='exercise-label'>Exercises:</span> "
                            f"{', '.join(exercises)}</div>"
                        )
                    else:
                        steps = extract_step_lines(workout)
                        if steps:
                            desc_html += "<ol class='workout-steps'>"
                            desc_html += _step_list(steps)
                            desc_html += "</ol>"
                    html.append(f"        <td class='workout-desc'>{desc_html}</td>")
                    html.append("      </tr>")
                    prev_day = day_num

                html.append("    </table>")

                # Phase reminder, at the bottom so the week comes first
                html.append("    <div class='phase-note'>")
                html.append(
                    f"      <div class='phase-title'>Phase {phase['phase']}: {phase['name']} ({phase_dates})</div>"
                )
                html.append(
                    f"      <div class='phase-description'>{_markdown(phase['description'])}</div>"
                )
                html.append("    </div>")
                html.append("  </div>")

        html.append("</body>")
        html.append("</html>")

        return "\n".join(html)


LIST_MARKER = r"(?:[-*+]|\d{1,2}\.)"


def _workout_title(workout):
    """Put the sport before the name, unless the name already starts with it."""
    label, name = SPORT_LABELS[workout["type"]], workout["name"]
    if name.lower().startswith((label.lower(), "race:")):
        return name
    return f"{label}: {name}"


def _markdown(text, keep_line_breaks=False):
    """Convert plan text to HTML.

    The parser needs a blank line around lists and tables, and plans often
    leave it out. With keep_line_breaks, a new line after a list item starts
    a new paragraph instead of continuing the item.
    """
    lines, block, list_indent = [], None, 0
    for line in text.strip().splitlines():
        # "#1 priority" is not a heading, also inside a list item
        line = re.sub(rf"^(\s*(?:{LIST_MARKER} +)?)#(?=[^\s#])", r"\1\\#", line)
        is_label = re.match(r"\*\*[^*]+(:\*\*|\*\*:)", line)
        if not line.strip():
            kind = None
        elif re.match(rf"\s*{LIST_MARKER} ", line):
            kind = "list"
            indent = len(line) - len(line.lstrip())
            if block != "list":
                list_indent = indent
            nested = max(indent - list_indent, 0)
            # The parser only nests items indented by at least four spaces
            line = " " * (max(nested, 4) if nested else 0) + line.lstrip()
        elif line.startswith("|"):
            kind = "table"
        elif line[0].isspace():
            kind = block  # continues the line above
        else:
            kind = "text"
        wrapped_item = (
            (block, kind) == ("list", "text") and not keep_line_breaks and not is_label
        )
        if block and kind and not wrapped_item and (block != kind or is_label):
            lines.append("")
        if not wrapped_item:
            block = kind
        lines.append(line)
    extensions = ["tables", "nl2br"] if keep_line_breaks else ["tables"]
    return markdown.markdown("\n".join(lines), extensions=extensions)


def _week_links(phases):
    """One row per phase with a link to each of its weeks. Hidden in print."""
    rows = []
    for phase in phases:
        weeks = " ".join(
            f"<a href='#week-{week['week']}' aria-label='Week {week['week']}'>{week['week']}</a>"
            for week in phase["weeks"]
        )
        rows.append(
            f"<span class='jump-phase'>Phase {phase['phase']}: {phase['name']}</span>"
            f"<span class='jump-weeks'>Weeks {weeks}</span>"
        )
    return f"    <nav class='jump' aria-label='Weeks'>{''.join(rows)}</nav>"


def _step_list(steps):
    lines = []
    for item in steps:
        if isinstance(item, tuple):
            reps, nested = item
            lines.append(f"<li>{reps}x:<ul>{_step_list(nested)}</ul></li>")
        else:
            lines.append(f"<li>{item}</li>")
    return "".join(lines)

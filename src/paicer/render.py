from .validation import require_plan
from .formatters.markdown import MarkdownFormatter
from .formatters.html import HTMLFormatter


def render_plan(plan_file: str, html: bool = False, paper_format: str = "a4") -> str:
    """Load plan and render to string. Raises SystemExit on validation errors."""
    data = require_plan(plan_file)
    if html:
        return HTMLFormatter(paper_format).render(data)
    return MarkdownFormatter().render(data)

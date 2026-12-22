from .config import get_format
from .validation import require_plan
from .formatters.markdown import MarkdownFormatter
from .formatters.html import HTMLFormatter


def render_plan(plan_file: str, html: bool = False, paper_format: str | None = None) -> str:
    """Load plan and render to string. Raises SystemExit on validation errors."""
    data = require_plan(plan_file)
    if html:
        if paper_format is None:
            paper_format = get_format(data["plan"]["units"])
        return HTMLFormatter(paper_format).render(data)
    return MarkdownFormatter().render(data)

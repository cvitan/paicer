# Release checks

Both marketplaces serve `plugins/paicer` directly from the default branch. Merging changes makes them available to new installs. After editing `guides/` or the reference examples, run `python3 scripts/build_skills.py --refresh` and commit the updated copies. Bump both plugin manifest versions together for plugin updates. Keep the minimum CLI version in both skills aligned with the commands they use.

1. Run `uv sync --locked --group dev`, `uv run --locked pytest` and `uv run --locked ruff check src tests scripts evals`. CI checks the source archive against tracked CLI files, installs the built wheel in a clean Python 3.12 environment and checks both marketplace entries and the bundled skills.
2. Before publishing, run the [trial scenarios](../evals/README.md) with the assembled suite in each intended runtime. The `garmin` scenario runs with Claude Code only. Record the runtime, model, commit and outcomes. Synthetic replays only test the grader.
3. On an authorized test account with a fresh session, verify sign-in, upload, scheduling, replacement and cleanup with a uniquely named throwaway workout. Confirm the calendar and library after each operation. Never use an athlete’s active plan for this check.
4. Publish one GitHub release with a tag matching the CLI version in `pyproject.toml` (e.g. `0.4.0`). The release workflow tests and publishes the CLI to PyPI. Verify installation from PyPI. Plugin updates require no additional release or registry. For future CLI dependencies, release the CLI before merging skills that require it.

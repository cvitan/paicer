# Release checks

Both marketplaces serve `plugins/paicer` directly from the default branch. Merging changes makes them available to new installs. After editing `guides/` or the reference examples, run `python3 scripts/build_skills.py --refresh` and commit the updated copies. Bump both plugin manifest versions together for plugin updates. Keep the minimum CLI version in both skills aligned with the commands they use.

1. Run `uv sync --locked --group dev`, `uv run --locked pytest`, `uv run --locked ruff check src tests scripts evals`, `cargo test --locked` and `uv run --locked python scripts/compare_core.py`. CI also checks both packages against the tracked files, installs the built wheel in a clean Python 3.12 environment on Linux, Mac and Windows, and checks both marketplace entries and the bundled skills. Each run keeps its wheels for seven days, so you can try one by hand.
2. Before publishing, run the [trial scenarios](../evals/README.md) with the assembled suite in each intended runtime. The `garmin` scenario runs with Claude Code only. Record the runtime, model, commit and outcomes. Synthetic replays only test the grader.
3. On an authorized test account with a fresh session, verify sign-in, upload, scheduling, replacement and cleanup with a uniquely named throwaway workout. Confirm the calendar and library after each operation. Never use an athlete’s active plan for this check.
4. Publish one GitHub release with a tag matching the CLI version in `pyproject.toml` (e.g. `0.4.0`). The release workflow tests the CLI, builds the packages below, installs and uses each one on its own system, and publishes them to PyPI only if all of them pass. Verify installation from PyPI. Plugin updates require no additional release or registry. For future CLI dependencies, release the CLI before merging skills that require it.

## Release builds

| Package | For |
|---|---|
| `macosx…arm64` | Mac with an Apple chip |
| `macosx…x86_64` | Mac with an Intel chip |
| `manylinux…x86_64` | Linux on Intel/AMD |
| `manylinux…aarch64` | Linux on ARM |
| `win_amd64` | Windows on Intel/AMD |
| `.tar.gz` | Every other system. Installing it needs Rust |

To try all of them without publishing, start **Publish to PyPI** by hand on GitHub (Actions → Publish to PyPI → Run workflow), or run `gh workflow run publish.yml --ref <branch>`. The publish job is skipped. Do this before a release that changes the build.

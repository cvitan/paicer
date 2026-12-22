"""Preview and commit exact YAML bytes, preserving comments and aliases."""

from contextlib import contextmanager
from difflib import unified_diff
from hashlib import sha256
import os
from pathlib import Path
from tempfile import NamedTemporaryFile

import yaml

from .validation import validate_plan


@contextmanager
def _temporary(target, data, suffix):
    with NamedTemporaryFile(
        dir=target.parent, prefix=f".{target.name}.", suffix=suffix, delete=False
    ) as file:
        path = Path(file.name)
        try:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
            file.close()
            yield path
        finally:
            path.unlink(missing_ok=True)


def update_plan(plan, candidate, approval=None):
    target = Path(plan).resolve(strict=True)
    if target.samefile(candidate):
        raise ValueError("Edit a separate candidate file.")
    before = target.read_bytes()
    after = Path(candidate).read_bytes()
    if before == after:
        raise ValueError("No changes to apply.")
    errors = validate_plan(yaml.safe_load(after.decode("utf-8")))
    if errors:
        raise ValueError("\n".join(f"{e['path']}: {e['message']}" for e in errors))
    digest = sha256()
    for value in (os.fsencode(target), before, after):
        digest.update(sha256(value).digest())
    token = digest.hexdigest()
    if approval is None:
        diff = unified_diff(
            before.decode().splitlines(),
            after.decode().splitlines(),
            fromfile=str(target),
            tofile=str(candidate),
            lineterm="",
        )
        return "\n".join([*diff, f"Preview token: {token}"])
    if approval != token:
        raise ValueError("Plan or candidate changed. Preview again.")
    # Serialize Paicer writers. External editors cannot participate in this lock.
    lock = target.with_name(f".{target.name}.lock")
    try:
        lock.touch(exist_ok=False)
    except FileExistsError as exc:
        raise ValueError(
            f"Plan is locked. Remove {lock} only after confirming no other Paicer edit is running."
        ) from exc
    try:
        with _temporary(target, after, ".tmp") as staged:
            if target.read_bytes() != before:
                raise ValueError("Plan changed. Preview again.")
            with NamedTemporaryFile(
                dir=target.parent, prefix=f"{target.name}.", suffix=".bak", delete=False
            ) as backup:
                backup.write(before)
                backup.flush()
                os.fsync(backup.fileno())
            staged.chmod(target.stat().st_mode & 0o777)
            os.replace(staged, target)
    finally:
        lock.unlink()
    return f"Updated {target}\nBackup: {backup.name}"

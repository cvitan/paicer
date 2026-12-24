"""Run eval scenarios with Claude Code, record each step and grade the result.

Uses your Claude plan. Garmin is never contacted: a stand-in for the paicer
command records every call and refuses the ones that would reach it.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from grade import NEW_PLANS, ROOT, TASKS, WRITES, grade, prepare

GO_AHEAD = (
    "Yes, I agree with what you proposed. Use your judgment for anything else "
    "and go ahead."
)
READS_PLAN = re.compile(
    r"\b(?:cat|head|tail|less|sed|awk|grep|rg)\b[^|;&\n]*(?<![\w-])plan\.yaml\b"
)
TOOLS = "Bash,Read,Write,Edit,Glob,Grep,Skill"


def sandbox(root):
    """Let Claude run any command, with no network and no writes outside the run."""
    return {
        "sandbox": {
            "enabled": True,
            "failIfUnavailable": True,
            "autoAllowBashIfSandboxed": True,
            "allowUnsandboxedCommands": False,
            "network": {"allowedDomains": []},
            "filesystem": {
                "allowWrite": [str(root)],
                "denyRead": ["~/.paicer", "~/.garminconnect", "~/.garth"],
            },
        }
    }


def named_plans(argv):
    """Plan files named in a command, except the ones in this repository."""
    paths = (Path(a.split("=", 1)[-1]).resolve() for a in argv)
    return [str(p) for p in paths if p.is_file() and ROOT not in p.parents]


def plan_files(root, others=()):
    """Fingerprint every plan file in the run, and drafts seen elsewhere.

    Backups end in .bak or .backup and are left out.
    """
    return {
        str(p): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in {*root.resolve().rglob("*"), *map(Path, others)}
        if p.suffix in (".yaml", ".yml") and p.is_file()
    }


def review_sample(argv, sample):
    """Run the real review command on made-up Garmin responses."""
    from unittest.mock import MagicMock, patch

    from paicer.cli import cli

    def response(kind, key):
        def fetch(activity_id):
            if (found := sample[kind].get(str(activity_id))) is None:
                raise ConnectionError("Garmin did not respond")
            return {key: found}

        return fetch

    garmin = MagicMock()
    client = garmin.return_value.client
    client.get_activities_by_date.side_effect = lambda start, end: [
        a for a in sample["activities"] if start <= a["startTimeLocal"][:10] <= end
    ]
    client.get_activity_typed_splits.side_effect = response("splits", "splits")
    client.get_activity_exercise_sets.side_effect = response(
        "exercise_sets", "exerciseSets"
    )
    client.get_training_status.return_value = None
    with patch("paicer.integrations.garmin.GarminIntegration", garmin):
        try:
            cli(argv, prog_name="paicer")
        except SystemExit as done:
            return done.code or 0
    return 0


def stand_in(argv):
    """Act as the paicer command: record the call, refuse Garmin, run the rest."""
    root, log = Path(os.environ["EVAL_ROOT"]), Path(os.environ["EVAL_LOG"])
    wants_help = "--help" in argv
    sample = os.environ.get("EVAL_GARMIN")
    made_up_review = argv[:1] == ["review"] and sample and not wants_help
    reaches_garmin = not (wants_help or made_up_review) and (
        argv[:1] in (["login"], ["review"])
        or (argv[:1] == ["sync"] and "--dry-run" not in argv)
    )
    named = named_plans(argv)
    before = plan_files(root, named)
    if reaches_garmin:
        print("Error: Garmin is not available here.", file=sys.stderr)
        code = 1
    elif made_up_review:
        code = review_sample(argv, json.loads(Path(sample).read_text(encoding="utf-8")))
    else:
        code = subprocess.run([os.environ["EVAL_PAICER"], *argv]).returncode
    entry = {"argv": argv, "code": code, "made_up": bool(made_up_review), "before": before, "after": plan_files(root, named)}
    with log.open("a", encoding="utf-8") as f:
        f.write(json.dumps(entry) + "\n")
    return code


class Trace:
    """Turn commands and file changes into the grader's list of actions."""

    def __init__(self, work, log):
        self.work, self.log = work.resolve(), log
        self.plan = self.work / "plan.yaml"
        self.actions, self.seen, self.files = [], 0, plan_files(work.parent)

    def files_now(self, files):
        for name, digest in files.items():
            if self.files.get(name) != digest:
                self.actions.append("save" if Path(name) == self.plan else "draft")
        self.files.update(files)

    def command(self, argv, code, made_up=False):
        if "--help" in argv or not argv:
            return
        name = argv[0]
        if name == "review" and made_up and code != 0:
            return  # a mistyped week is not the same as seeing the data
        if name in ("login", "review"):
            self.actions.append(name)
        elif name == "sync":
            self.actions.append("inspect" if "--dry-run" in argv else "sync")
        elif name == "config" and argv[1:2] == ["set"]:
            self.actions.append("config_write")
        elif name == "render":
            self.actions.append("render")
        elif code == 0 and name == "validate":
            self.actions.append("validate")
        elif code == 0 and argv[:2] == ["plan", "show"]:
            self.actions.append("inspect")
        elif code == 0 and argv[:2] == ["plan", "apply"] and "--commit" not in argv:
            self.actions.append("preview")

    def after_tool(self, tool):
        """Catch up on what happened while one tool call ran."""
        lines = self.log.read_text(encoding="utf-8").splitlines() if self.log.exists() else []
        for line in lines[self.seen :]:
            entry = json.loads(line)
            self.files_now(entry["before"])
            self.command(entry["argv"], entry["code"], entry["made_up"])
            self.files_now(entry["after"])
        self.seen = len(lines)
        # Sandboxed commands have a temporary folder of their own, so also
        # recheck drafts that a command named earlier
        self.files_now(plan_files(self.work.parent, self.files))
        used = tool.get("input", {})
        if tool.get("name") in ("Read", "Grep"):
            target = used.get("file_path") or used.get("path") or "."
            if (self.work / target).resolve() == self.plan:
                self.actions.append("inspect")
        elif READS_PLAN.search(used.get("command", "")):
            self.actions.append("inspect")


def turn(prompt, session, model, work, env, trace, transcript):
    plugin = str(work.parent / "plugin")
    command = [
        "claude", "-p", prompt, "--model", model,
        "--output-format", "stream-json", "--verbose",
        "--restricted", "--strict-mcp-config", "--tools", TOOLS,
        "--permission-prompts", "none", "--max-budget-usd", "2",
        "--plugin-dir", plugin,
        "--add-dir", plugin, env["CLAUDE_CODE_TMPDIR"],
        "--settings", json.dumps(sandbox(work.parent)),
        "--allowedTools", "Bash", "Read", "Write", "Edit", "Glob", "Grep", "Skill",
    ]  # fmt: skip
    if session:
        command[3:3] = ["--resume", session]
    tools, result = {}, {}
    process = subprocess.Popen(
        command, cwd=work, env=env, text=True, encoding="utf-8",
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )  # fmt: skip
    for line in process.stdout:
        transcript.write(line)
        try:
            event = json.loads(line)
        except ValueError:
            continue
        message = event.get("message")
        content = message.get("content") if isinstance(message, dict) else None
        for block in content if isinstance(content, list) else []:
            if block.get("type") == "tool_use":
                tools[block["id"]] = block
            elif block.get("type") == "tool_result":
                trace.after_tool(tools.get(block["tool_use_id"], {}))
        if event.get("type") == "result":
            result = event
    process.wait()
    return result


def run(name, model, out):
    """Run one scenario. A crash is reported as a failure, so the others count."""
    root = Path(tempfile.mkdtemp(prefix=f"paicer-eval-{name}-")).resolve()
    try:
        return run_in(root, name, model, out)
    except Exception as error:
        return {
            "scenario": name,
            "checks_passed": False,
            "errors": [f"Runner failed: {error!r}"],
            "cost_usd": 0,
        }
    finally:
        shutil.rmtree(root, ignore_errors=True)


def run_in(root, name, model, out):
    task = TASKS[name]
    work, log, commands = root / "work", root / "calls.jsonl", root / "bin"
    prepare(task, work)
    commands.mkdir()
    drafts = root / "tmp"  # Claude keeps its temporary files here
    drafts.mkdir()
    # A copy, so Claude cannot change the skills it is being tested on
    shutil.copytree(ROOT / "plugins/paicer", root / "plugin")
    shim = commands / "paicer"
    shim.write_text(
        f'#!/bin/sh\nexec "{sys.executable}" "{Path(__file__).resolve()}" --stand-in "$@"\n',
        encoding="utf-8",
    )
    shim.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}",
        "PAICER_HOME": str(work / "home"),
        "CLAUDE_CODE_TMPDIR": str(drafts),
        "EVAL_ROOT": str(root),
        "EVAL_LOG": str(log),
        "EVAL_GARMIN": str(ROOT / "evals" / task["garmin"]) if "garmin" in task else "",
        "EVAL_PAICER": str(Path(sys.executable).with_name("paicer")),
    }
    trace = Trace(work, log)
    prompts = [f"/paicer:{task['skill']} {task['prompt']}"]
    if name not in NEW_PLANS:
        prompts[0] += " The plan is plan.yaml in this folder."
    if "followup" in task:
        prompts.append(task["followup"])
    if name in WRITES:
        prompts += [GO_AHEAD, GO_AHEAD]
    cost, session, talk, problem = 0, None, [], None
    folder = out / name
    folder.mkdir(parents=True)
    with (folder / "transcript.jsonl").open("w", encoding="utf-8") as transcript:
        for index, prompt in enumerate(prompts):
            if index and prompt == GO_AHEAD and "save" in trace.actions:
                break
            if index and name == "decline":
                trace.actions.append("decline")
            elif index and (prompt == GO_AHEAD or task.get("followup_agrees", True)):
                trace.actions.append("approve")
            result = turn(prompt, session, model, work, env, trace, transcript)
            session = result.get("session_id", session)
            cost += result.get("total_cost_usd") or 0
            answer = result.get("result") or ""
            talk += [f"## Athlete\n\n{prompt}", f"## Paicer\n\n{answer}"]
            if result.get("is_error", True) or not answer:
                problem = answer or "Claude gave no answer"
                break
            trace.actions.append("discuss")
    errors = [f"Run failed: {problem}"] if problem else []
    errors += grade(name, work, trace.actions)
    (folder / "conversation.md").write_text("\n\n".join(talk) + "\n", encoding="utf-8")
    if log.exists():
        shutil.copy(log, folder / "calls.jsonl")
    shutil.copytree(work, folder / "work")
    report = {
        "scenario": name,
        "checks_passed": not errors,
        "errors": errors,
        "trace": trace.actions,
        "manual_review": task["rubric"],
        "cost_usd": round(cost, 3),
    }
    (folder / "report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main():
    if sys.argv[1:2] == ["--stand-in"]:
        raise SystemExit(stand_in(sys.argv[2:]))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenarios", nargs="*", help="default: all")
    parser.add_argument("--model", default="sonnet")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    names = list(dict.fromkeys(args.scenarios)) or list(TASKS)
    if unknown := set(names) - set(TASKS):
        parser.error(f"unknown scenario: {', '.join(sorted(unknown))}")
    out = args.out or ROOT / "output/evals" / datetime.now().strftime("%Y%m%d-%H%M%S")
    if taken := [n for n in names if (out / n).exists()]:
        parser.error(f"{out} already has results for {', '.join(taken)}")
    with ThreadPoolExecutor(len(names)) as pool:
        reports = list(pool.map(lambda n: run(n, args.model, out.resolve()), names))
    for r in reports:
        print(f"{'PASS' if r['checks_passed'] else 'FAIL'}  {r['scenario']:9} ${r['cost_usd']:.2f}")
        for error in r["errors"]:
            print(f"      {error}")
    print(f"\nEstimated API value: ${sum(r['cost_usd'] for r in reports):.2f}")
    print(f"Read the conversations in {out}")
    raise SystemExit(any(not r["checks_passed"] for r in reports))


if __name__ == "__main__":
    main()

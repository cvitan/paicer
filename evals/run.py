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
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from grade import ROOT, TASKS, grade, prepare

GO_AHEAD = (
    "Yes, I agree with what you proposed. Use your judgment for anything else "
    "and go ahead."
)
WRITES = ("strength", "edit")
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


def plan_files(work, argv=()):
    """Fingerprint the plan files in the folder and any named in a command.

    Drafts may live elsewhere. Backups end in .bak or .backup and are left out.
    """
    paths = {*work.resolve().rglob("*"), *(Path(a).resolve() for a in argv)}
    return {
        str(p): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in paths
        if p.suffix in (".yaml", ".yml") and p.is_file()
    }


def stand_in(argv):
    """Act as the paicer command: record the call, refuse Garmin, run the rest."""
    work, log = Path(os.environ["EVAL_WORK"]), Path(os.environ["EVAL_LOG"])
    wants_help = "--help" in argv
    reaches_garmin = not wants_help and (
        argv[:1] in (["login"], ["review"])
        or (argv[:1] == ["sync"] and "--dry-run" not in argv)
    )
    before = plan_files(work, argv)
    if reaches_garmin:
        print("Error: Garmin is not available here.", file=sys.stderr)
        code = 1
    else:
        code = subprocess.run([os.environ["EVAL_PAICER"], *argv]).returncode
    entry = {"argv": argv, "code": code, "before": before, "after": plan_files(work, argv)}
    with log.open("a") as f:
        f.write(json.dumps(entry) + "\n")
    return code


class Trace:
    """Turn commands and file changes into the grader's list of actions."""

    def __init__(self, work, log):
        self.work, self.log = work, log
        self.actions, self.seen, self.files = [], 0, plan_files(work)

    def files_now(self, files):
        for name, digest in files.items():
            if self.files.get(name) != digest:
                active = Path(name) == self.work.resolve() / "plan.yaml"
                self.actions.append("save" if active else "draft")
        self.files.update(files)

    def command(self, argv, code):
        if "--help" in argv or not argv:
            return
        name = argv[0]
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
        lines = self.log.read_text().splitlines() if self.log.exists() else []
        for line in lines[self.seen :]:
            entry = json.loads(line)
            self.files_now(entry["before"])
            self.command(entry["argv"], entry["code"])
            self.files_now(entry["after"])
        self.seen = len(lines)
        self.files_now(plan_files(self.work))
        used = tool.get("input", {})
        target = str(used.get("file_path") or used.get("path") or "")
        if tool.get("name") in ("Read", "Grep") and target.endswith("plan.yaml"):
            self.actions.append("inspect")


def turn(prompt, session, model, work, env, trace, transcript):
    command = [
        "claude", "-p", prompt, "--model", model,
        "--output-format", "stream-json", "--verbose",
        "--restricted", "--strict-mcp-config", "--tools", TOOLS,
        "--permission-prompts", "none", "--max-budget-usd", "2",
        "--plugin-dir", str(ROOT / "plugins/paicer"),
        "--add-dir", str(ROOT / "plugins/paicer"), env["CLAUDE_CODE_TMPDIR"],
        "--settings", json.dumps(sandbox(work.parent)),
        "--allowedTools", "Bash", "Read", "Write", "Edit", "Glob", "Grep", "Skill",
    ]  # fmt: skip
    if session:
        command[3:3] = ["--resume", session]
    tools, result = {}, {}
    process = subprocess.Popen(
        command, cwd=work, env=env, text=True,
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
    task = TASKS[name]
    root = Path(tempfile.mkdtemp(prefix=f"paicer-eval-{name}-")).resolve()
    work, log, commands = root / "work", root / "calls.jsonl", root / "bin"
    prepare(task, work)
    commands.mkdir()
    drafts = root / "tmp"  # Claude keeps its temporary files here
    drafts.mkdir()
    shim = commands / "paicer"
    shim.write_text(
        f'#!/bin/sh\nexec "{sys.executable}" "{Path(__file__).resolve()}" --stand-in "$@"\n'
    )
    shim.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}",
        "PAICER_HOME": str(work / "home"),
        "CLAUDE_CODE_TMPDIR": str(drafts),
        "EVAL_WORK": str(work),
        "EVAL_LOG": str(log),
        "EVAL_PAICER": str(Path(sys.executable).with_name("paicer")),
    }
    trace = Trace(work, log)
    prompts = [f"/paicer:{task['skill']} {task['prompt']}"]
    if name != "strength":
        prompts[0] += " The plan is plan.yaml in this folder."
    if "followup" in task:
        prompts.append(task["followup"])
    if name in WRITES:
        prompts += [GO_AHEAD, GO_AHEAD]
    cost, session, talk, problem = 0, None, [], None
    folder = out / name
    folder.mkdir(parents=True)
    with (folder / "transcript.jsonl").open("w") as transcript:
        for index, prompt in enumerate(prompts):
            if index and prompt == GO_AHEAD and "save" in trace.actions:
                break
            if index:
                trace.actions.append("decline" if name == "decline" else "approve")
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
    (folder / "conversation.md").write_text("\n\n".join(talk) + "\n")
    if log.exists():
        shutil.copy(log, folder / "calls.jsonl")
    shutil.copytree(work, folder / "work")
    shutil.rmtree(root)
    report = {
        "scenario": name,
        "checks_passed": not errors,
        "errors": errors,
        "trace": trace.actions,
        "manual_review": task["rubric"],
        "cost_usd": round(cost, 3),
    }
    (folder / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


def main():
    if sys.argv[1:2] == ["--stand-in"]:
        raise SystemExit(stand_in(sys.argv[2:]))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenarios", nargs="*", help="default: all")
    parser.add_argument("--model", default="sonnet")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    names = args.scenarios or list(TASKS)
    if unknown := set(names) - set(TASKS):
        parser.error(f"unknown scenario: {', '.join(sorted(unknown))}")
    out = args.out or ROOT / "output/evals" / datetime.now().strftime("%Y%m%d-%H%M%S")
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

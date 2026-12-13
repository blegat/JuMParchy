"""Print resume commands for the Codex panes in a Herdr agent list."""

import json
import re
import shlex
import subprocess
import sys
from pathlib import Path


SESSION_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")


def foreground_session(pane):
    output = subprocess.check_output(["herdr", "pane", "process-info", "--pane", pane])
    info = json.loads(output)["result"]["process_info"]
    processes = [p for p in info["foreground_processes"] if p["name"] == "codex"]
    if info["pane_id"] != pane or len(processes) != 1:
        raise ValueError("expected one foreground Codex process")
    process = processes[0]

    # A Codex process can also hold transcripts for its background agents.
    sessions = set()
    saw_rollout = False
    for fd in (Path("/proc") / str(process["pid"]) / "fd").iterdir():
        try:
            path = fd.readlink()
        except FileNotFoundError:
            continue  # The process closed this descriptor.
        if not path.match("rollout-*.jsonl"):
            continue
        saw_rollout = True
        with path.open("rb") as f:
            record = json.loads(f.readline())
        meta = record["payload"]
        if (
            record["type"] == "session_meta"
            and meta.get("source") in ("cli", "vscode")
            and not meta.get("parent_thread_id")
            and SESSION_ID.fullmatch(meta.get("id") or "")
        ):
            sessions.add(meta["id"])
    if len(sessions) == 1:
        return sessions.pop()

    # After an in-app session switch argv still contains the original target.
    # Only use it when Codex is visibly waiting to start that resume.
    argv = process["argv"]
    if not saw_rollout and argv[-2:-1] == ["resume"] and SESSION_ID.fullmatch(argv[-1]):
        screen = subprocess.check_output(
            ["herdr", "pane", "read", pane, "--source", "visible"], text=True
        )
        if any(line.strip() == "Working directory · resume" for line in screen.splitlines()):
            return argv[-1]
    raise ValueError("could not identify a unique Codex conversation")


for agent in json.load(sys.stdin)["result"]["agents"]:
    if agent["agent"] != "codex":
        continue
    pane = agent["pane_id"]
    session = agent.get("agent_session") or {}
    if (
        session.get("agent") == "codex"
        and session.get("kind") == "id"
        and session.get("value")
    ):
        session_id = session["value"]
    else:
        try:
            session_id = foreground_session(pane)
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
            sys.exit(f"Cannot save {pane}: {error}")
    name = agent.get("name") or "codex-" + agent["terminal_id"]
    print(shlex.join(["resume_pane", pane, agent["cwd"], session_id, name]), "|| failed=1")

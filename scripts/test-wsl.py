"""Run on Windows: starts the Linux prbar inside WSL the way an app on Windows would, and checks that it
sees a Claude Code session that runs in WSL, reports when that changes, and stops with the app.

Usage: python scripts/test-wsl.py <distribution> <Windows path of the Linux prbar>
"""
import json
import queue
import subprocess
import sys
import threading

distribution, binary = sys.argv[1:]
WSL = ["wsl.exe", "-d", distribution, "-u", "root"]


def in_wsl(*args):
    return subprocess.run([*WSL, "--exec", *args], check=True, capture_output=True, text=True).stdout.strip()


def next_state(lines, wanted):
    """The first reported state of the session that is `wanted`."""
    while True:
        line = lines.get(timeout=60)
        assert line is not None, "prbar stopped"
        for agent in json.loads(line).get("state", {}).get("agents", []):
            print("reported:", agent["name"], agent["state"])
            if agent["state"] == wanted:
                return agent


# A process that stands in for Claude Code, and the file Claude Code keeps about it.
session = subprocess.Popen(
    [*WSL, "--exec", "sh", "-c", """
        mkdir -p ~/.claude/sessions
        write() { echo "{\\"pid\\":$$,\\"sessionId\\":\\"s1\\",\\"name\\":\\"In WSL\\",\\"cwd\\":\\"/root\\",\\"status\\":\\"$1\\"}" > ~/.claude/sessions/s1.json; }
        write busy; echo ready
        read line; write idle
        read line"""],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
assert session.stdout.readline().strip() == "ready"

path = in_wsl("wslpath", "-a", binary.replace("\\", "/"))
print("running", path)
prbar = subprocess.Popen([*WSL, "--exec", path, "--watch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         text=True, encoding="utf-8")
lines = queue.Queue()


def read():
    for line in prbar.stdout:
        lines.put(line)
    lines.put(None)


threading.Thread(target=read, daemon=True).start()

try:
    next_state(lines, "working")
    session.stdin.write("\n")
    session.stdin.flush()
    next_state(lines, "idle")
    prbar.stdin.close()
    assert prbar.wait(timeout=20) == 0
    left = subprocess.run([*WSL, "--exec", "pgrep", "-x", "prbar"], capture_output=True, text=True).stdout
    assert left == "", f"still running in WSL: {left}"
    print("ok")
finally:
    prbar.kill()
    session.kill()

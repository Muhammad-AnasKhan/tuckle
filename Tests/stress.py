#!/usr/bin/env python3
"""Tries to break Tuckle: floods, bad input, freezes, crashes, and requests answered elsewhere.

Runs its own copy of the app without showing anything, so it doesn't disturb the one you use.
Usage: swift build && Tests/stress.py
"""
import concurrent.futures as futures
import json, os, signal, socket, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TUCKLE = os.path.join(ROOT, ".build/debug/tuckle")
FOLDER = tempfile.mkdtemp(prefix="tuckle", dir="/tmp")  # socket paths have to be short
SOCKET = os.path.join(FOLDER, "s")
ENV = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")}
ENV.update(TUCKLE_SOCKET=SOCKET, TUCKLE_HIDDEN="1")
failures = 0
# A shell starts background jobs with Ctrl-C ignored, and what they start would ignore it too.
signal.signal(signal.SIGINT, signal.default_int_handler)


def check(name, passed, note=""):
    global failures
    failures += not passed
    print(("ok    " if passed else "FAIL  ") + name + (f"  ({note})" if note else ""), flush=True)


def start():
    app = subprocess.Popen([TUCKLE, "app"], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(100):
        if activities() is not None:
            return app
        time.sleep(0.05)
    sys.exit("Tuckle didn't start")


def start_hook(event, session="s", **fields):
    fields = dict(session_id=session, cwd="/x/shop", hook_event_name=event, **fields)
    hook = subprocess.Popen([TUCKLE, "hook"], env=dict(ENV, **HOOK_ENV), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    hook.stdin.write(json.dumps(fields).encode())
    hook.stdin.close()
    return hook


def hook(*args, **fields):
    began = time.time()
    process = start_hook(*args, **fields)
    output = process.stdout.read() + process.stderr.read()
    return process.wait(30), output, (time.time() - began) * 1000


def send(data, timeout=5):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(timeout)
        client.connect(SOCKET)
        client.sendall(data)
        return client.recv(1 << 20)


def push(name):
    return json.dumps(dict(command="push", id=name, state="running")).encode() + b"\n"


def activities():
    listed = subprocess.run([TUCKLE, "list"], env=ENV, capture_output=True).stdout
    return json.loads(listed) if listed else None


def state(session="s"):
    return next((a["state"] for a in activities() if a["id"] == "claude-" + session), None)


def clear():
    subprocess.run([TUCKLE, "clear"], env=ENV)


def ends(process, within):
    try:
        process.wait(within)
        return True
    except subprocess.TimeoutExpired:
        return False


HOOK_ENV = {}
bash = lambda command, **more: dict(tool_name="Bash", tool_input={"command": command}, **more)

# Without the app
code, output, took = hook("Stop")
check("app isn't running: the hook is silent", code == 0 and not output, f"{took:.0f} ms")

asked = subprocess.run([TUCKLE, "ask", "Deploy?"], env=ENV, capture_output=True, timeout=5)
check("app isn't running: a script's question isn't a yes", asked.returncode == 2 and not asked.stdout)

app = start()

# Floods
with futures.ThreadPoolExecutor(150) as pool:
    list(pool.map(lambda i: send(push(f"f{i}")), range(400)))
check("400 messages at once", len(activities()) == 400)
clear()
with futures.ThreadPoolExecutor(60) as pool:
    times = list(pool.map(lambda i: hook("PreToolUse", f"h{i}", tool_name="Read", tool_input={"file_path": "a"})[2], range(60)))
check("60 hooks at once", len(activities()) == 60, f"slowest {max(times):.0f} ms")
clear()

# Bad input
for name, data in {
    "garbage": b"\xff\x00{{{\n", "an empty line": b"\n", "a wrong type": b'{"command":"push","ttl":"x"}\n',
    "an unknown command": b'{"command":"zap"}\n', "a zero in the text": b'{"command":"push","title":"a\\u0000b"}\n',
    "absurd numbers": b'{"command":"push","id":"n","progress":-5,"ttl":1e308,"startedAt":1e300,"expected":-1}\n',
    "3 MB": b'{"command":"push","title":"' + b"x" * 3_000_000 + b'"}\n',
}.items():
    try:
        send(data, 2)
    except OSError:
        pass
    check(f"survives {name}", app.poll() is None and activities() is not None)
clear()
stalled = [socket.socket(socket.AF_UNIX) for _ in range(100)]
for client in stalled:
    client.connect(SOCKET)
    client.send(b'{"comm')
began = time.time()
answered = activities() is not None
check("100 stalled clients don't hold up others", answered and time.time() - began < 0.5, f"{(time.time() - began) * 1000:.0f} ms")
for client in stalled:
    client.close()
code, output, took = hook("PostToolUse", tool_name="Read", tool_use_id="x", tool_response="y" * 20_000_000)
check("a 20 MB tool result", code == 0 and took < 1500, f"{took:.0f} ms")
clear()

# Requests that are answered in the agent itself
waiting = [start_hook("PermissionRequest", f"q{i}", **bash("ls")) for i in range(25)]
time.sleep(1.5)
before = sum(a["state"] == "waiting" for a in activities())
for process in waiting:
    process.kill()
time.sleep(1)
after = sum(a["state"] == "waiting" for a in activities())
check("25 requests, then their hooks are ended", (before, after) == (25, 0), f"{before} then {after}")
check("none of them was allowed", not any(process.stdout.read() for process in waiting))
clear()

hook("PreToolUse", **bash("deploy", tool_use_id="A"))
request = start_hook("PermissionRequest", **bash("deploy"))
time.sleep(0.5)
hook("PreToolUse", tool_name="Glob", tool_input={}, tool_use_id="B")
hook("PostToolUse", tool_name="Glob", tool_use_id="B")
hook("UserPromptSubmit", prompt="something else")
time.sleep(0.7)
check("other work doesn't answer a request", request.poll() is None and state() == "waiting")
hook("PostToolUse", tool_name="Bash", tool_use_id="A")
check("the finished call does", ends(request, 1) and not request.stdout.read() and state() == "running")

log = os.path.join(FOLDER, "log.jsonl")
open(log, "w").write('{"type":"user"}\n')
hook("PreToolUse", **bash("deny me", tool_use_id="C"))
request = start_hook("PermissionRequest", **bash("deny me", transcript_path=log))
time.sleep(0.5)
open(log, "a").write('{"type":"data-flow-records","records":[{"tool_use_id":"C","kind":"tool_result"}]}\n')
time.sleep(1)
check("a mention in the log doesn't answer a request", request.poll() is None and state() == "waiting")
open(log, "a").write('{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"C","is_error":true}]}}\n')
check("a result in the log does", ends(request, 1.5) and not request.stdout.read() and state() == "running")

HOOK_ENV["CLAUDE_PID"] = str(os.getpid())
command = "sleep 4; echo 'long build'"
request = start_hook("PermissionRequest", **bash(command))
time.sleep(1)
still = request.poll() is None
shell = subprocess.Popen(["/bin/zsh", "-fc", "true && eval '" + command.replace("'", "'\"'\"'") + "' < /dev/null && pwd -P"], stdout=subprocess.DEVNULL)
check("a command that starts running does", still and ends(request, 1.5) and state() == "running")
shell.kill()
HOOK_ENV.clear()

for ending in ["Stop", "Interrupt", "SessionEnd"]:
    request = start_hook("PermissionRequest", **bash("deploy"))
    time.sleep(0.4)
    hook(ending)
    check(f"{ending} ends a request", ends(request, 1) and not request.stdout.read())
clear()

# Questions from scripts
def ask(*options):
    return subprocess.Popen([TUCKLE, "ask", "Deploy?", *options], env=ENV, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


asked = ask("--timeout", "1")
check("a question nobody answers isn't a yes", ends(asked, 3) and asked.returncode == 2 and not asked.stdout.read())
time.sleep(0.3)
check("and it leaves the notch", activities() == [])
asked = ask()
time.sleep(0.5)
shown = [a["state"] for a in activities()] == ["waiting"]
asked.send_signal(signal.SIGINT)
asked.wait()
time.sleep(0.4)
check("a stopped script takes its question with it", shown and asked.returncode != 0 and activities() == [])
asked = ask()
time.sleep(0.5)
clear()
check("a dismissed question isn't a yes", ends(asked, 2) and asked.returncode == 2)

subprocess.run([TUCKLE, "focus", "10"], env=ENV)
hook("PreToolUse", tool_name="Read", tool_input={})
focusing = {a["id"]: a["state"] for a in activities()}
subprocess.run([TUCKLE, "focus", "stop"], env=ENV)
check("a focus session runs next to work, and stops", focusing.get("focus") == "running" and [a["id"] for a in activities()] == ["claude-s"])
clear()

check("the reply hook of 0.3.0 does nothing", subprocess.run([TUCKLE, "reply"], env=ENV, input=b"{}", capture_output=True, timeout=3).returncode == 0)

# The turtle
def turtle():
    return subprocess.run([TUCKLE, "turtle"], env=ENV, capture_output=True, text=True).stdout


grown_before = int(turtle().split(" · ")[1].split()[0])
for _ in range(5):
    subprocess.run([TUCKLE, "push", "--id", "fake", "--state", "success"], env=ENV)
    subprocess.run([TUCKLE, "clear"], env=ENV)
check("made-up results don't feed the turtle", int(turtle().split(" · ")[1].split()[0]) == grown_before)
for _ in range(3):
    subprocess.run([TUCKLE, "run", "true"], env=ENV)
check("three finished jobs hatch him", "Egg" not in turtle() and int(turtle().split(" · ")[1].split()[0]) == grown_before + 3)
clear()

# Timers
def timers():
    return {a["title"]: a["state"] for a in activities() if a["id"].startswith("timer-")}


subprocess.run([TUCKLE, "timer", "3s", "tea"], env=ENV)
subprocess.run([TUCKLE, "timer", "1h", "laundry"], env=ENV)
check("two timers run side by side", timers() == {"tea": "running", "laundry": "running"})
time.sleep(4.5)
check("only the one that is over rings", timers() == {"tea": "waiting", "laundry": "running"})
app.kill()
app.wait()
app = start()
check("a running timer survives a crash", timers() == {"laundry": "running"})
check("says what it did", b"Stopped" in subprocess.run([TUCKLE, "timer", "stop"], env=ENV, capture_output=True).stdout)
check("timers stop", timers() == {})
clear()

# Freezes and crashes
os.kill(app.pid, signal.SIGSTOP)
code, output, took = hook("PreToolUse", tool_name="Read", tool_input={})
check("app is frozen: the hook gives up", code == 0 and took < 2500, f"{took:.0f} ms")
request = start_hook("PermissionRequest", **bash("ls"))
time.sleep(1)
app.kill()
app.wait()
check("app dies during a request: no answer", ends(request, 2) and request.returncode == 0 and not request.stdout.read())
app = start()
asked = ask()
time.sleep(0.5)
app.kill()
app.wait()
check("app dies during a question: not a yes", ends(asked, 2) and asked.returncode == 2)
app = start()
check("starts again after a crash", activities() == [])
check("and the turtle is still there", "Egg" not in turtle())
app.kill()
app.wait()
open(os.path.join(FOLDER, "durations.json"), "w").write("{broken")
app = start()
check("starts with a damaged history", activities() == [])
second = subprocess.run([TUCKLE, "app"], env=ENV, capture_output=True, timeout=5)
check("a second copy leaves the first alone", second.returncode == 0 and activities() == [])
subprocess.run([TUCKLE, "quit"], env=ENV)
check("quits when asked", ends(app, 2) and app.returncode == 0)

print("\nAll good." if not failures else f"\n{failures} failed.")
sys.exit(failures > 0)

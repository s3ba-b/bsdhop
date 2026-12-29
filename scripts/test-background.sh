#!/bin/sh
# Test starting and stopping the machine in the background. No machine may be
# running. Usage: scripts/test-background.sh images/freebsd.raw
root=$(cd "$(dirname "$0")/.." && pwd)
exec python3 -I - "$root/bin/bsdbox" "${1:?usage: test-background.sh <disk-image.raw>}" <<'PYTHON'
import os, pty, re, signal, subprocess, sys, time

BSDBOX, IMAGE = sys.argv[1:]
LOG = os.path.expanduser("~/Library/Application Support/bsdbox/machine.log")
SETTINGS = os.path.expanduser("~/Library/Application Support/bsdbox/settings.json")
failed = False


def check(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'ok   ' if good else 'FAIL '} {name}{f' ({detail})' if detail else ''}", flush=True)


def bsdbox(*words, timeout=100):
    result = subprocess.run([BSDBOX, *words], stdin=subprocess.DEVNULL, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    return result.returncode, result.stdout


def in_terminal(*words, until):
    """Runs bsdbox in a new terminal, and closes the terminal after `until` appears."""
    child, terminal = pty.fork()
    if child == 0:
        os.execv(BSDBOX, [BSDBOX, *words])
    output = b""
    while until not in output:
        try:
            data = os.read(terminal, 4096)
        except OSError:
            break
        if not data:
            break
        output += data
    os.close(terminal)
    os.waitpid(child, 0)
    return output.decode(errors="replace")


def process():
    found = re.search(r"process:\s+(\d+)", bsdbox("status")[1])
    return int(found[1]) if found else None


def wait_for_end(pid, seconds):
    for _ in range(seconds * 10):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        time.sleep(0.1)
    return False


def clean():
    """True if the previous shutdown wrote everything to the disk."""
    return bsdbox("--system", "sh", "-c", "dmesg | grep -c 'not properly dismounted'")[1].strip() == "0"


settings = open(SETTINGS).read() if os.path.exists(SETTINGS) else None
if process():
    sys.exit("a machine is already running; stop it first: bsdbox stop")
check("status without a machine", bsdbox("status")[0] == 1)
check("stop without a machine", bsdbox("stop")[0] == 1)
code, text = bsdbox("start", "/no/such.raw")
check("a failed start is reported", code == 1 and "No such file" in text)

output = in_terminal("start", IMAGE, until=b"bsdbox stop")
check("start in a terminal", "ready for commands" in output)
time.sleep(1)
check("works after the terminal is closed", bsdbox("--system", "echo", "hello") == (0, "hello\n"))
first = process()
session = os.getsid(first) if first else None
check("has a session of its own", session == first)
code, text = bsdbox("start", IMAGE)
check("a second start is refused", code == 1 and "already running" in text and process() == first)
bsdbox("--system", "sh", "-c", "echo kept >/var/tmp/bsdbox-kept")
start = time.time()
code, text = bsdbox("stop")
check("stop", code == 0 and wait_for_end(first, 1), f"{time.time() - start:.0f} s")
check("the log has the console", "All buffers synced" in open(LOG, errors="replace").read())
check("only the user can read the log", os.stat(LOG).st_mode & 0o777 == 0o600)

# Stop while FreeBSD is still starting: it has to wait, not cut the power.
starting = subprocess.Popen([BSDBOX, "start", IMAGE], stderr=subprocess.DEVNULL)
time.sleep(3)
check("status while starting", "starting" in bsdbox("status")[1])
check("stop while starting", bsdbox("stop")[0] == 0)
starting.wait(10)

# With --console, closing the window shuts FreeBSD down.
output = in_terminal("start", "--console", IMAGE, until=b"ready for commands")
check("closing a --console window stops the machine", "ready for commands" in output
      and process() is None)

code, text = bsdbox("start", IMAGE)
check("every shutdown was clean", code == 0 and clean()
      and bsdbox("--system", "cat", "/var/tmp/bsdbox-kept")[1] == "kept\n")
bsdbox("--system", "rm", "/var/tmp/bsdbox-kept")
last = process()
os.kill(last, signal.SIGTERM)
check("kill shuts FreeBSD down", wait_for_end(last, 60)
      and "Uptime" in open(LOG, errors="replace").read())
# The user's next start should not depend on this test.
if settings is None:
    os.remove(SETTINGS)
else:
    open(SETTINGS, "w").write(settings)
sys.exit(failed)
PYTHON

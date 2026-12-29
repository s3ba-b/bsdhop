#!/bin/sh
# Test the default system and the automatic start. No machine may be running.
# Usage: scripts/test-default.sh images/freebsd.raw <name of a system>
root=$(cd "$(dirname "$0")/.." && pwd)
usage="usage: test-default.sh <disk-image.raw> <name of a system>"
exec python3 -I - "$root/bin/bsdbox" "${1:?$usage}" "${2:?$usage}" <<'PYTHON'
import json, os, pty, select, socket, subprocess, sys, tempfile, time

BSDBOX, IMAGE, SYSTEM = sys.argv[1:]
SETTINGS = os.path.expanduser("~/Library/Application Support/bsdbox/settings.json")
failed = False


def check(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'ok   ' if good else 'FAIL '} {name}{f' ({detail!r})' if detail and not good else ''}",
          flush=True)


def bsdbox(*words, data=b""):
    result = subprocess.run([BSDBOX, *words], input=data, timeout=100,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return result.returncode, result.stdout.decode(), result.stderr.decode()


def machine_file(text):
    """Writes the name of the default system, or removes it."""
    path = "/usr/local/bsdbox/.default"
    bsdbox("--system", "sh", "-c", f"cat >{path}" if text else f"rm -f {path}", data=text.encode())


def shell(until, seconds):
    """Opens a shell with plain `bsdbox` in a new terminal and runs a command."""
    pid, terminal = pty.fork()
    if pid == 0:
        os.execv(BSDBOX, [BSDBOX])
    text, end, typed = "", time.time() + seconds, False
    while time.time() < end and until not in text:
        if select.select([terminal], [], [], 0.2)[0]:
            try:
                text += os.read(terminal, 4096).decode(errors="replace")
            except OSError:
                break
        if not typed and "# " in text:
            os.write(terminal, b"echo in $(hostname) $((6 * 7))\r")
            typed = True
    os.write(terminal, b"exit\r")
    time.sleep(0.5)
    os.close(terminal)
    os.waitpid(pid, 0)
    return text


if bsdbox("status")[0] == 0:
    sys.exit("a machine is already running; stop it first: bsdbox stop")
settings = open(SETTINGS).read() if os.path.exists(SETTINGS) else None
share = tempfile.mkdtemp(dir=os.path.dirname(os.path.abspath(IMAGE)))
with socket.socket() as free:
    free.bind(("127.0.0.1", 0))
    port = free.getsockname()[1]
before = ""
try:
    bsdbox("start", "--share", share, "--forward", f"{port}:7", IMAGE)
    before = bsdbox("--system", "sh", "-c", "cat /usr/local/bsdbox/.default 2>/dev/null")[1]
    machine = bsdbox("--system", "hostname")[1].strip()

    machine_file("")
    result = bsdbox("ls")
    check("no default system", result[0] != 0 and "set-default" in result[2], result)
    result = bsdbox("set-default", "no-such-system")
    check("unknown system cannot be the default", result[0] != 0 and "there is no system" in result[2], result)
    check("set-default", bsdbox("set-default", SYSTEM)[0] == 0
          and bsdbox("hostname")[1].strip() == SYSTEM)
    check("list shows the default", any(line.startswith(SYSTEM + " ") and line.endswith("(default)")
                                        for line in bsdbox("list")[1].splitlines()))
    check("--system runs in the machine", machine != SYSTEM and bsdbox("--system", "hostname")[1].strip() == machine)
    check("-d and the default are the same system", bsdbox("-d", SYSTEM, "hostname") == bsdbox("hostname"))
    check("command with the name of a bsdbox command", bsdbox("--", "status")[0] == 127)
    check("exit code", bsdbox("sh", "-c", "exit 9")[0] == 9)

    # This system is never started, so a few files are enough.
    archive = subprocess.run([BSDBOX, "--system", "tar", "-C", "/", "-cf", "-", "bin/sh",
                              "bin/freebsd-version", "etc/rc"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE).stdout
    with tempfile.NamedTemporaryFile() as file:
        file.write(archive)
        file.flush()
        machine_file("")
        bsdbox("import", "test-default", file.name)
    check("the first system becomes the default", "(default)" in
          "".join(line for line in bsdbox("list")[1].splitlines() if line.startswith("test-default ")))
    result = bsdbox("remove", "--yes", "test-default")
    check("removing the default system", "set-default" in result[1] and bsdbox("ls")[0] != 0, result)
    bsdbox("set-default", SYSTEM)

    # From now on, only commands start the machine.
    stopping = subprocess.Popen([BSDBOX, "stop"])
    time.sleep(1)
    result = bsdbox("hostname")
    check("command during the shutdown", "shutting down" in result[2] or result[1].strip() == SYSTEM, result)
    stopping.wait(60)
    bsdbox("stop")
    check("status and stop do not start the machine",
          bsdbox("status")[0] == 1 and bsdbox("stop")[0] == 1 and bsdbox("stop", SYSTEM)[0] == 1)

    text = shell(f"in {SYSTEM} 42", 60)
    check("bsdbox starts the machine and opens a shell", f"in {SYSTEM} 42" in text, text[-300:])
    status = bsdbox("status")[1]
    check("the same options as the last time", share in status and f"localhost:{port} " in status, status)
    bsdbox("stop")

    # Two commands at once, one of them with input.
    data = os.urandom(300_000)
    first = subprocess.Popen([BSDBOX, "cat"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL)
    second = subprocess.Popen([BSDBOX, "hostname"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL)
    output = first.communicate(data, timeout=100)[0]
    check("input of the command that starts the machine", output == data, len(output))
    check("two first commands at once", second.communicate(timeout=100)[0].decode().strip() == SYSTEM)

    check("start without an image uses the last one", "already running" in bsdbox("start")[2])
    bsdbox("stop")
    with open(SETTINGS, "w") as file:
        json.dump({"image": "/no/such.raw", "forward": []}, file)
    result = bsdbox("ls")
    check("missing disk image", result[0] == 255 and "is its drive connected" in result[2], result)
finally:
    if before.strip() != SYSTEM:
        with open(SETTINGS, "w") as file:
            json.dump({"image": os.path.abspath(IMAGE), "forward": []}, file)
        machine_file(before)
    bsdbox("stop")
    if settings is None:
        os.remove(SETTINGS)
    else:
        open(SETTINGS, "w").write(settings)
    subprocess.run(["rm", "-f", share + "/.DS_Store"])
    os.rmdir(share)
sys.exit(failed)
PYTHON

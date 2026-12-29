#!/bin/sh
# Test interactive sessions. Start the machine first, and import a system.
# The last test shuts the machine down.
# Usage: scripts/test-session.sh <name of the system>
root=$(cd "$(dirname "$0")/.." && pwd)
exec python3 -I - "$root/bin/bsdhop" "${1:?usage: test-session.sh <name of the system>}" <<'PYTHON'
import fcntl, os, pty, re, select, signal, struct, subprocess, sys, termios, time

BSDHOP, SYSTEM = sys.argv[1:]
PROMPT = "# "
failed = False


def check(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'ok   ' if good else 'FAIL '} {name}{f' ({detail!r})' if detail and not good else ''}",
          flush=True)


def plain(*words, text=""):
    result = subprocess.run([BSDHOP, *words], input=text, text=True, timeout=20,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return result.returncode, result.stdout


class Window:
    """A terminal window. A local shell in it runs bsdhop and then reports."""

    def __init__(self, system=SYSTEM, rows=30, columns=100, command='"$0" -d "$1" -u root'):
        self.text = ""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.environ["TERM"] = "xterm-256color"
            script = (f'echo "before=$(stty -g)="; {command}; code=$?; '
                      'echo "after=$(stty -g)="; echo "code=$code="')
            os.execv("/bin/sh", ["/bin/sh", "-c", script, BSDHOP, system])
        self.resize(rows, columns)

    def resize(self, rows, columns):
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))

    def wait(self, pattern, seconds=10):
        """Returns everything up to the pattern, or None if it does not come."""
        end = time.time() + seconds
        while not (found := re.search(pattern, self.text)):
            if time.time() > end or not self.read(0.2):
                return None
            # Searching after every small piece would be slow for long output.
            while select.select([self.fd], [], [], 0.01)[0] and self.read(0):
                pass
        before, self.text = self.text[:found.end()], self.text[found.end():]
        return before

    def read(self, seconds):
        if not select.select([self.fd], [], [], seconds)[0]:
            return True
        try:
            data = os.read(self.fd, 65536)
        except OSError:
            return False
        self.text += data.decode(errors="replace")
        return bool(data)

    def type(self, text):
        os.write(self.fd, text.encode())

    def run(self, command, seconds=10):
        """Runs a command in the session and returns its output."""
        self.type(command + "; echo EN''D\r")
        output = self.wait(r"\r\nEND\r\n", seconds)
        self.wait(PROMPT)
        return None if output is None else output.split("\n", 1)[1][:-7].replace("\r\n", "\n").strip()

    def ending(self):
        """The exit code, and whether the terminal has its old settings."""
        output = self.wait(r"code=\d+=", 20) or ""
        after = re.search(r"after=(\S+)=\r\n", output)
        code = re.search(r"code=(\d+)=", output)
        return int(code[1]) if code else None, bool(after) and after[1] == self.before

    def open(self):
        self.before = re.search(r"before=(\S+)=", self.wait(r"before=\S+=\r\n"))[1]
        return self.wait(PROMPT, 15) is not None

    def close(self):
        os.close(self.fd)
        os.waitpid(self.pid, 0)


window = Window()
check("prompt", window.open())
check("size and type of the window", window.run("stty size; echo $TERM") == "30 100\nxterm-256color")
check("name of the terminal", (window.run("tty") or "").startswith("/dev/pts/"))
check("home directory of root", window.run("pwd; id -un") == "/root\nroot")
check("Polish letters", window.run("echo 'zażółć gęślą jaźń'") == "zażółć gęślą jaźń")

window.type("sleep 100\r")
time.sleep(0.5)
start = time.time()
window.type("\x03")
window.wait(PROMPT)
check("Ctrl-C", window.run("echo $?") == "130" and time.time() - start < 5)

window.type("rm -f /root/session-test; vi /root/session-test\r")
window.wait("new file")
window.type("ifirst line\rsecond line\x1b:wq\r")
window.wait(PROMPT)
check("vi writes a file", window.run("cat /root/session-test; rm /root/session-test")
      == "first line\nsecond line")

window.resize(45, 132)
time.sleep(0.3)
check("changed window size", window.run("stty size") == "45 132")
window.type("vi /etc/services\r")
window.wait("/etc/services")
time.sleep(0.5)
window.read(0.5)
window.text = ""
window.resize(20, 80)
drawn = window.wait(r"\x1b\[2J", 5)
window.type("\x1b:q!\r")
time.sleep(0.5)
# The file shown by vi contains text that looks like the prompt.
window.run("true")
check("vi draws again after a new window size", drawn is not None)

expected = "\n".join(map(str, range(1, 100001)))
check("long output", window.run("seq 100000", 20) == expected)

second = Window()
check("two sessions at once", second.open() and second.run("tty") != window.run("tty")
      and second.run("echo two") == "two" and window.run("echo one") == "one")
second.type("sleep 7777\r")
time.sleep(0.5)
running = plain("-d", SYSTEM, "sh", "-c", "ps ax | grep -c '[s]leep 7777'")[1].strip()
second.close()
time.sleep(1)
left = plain("-d", SYSTEM, "sh", "-c", "ps ax | grep -c '[s]leep 7777'")[1].strip()
check("closing the window ends its programs", (running, left) == ("1", "0"), (running, left))

window.run("sleep 8888 &")
start = time.time()
window.type("exit 7\r")
code = window.ending()
check("exit code and terminal after exit", code == (7, True) and time.time() - start < 5, code)
window.close()

window = Window()
window.open()
client = subprocess.run(["pgrep", "-P", str(window.pid), "bsdhop"], capture_output=True, text=True)
os.kill(int(client.stdout), signal.SIGTERM)
code = window.ending()
check("terminal after kill", code == (128 + signal.SIGTERM, True), code)
window.close()

window = Window(system="no-such-system")
window.before = re.search(r"before=(\S+)=", window.wait(r"before=\S+=\r\n"))[1]
code = window.ending()
check("unknown system", code == (1, True), code)
window.close()

def single(command):
    """Runs one command line in a new window. Returns its output and its ending."""
    window = Window(command=command)
    window.before = re.search(r"before=(\S+)=", window.wait(r"before=\S+=\r\n"))[1]
    output = (window.wait(r"(?=after=)", 20) or "").replace("\r\n", "\n")
    code = window.ending()
    window.close()
    return output, code


result = single('"$0" -d "$1" sh -c "test -t 0 && test -t 1 && test -t 2 && stty size; exit 6"')
check("single command in a terminal", result == ("30 100\n", (6, True)), result)
result = single('"$0" -d "$1" sh -c "test -t 1 || echo plain" | cat')
check("single command with a pipe", result == ("plain\n", (0, True)), result)
result = single('"$0" -d "$1" sh -c "test -t 2 || echo plain" 2>/dev/null')
check("single command without error output", result == ("plain\n", (0, True)), result)
result = single('set -m; "$0" -d "$1" sh -c "test -t 1 || echo plain" </dev/null & wait $!')
check("single command in the background", result[0].startswith("plain\n") and result[1] == (0, True), result)
result = single('"$0" -d "$1" -u nobody sh -c \'id -un; : <$(tty) && echo opened\'')
check("terminal of another user", result == ("nobody\nopened\n", (0, True)), result)
window = Window(command='"$0" -d "$1" -u root vi /root/session-test')
window.before = re.search(r"before=(\S+)=", window.wait(r"before=\S+=\r\n"))[1]
window.wait("new file")
window.type("isingle\x1b:wq\r")
code = window.ending()
check("vi as a single command", code == (0, True)
      and plain("-d", SYSTEM, "-u", "root", "sh", "-c", "cat /root/session-test; rm /root/session-test")[1] == "single\n", code)
window.close()

check("commands without a terminal", plain("-d", SYSTEM, "sh", "-c", "test -t 0 || echo no") == (0, "no\n"))
check("shell reads commands from a pipe", plain("-d", SYSTEM, text="echo $((6 * 7)); exit 3\n") == (3, "42\n"))

window = Window()
window.open()
plain("stop")
code = window.ending()
check("terminal after the machine stops", code[0] not in (None, 0) and code[1], code)
window.close()
sys.exit(failed)
PYTHON

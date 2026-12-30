#!/bin/sh
# Test port forwarding. Start the machine first:
# bin/bsdhop start --forward 18007:7 --forward 18079:79 --forward 18080:80 \
#     --forward 18081 images/freebsd.raw
root=$(cd "$(dirname "$0")/.." && pwd)
exec python3 -I - "$root/bin/bsdhop" <<'PYTHON'
import hashlib, os, re, socket, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

BSDHOP = sys.argv[1]
ECHO, DOWNLOAD, HASH, SPARE = 18007, 18079, 18080, 18081
# inetd accepts only names of services, so these are ports from /etc/services.
NEW, SERVER, OTHER = 18082, 5999, 3690
NAMES = {SERVER: "cvsup", OTHER: "svn"}
SIZE = 50_000_000
failed = False


def check(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'ok   ' if good else 'FAIL '} {name}{f' ({detail})' if detail else ''}", flush=True)


def bsd(script, timeout=20):
    result = subprocess.run([BSDHOP, "--system", "sh", "-s"], input=script.encode(),
                            stdout=subprocess.PIPE, timeout=timeout)
    return result.stdout.decode().strip()


def forward(*words):
    result = subprocess.run([BSDHOP, "forward", *words], stdin=subprocess.DEVNULL, timeout=20,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return result.returncode, result.stdout


def soon(condition):
    """Waits until the machine has noticed a change."""
    end = time.time() + 6
    while not (good := condition()) and time.time() < end:
        time.sleep(0.2)
    return good


def answers(port, host="127.0.0.1"):
    try:
        return exchange(port, b"hello", host) == b"hello"
    except OSError:
        return False


def is_open(port):
    try:
        connect(port).close()
        return True
    except OSError:
        return False


def connect(port, host="127.0.0.1"):
    return socket.create_connection((host, port), 15)


def read_all(connection):
    parts = []
    while data := connection.recv(1 << 16):
        parts.append(data)
    return b"".join(parts)


def exchange(port, data, host="127.0.0.1"):
    """Sends data and the end of input, and returns the whole answer."""
    with connect(port, host) as connection:
        def write():
            connection.sendall(data)
            connection.shutdown(socket.SHUT_WR)
        writer = threading.Thread(target=write)
        writer.start()
        answer = read_all(connection)
        writer.join()
        return answer


def refused(port):
    """True if the client gets an error instead of an empty answer."""
    try:
        return exchange(port, b"") is None
    except TimeoutError:
        return False
    except OSError:
        return True


# inetd listens only on 127.0.0.1 in FreeBSD.
want, start_of_file = bsd(f"""
cat >/var/run/bsdhop-test.conf <<END
echo stream tcp nowait root internal
finger stream tcp nowait root /bin/cat cat /var/tmp/bsdhop-test
http stream tcp nowait root /sbin/sha256 sha256 -q
END
head -c {SIZE} /dev/random >/var/tmp/bsdhop-test
inetd -a 127.0.0.1 -R 0 -p /var/run/bsdhop-test.pid /var/run/bsdhop-test.conf
sha256 -q /var/tmp/bsdhop-test
head -c 9 /var/tmp/bsdhop-test | od -An -v -tx1 | tr -d " "
""").split()
open_file = bytes.fromhex(start_of_file)
try:
    soon(lambda: answers(ECHO))
    check("small answer", exchange(ECHO, b"hello") == b"hello")
    check("localhost over IPv6", exchange(ECHO, b"hello", "::1") == b"hello")

    listening = subprocess.run(["lsof", "-nP", f"-iTCP:{ECHO}", "-sTCP:LISTEN"],
                               capture_output=True, text=True).stdout
    addresses = set(re.findall(r"TCP (\S+):\d+ \(LISTEN\)", listening))
    check("closed to other computers", addresses == {"127.0.0.1", "[::1]"})

    start = time.time()
    good = hashlib.sha256(exchange(DOWNLOAD, b"")).hexdigest() == want
    check("download 50 MB", good, f"{SIZE / 1e6 / (time.time() - start):.0f} MB/s")

    # The client says nothing, so only the server can end the connection.
    with connect(DOWNLOAD) as connection:
        connection.settimeout(5)
        try:
            good = hashlib.sha256(read_all(connection)).hexdigest() == want
        except TimeoutError:
            good = False
    check("client is told that the server has finished", good)

    data = os.urandom(SIZE)
    start = time.time()
    good = exchange(HASH, data).decode().strip() == hashlib.sha256(data).hexdigest()
    check("upload 50 MB, then an answer", good, f"{SIZE / 1e6 / (time.time() - start):.0f} MB/s")

    blocks = [os.urandom(200_000) for _ in range(30)]
    with ThreadPoolExecutor(30) as pool:
        check("30 connections at once", list(pool.map(lambda b: exchange(ECHO, b), blocks)) == blocks)

    start = time.time()
    good = all(exchange(ECHO, b"%d" % i) == b"%d" % i for i in range(200))
    check("200 connections in turn", good, f"{(time.time() - start) / 200 * 1000:.0f} ms each")

    with connect(DOWNLOAD) as stalled:
        stalled.recv(10)
        time.sleep(1)
        check("a stalled client blocks nobody",
              exchange(ECHO, b"x") == b"x" and bsd("echo y") == "y")
    time.sleep(1)
    check("server is told that a client left", bsd("pgrep -f '^cat /var/tmp/bsdhop-test'") == "")

    with ThreadPoolExecutor(1) as pool:
        download = pool.submit(exchange, DOWNLOAD, b"")
        times = []
        while not download.done():
            start = time.time()
            bsd("true")
            times.append(time.time() - start)
        check("commands work during a download",
              hashlib.sha256(download.result()).hexdigest() == want and max(times) < 2,
              f"slowest {max(times) * 1000:.0f} ms")

    check("port without a server gives an error", refused(SPARE))
    server = subprocess.Popen([BSDHOP, "--system", "sh", "-c", "echo six | nc -6 -N -l ::1 18081"],
                              stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    time.sleep(1)
    check("server on ::1 only", exchange(SPARE, b"") == b"six\n")
    try:
        server.wait(5)
    except subprocess.TimeoutExpired:
        server.kill()

    # Ports that change while the machine runs.
    before = forward()[1]
    check("new port without a restart", forward(f"{NEW}:7")[0] == 0 and answers(NEW))
    check("the same port again is refused", forward(f"{NEW}:80")[0] == 1 and answers(NEW))
    with connect(NEW) as connection:
        connection.sendall(b"a")
        connection.recv(1)
        removed = forward("--remove", str(NEW))[0] == 0
        connection.sendall(b"b")
        check("removed port", removed and not is_open(NEW))
        check("an open connection stays", connection.recv(1) == b"b")
    check("port that was not added", forward("--remove", str(NEW))[0] == 1)
    check("wrong port", forward("x")[0] == 1 and forward("0")[0] == 1 and forward("70000")[0] == 1)
    check("the other ports stay", forward()[1] == before and answers(ECHO))

    # The local network. The machine is another computer for macOS, and it reaches
    # macOS through the address of its router.
    router = bsd("route -n get default | awk '/gateway:/ {print $2}'")

    def answers_machine(port):
        return bsd(f"echo hello | nc -N -w 3 {router} {port}") == "hello"

    check("a usual port is closed to another computer", not answers_machine(ECHO))
    check("port for the local network", forward(f"lan:{NEW}:7")[0] == 0 and answers_machine(NEW))
    check("it works on this Mac too", answers(NEW) and answers(NEW, "::1"))
    check("the list shows who can connect",
          f"localhost:{NEW} (also from the local network) leads to port 7" in forward()[1])
    forward("--remove", str(NEW))
    check("closed to all after that", not answers_machine(NEW) and not is_open(NEW))
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", 0))
        taken.listen()
        check("a port of a macOS program is not taken", forward(f"lan:{taken.getsockname()[1]}")[0] == 1)
    check("wrong port for the local network", forward("lan:")[0] == 1 and forward("lan:auto")[0] == 1)

    def serve(port):
        bsd(f"""cat >/var/run/bsdhop-test{port}.conf <<END
{NAMES[port]} stream tcp nowait root /bin/cat cat
END
inetd -a 127.0.0.1 -R 0 -p /var/run/bsdhop-test{port}.pid /var/run/bsdhop-test{port}.conf""")

    was_automatic = "found by themselves" in before
    serve(SERVER)
    if not was_automatic:
        check("servers are not found without the option", not is_open(SERVER))
    with socket.socket() as taken:
        taken.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        taken.bind(("127.0.0.1", OTHER))
        taken.listen()
        forward("auto")
        check("server that was running already", soon(lambda: answers(SERVER)))
        serve(OTHER)
        check("port that is in use on macOS", soon(lambda: f"port {OTHER} in FreeBSD has a server, but"
                                                   in forward()[1]), forward()[1])
    check("chosen ports are not found again", "leads to port 7 in FreeBSD (found)" not in forward()[1])
    check("a chosen port replaces a found one",
          forward(f"{SERVER}:79")[0] == 0 and exchange(SERVER, b"")[:9] == open_file[:9])
    forward("--remove", str(SERVER))
    soon(lambda: "(found)" in forward()[1])
    check("a found port is closed to another computer", not answers_machine(SERVER))
    check("a found port opens to the local network",
          forward(f"lan:{SERVER}")[0] == 0 and answers_machine(SERVER))
    forward("--remove", str(SERVER))
    check("found again after that", soon(lambda: answers(SERVER)))
    bsd(f"kill $(cat /var/run/bsdhop-test{SERVER}.pid)")
    check("the port closes with its server", soon(lambda: not is_open(SERVER)))
    if not was_automatic:
        forward("--remove", "auto")
    check("nothing is left", soon(lambda: forward()[1] == before), forward()[1])
finally:
    bsd("for f in /var/run/bsdhop-test?*.pid; do kill $(cat $f); done 2>/dev/null")
    bsd("kill $(cat /var/run/bsdhop-test.pid); rm -f /var/tmp/bsdhop-test /var/run/bsdhop-test*")
sys.exit(failed)
PYTHON

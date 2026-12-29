#!/bin/sh
# Test port forwarding. Start the machine first:
# bin/bsdbox start --forward 18007:7 --forward 18079:79 --forward 18080:80 \
#     --forward 18081 images/freebsd.raw
root=$(cd "$(dirname "$0")/.." && pwd)
exec python3 -I - "$root/bin/bsdbox" <<'PYTHON'
import hashlib, os, re, socket, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

BSDBOX = sys.argv[1]
ECHO, DOWNLOAD, HASH, SPARE = 18007, 18079, 18080, 18081
SIZE = 50_000_000
failed = False


def check(name, good, detail=""):
    global failed
    failed |= not good
    print(f"{'ok   ' if good else 'FAIL '} {name}{f' ({detail})' if detail else ''}", flush=True)


def bsd(script, timeout=20):
    result = subprocess.run([BSDBOX, "--system", "sh", "-s"], input=script.encode(),
                            stdout=subprocess.PIPE, timeout=timeout)
    return result.stdout.decode().strip()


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
want = bsd(f"""
cat >/var/run/bsdbox-test.conf <<END
echo stream tcp nowait root internal
finger stream tcp nowait root /bin/cat cat /var/tmp/bsdbox-test
http stream tcp nowait root /sbin/sha256 sha256 -q
END
head -c {SIZE} /dev/random >/var/tmp/bsdbox-test
inetd -a 127.0.0.1 -R 0 -p /var/run/bsdbox-test.pid /var/run/bsdbox-test.conf
sha256 -q /var/tmp/bsdbox-test
""")
try:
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
    check("server is told that a client left", bsd("pgrep -f '^cat /var/tmp/bsdbox-test'") == "")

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
    server = subprocess.Popen([BSDBOX, "--system", "sh", "-c", "echo six | nc -6 -N -l ::1 18081"],
                              stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    time.sleep(1)
    check("server on ::1 only", exchange(SPARE, b"") == b"six\n")
    try:
        server.wait(5)
    except subprocess.TimeoutExpired:
        server.kill()
finally:
    bsd("kill $(cat /var/run/bsdbox-test.pid); rm -f /var/tmp/bsdbox-test /var/run/bsdbox-test.*")
sys.exit(failed)
PYTHON

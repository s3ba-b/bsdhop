# Forwarding ports

`--forward 8080` passes connections from port 8080 on macOS to port 8080 in FreeBSD. `--forward 8080:80` leads to port 80 instead. The option can be repeated:

```sh
bsdhop start --forward 8080 --forward 8022:22
```

A server in FreeBSD may listen on 127.0.0.1. On macOS the port is open only to this Mac, not to other computers, unless you allow it (see below). Add, remove and show ports while the machine runs. bsdhop remembers them for the next start:

```sh
bsdhop forward 8080:80
bsdhop forward --remove 8080
bsdhop forward
```

`bsdhop forward auto` finds servers by itself: when a program in FreeBSD starts to listen on a TCP port, the same port opens on macOS, and closes when the program ends. This works about a second after the change. If a macOS program already uses the port, or its number is below 1024, `bsdhop forward` says so; choose another port then, such as `8080:80`. Turn it off with `bsdhop forward --remove auto`. At the start of the machine, use `--forward auto`.

To let in other computers from your local network, for example a phone on the same Wi-Fi, write `lan:` before the port. This works for one port at a time, and never for `auto`:

```sh
bsdhop forward lan:8080:80
ipconfig getifaddr en0
```

The second command usually shows the address of your Mac on Wi-Fi. The other computer then opens `http://<address>:8080`. If the port is already forwarded, remove it first. To close it, use `bsdhop forward --remove 8080`.

- Everybody in that network can connect, also in a café. Do this only with a server that is meant for others.
- For the server, every connection comes from 127.0.0.1. A server that trusts this address, as some databases do, then trusts the whole network.
- bsdhop refuses connections from the internet and from a VPN.
- If the firewall of macOS is on, it may block bsdhop.
- bsdhop remembers the port, and opens it again in the next network too.

To try a port, start a server for one request, and open it from another window:

```sh
bsdhop sh -c 'printf "HTTP/1.0 200 OK\r\n\r\nhello from FreeBSD\n" | nc -N -l 127.0.0.1 8080'
curl localhost:8080
```

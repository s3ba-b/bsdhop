# Separate systems

One machine can hold several FreeBSD systems, as WSL 2 holds several distributions. Each is a jail: it has its own files, programs and users, and shares the kernel and the network with the machine. Of the devices in `/dev`, it sees only a few harmless ones, such as `null` and `random`. One system can also get the [GPU](gpu.md).

`bsdhop import <name>` downloads FreeBSD 15.2 (150 MB), checks it and creates a system from it:

```sh
bsdhop import web
bsdhop -d web
bsdhop -d web freebsd-version
bsdhop -d web -u root pkg install -y nginx
bsdhop list
bsdhop stop web
bsdhop export web web.tzst
bsdhop clone web web2
bsdhop set-default web2
bsdhop remove web
```

- The first system becomes the default one, which is used by commands without `-d`.
- `bsdhop import web <archive>` uses a file from your Mac instead: a `base.txz` of FreeBSD, or a system saved with `export`. Its FreeBSD version must not be newer than the one in the machine. [FreeBSD 15.2-RELEASE](https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/) works; the `MANIFEST` file there contains the SHA-256 checksum. FreeBSD does not publish `base.txz` for 16.0-CURRENT.
- `bsdhop import --setup <script> web` also runs a script from macOS in the new system. It runs as root, and finds the name of the ordinary user in the variable `BSDHOP_USER`. For example, a script with the lines `#!/bin/sh` and `env ASSUME_ALWAYS_YES=yes pkg install nginx` creates a system with a web server. If the script fails, the system stays, so that you can see what happened.
- `bsdhop -d web` opens a shell. Full-screen programs, Ctrl-C and changes of the window size work in it. Type `exit` to leave. Closing the window ends the programs started in it.
- A system starts with its first command, together with the services enabled in its `/etc/rc.conf`, and runs until `stop <name>` or until the machine stops.
- The directory from `--share` is `/mnt/mac` in every system. `--forward` works too, because the network is shared. Two systems cannot use the same port.
- `export` and `clone` copy a system, so stop it first. `import` accepts an exported file, also on another Mac. Keep it private: it holds everything from the system, including passwords and keys.
- `remove` deletes all files of the system, but not those in `/mnt/mac`.
- FreeBSD 15.2 takes about 700 MB. A new disk image has about 2.1 GB of free space, see [A larger disk](machine.md#a-larger-disk).
- Do not treat a system as a safe place for programs you do not trust: they can change the shared directory and use the network.

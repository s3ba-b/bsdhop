# bsdhop

A macOS command-line program that runs FreeBSD systems in a lightweight virtual machine and executes FreeBSD commands from the macOS terminal, as WSL 2 does for Linux on Windows. It uses Apple's Virtualization.framework and is written in Swift.

It is for developers who use a Mac with Apple Silicon and want to try FreeBSD from the macOS terminal.

This is a learning project, not a replacement for existing tools. Much of the code was written with the help of Claude, an AI assistant.

## Status

All 9 planned stages are done. You work in separate FreeBSD systems (jails). The machine that runs them boots a FreeBSD 16.0-CURRENT image, stays in the background and starts when a command needs it. The systems can use a directory from macOS, and macOS can reach their servers through localhost.

The full plan, with stages, decisions and sources, is in [docs/plan.md](docs/plan.md).

## Requirements

- A Mac with Apple Silicon
- macOS 13 or later
- Xcode Command Line Tools
- Rust with the target `aarch64-unknown-freebsd` (`rustup target add aarch64-unknown-freebsd`)

FreeBSD disk images are not stored in this repository. They are downloaded separately.

## Running

The image needs one change before the first start: a file `/efi/freebsd/loader.env` on its EFI partition with the line `hint.vtgpu.0.disabled=1`. Without it, FreeBSD stops during boot. See stage 1 in the plan. Commands also need the agent, see below.

Build the program:

```sh
scripts/build.sh
```

Start the machine once with the disk image. This takes about 15 seconds. Then create a system from a `base.txz` archive (see "Separate systems"):

```sh
bin/bsdhop start images/freebsd.raw
bin/bsdhop import test base.txz
```

Open a shell in it, or run single commands:

```sh
bin/bsdhop
bin/bsdhop ls /
bin/bsdhop sh -c 'ls /etc | wc -l'
```

From now on, the machine starts by itself when a command needs it, with the same image, `--share` and `--forward` as the last time. These settings are in `~/Library/Application Support/bsdhop/settings.json`. The machine runs in the background until you stop it:

```sh
bin/bsdhop status
bin/bsdhop stop
```

Shut FreeBSD down before you turn the Mac off or disconnect the drive with the image. It does not start by itself after you log in to macOS, only with the first command.

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdhop itself. Commands run as root, without a terminal. For full-screen programs such as `vi`, open a shell with `bsdhop`.

`bsdhop --system` opens a shell in the machine itself, and `bsdhop --system <command>` runs a command there. This is for repairs and for things a system cannot do, such as loading kernel modules.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdhop/machine.log`. To use the console, start the machine with `bin/bsdhop start --console images/freebsd.raw` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

`start`, `status`, `stop`, `import`, `list`, `set-default` and `remove` are commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- <command>`.

## Installing the agent

The agent is a small Rust program that runs in FreeBSD and talks to macOS over a second serial port. The machine must be shut down each time you run `sync-image.sh`.

1. On macOS, copy the guest scripts to the image: `scripts/sync-image.sh images/freebsd.raw`
2. In FreeBSD, export the libraries needed for linking: `sh /boot/efi/bsdhop/export-sysroot.sh`, then `shutdown -p now`
3. On macOS, fetch the libraries, build the agent and copy it to the image:

   ```sh
   scripts/sync-image.sh images/freebsd.raw
   scripts/build-agent.sh
   scripts/sync-image.sh images/freebsd.raw
   ```

4. In FreeBSD, on the console (`start --console`), install it: `sh /boot/efi/bsdhop/install.sh`, then `shutdown -p now`. Once an agent is installed, `bin/bsdhop --system sh /boot/efi/bsdhop/install.sh` does the same from macOS, unless the protocol version has changed

After changing the agent, repeat only `build-agent.sh`, `sync-image.sh` and step 4.

To test the connection, shut the machine down and run `bin/bsdhop --ping images/freebsd.raw`. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down. To test commands, start the machine and run `scripts/test-commands.sh`.

## Sharing a directory

FreeBSD has no virtiofs driver yet. `build-virtiofs.sh` builds it from code that is still under review, plus a fix from this repository. Do this once, with the agent installed and the machine running:

```sh
scripts/build-virtiofs.sh
bin/bsdhop stop
```

Then start the machine with a directory. It appears in FreeBSD as `/mnt/mac`:

```sh
bin/bsdhop start --share ~/bsd-files images/freebsd.raw
```

FreeBSD can change and delete everything in this directory, and the driver is experimental. Use a separate directory with copies of files, not your home directory. Turn FreeBSD off with `bsdhop stop`.

To test sharing, run `scripts/test-share.sh ~/bsd-files`.

## Forwarding ports

`--forward 8080` passes connections from port 8080 on macOS to port 8080 in FreeBSD. `--forward 8080:80` leads to port 80 instead. The option can be repeated:

```sh
bin/bsdhop start --forward 8080 --forward 8022:22 images/freebsd.raw
```

A server in FreeBSD may listen on 127.0.0.1. On macOS the port is open only to this Mac, not to other computers. To try it, start a server for one request, and open it from another window:

```sh
bin/bsdhop sh -c 'printf "HTTP/1.0 200 OK\r\n\r\nhello from FreeBSD\n" | nc -N -l 127.0.0.1 8080'
curl localhost:8080
```

To test forwarding, see the first lines of `scripts/test-forward.sh`.

To test starting and stopping, run `scripts/test-background.sh images/freebsd.raw` while no machine is running.

## Separate systems

One machine can hold several FreeBSD systems, as WSL 2 holds several distributions. Each is a jail: it has its own files, programs and users, and shares the kernel and the network with the machine.

A system is created from a `base.txz` archive. Its FreeBSD version must not be newer than the one in the machine. [FreeBSD 15.2-RELEASE](https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/) works; the `MANIFEST` file there contains the SHA-256 checksum. FreeBSD does not publish `base.txz` for 16.0-CURRENT.

```sh
bin/bsdhop import web base.txz
bin/bsdhop -d web
bin/bsdhop -d web freebsd-version
bin/bsdhop -d web pkg install -y nginx
bin/bsdhop list
bin/bsdhop stop web
bin/bsdhop set-default web
bin/bsdhop remove web
```

- The first system becomes the default one, which is used by commands without `-d`.
- `bsdhop -d web` opens a shell. Full-screen programs, Ctrl-C and changes of the window size work in it. Type `exit` to leave. Closing the window ends the programs started in it.
- A system starts with its first command, together with the services enabled in its `/etc/rc.conf`, and runs until `stop <name>` or until the machine stops.
- The directory from `--share` is `/mnt/mac` in every system. `--forward` works too, because the network is shared. Two systems cannot use the same port.
- `remove` deletes all files of the system, but not those in `/mnt/mac`.
- FreeBSD 15.2 takes about 700 MB. A new disk image has about 2.1 GB of free space.
- Do not treat a system as a safe place for programs you do not trust: they can change the shared directory and use the network.

To test this, start the machine with `--share <directory>` and run `scripts/test-systems.sh <directory> base.txz`. To test the shell, run `scripts/test-session.sh <name of a system>`; at the end, it shuts the machine down. To test the default system and the automatic start, run `scripts/test-default.sh images/freebsd.raw <name of a system>` while no machine is running.

# bsdhop

A macOS command-line program that runs FreeBSD systems in a lightweight virtual machine and executes FreeBSD commands from the macOS terminal, as WSL 2 does for Linux on Windows. It uses Apple's Virtualization.framework and is written in Swift.

It is for developers who use a Mac with Apple Silicon and want to try FreeBSD from the macOS terminal.

This is a learning project, not a replacement for existing tools. Much of the code was written with the help of Claude, an AI assistant.

## Status

All 9 planned stages are done. You work in separate FreeBSD systems (jails). The machine that runs them boots a FreeBSD 16.0-CURRENT image, stays in the background and starts when a command needs it. The systems can use a directory from macOS, and macOS can reach their servers through localhost.

The full plan, with stages, decisions and sources, is in [docs/plan.md](docs/plan.md).

## Requirements

- A Mac with Apple Silicon
- macOS 13 or later (tested only on macOS 27)
- Xcode Command Line Tools with Swift 6.2 or later
- Rust 1.85 or later with the target `aarch64-unknown-freebsd` (`rustup target add aarch64-unknown-freebsd`)
- About 8 GB of free disk space

## Installing

You do this once. Run the commands in the directory of this repository.

### 1. Download FreeBSD

The disk image is an unmodified copy of a [FreeBSD](https://www.freebsd.org) snapshot from 2026-12-28. It is in the [releases](https://github.com/s3ba-b/bsdhop/releases/tag/freebsd-image-20261228) of this repository, together with its source code and licenses. Download the image, about 600 MB, and the file with its checksum:

```sh
mkdir -p images
cd images
url=https://github.com/s3ba-b/bsdhop/releases/download/freebsd-image-20261228
curl -fLO "$url/FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz"
curl -fLO "$url/CHECKSUM.SHA256-20261228-9c8d81a3524f-293284"
shasum -a 256 --ignore-missing -c CHECKSUM.SHA256-20261228-9c8d81a3524f-293284
```

The last command has to print `OK`. Then unpack the image to `images/freebsd.raw`, which takes about 6 GB:

```sh
gunzip -c FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz >freebsd.raw
cd ..
```

**Known limitation:** this is a snapshot of the development version. bsdhop was tested only with this snapshot, and sharing a directory works only with it. The copy is here because the FreeBSD server keeps only the last two snapshots.

### 2. Build bsdhop and prepare the image

```sh
scripts/build.sh
scripts/sync-image.sh images/freebsd.raw
```

`sync-image.sh` copies files to the image and adds a setting without which FreeBSD stops during boot. The machine must be shut down each time you run it.

### 3. Build the agent

The agent is a small Rust program that runs in FreeBSD and talks to macOS over a second serial port. To build it, you need libraries from FreeBSD. Start the machine with its console:

```sh
bin/bsdhop start --console images/freebsd.raw
```

Log in as `root`; the image has no password. Export the libraries and shut FreeBSD down:

```sh
sh /boot/efi/bsdhop/export-sysroot.sh
shutdown -p now
```

Back on macOS, fetch the libraries, build the agent and copy it to the image:

```sh
scripts/sync-image.sh images/freebsd.raw
scripts/build-agent.sh
scripts/sync-image.sh images/freebsd.raw
```

### 4. Install the agent

Start the machine with its console again, and log in as `root`:

```sh
bin/bsdhop start --console images/freebsd.raw
```

In FreeBSD:

```sh
sh /boot/efi/bsdhop/install.sh
shutdown -p now
```

To check the result, run `bin/bsdhop --ping images/freebsd.raw` on macOS. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down.

### 5. Create a system

Download an archive with FreeBSD 15.2, about 150 MB, start the machine and create a system named `test`:

```sh
curl -fL -o images/base.txz https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/base.txz
bin/bsdhop start images/freebsd.raw
bin/bsdhop import test images/base.txz
```

### After changing the agent

Shut the machine down, run `scripts/build-agent.sh` and `scripts/sync-image.sh images/freebsd.raw`, start the machine again and run `bin/bsdhop --system sh /boot/efi/bsdhop/install.sh`. If the protocol version has changed, repeat step 4 instead.

## Running

Open a shell in the default system, or run single commands:

```sh
bin/bsdhop
bin/bsdhop ls /
bin/bsdhop sh -c 'ls /etc | wc -l'
```

From now on, the machine starts by itself when a command needs it, with the same image and options as the last time. These settings are in `~/Library/Application Support/bsdhop/settings.json`. The machine runs in the background until you stop it:

```sh
bin/bsdhop status
bin/bsdhop stop
```

Shut FreeBSD down before you turn the Mac off or disconnect the drive with the image. It does not start by itself after you log in to macOS, only with the first command.

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdhop itself. Commands run as root, without a terminal. For full-screen programs such as `vi`, open a shell with `bsdhop`.

`bsdhop --system` opens a shell in the machine itself, and `bsdhop --system <command>` runs a command there. This is for repairs and for things a system cannot do, such as loading kernel modules.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdhop/machine.log`. To use the console, start the machine with `bin/bsdhop start --console images/freebsd.raw` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

`start`, `status`, `stop`, `import`, `export`, `clone`, `grow`, `list`, `set-default` and `remove` are commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- <command>`.

## Processors and memory

The machine has 2 processors and 2 GB of memory. To change this, name the new values when you start it. bsdhop remembers them:

```sh
bin/bsdhop start --cpus 4 --memory 4G images/freebsd.raw
```

`bsdhop start` without any option uses the values from the last time. With an option, all options that you leave out go back to their defaults. The least memory is 512 MB.

## A larger disk

A new disk image has about 2 GB of free space. To make it larger, stop the machine and name the new size of the whole disk:

```sh
bin/bsdhop stop
bin/bsdhop grow 20G
```

The file takes space on the Mac only when FreeBSD writes to it. The disk cannot be made smaller again. During the change, bsdhop keeps a copy of the old disk next to the image, and deletes it when everything has worked. It also starts the machine.

To test both, run `scripts/test-machine.sh images/freebsd.raw` while no machine is running. It uses a temporary copy of the image.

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

The agent has unit tests, which run on macOS without a machine: `cargo test --manifest-path agent/Cargo.toml`. To test commands, start the machine and run `scripts/test-commands.sh`. To test forwarding, see the first lines of `scripts/test-forward.sh`.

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
bin/bsdhop export web web.tzst
bin/bsdhop clone web web2
bin/bsdhop set-default web2
bin/bsdhop remove web
```

- The first system becomes the default one, which is used by commands without `-d`.
- `bsdhop -d web` opens a shell. Full-screen programs, Ctrl-C and changes of the window size work in it. Type `exit` to leave. Closing the window ends the programs started in it.
- A system starts with its first command, together with the services enabled in its `/etc/rc.conf`, and runs until `stop <name>` or until the machine stops.
- The directory from `--share` is `/mnt/mac` in every system. `--forward` works too, because the network is shared. Two systems cannot use the same port.
- `export` and `clone` copy a system, so stop it first. `import` accepts an exported file, also on another Mac. Keep it private: it holds everything from the system, including passwords and keys.
- `remove` deletes all files of the system, but not those in `/mnt/mac`.
- FreeBSD 15.2 takes about 700 MB. A new disk image has about 2.1 GB of free space, see "A larger disk".
- Do not treat a system as a safe place for programs you do not trust: they can change the shared directory and use the network.

To test this, start the machine with `--share <directory>` and run `scripts/test-systems.sh <directory> base.txz`. To test the shell, run `scripts/test-session.sh <name of a system>`; at the end, it shuts the machine down. To test the default system and the automatic start, run `scripts/test-default.sh images/freebsd.raw <name of a system>` while no machine is running.

## Contributing

Bug reports are welcome: open an issue and give your macOS version, the command and the whole error message. Changes to the code are not accepted for now, so please do not open pull requests. This is a project of one person, so answers may take time.

Do not report security problems in issues, see [SECURITY.md](SECURITY.md).

## License

bsdhop is under the [MIT license](LICENSE). A patch in this repository contains fragments of FreeBSD, which keep their own licenses, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The disk image has its own licenses too, see `FREEBSD-IMAGE-NOTICES.txt` in its release.

FreeBSD is a registered trademark of the FreeBSD Foundation. bsdhop is not affiliated with, sponsored by or endorsed by the FreeBSD Project or the FreeBSD Foundation.

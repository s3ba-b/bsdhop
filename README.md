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
- About 6 GB of free disk space

## Installing

```sh
curl -fsSL https://raw.githubusercontent.com/s3ba-b/bsdhop/main/install.sh | sh
```

This installs bsdhop in `~/.local`, downloads FreeBSD (about 750 MB), and creates the first system, named `freebsd`. It does not need administrator rights. You can read [install.sh](install.sh) before you run it.

FreeBSD is in `~/Library/Application Support/bsdhop`. To keep it in another directory, for example on another drive, end the command with `| sh -s -- --directory <directory>`. The disk of the machine can grow to 20 GB, but takes only the space that FreeBSD uses.

If something goes wrong, for example the connection is lost, run `bsdhop setup` again. It goes on from where it stopped.

**To update,** stop the machine with `bsdhop stop` and run the same command. Your systems stay as they are.

**To remove everything,** including all your FreeBSD systems, run `bsdhop stop` and delete `~/.local/bin/bsdhop`, `~/.local/lib/bsdhop` and `~/Library/Application Support/bsdhop`.

**Known limitation:** the disk image is an unmodified copy of a [FreeBSD](https://www.freebsd.org) development snapshot from 2026-12-28. It is in the [releases](https://github.com/s3ba-b/bsdhop/releases/tag/freebsd-image-20261228) of this repository, together with its source code and licenses. bsdhop was tested only with this snapshot.

To build bsdhop from the source code, see [docs/building.md](docs/building.md). The examples below use `bin/bsdhop`, the program built that way. If you installed bsdhop with the command above, write `bsdhop`, and leave out `images/freebsd.raw`.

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

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdhop itself. Commands in a new system run as an ordinary user, so they cannot damage the system by accident. The user has the same name and number as you have on macOS. Work as root, for example to install programs, with `-u root`:

```sh
bin/bsdhop -u root pkg install -y git
```

In a shell, `su -l` does the same without a password. This protects against mistakes, not against programs you do not trust. `bsdhop set-user <name> <user>` chooses another user for a system. Systems created before version 0.2.0 keep working as root until you do this.

If you are in a directory given with `--share`, or below it, commands run in the same directory in FreeBSD. Everywhere else, they run in the home directory of the user.

Full-screen programs work too, for example `bsdhop vi /etc/rc.conf`. A command gets a terminal only if its input, output and error output are all your terminal window. With a pipe or a file, as in `bsdhop ls / >list.txt`, it gets plain data. When a command with a terminal ends, FreeBSD also ends the programs that it left in the background; start those with `daemon`.

`bsdhop --system` opens a shell in the machine itself, and `bsdhop --system <command>` runs a command there. This is for repairs and for things a system cannot do, such as loading kernel modules.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdhop/machine.log`. To use the console, start the machine with `bin/bsdhop start --console images/freebsd.raw` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

`start`, `status`, `stop`, `forward`, `import`, `export`, `clone`, `copy`, `grow`, `snapshot`, `list`, `set-default`, `set-user` and `remove` are commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- <command>`.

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

## Snapshots

A snapshot is a copy of the whole machine with all its systems. Make one before a risky change, and go back to it if something breaks:

```sh
bin/bsdhop stop
bin/bsdhop snapshot create before-upgrade
bin/bsdhop snapshot list
bin/bsdhop snapshot restore before-upgrade
bin/bsdhop snapshot remove before-upgrade
```

A snapshot takes a moment, and takes space on the Mac only for what changes later. It works on drives with APFS, the usual file system of macOS. Shared directories are not a part of it. `restore` replaces the present state, so make another snapshot first if you want to keep it.

A snapshot is on the same drive as the machine, so it does not protect against a damaged drive. For that, use `export`, and keep the file somewhere else.

To test the last three sections, run `scripts/test-machine.sh images/freebsd.raw` while no machine is running. It uses a temporary copy of the image.

## Sharing a directory

FreeBSD has no virtiofs driver yet. bsdhop installs one made from code that is still under review, plus a fix from this repository. If you build bsdhop yourself, see [docs/building.md](docs/building.md).

Start the machine with a directory. It appears in FreeBSD as `/mnt/mac`:

```sh
bin/bsdhop start --share ~/bsd-files images/freebsd.raw
```

The option can be repeated. With several directories, each is in `/mnt/mac` under its own name, here `/mnt/mac/code` and `/mnt/mac/data`:

```sh
bin/bsdhop start --share ~/code --share ~/data images/freebsd.raw
```

`bsdhop status` shows where each directory is. To add one, stop the machine and start it with all of them.

FreeBSD can change and delete everything in this directory, and the driver is experimental. Use a separate directory with copies of files, not your home directory. Turn FreeBSD off with `bsdhop stop`.

To test sharing, run `scripts/test-share.sh ~/bsd-files`.

## Copying files

For a few files, you do not need a shared directory. A place in a system is `<name>:<path>`, or `:<path>` in the default one:

```sh
bin/bsdhop copy report.pdf test:
bin/bsdhop copy test:/var/log/messages .
bin/bsdhop copy -u root nginx.conf test:/usr/local/etc/nginx/
```

- A path in a system that does not start with `/` begins in the home directory.
- If the target is an existing directory, the copy goes inside. An existing file is replaced, but an existing directory is not.
- Directories are copied with everything in them.
- If a copy is interrupted, the target stays as it was. The files that have arrived are beside it, in a directory named `.bsdhop-copy` with a random ending. You can delete it.

## Forwarding ports

`--forward 8080` passes connections from port 8080 on macOS to port 8080 in FreeBSD. `--forward 8080:80` leads to port 80 instead. The option can be repeated:

```sh
bin/bsdhop start --forward 8080 --forward 8022:22 images/freebsd.raw
```

A server in FreeBSD may listen on 127.0.0.1. On macOS the port is open only to this Mac, not to other computers. Add, remove and show ports while the machine runs. bsdhop remembers them for the next start:

```sh
bin/bsdhop forward 8080:80
bin/bsdhop forward --remove 8080
bin/bsdhop forward
```

`bsdhop forward auto` finds servers by itself: when a program in FreeBSD starts to listen on a TCP port, the same port opens on macOS, and closes when the program ends. This works about a second after the change. If a macOS program already uses the port, or its number is below 1024, `bsdhop forward` says so; choose another port then, such as `8080:80`. Turn it off with `bsdhop forward --remove auto`. At the start of the machine, use `--forward auto`.

To try it, start a server for one request, and open it from another window:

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
bin/bsdhop -d web -u root pkg install -y nginx
bin/bsdhop list
bin/bsdhop stop web
bin/bsdhop export web web.tzst
bin/bsdhop clone web web2
bin/bsdhop set-default web2
bin/bsdhop remove web
```

- The first system becomes the default one, which is used by commands without `-d`.
- `bsdhop import --setup <script> web base.txz` also runs a script from macOS in the new system. It runs as root, and finds the name of the ordinary user in the variable `BSDHOP_USER`. For example, a script with the lines `#!/bin/sh` and `env ASSUME_ALWAYS_YES=yes pkg install nginx` creates a system with a web server. If the script fails, the system stays, so that you can see what happened.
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

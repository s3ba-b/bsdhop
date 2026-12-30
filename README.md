# bsdhop

A macOS command-line program that runs FreeBSD systems in a lightweight virtual machine and executes FreeBSD commands from the macOS terminal, as WSL 2 does for Linux on Windows. It uses Apple's Virtualization.framework and is written in Swift.

It is for developers who use a Mac with Apple Silicon and want to try FreeBSD from the macOS terminal.

This is a learning project, not a replacement for existing tools. Much of the code was written with the help of Claude, an AI assistant.

## Status

You work in separate FreeBSD systems (jails). The machine that runs them boots a FreeBSD 16.0-CURRENT image, stays in the background and starts when a command needs it. The systems can use a directory from macOS, and macOS can reach their servers through localhost.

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

If something goes wrong, for example the connection is lost, run `bsdhop setup` again. It remembers the directory and goes on from where it stopped.

### Updating

```sh
bsdhop update
```

This updates the program and the files in FreeBSD. Your systems stay as they are. If the machine is running, bsdhop asks before it stops it. Before the change, it makes a snapshot, and at the end it says how to go back to it or delete it. `bsdhop update` does not update FreeBSD itself.

Version 0.3.0 and older do not have this command. Stop the machine with `bsdhop stop`, and run the command from the installation again, with or without `--directory`. This way also works on a drive on which snapshots are not possible.

### Removing

| Command | What it deletes |
| --- | --- |
| `bsdhop uninstall` | Only the program and its aliases. FreeBSD stays, and a new installation finds it again |
| `bsdhop uninstall --all` | Everything, including all your FreeBSD systems and snapshots |

Both show the files first and ask. Stop the machine before, with `bsdhop stop`. If the disk image is on another drive, connect it, because bsdhop cannot delete files that it does not see.

To do the same by hand, delete these files:

| Files | Where |
| --- | --- |
| The program | `~/.local/bin/bsdhop` and `~/.local/lib/bsdhop` |
| Aliases | The files in `~/.local/bin` that `bsdhop alias` lists. Delete them before the program |
| Settings and the log | `~/Library/Application Support/bsdhop` |
| The disk image with all systems, about 4 GB or more: `freebsd.raw`, and everything whose name starts with `freebsd.raw.`, such as the snapshots in `freebsd.raw.snapshots` | In the directory from `--directory`, or with the settings if you did not give one |
| Unfinished downloads: files that start with `bsdhop-FreeBSD-` or `FreeBSD-16.0-CURRENT-` | Next to the disk image |

Two things always stay. The directory from `--directory` may be yours, so bsdhop does not delete it. If you added the line `export PATH="…/.local/bin:$PATH"` to `~/.zprofile` during the installation, delete it only if you have no other programs in `~/.local/bin`.

**Known limitation:** the disk image is an unmodified copy of a [FreeBSD](https://www.freebsd.org) development snapshot from 2026-12-28. It is in the [releases](https://github.com/s3ba-b/bsdhop/releases/tag/freebsd-image-20261228) of this repository, together with its source code and licenses. bsdhop was tested only with this snapshot.

To build bsdhop from the source code, see [docs/building.md](docs/building.md). If you use a program built that way, write `bin/bsdhop` instead of `bsdhop` in the examples below. The first start then needs the disk image: `bin/bsdhop start images/freebsd.raw`.

## Running

Open a shell in the default system, or run single commands:

```sh
bsdhop
bsdhop ls /
bsdhop sh -c 'ls /etc | wc -l'
```

The machine starts by itself when a command needs it, with the same image and options as the last time. These settings are in `~/Library/Application Support/bsdhop/settings.json`. The machine runs in the background until you stop it:

```sh
bsdhop status
bsdhop stop
```

`status` shows the version, the disk image and the space it takes, also while the machine is stopped. Its exit code is then 1. `bsdhop help` lists all commands.

Shut FreeBSD down before you turn the Mac off or disconnect the drive with the image. It does not start by itself after you log in to macOS, only with the first command.

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdhop itself. Commands in a new system run as an ordinary user, so they cannot damage the system by accident. The user has the same name and number as you have on macOS. Work as root, for example to install programs, with `-u root`:

```sh
bsdhop -u root pkg install -y git
```

In a shell, `su -l` does the same without a password. This protects against mistakes, not against programs you do not trust. `bsdhop set-user <name> <user>` chooses another user for a system. Systems created before version 0.2.0 keep working as root until you do this.

If you are in a directory given with `--share`, or below it, commands run in the same directory in FreeBSD. Everywhere else, they run in the home directory of the user.

Full-screen programs work too, for example `bsdhop vi /etc/rc.conf`. A command gets a terminal only if its input, output and error output are all your terminal window. With a pipe or a file, as in `bsdhop ls / >list.txt`, it gets plain data. When a command with a terminal ends, FreeBSD also ends the programs that it left in the background; start those with `daemon`.

`bsdhop --system` opens a shell in the machine itself, and `bsdhop --system <command>` runs a command there. This is for repairs and for things a system cannot do, such as loading kernel modules.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdhop/machine.log`. To use the console, start the machine with `bsdhop start --console` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

`help`, `setup`, `update`, `uninstall`, `alias`, `start`, `status`, `stop`, `forward`, `import`, `export`, `clone`, `copy`, `grow`, `snapshot`, `list`, `set-default`, `set-user` and `remove` are commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- <command>`.

## Aliases

An alias is a macOS command that runs a command in FreeBSD. After the first line below, `freebsd-version` works in the macOS terminal without `bsdhop` before it:

```sh
bsdhop alias freebsd-version
bsdhop alias web-log -d web -u root tail /var/log/messages
bsdhop alias
bsdhop alias --remove web-log
```

The first name is the one on macOS. Without a command after it, the alias runs the FreeBSD command with the same name. `-d` and `-u` choose the system and the user; without `-d`, it is the system that is the default when the alias runs. Arguments of the alias are added at the end: `web-log -n 5` shows 5 lines.

Each alias is a small file in `~/.local/bin`. bsdhop never replaces another file, and refuses names that macOS already uses, such as `tar`, because other programs on the Mac need them.

## Processors and memory

The machine has 2 processors and 2 GB of memory. To change this, name the new values when you start it. bsdhop remembers them:

```sh
bsdhop start --cpus 4 --memory 4G
```

`bsdhop start` without any option uses the values from the last time. With an option, all options that you leave out go back to their defaults. The least memory is 512 MB.

## Stopping an unused machine

The machine runs until `bsdhop stop`. To let it stop by itself, name the time without use, in minutes (`m`) or hours (`h`):

```sh
bsdhop start --stop-after 30m
```

A running command, an open shell and an open connection to a forwarded port count as use. A server or another program that works in the background does not, so do not use this option if such a program has to keep running. The time stands still while the Mac sleeps. With `--console`, the option has no effect.

The next command starts the machine again. bsdhop remembers the option, like the others.

## A larger disk

A new disk image has about 2 GB of free space. To make it larger, stop the machine and name the new size of the whole disk:

```sh
bsdhop stop
bsdhop grow 20G
```

The file takes space on the Mac only when FreeBSD writes to it. The disk cannot be made smaller again. During the change, bsdhop keeps a copy of the old disk next to the image, and deletes it when everything has worked. It also starts the machine.

## Snapshots

A snapshot is a copy of the whole machine with all its systems. Make one before a risky change, and go back to it if something breaks:

```sh
bsdhop stop
bsdhop snapshot create before-upgrade
bsdhop snapshot list
bsdhop snapshot restore before-upgrade
bsdhop snapshot remove before-upgrade
```

A snapshot takes a moment, and takes space on the Mac only for what changes later. It works on drives with APFS, the usual file system of macOS. Shared directories are not a part of it. `restore` replaces the present state, so make another snapshot first if you want to keep it.

A snapshot is on the same drive as the machine, so it does not protect against a damaged drive. For that, use `export`, and keep the file somewhere else.

## Sharing a directory

FreeBSD has no virtiofs driver yet. bsdhop installs one made from code that is still under review, plus a fix from this repository. If you build bsdhop yourself, see [docs/building.md](docs/building.md).

Start the machine with a directory. It appears in FreeBSD as `/mnt/mac`:

```sh
bsdhop start --share ~/bsd-files
```

The option can be repeated. With several directories, each is in `/mnt/mac` under its own name, here `/mnt/mac/code` and `/mnt/mac/data`:

```sh
bsdhop start --share ~/code --share ~/data
```

`bsdhop status` shows where each directory is. To add one, stop the machine and start it with all of them.

FreeBSD can change and delete everything in this directory, and the driver is experimental. Use a separate directory with copies of files, not your home directory. Turn FreeBSD off with `bsdhop stop`.

## Copying files

For a few files, you do not need a shared directory. A place in a system is `<name>:<path>`, or `:<path>` in the default one:

```sh
bsdhop copy report.pdf test:
bsdhop copy test:/var/log/messages .
bsdhop copy -u root nginx.conf test:/usr/local/etc/nginx/
```

- A path in a system that does not start with `/` begins in the home directory.
- If the target is an existing directory, the copy goes inside. An existing file is replaced, but an existing directory is not.
- Directories are copied with everything in them.
- If a copy is interrupted, the target stays as it was. The files that have arrived are beside it, in a directory named `.bsdhop-copy` with a random ending. You can delete it.

## Forwarding ports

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

## Separate systems

One machine can hold several FreeBSD systems, as WSL 2 holds several distributions. Each is a jail: it has its own files, programs and users, and shares the kernel and the network with the machine.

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
- FreeBSD 15.2 takes about 700 MB. A new disk image has about 2.1 GB of free space, see "A larger disk".
- Do not treat a system as a safe place for programs you do not trust: they can change the shared directory and use the network.

## Contributing

Bug reports are welcome: open an issue and give your macOS version, the command and the whole error message. Changes to the code are not accepted for now, so please do not open pull requests. This is a project of one person, so answers may take time.

Do not report security problems in issues, see [SECURITY.md](SECURITY.md).

## License

bsdhop is under the [MIT license](LICENSE). A patch in this repository contains fragments of FreeBSD, which keep their own licenses, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The disk image has its own licenses too, see `FREEBSD-IMAGE-NOTICES.txt` in its release.

FreeBSD is a registered trademark of the FreeBSD Foundation. bsdhop is not affiliated with, sponsored by or endorsed by the FreeBSD Project or the FreeBSD Foundation.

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

`bsdhop uninstall` deletes the program and keeps FreeBSD. `bsdhop uninstall --all` deletes everything, including all your FreeBSD systems. Read [Removing](docs/machine.md#removing) first.

### The disk image

**Known limitation:** the disk image is an unmodified copy of a [FreeBSD](https://www.freebsd.org) development snapshot from 2026-12-28. It is in the [releases](https://github.com/s3ba-b/bsdhop/releases/tag/freebsd-image-20261228) of this repository, together with its source code and licenses. bsdhop was tested only with this snapshot.

To build bsdhop from the source code, see [docs/building.md](docs/building.md). If you use a program built that way, write `bin/bsdhop` instead of `bsdhop` in the examples. The first start then needs the disk image: `bin/bsdhop start images/freebsd.raw`.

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

`bsdhop suspend` stops it too, but its programs go on with the next command, see [Suspending](docs/machine.md#suspending).

Shut FreeBSD down before you turn the Mac off or disconnect the drive with the image. It does not start by itself after you log in to macOS, only with the first command.

Commands in a new system run as an ordinary user, so they cannot damage the system by accident. The user has the same name and number as you have on macOS. Work as root, for example to install programs, with `-u root`:

```sh
bsdhop -u root pkg install -y git
```

## Documentation

| Page | What it describes |
| --- | --- |
| [Running commands](docs/commands.md) | Users, full-screen programs, the console, aliases |
| [The machine](docs/machine.md) | Processors and memory, stopping an unused machine, suspending, disks, snapshots, removing |
| [Files](docs/files.md) | Sharing a directory with macOS, copying files |
| [Forwarding ports](docs/network.md) | Opening servers from FreeBSD on macOS and in the local network |
| [Separate systems](docs/systems.md) | Creating, exporting, cloning and removing FreeBSD systems |
| [Using the GPU](docs/gpu.md) | OpenGL for programs in one system |
| [Building](docs/building.md) | Building bsdhop from the source code |

## Contributing

Bug reports are welcome: open an issue and give your macOS version, the command and the whole error message. Changes to the code are not accepted for now, so please do not open pull requests. This is a project of one person, so answers may take time.

Do not report security problems in issues, see [SECURITY.md](SECURITY.md).

## License

bsdhop is under the [MIT license](LICENSE). Patches in this repository contain fragments of FreeBSD and virglrenderer, which keep their own licenses. The graphics driver for FreeBSD is a separate program, partly under the GPL. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The disk image has its own licenses too, see `FREEBSD-IMAGE-NOTICES.txt` in its release.

FreeBSD is a registered trademark of the FreeBSD Foundation. bsdhop is not affiliated with, sponsored by or endorsed by the FreeBSD Project or the FreeBSD Foundation.

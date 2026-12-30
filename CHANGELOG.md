# Changelog

Changes in each version of bsdhop. Version numbers follow [Semantic Versioning](https://semver.org).

## Unreleased

### Added

- OpenGL 4.1 on the GPU of the Mac, for programs in one chosen system: `gpu`. Needs macOS 27 or later. See [Using the GPU](docs/gpu.md).

### Changed

- `gpu` is now a command of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- gpu`.
- Each release also has the source code of the graphics driver, `bsdhop-gpu-driver-source.tar.gz`.

## 0.6.1

### Security

- A system that started right after the machine could use all devices of the machine, such as its disk. `root` in such a system could read the files of other systems, or stop the machine. Now a system always gets only a few harmless devices, and does not start if this cannot be ensured. All versions before this one are affected. `bsdhop update` installs the correction.

### Fixed

- The network in FreeBSD works about 5 seconds after a start, not 15 to 25. The first start after the update is still slow.

## 0.6.0

### Added

- Suspending the machine: `suspend`. Its programs go on with the next command. Needs macOS 14 or later.
- Additional disks: `disk`, `disk create`, `disk add` and `disk remove`. They are in `/mnt/disks` in all systems.

### Changed

- `suspend` and `disk` are now commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- disk`.
- The agent in FreeBSD uses another serial port. `bsdhop update` installs the new agent.

### Fixed

- The first command after a start could come before FreeBSD had the address 127.0.0.1, so a server started by it could fail.
- Mounting shared directories again without a restart of FreeBSD stopped working after the first time.

## 0.5.0

### Added

- Aliases: `bsdhop alias` creates a macOS command that runs a command in FreeBSD. `uninstall` deletes them too.
- Ports for other computers in the local network: `lan:` before a port in `forward` and `start --forward`. Without it, ports are still open only to this Mac.
- Stopping an unused machine: `start --stop-after`. It is off without this option.

### Changed

- `alias` is now a command of bsdhop. To run a FreeBSD command with this name, write `bsdhop -- alias`.

## 0.4.0

### Added

- Updating with one command: `update`. It makes a snapshot of the machine first.
- Removing bsdhop: `uninstall`, and `uninstall --all` for FreeBSD with all systems too.
- `import <name>` without an archive downloads FreeBSD 15.2.
- `bsdhop help`.

### Changed

- `status` also describes a stopped machine, and shows the version, the size of the disk and the space it takes. The exit code for a stopped machine is still 1.

### Fixed

- The installation command with `--directory`, run again, updates bsdhop. Before, it stopped after it had replaced only the program.
- An interrupted setup with `--directory` goes on in the same directory with `bsdhop setup`.
- `install.sh` changes nothing while the machine is running.
- An update does not create the system `freebsd` again if you have removed all systems.

## 0.3.0

### Added

- Ports change without a restart of the machine: `forward`. With `forward auto`, the ports of new servers in FreeBSD open by themselves.
- Several shared directories: `--share` can be repeated.
- A script that prepares a new system: `import --setup`.
- Snapshots of the whole machine: `snapshot create`, `list`, `restore` and `remove`.
- Copying files between macOS and a system without a shared directory: `copy`.

## 0.2.0

### Added

- Installation with one command, `install.sh`, and `bsdhop setup`, which prepares FreeBSD or updates the files in it.
- A choice of processors and memory: `start --cpus` and `start --memory`.
- Copies of a system: `export` saves it in a file, which `import` accepts, and `clone` copies it.
- A larger disk: `grow`.
- A terminal for single commands, so `bsdhop vi file` works.
- Commands run in the current macOS directory, if it is shared.
- Commands in a new system run as an ordinary user. `-u root` runs one as root, and `set-user` chooses another user.

### Changed

- Commands run in the home directory of the user instead of `/`, unless the current directory is shared.
- Systems created with 0.1.0 still work as root. To change this, use `set-user`.

## 0.1.0

The first version. bsdhop runs FreeBSD systems in a lightweight virtual machine on a Mac with Apple Silicon.

### Added

- Running FreeBSD commands from the macOS terminal, with input, output, Ctrl-C and exit codes, as for a local command.
- A shell in FreeBSD, in which full-screen programs and changes of the window size work.
- Several separate FreeBSD systems (jails) in one machine, with a default system: `import`, `list`, `set-default`, `stop` and `remove`.
- A machine that runs in the background and starts by itself when a command needs it: `start`, `status` and `stop`.
- Sharing one macOS directory with FreeBSD: `--share`. The driver is experimental.
- Forwarding ports from macOS to FreeBSD: `--forward`.

### Known limitations

- There is no ready program to download. You build bsdhop from the source code, in 5 steps.
- It was tested only on macOS 27, and only with one FreeBSD 16.0-CURRENT snapshot, which is in the releases of this repository.
- The machine always has 2 processors and 2 GB of memory.
- A new disk image has about 2.1 GB of free space, and one system takes about 700 MB.
- Commands run as root. Single commands run without a terminal, so open a shell for programs such as `vi`.
- Systems share the network. Do not treat a system as a safe place for programs you do not trust.
- Until version 1.0.0, commands and settings can change between versions.

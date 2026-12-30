# The machine

One virtual machine runs all your FreeBSD systems. This page describes its settings, its disk and how to remove it.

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

## Suspending

`bsdhop suspend` saves the memory of the machine in a file and stops it. The next command lets it go on, in about a second instead of 15:

```sh
bsdhop suspend
```

| What | After the next command |
| --- | --- |
| Servers and other programs in the background | They go on where they were |
| Forwarded ports and shared directories | They work again |
| Open shells, running commands and open connections | They have ended |
| Programs that had a file in `/mnt/mac` open | They get an error when they use it |

- `bsdhop stop` shuts a suspended machine down properly. For that, it lets it go on for a moment.
- `start` with options, `grow`, `snapshot`, `disk`, `setup` and `uninstall` need a machine that is stopped, not suspended.
- The file is next to the disk image and usually takes less space than the memory of the machine. It holds everything that was in the memory, such as passwords. bsdhop deletes it when the machine goes on.
- macOS does not open the file while the screen is locked. Commands then fail, and work again after you unlock the Mac.
- If macOS cannot use the file any more, for example after an update of macOS, FreeBSD starts as after a power failure. Files that were saved stay, but programs do not go on. The reason is in `machine.log`.
- Connections from FreeBSD to the internet can need up to half a minute to work again.
- Suspending needs macOS 14 or later, and does not work with `--console`.

## A larger disk

A new disk image has about 2 GB of free space. To make it larger, stop the machine and name the new size of the whole disk:

```sh
bsdhop stop
bsdhop grow 20G
```

The file takes space on the Mac only when FreeBSD writes to it. The disk cannot be made smaller again. During the change, bsdhop keeps a copy of the old disk next to the image, and deletes it when everything has worked. It also starts the machine.

## More disks

An additional disk is a separate file, which can be on another drive. Stop the machine and name the file and its size:

```sh
bsdhop stop
bsdhop disk create /Volumes/Data/projects.raw 50G
```

The disk is then in `/mnt/disks/projects`, in the machine and in all systems. The name comes from the file. The file takes space on the Mac only when FreeBSD writes to it. The disk belongs to the user with the same number as yours on macOS, so the ordinary user of a system can write to it.

| Command | What it does |
| --- | --- |
| `bsdhop disk` | Lists the disks |
| `bsdhop disk create <file> <size>` | Creates a disk. Never replaces a file |
| `bsdhop disk add <file>` | Uses a disk that was made this way before |
| `bsdhop disk remove <name>` | Does not use the disk any more. The file stays, and you can delete it yourself |

- The machine does not start without the file of a disk. Connect the drive, or run `bsdhop disk remove`.
- Snapshots do not contain additional disks, and `uninstall --all` does not delete them.
- Use a disk in one machine at a time.

## Snapshots

A snapshot is a copy of the whole machine with all its systems. Make one before a risky change, and go back to it if something breaks:

```sh
bsdhop stop
bsdhop snapshot create before-upgrade
bsdhop snapshot list
bsdhop snapshot restore before-upgrade
bsdhop snapshot remove before-upgrade
```

A snapshot takes a moment, and takes space on the Mac only for what changes later. It works on drives with APFS, the usual file system of macOS. Shared directories and additional disks are not a part of it. `restore` replaces the present state, so make another snapshot first if you want to keep it.

A snapshot is on the same drive as the machine, so it does not protect against a damaged drive. For that, use [`export`](systems.md), and keep the file somewhere else.

## Removing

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

Three things always stay. Additional disks from `bsdhop disk` are not deleted; to delete them, delete their files. The directory from `--directory` may be yours, so bsdhop does not delete it. If you added the line `export PATH="…/.local/bin:$PATH"` to `~/.zprofile` during the installation, delete it only if you have no other programs in `~/.local/bin`.

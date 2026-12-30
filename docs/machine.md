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

Two things always stay. The directory from `--directory` may be yours, so bsdhop does not delete it. If you added the line `export PATH="…/.local/bin:$PATH"` to `~/.zprofile` during the installation, delete it only if you have no other programs in `~/.local/bin`.

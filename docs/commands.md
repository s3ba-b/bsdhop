# Running commands

The first commands are in [README.md](../README.md#running). This page describes the details.

`status` shows the version, the disk image and the space it takes, also while the machine is stopped. Its exit code is then 1. `bsdhop help` lists all commands.

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdhop itself.

## Users

Commands in a new system run as an ordinary user. Work as root with `-u root`:

```sh
bsdhop -u root pkg install -y git
```

In a shell, `su -l` does the same without a password. This protects against mistakes, not against programs you do not trust. `bsdhop set-user <name> <user>` chooses another user for a system. Systems created before version 0.2.0 keep working as root until you do this.

## Directories and the terminal

If you are in a directory given with `--share`, or below it, commands run in the same directory in FreeBSD. Everywhere else, they run in the home directory of the user.

Full-screen programs work too, for example `bsdhop vi /etc/rc.conf`. A command gets a terminal only if its input, output and error output are all your terminal window. With a pipe or a file, as in `bsdhop ls / >list.txt`, it gets plain data. When a command with a terminal ends, FreeBSD also ends the programs that it left in the background; start those with `daemon`.

## The machine itself

`bsdhop --system` opens a shell in the machine itself, and `bsdhop --system <command>` runs a command there. This is for repairs and for things a system cannot do, such as loading kernel modules.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdhop/machine.log`. To use the console, start the machine with `bsdhop start --console` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

## Commands with the same name

`help`, `setup`, `update`, `uninstall`, `alias`, `start`, `status`, `stop`, `suspend`, `forward`, `import`, `export`, `clone`, `copy`, `grow`, `disk`, `gpu`, `snapshot`, `list`, `set-default`, `set-user` and `remove` are commands of bsdhop. To run a FreeBSD command with such a name, write `bsdhop -- <command>`.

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

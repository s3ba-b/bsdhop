# bsdbox

A macOS command-line program that will run FreeBSD in a lightweight virtual machine and execute FreeBSD commands from the macOS terminal. It uses Apple's Virtualization.framework and is written in Swift.

This is a learning project, not a replacement for existing tools.

## Status

Stages 1 to 6 of 7 are done: the program boots a FreeBSD 16.0-CURRENT image, commands typed in macOS run in it, it can use a directory from macOS, macOS can reach its servers through localhost, and the machine runs in the background. Installing separate systems (jails) is still missing.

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

Start FreeBSD. This takes about 15 seconds:

```sh
bin/bsdbox start images/freebsd.raw
```

Run commands:

```sh
bin/bsdbox ls /
bin/bsdbox sh -c 'ls /etc | wc -l'
```

The machine runs in the background, so the terminal window can be closed. See what is running, and shut FreeBSD down:

```sh
bin/bsdbox status
bin/bsdbox stop
```

Shut FreeBSD down before you turn the Mac off or disconnect the drive with the image. FreeBSD does not start by itself after you log in to macOS.

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdbox itself. Commands run as root, without a terminal, so full-screen programs such as `vi` do not work yet.

What FreeBSD prints on its console is in `~/Library/Application Support/bsdbox/machine.log`. To use the console, start the machine with `bin/bsdbox start --console images/freebsd.raw` and log in as `root` (the image has no password). The machine then stays in that window. Closing the window shuts FreeBSD down, and Ctrl-] stops the machine immediately, like cutting the power.

`status` and `stop` are commands of bsdbox. To run a FreeBSD command with such a name, write `bsdbox -- <command>`.

## Installing the agent

The agent is a small Rust program that runs in FreeBSD and talks to macOS over a second serial port. The machine must be shut down each time you run `sync-image.sh`.

1. On macOS, copy the guest scripts to the image: `scripts/sync-image.sh images/freebsd.raw`
2. In FreeBSD, export the libraries needed for linking: `sh /boot/efi/bsdbox/export-sysroot.sh`, then `shutdown -p now`
3. On macOS, fetch the libraries, build the agent and copy it to the image:

   ```sh
   scripts/sync-image.sh images/freebsd.raw
   scripts/build-agent.sh
   scripts/sync-image.sh images/freebsd.raw
   ```

4. In FreeBSD, on the console (`start --console`), install it: `sh /boot/efi/bsdbox/install.sh`, then `shutdown -p now`. Once an agent is installed, `bin/bsdbox sh /boot/efi/bsdbox/install.sh` does the same from macOS

After changing the agent, repeat only `build-agent.sh`, `sync-image.sh` and step 4.

To test the connection, shut the machine down and run `bin/bsdbox --ping images/freebsd.raw`. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down. To test commands, start the machine and run `scripts/test-commands.sh`.

## Sharing a directory

FreeBSD has no virtiofs driver yet. `build-virtiofs.sh` builds it from code that is still under review, plus a fix from this repository. Do this once, with the agent installed and the machine running:

```sh
scripts/build-virtiofs.sh
bin/bsdbox stop
```

Then start the machine with a directory. It appears in FreeBSD as `/mnt/mac`:

```sh
bin/bsdbox start --share ~/bsd-files images/freebsd.raw
```

FreeBSD can change and delete everything in this directory, and the driver is experimental. Use a separate directory with copies of files, not your home directory. Turn FreeBSD off with `bsdbox stop`.

To test sharing, run `scripts/test-share.sh ~/bsd-files`.

## Forwarding ports

`--forward 8080` passes connections from port 8080 on macOS to port 8080 in FreeBSD. `--forward 8080:80` leads to port 80 instead. The option can be repeated:

```sh
bin/bsdbox start --forward 8080 --forward 8022:22 images/freebsd.raw
```

A server in FreeBSD may listen on 127.0.0.1. On macOS the port is open only to this Mac, not to other computers. To try it, start a server for one request, and open it from another window:

```sh
bin/bsdbox sh -c 'printf "HTTP/1.0 200 OK\r\n\r\nhello from FreeBSD\n" | nc -N -l 127.0.0.1 8080'
curl localhost:8080
```

To test forwarding, see the first lines of `scripts/test-forward.sh`.

To test starting and stopping, run `scripts/test-background.sh images/freebsd.raw` while no machine is running.

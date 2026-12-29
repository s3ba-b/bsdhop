# bsdbox

A macOS command-line program that will run FreeBSD in a lightweight virtual machine and execute FreeBSD commands from the macOS terminal. It uses Apple's Virtualization.framework and is written in Swift.

This is a learning project, not a replacement for existing tools.

## Status

Stages 1 to 3 of 7 are done: the program boots a FreeBSD 16.0-CURRENT image, and commands typed in macOS run in it. File sharing, port forwarding and a background process are still missing.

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

Start FreeBSD in one terminal window and wait for the message "ready for commands":

```sh
bin/bsdbox start images/freebsd.raw
```

Run commands in another window:

```sh
bin/bsdbox ls /
bin/bsdbox sh -c 'ls /etc | wc -l'
bin/bsdbox shutdown -p now
```

Input, output, error output, Ctrl-C and the exit code work as for a local command. Exit code 255 means an error of bsdbox itself. Commands run as root, without a terminal, so full-screen programs such as `vi` do not work yet.

The first window shows the FreeBSD console. Log in there as `root` (the image has no password). Ctrl-] stops the machine immediately, like cutting the power.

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

4. In FreeBSD, install it: `sh /boot/efi/bsdbox/install.sh`, then `shutdown -p now`

After changing the agent, repeat only `build-agent.sh`, `sync-image.sh` and step 4.

To test the connection, shut the machine down and run `bin/bsdbox --ping images/freebsd.raw`. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down. To test commands, start the machine and run `scripts/test-commands.sh`.

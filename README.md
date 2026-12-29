# bsdbox

A macOS command-line program that will run FreeBSD in a lightweight virtual machine and execute FreeBSD commands from the macOS terminal. It uses Apple's Virtualization.framework and is written in Swift.

This is a learning project, not a replacement for existing tools.

## Status

Stages 1 and 2 of 7 are done: the program boots a FreeBSD 16.0-CURRENT image, connects its serial console to the terminal, and exchanges messages with an agent in FreeBSD. Running single commands from macOS does not work yet.

The full plan, with stages, decisions and sources, is in [docs/plan.md](docs/plan.md).

## Requirements

- A Mac with Apple Silicon
- macOS 13 or later
- Xcode Command Line Tools
- Rust with the target `aarch64-unknown-freebsd` (`rustup target add aarch64-unknown-freebsd`)

FreeBSD disk images are not stored in this repository. They are downloaded separately.

## Running

The image needs one change before the first start: a file `/efi/freebsd/loader.env` on its EFI partition with the line `hint.vtgpu.0.disabled=1`. Without it, FreeBSD stops during boot. See stage 1 in the plan.

```sh
scripts/run.sh images/freebsd.raw
```

Log in as `root` (the image has no password). `shutdown -p now` shuts the machine down; Ctrl-] stops it immediately, like cutting the power.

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

To test it, run the command below. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down.

```sh
scripts/run.sh --ping images/freebsd.raw
```

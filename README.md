# bsdbox

A macOS command-line program that will run FreeBSD in a lightweight virtual machine and execute FreeBSD commands from the macOS terminal. It uses Apple's Virtualization.framework and is written in Swift.

This is a learning project, not a replacement for existing tools.

## Status

Stage 1 of 7 is done: the program boots a FreeBSD 16.0-CURRENT image and connects its serial console to the terminal. Running single commands from macOS does not work yet.

The full plan, with stages, decisions and sources, is in [docs/plan.md](docs/plan.md).

## Requirements

- A Mac with Apple Silicon
- macOS 13 or later
- Xcode Command Line Tools

FreeBSD disk images are not stored in this repository. They are downloaded separately.

## Running

The image needs one change before the first start: a file `/efi/freebsd/loader.env` on its EFI partition with the line `hint.vtgpu.0.disabled=1`. Without it, FreeBSD stops during boot. See stage 1 in the plan.

```sh
scripts/run.sh images/freebsd.raw
```

Log in as `root` (the image has no password). `shutdown -p now` shuts the machine down; Ctrl-] stops it immediately, like cutting the power.

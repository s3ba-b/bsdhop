# bsdbox

A macOS command-line program that will run FreeBSD in a lightweight virtual machine and execute FreeBSD commands from the macOS terminal. It uses Apple's Virtualization.framework and is written in Swift.

This is a learning project, not a replacement for existing tools.

## Status

Planning. There is no code yet. The first goal is to boot FreeBSD and see its `login:` prompt in the terminal.

The full plan, with stages, decisions and sources, is in [docs/plan.md](docs/plan.md).

## Requirements

- A Mac with Apple Silicon
- macOS 13 or later
- Xcode Command Line Tools

FreeBSD disk images are not stored in this repository. They are downloaded separately.

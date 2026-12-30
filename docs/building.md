# Building from the source code

Most people do not need this: [README.md](../README.md) describes the installation with one command. Run the commands below in the directory of this repository.

You need:

- Xcode Command Line Tools with Swift 6.2 or later
- Rust 1.85 or later with the target `aarch64-unknown-freebsd` (`rustup target add aarch64-unknown-freebsd`)
- About 8 GB of free disk space

## 1. Download FreeBSD

The disk image is an unmodified copy of a [FreeBSD](https://www.freebsd.org) snapshot from 2026-12-28. It is in the [releases](https://github.com/s3ba-b/bsdhop/releases/tag/freebsd-image-20261228) of this repository, together with its source code and licenses. Download the image, about 600 MB, and the file with its checksum:

```sh
mkdir -p images
cd images
url=https://github.com/s3ba-b/bsdhop/releases/download/freebsd-image-20261228
curl -fLO "$url/FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz"
curl -fLO "$url/CHECKSUM.SHA256-20261228-9c8d81a3524f-293284"
shasum -a 256 --ignore-missing -c CHECKSUM.SHA256-20261228-9c8d81a3524f-293284
```

The last command has to print `OK`. Then unpack the image to `images/freebsd.raw`, which takes about 6 GB:

```sh
gunzip -c FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz >freebsd.raw
cd ..
```

This is a snapshot of the development version. bsdhop was tested only with this snapshot, and sharing a directory works only with it. The copy is here because the FreeBSD server keeps only the last two snapshots.

## 2. Build bsdhop and prepare the image

```sh
scripts/build.sh
scripts/sync-image.sh images/freebsd.raw
```

`sync-image.sh` copies files to the image and adds a setting without which FreeBSD stops during boot. The machine must be shut down each time you run it.

## 3. Build the agent

The agent is a small Rust program that runs in FreeBSD and talks to macOS over its own serial port. To build it, you need libraries from FreeBSD. Start the machine with its console:

```sh
bin/bsdhop start --console images/freebsd.raw
```

Log in as `root`; the image has no password. Export the libraries and shut FreeBSD down:

```sh
sh /boot/efi/bsdhop/export-sysroot.sh
shutdown -p now
```

Back on macOS, fetch the libraries, build the agent and copy it to the image:

```sh
scripts/sync-image.sh images/freebsd.raw
scripts/build-agent.sh
scripts/sync-image.sh images/freebsd.raw
```

## 4. Install the agent

Start the machine with its console again, and log in as `root`:

```sh
bin/bsdhop start --console images/freebsd.raw
```

In FreeBSD:

```sh
sh /boot/efi/bsdhop/install.sh
shutdown -p now
```

To check the result, run `bin/bsdhop --ping images/freebsd.raw` on macOS. It boots FreeBSD, prints `pong` when the agent answers, and shuts FreeBSD down.

## 5. Create a system

Download an archive with FreeBSD 15.2, about 150 MB, start the machine and create a system named `test`:

```sh
curl -fL -o images/base.txz https://download.freebsd.org/releases/arm64/aarch64/15.2-RELEASE/base.txz
bin/bsdhop start images/freebsd.raw
bin/bsdhop import test images/base.txz
```

## After changing the agent

Shut the machine down, run `scripts/build-agent.sh` and `scripts/sync-image.sh images/freebsd.raw`, start the machine again and run `bin/bsdhop --system sh /boot/efi/bsdhop/install.sh`. If the protocol version or the serial port has changed, repeat step 4 instead.

## 6. Build the driver for shared directories

`build-virtiofs.sh` downloads the kernel source of FreeBSD, adds the driver that is still under review and our fix, and compiles the modules in FreeBSD. Do this once, with the machine running:

```sh
scripts/build-virtiofs.sh
bin/bsdhop stop
```

## 7. Build the graphics driver and library

They are for [`bsdhop gpu`](gpu.md). The library runs on macOS, and the driver in FreeBSD. FreeBSD compiles the driver, so the machine has to run. Step 6 comes first, because it downloads the kernel source:

```sh
scripts/build-gpu-library.sh
bin/bsdhop start images/freebsd.raw
scripts/build-gpu-driver.sh
bin/bsdhop stop
```

Both scripts download the source code of other projects to `gpu-src/` and check it.

## Testing

Most scripts need a prepared image and a system in it, here named `test`. Some of them start the machine themselves, and others use a running one:

| Script | Tests | Machine before |
| --- | --- | --- |
| `cargo test --manifest-path agent/Cargo.toml` | The agent, on macOS | Not needed |
| `scripts/test-commands.sh` | Commands | Running |
| `scripts/test-share.sh ~/bsd-files` | Sharing a directory | Running, with `--share ~/bsd-files` |
| `scripts/test-systems.sh ~/bsd-files images/base.txz` | Separate systems | Running, with `--share ~/bsd-files` |
| `scripts/test-session.sh test` | The shell. Shuts the machine down at the end | Running |
| `scripts/test-forward.sh` | Ports, see the first lines of the script | See the script |
| `scripts/test-background.sh images/freebsd.raw` | Starting and stopping | Stopped |
| `scripts/test-default.sh images/freebsd.raw test` | The default system and the automatic start. The system has to work as root (`bsdhop set-user test root`) and must not be named `freebsd`, like the machine | Stopped |
| `scripts/test-machine.sh images/freebsd.raw` | Options, a larger disk and snapshots, on a temporary copy of the image | Stopped |
| `scripts/test-alias.sh images/freebsd.raw test` | Aliases, on a temporary copy of the image | Stopped |
| `scripts/test-idle.sh images/freebsd.raw` | Stopping an unused machine, on temporary copies of the image. Runs 4 machines at once, with 512 MB each | Stopped |
| `scripts/test-suspend.sh images/freebsd.raw test` | Suspending, on temporary copies of the image. The screen has to stay unlocked | Stopped |
| `scripts/test-devices.sh images/freebsd.raw` | The devices that a system sees, above all right after a start, on a temporary copy of the image | Stopped |
| `scripts/test-gpu.sh images/freebsd.raw test` | The GPU, on a temporary copy of the image. Without Mesa in the system, it first downloads it, which can take 10 minutes | Stopped |
| `scripts/test-disk.sh images/freebsd.raw test` | Additional disks, on temporary copies of the image | Stopped |
| `scripts/test-install.sh`, see "Making a release" | Installing, updating and removing | Does not matter |

## Making a release

1. Set the same version in `Sources/bsdhop/main.swift` and `CHANGELOG.md`.
2. Run `scripts/package.sh`. It needs the results of steps 3, 6 and 7, and writes the archive, its checksum, a file with the version and the source code of the graphics driver to `dist/`.
3. Run `scripts/test-install.sh <FreeBSD-16.0...raw.xz> <base.txz>`. It installs everything from local files in a temporary directory.
4. Create a release on GitHub with all 4 files from `dist/`. The license of the graphics driver (GPL) requires its source code, `bsdhop-gpu-driver-source.tar.gz`, in the same place. `bsdhop update` does not work without the file `bsdhop-macos-arm64.version`. `install.sh` takes them from the latest release, so publish the release before the changes in `install.sh` reach the branch `main`.

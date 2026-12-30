# Project: a WSL 2 counterpart for macOS, FreeBSD variant

**Note date:** 2026-12-29

**Status:** variant of the Linux plan; facts about FreeBSD were checked in sources on 2026-12-29 (how much of each source was read is stated in the Sources section); all 9 stages are done: FreeBSD boots on this Mac, `bsdhop ls /` lists its directories, a macOS directory is visible in it under /mnt/mac, `curl localhost:8080` on macOS reaches a server in FreeBSD, the machine keeps running after the terminal is closed, `bsdhop import` creates separate FreeBSD systems in it, `bsdhop -d <name>` opens a shell in them, and `bsdhop` alone starts the machine if needed and opens a shell in the default system. What may come next is in "Next stages"

## Goal

Write a macOS program that runs FreeBSD in a lightweight virtual machine and lets you run FreeBSD commands from the macOS terminal. This is a learning project, not a replacement for existing tools.

The user works in separate FreeBSD systems (jails), as with distributions in WSL 2. The virtual machine is only the background that runs them (decided 2026-12-29, stages 8 and 9).

## Main differences from the Linux plan

| Topic | Linux plan | FreeBSD variant |
| --- | --- | --- |
| System boot | VZLinuxBootLoader loads the kernel from a file | VZEFIBootLoader; the whole disk image boots, and the FreeBSD boot loader loads the kernel |
| What to download | A kernel and an initial file system | One ready-made disk image (.raw.xz) |
| Host–agent channel | virtio-vsock | A second virtio serial port. FreeBSD has no virtio-vsock driver |
| Files from macOS | virtiofs | FreeBSD has no virtiofs driver. It has to be built from code that is awaiting review, or NFS used instead |
| Distribution import | Any distribution from a .tar | A FreeBSD system from base.txz, run as a jail |
| Stage 1 risk | Booting the chosen kernel is not tested, but Apple documents this path | Higher: sources give conflicting results for booting on Virtualization.framework |

## Terms

| Term | What it is | Where it comes from | Example |
| --- | --- | --- | --- |
| EFI firmware | A program that runs before the operating system and looks for a disk to boot from | In the virtual machine, Apple provides it through the VZEFIBootLoader class | EFI runs the loader.efi file from the FreeBSD image |
| Boot loader | A program that loads the kernel into memory and starts it | It is part of FreeBSD and is stored on the EFI partition of the image | loader.efi reads settings from `/boot/loader.conf` |
| Snapshot | An automatically built image of the development version | The FreeBSD project publishes it on its server; the last two are from December 21 and 28 | 16.0-CURRENT from 2026-12-28 |
| Kernel module | A driver in a separate file, added to a running kernel | It is stored in /boot/kernel in the FreeBSD image | virtio_console.ko handles the serial port |
| Jail | An isolated environment within one FreeBSD system; it uses that system's kernel | It is created from a directory containing FreeBSD files | A directory with base.txz extracted |

## Where the idea came from

- Initial question: can microsoft/WSL be built on macOS?
- Answer: no. The build requires Windows, Visual Studio 2022, CMake 3.25+, Developer Mode (or administrator rights) and the WiX tool; the output is wsl.msi.
- Modifying the code does not make sense either: the Windows side relies on COM, a Windows service, HCS (the Hyper-V API) and hvsocket. None of these exist on macOS.
- In this variant, the Linux part of WSL (init, gns, plan9) is only for reading. It is written for Linux, so the FreeBSD agent has to be written from scratch (an inference; the code was not checked from this angle).
- FreeBSD can be run inside WSL 2 on Windows. The experimental project BalajeS/WSL-For-FreeBSD does this. Networking and process management are work in progress there.
- WSL 1 cannot be ported: it runs in the Windows kernel (the Lxcore.sys driver), not in a virtual machine. Microsoft has not opened the source of that driver (as of 2025-05-19).

## Decisions

| Decision | Choice | Rationale |
| --- | --- | --- |
| Project name | bsdhop (decided 2026-12-29; until then the project was called bsdbox) | Short, convenient as a command, does not contain "WSL", "Windows" or "FreeBSD". The name bsdbox was given up because the FreeBSD source tree already has a tool with that name (`tools/bsdbox`, a small program similar to busybox), and there was an older system called BSDBox (2004–2005, on SourceForge) |
| Language on the macOS side | Swift | Virtualization.framework is an API for Swift and Objective-C, with no intermediate layer |
| Hardware | A Mac with Apple Silicon | The FreeBSD image must be arm64 (in the file name: arm64-aarch64) |
| Supported macOS | Only macOS 27, the version on which bsdhop is tested (decided 2026-12-31). Older versions of macOS and older hardware are not supported, but the program does not block them: it may work there, without any promise | The README promised macOS 13 or later, but nothing older than 27 was tested. All own tests so far were on a Mac with M1 |
| Virtualization API | Virtualization.framework | Apple's built-in API for virtual machines |
| Boot method | VZEFIBootLoader (macOS 13 or later) | Apple describes VZLinuxBootLoader as loading a Linux kernel |
| FreeBSD version | 16.0-CURRENT snapshot from 2026-12-28 (decided 2026-12-29) | It has a system console on the virtio port. Release 15.2 does not (table below) |
| Choice of the FreeBSD version | One machine, and its version is chosen once, during the installation: 15.2-RELEASE or the 16.0-CURRENT snapshot that is already in the releases (decided 2026-12-31, not done yet: stages 32–34) | Nobody loses the console and the GPU of 16.0, and those who want a stable version can have it. Two machines side by side would take twice the space and memory, and bsdhop handles one machine |
| Where commands find the machine | `bsdhop start` runs the machine in the background (since stage 6; before, in its own terminal window); commands reach it through a Unix socket (decided 2026-12-29) | A new machine for each command would take more than 15 s, and two machines cannot share one disk image |
| File sharing | virtiofs, with a driver built from code under review and our own fix (decided 2026-12-29) | Tested on this Mac and fast. NFS needs administrator rights and changes in macOS, and was not tested |
| Port forwarding | Through the agent, over the serial port (decided 2026-12-29) | Reaches servers that listen only on 127.0.0.1 in FreeBSD, and needs neither an IP address nor macOS network permissions. It is slower than TCP to the machine (stage 5) |
| Tools | Command Line Tools | Full Xcode is not needed for building and signing |
| Language of the FreeBSD agent | Rust (decided 2026-12-29) | The compiler catches many memory errors. The agent is built on macOS for the target aarch64-unknown-freebsd |
| Where the user works | In separate systems (jails), not in the machine itself (decided 2026-12-29, done in stage 9) | This is how WSL 2 works. Mistakes stay in a system that can be deleted and imported again |

**Version comparison** (checked in the FreeBSD source code, branches releng/15.1, releng/15.2 and main):

| Fix relevant to an Apple virtual machine | 15.1 | 15.2 | 16.0-CURRENT |
| --- | --- | --- | --- |
| Network: retry without the features that Apple's device rejects | no | yes | yes |
| virtio serial port as the system console | no | no | yes (since 2026-12-15) |
| Login on the serial port enabled by default in `/etc/ttys` | no | no | yes (since 2026-12-15) |
| Fix for the virtio-gpu graphics driver hang | no | no | no |

Drawback of the snapshot: it is a development version, it may have bugs, and it is slower because the kernel has diagnostic checks enabled (WITNESS). The server shows only the last two snapshots, so the downloaded file is worth keeping. Fallback: 15.2-RELEASE (released 2026-12-15, supported until 2027-09-30). In that case, the ttyV0.0 port has to be added to `/etc/ttys` manually, for example through the BASIC-CLOUDINIT image and an additional configuration disk named cidata (an inference, not tested).

**What has changed since that decision** (2026-12-31): commands and shells go through the agent, on a port of its own. The console is now used only to install the agent, for `bsdhop start --console` and for `machine.log`. The systems that bsdhop downloads are already FreeBSD 15.2; only the machine under them is 16.0. On the other side, the GPU driver was tested only with the 16.0 kernel.

## Windows → macOS counterparts

| WSL (Windows) | macOS | Status on the FreeBSD side |
| --- | --- | --- |
| HCS | Virtualization.framework | The virtio disk and network drivers are in the kernel |
| hvsocket | virtio-vsock | No driver. Instead: a second virtio serial port |
| COM + Windows service | XPC + launchd | Not applicable |
| drvfs (files) | virtiofs | No driver. Instead: code from review, or NFS |

## Does FreeBSD boot in Virtualization.framework

Sources report different results. They differ in FreeBSD version, macOS version and the set of devices in the machine.

| Source | FreeBSD | macOS | Result |
| --- | --- | --- | --- |
| FreeBSD-vz (networkextension) | 16.0-CURRENT, patched kernel without the virtio-gpu driver | not stated | Works: console in the terminal, network, SSH |
| tjfontaine | 16.0-CURRENT from July, modified kernel and settings | 27.0, beta version | Works: disk, network, serial port, shutdown |
| MacVisor (paid program) | 15.1, unmodified kernel, custom boot settings | 27 | Works according to the vendor |
| PR 2607 (vsock driver) | 15.1 with added drivers | 27, Mac M1 | Works according to the author: Podman runs containers |
| D46296, tester of the virtiofs driver | 16.0-CURRENT, snapshot from 2026-07-13, added modules | not stated | Works according to the tester, who did not give the machine settings |
| tjfontaine | 15.0 and 15.1, unmodified installation discs | 27.0, beta version | Does not boot: stops after the boot loader |
| nextbsd | 16.0-CURRENT, snapshot from 2026-08-04, unmodified, with a graphics device | 26.5.2 | Does not boot: two processors busy at 199% |
| nextbsd | nextbsd's own kernel, without a graphics device | 26.5.2 | Does not boot: no console or network, cause unknown |
| ryanparsa/vz, issue 37 | 15.0, unmodified BASIC-CLOUDINIT image, with a display | not stated | Does not boot: stops after the boot loader |
| Own test, 2026-12-29 | 16.0-CURRENT, snapshot from 2026-12-28, virtio-gpu driver disabled through loader.env | 27.2.1, Mac M1 | Works: console, login, shutdown (details below) |
| Own test, 2026-12-29 | The same snapshot, driver not disabled | 27.2.1, Mac M1 | Does not boot: no console output, two processors busy at about 200% |
| Lima, freebsd-15 template | 15.1 | not stated | Comment in the file: "Apparently does not boot with vz" |

The best-documented cause: the virtio-gpu driver in FreeBSD sends commands to Apple's graphics device too early and waits for a response forever. In the three working cases with a documented configuration (FreeBSD-vz, tjfontaine, MacVisor), this driver was removed, fixed or disabled.

**Own test of this cause (2026-12-29).** Copies of the same image were booted with the same program and the same devices:

| Copy | `/efi/freebsd/loader.env` | Runs | Result |
| --- | --- | --- | --- |
| Unmodified | no file | 1 | No console output in 60 s, processor use about 200% (both virtual processors) |
| Control | `bsdbox_control=1` (a setting with no meaning) | 1 | No console output in 40 s, processor use about 198% |
| Driver disabled | `hint.vtgpu.0.disabled=1` | 2 | login: after about 20 s, processor use then close to 0% |

The only relevant difference is the setting that disables the virtio-gpu driver, so on this Mac that driver is what stops the boot. The test does not show where in the driver the kernel stops; the explanation above (waiting for a response) still comes from the sources.

Conclusions for stage 1 (written before the test):

- Keep the graphics device in the machine, but disable its driver in FreeBSD. The device gives the boot loader a display. FreeBSD-vz and MacVisor do this. The only documented boot without a graphics device (nextbsd) failed.
- The setting `hint.vtgpu.0.disabled=1` disables the driver. A test by tjfontaine confirmed this.
- This setting can be supplied without modifying the system: loader.efi reads the file `/efi/freebsd/loader.env` from the EFI partition. The FreeBSD source code confirms this. The combination of the two works on this Mac (own test above).
- Do not add a keyboard, mouse or USB disk. According to three sources, the USB controller ends in a machine crash.
- Attach the disk as virtio (VZVirtioBlockDeviceConfiguration).
- To begin with, use one serial port and no SPICE console.
- Do not enable boot_verbose (detailed boot logs): according to FreeBSD-vz, the boot then hangs.
- Do not use the disc1.iso installation disc: two sources report that its EFI partition cannot be read. The virtual machine image (.raw) works with Apple's EFI.
- I did not find a test of exactly this combination: an unmodified December snapshot with the driver disabled through loader.env. The own test above has since shown that it works.

## Stages

| # | Stage | WSL counterpart | What "done" looks like |
| --- | --- | --- | --- |
| 1 | Run FreeBSD in a VM | WslCoreVm | The login: prompt from FreeBSD appears in the terminal |
| 2 | FreeBSD agent + second virtio serial port | mini_init + hvsocket | The host sends ping, the agent answers pong |
| 3 | Running commands from macOS | wsl.exe | `bsdhop ls /` lists the FreeBSD directories |
| 4 | File sharing | drvfs | A file from macOS is visible in FreeBSD under /mnt/mac |
| 5 | Network and port forwarding | localhost (ports); gns sets IP addresses, routes and DNS | `curl localhost:8080` on macOS reaches a server in FreeBSD |
| 6 | Background process managing the VM | wslservice.exe | The VM keeps running after the terminal is closed |
| 7 | Importing a FreeBSD system from base.txz | `wsl --import` | `bsdhop import base.txz` creates a working jail |
| 8 | Interactive session in a system | `wsl -d <name>` | `bsdhop -d test` opens a shell in the jail `test`; vi and Ctrl-C work in it |
| 9 | Hiding the machine | `wsl`, `wsl --set-default`, `wsl --system` | With the machine off, `bsdhop` starts it and opens a shell in the default system |

The order is recommended, but not every stage needs the previous one. Example: NFS (stage 4) is mounted with the mount command in FreeBSD, without stage 3. Stages 1–3 already give a usable result.

**Stage 1:** the serial port driver (virtio_console) is a module, not part of the kernel. FreeBSD loads it automatically (devmatch), but only while services are starting. To see kernel logs as well, add `virtio_console_load="YES"` to `/boot/loader.conf` after the first login. The earliest messages will still be visible only with the dmesg command. Boot loader text goes to the machine's display, not to the serial port.

**Stage 2:** the second serial port will be visible in FreeBSD as `/dev/ttyV1.0`. The QEMU agent in MacVisor works this way; MacVisor's own agent uses a third port, `/dev/ttyV2.0`. A port is a single stream of bytes, so with several commands at once you have to mark which bytes belong to which command yourself. A virtio-vsock driver exists as a proposal (PR 2607, open). The review is in progress, and the reviewer has their own, partly similar work, so the code may change. Using it requires building FreeBSD from modified source code.

**Stage 4:** Virtualization.framework shares directories only through virtiofs. There are two options:

- Build the virtiofs driver from reviews D46295 and D46296 plus the fix D55047. Two people confirmed that it works on FreeBSD arm64 in Virtualization.framework: a tester on 2026-07-19 (reading and writing in both directions) and the author of PR 2607 (directories in Podman on a Mac M1). The author considered the code ready on 2026-07-20, but reviews D46295 and D46296 still have the status "Needs Review".
- Use NFS: the client is in the GENERIC kernel, and macOS is the server. Not tested. I did not confirm in sources that the NFS server works in macOS 27.

**Stage 5:** the VZNATNetworkDeviceAttachment class has no port forwarding settings, so forwarding has to be written. There are two ways: through the agent, or over TCP to the machine's IP address. Both were measured, and the first was chosen (see "Stage 5 in steps"). Custom networks through vmnet require the com.apple.vm.networking entitlement, which Apple grants on request.

**Stage 7:** distributions in WSL 2 run in one machine and share a kernel. A jail works similarly. Limitation: the FreeBSD version in the jail cannot be newer than the version in the machine. This stage does not cover an ordinary Linux distribution from a .tar.

**Stage 8:** the agent passes only plain data, so a shell shows no prompt and vi does not work. The shell needs a pseudo-terminal: a terminal made by software, which programs use like a real one. Stage 8 comes before stage 9, because without a session it is hard to work in a jail at all.

**Stage 9:** `bsdhop ls /` now runs in the machine. After this stage it runs in the default system, and the machine is reached only with `--system`, for repairs and for things a jail cannot do: loading kernel modules, managing disks and changing how FreeBSD boots.

## Next stages

Stages 1–9 are done. This map lists what WSL 2 and Canonical Multipass have and bsdhop does not (compared on 2026-12-29). The priority says how often a function is useful and whether it protects data. The cost is an estimate from reading the code: S is a change in one or two places, M touches several files, L is a large stage of its own.

Stages 10–21 are grouped by priority, and stages 22–26 are in "Installation, updates and removal"; all of them are done. The later work is divided into batches. A new batch starts only when the author decides so:

| Batch | What it contains | State |
| --- | --- | --- |
| A | Stages 27–29: aliases, access from the local network, stopping an unused machine | DONE |
| B | Stages 30–31: suspending, more disks | DONE |
| C | Stage 35: a separate IP address for each system | Planned, after I |
| D | Starting macOS programs from FreeBSD | On request |
| E | GPU, steps G1 and G2: OpenGL | DONE |
| F | GPU, step G3: Vulkan | POSTPONED |
| G | Windows of FreeBSD programs on the Mac | On request |
| H | An application with windows | On request |
| I | Stages 32–34: a choice of the FreeBSD version, and its updates | Planned, first |
| J | Stages 36–37: `import` from an OCI image, a configuration file | Planned, after C |
| K | Smaller tasks: the speed of the GPU, Homebrew, builds and tests on GitHub, read-only `--share` | Planned, at any time |

The recommended order is I, C, J.

Priority 1, daily work and data:

| # | Stage | Found in | Cost | Why |
| --- | --- | --- | --- | --- |
| 10 | Choosing the number of processors and the memory | both | S | DONE. They were fixed at 2 processors and 2 GB |
| 11 | Exporting and cloning a system | both | S | DONE. There was no command that makes a copy |
| 12 | A larger disk | both | M | DONE. A new image has about 2.1 GB free, and a system takes about 0.7 GB. After stage 11, so that a copy can be made before the partitions change |
| 16 | Installation with one command | both | L | DONE. It took 5 manual steps and a build. Most similar projects install with one command or as a ready application (see "Existing alternatives") |
| 13 | A terminal for single commands, such as `bsdhop vi file` | both | S | DONE. The protocol already allowed it |
| 14 | Commands run in the current macOS directory, if it is shared | WSL 2 | M | DONE. A command did not know the current directory |
| 15 | An ordinary user instead of root | both | M | DONE. Protects a system from accidental damage |

The rows are in the recommended order. Stage 16 was moved here from priority 2 on 2026-12-29, after a comparison with similar projects, and kept its number.

Priority 2, convenience:

| # | Stage | Found in | Cost |
| --- | --- | --- | --- |
| 17 | DONE. Changing ports without a restart, then finding them automatically | WSL 2 | M |
| 18 | DONE. Several shared directories | both | M |
| 19 | DONE. A setup script for `import` | Multipass | S |
| 20 | DONE. A snapshot of the whole machine | Multipass | M |
| 21 | DONE. Copying files without `--share` | Multipass | S |

Batch A, chosen from priority 3 on 2026-12-30, in the recommended order. They change mostly the program on macOS. The cost of stage 29 is an estimate made on that day:

| # | Stage | Found in | Cost | What "done" looks like |
| --- | --- | --- | --- | --- |
| 27 | DONE. Aliases for commands | Multipass | S | After `bsdhop alias nginx`, the command `nginx` on macOS runs nginx in FreeBSD |
| 28 | DONE. Access from the local network, off by default | both | M | A chosen port can be opened from another computer. All other ports stay open only to this Mac |
| 29 | DONE. Stopping an unused machine, off by default | WSL 2 | M | With the option, the machine stops after a chosen time without commands and connections, and the next command starts it again |

Batch B, chosen from priority 3 on 2026-12-30:

| # | Stage | Found in | Cost | What "done" looks like |
| --- | --- | --- | --- | --- |
| 30 | DONE. Suspending the machine | Multipass | L | After `bsdhop suspend`, the next command lets a server in FreeBSD go on where it was |
| 31 | DONE. Attaching more disks | WSL 2 | M | After `bsdhop disk create`, all systems can use the new disk, and it is still there after a restart |

Batches I (stages 32–34), C (stage 35) and J (stages 36–37), chosen on 2026-12-31, after a comparison with similar projects (see "Existing alternatives"), in the recommended order. Stages 32–34 are described in "Stages 32–34: a choice of the FreeBSD version". The cost is an estimate:

| # | Stage | Found in | Cost | What "done" looks like |
| --- | --- | --- | --- | --- |
| 32 | A trial of FreeBSD 15.2 in the machine, on a copy of the image | Kestilo, MacVisor | M | It is known what works on 15.2: the installation, the shell, shared directories, suspending and the GPU. Nothing changes in bsdhop |
| 33 | A choice of the FreeBSD version during the installation | – | L | One option of `bsdhop setup` chooses 15.2 or 16.0. The tests pass on both, and a system with 15.2 exported from one works on the other |
| 34 | Updating FreeBSD in the machine, only for 15.2 | – | M | One command makes a snapshot, installs the fixes and restarts the machine. The shell, shared directories and all systems work after it |
| 35 | A separate IP address for each system | jailrun, Multipass | L | Two systems use port 80 at the same time |
| 36 | `import` from an OCI image (the format of Docker images) | Kestilo, jailmachine | M | The image `freebsd-runtime:15.2` becomes a system of bsdhop |
| 37 | A configuration file for a system | jailrun | M | One command creates a system again, with its packages and ports. After stage 35, because the file has to describe the network too |

Batch K, smaller tasks from the same comparison. They can be done at any time, also between the stages:

| Task | Found in | Cost | What "done" looks like |
| --- | --- | --- | --- |
| Measuring the speed of the GPU | – | S | The plan has numbers for the same OpenGL test on the GPU and on the processor. The GPU is the main difference from other projects, and there is no number for it yet |
| Installation with Homebrew | jailrun, bsdkrun, jailmachine | S | `brew install` installs bsdhop, and `bsdhop setup` then prepares FreeBSD. `bsdhop update` and `bsdhop uninstall` do not damage what Homebrew installed |
| Automatic builds and tests on GitHub | – | S | This is S2 in "Security improvements". It also gives users a reason to trust the project |
| A read-only option for `--share` | Cube, jailmachine | S | This is a part of S4 in "Security improvements". A system can read the directory and cannot change it |

Priority 3, on request:

| Batch | Function | Found in | Cost |
| --- | --- | --- | --- |
| E, F | GPU, steps G1–G3 below | WSL 2 | L |
| D | Starting macOS programs from FreeBSD. Needs security rules too | WSL 2 | L |
| G | Windows of FreeBSD programs on the Mac. Can build on G2 | WSL 2 | L |
| H | An application with windows | Multipass | L |

Not planned: a separate machine for each system (one machine with many jails is the basis of this project), Linux distributions, running on Windows or Linux, and an icon or a Terminal profile that opens FreeBSD (decided on 2026-12-31: typing `bsdhop` is enough).

### Installation, updates and removal

A review of version 0.3.0 on 2026-12-30 found these problems. All were reproduced with the published archive, in a temporary directory:

| # | Problem | Weight |
| --- | --- | --- |
| P1 | After an installation with `--directory`, the same command does not update bsdhop: it stops with "there is an image already". The program is new by then, and the files in FreeBSD are old. Without `--directory`, the update works | High |
| P2 | An interrupted setup with `--directory` advises `bsdhop setup`, which does not know the directory. It downloads 600 MB again, to the default directory, and leaves the unfinished file in the chosen one | High |
| P3 | `install.sh` replaces the program before it checks whether the machine is running. The files in FreeBSD then stay old until `bsdhop stop` and `bsdhop setup` | Medium |
| P4 | The README does not say that the disk image and its snapshots stay in the directory from `--directory` after removal. In the test, the image took 4.1 GB. It does not mention the line in `~/.zprofile` either | High |
| P5 | If the user has removed all systems, an update creates the system `freebsd` again | Low |
| P6 | `bsdhop help` starts the machine, because it is taken as a FreeBSD command | Low |

The stages, in the recommended order. The cost is an estimate, as above:

| # | Stage | Solves | Cost | What "done" looks like |
| --- | --- | --- | --- | --- |
| 22 | DONE. Repairing the installation and updates, and describing the whole removal in the README | P1–P5 | S–M | New checks in `scripts/test-install.sh` pass for P1, P2, P3 and P5, and the README names all files that have to be deleted |
| 23 | DONE. `bsdhop help`, a `status` that also describes a stopped machine, and README examples for the installed program | P6 | S | `bsdhop help` prints the usage and does not start the machine. `bsdhop status` shows the version, the image and the space it takes. The examples work without a build |
| 24 | DONE. `bsdhop uninstall` | – | M | It shows what it will delete and asks first. By default it deletes only the program. With `--all`, no file of bsdhop is left, also in the directory from `--directory` |
| 25 | DONE. `bsdhop update` | – | M | One command updates the program and the files in FreeBSD. It asks before it stops the machine, and makes a snapshot before the change |
| 26 | DONE. `bsdhop import <name>` without an archive | – | S | The command downloads FreeBSD 15.2, checks it and creates the system |

Stage 22 comes first, because `bsdhop update` will use the same steps as an update today.

### Security improvements

A list of things to improve between the stages above. It does not set the order of the stages, and any row can be done at any time. The list grows: after each implementation session, the new code is reviewed, and new rows are added.

| # | Improvement | Based on (OWASP) | Cost | What "done" looks like | Added |
| --- | --- | --- | --- | --- | --- |
| S1 | Safer handling of the files of systems | Path Traversal Prevention | M | Operations on the files of a system stay inside that system, and tests check it | 2026-12-29 |
| S2 | Protection of the `main` branch and of releases, automatic builds and unit tests on GitHub | CICD-SEC-1, SCVS 3.3 | S | `main` cannot be overwritten, a published release cannot be changed, and each push is built and tested | 2026-12-29 |
| S3 | A threat model | TCASVS V1.1.1 | S | A document says what bsdhop protects, from whom, and what it does not protect | 2026-12-29 |
| S4 | A read-only option for `--share`, limits for resources and logs | Docker Top 10 D07 | M | A system cannot change a directory shared as read-only, or use all the memory or disk of the machine | 2026-12-29 |
| S5 | Tests of the protocol with random data, a list of components and automatic checks of them | TCASVS V4.6.6, V2.1.5 | M | Random data does not crash either side. The list also covers the FreeBSD image and the virtiofs patches | 2026-12-29 |
| S6 | A way to update FreeBSD in the machine. Planned as stage 34, only for 15.2; the 16.0 snapshot stays without fixes. Hard, because the virtiofs modules work only with the kernel they were built for | Docker Top 10 D02 | L | An installed machine gets a newer FreeBSD and keeps its systems | 2026-12-29 |
| S7 | Safer copying of files from a system to the Mac | Path Traversal Prevention, Input Validation | S | A copy creates or replaces only the file or directory that the user named, and tests check it | 2026-12-30 |
| S8 | Safer automatic opening of ports | Docker Top 10 D03 | S | `forward auto` never takes a port that a program on the Mac uses, and tests check it | 2026-12-30 |
| S9 | The graphics library in a separate process with few rights | Docker Top 10 D04 | L | A bug in the library cannot reach the files of the user or stop the machine | 2026-12-30 |

### GPU

Since macOS 27, a program can implement its own virtio device (`VZCustomVirtioDevice`). Direction chosen on 2026-12-29: a virtio graphics card, first with OpenGL, then a trial with Vulkan. The driver runs in the machine, and a system gets the standard device `/dev/dri`, so programs from `pkg` should work unchanged (an inference, not tested).

| # | Step | What "done" looks like | Cost |
| --- | --- | --- | --- |
| G1 | DONE. Test: an empty custom virtio device | `pciconf -l` in FreeBSD shows it | S |
| G2 | DONE. OpenGL: a graphics device in bsdhop, the driver in the machine, `/dev/dri` in a chosen system | An OpenGL test program in the system names `virgl` as the renderer, not a software one | L |
| G3 | POSTPONED on 2026-12-30. A trial with Vulkan | `vulkaninfo` in the system shows the Mac's GPU, and a small computation gives the right result | L, may not succeed |

**G1, tested on 2026-12-30** with a separate trial program on macOS 27.2.1. Nothing of it is in bsdhop:

- `pciconf -l` shows the empty device, and FreeBSD starts and stops as usual.
- Data goes both ways. A trial random number device (type 4) got the FreeBSD driver `vtrnd`, which sent its next request only after it had read the answer to the one before.
- A trial graphics device (type 16) answered the 2D commands of the EFI firmware, which set up a picture of 1280x800 on it.
- The old driver `vtgpu` in the kernel hangs the start with such a device. It sends commands before it reports that it is ready (`DRIVER_OK`), and macOS gives the queues to the device only after that. `hint.vtgpu.1.disabled="1"` in `/boot/loader.conf` turns it off for the second graphics device.
- Such a device can take part in suspending, but has to save its own state (`supportsSaveRestore`).

**G2 in smaller steps:**

| Step | What "done" looks like |
| --- | --- |
| G2a. DONE. Build the FreeBSD driver from pull request 517 and use it with the trial 2D device | `/dev/dri/card0` exists in the machine |
| G2b. DONE as a trial. Run the OpenGL commands on the Mac. This needs a library such as virglrenderer, and an OpenGL implementation on macOS | The driver reports that the device offers 3D |
| G2c. DONE as a trial. Give `/dev/dri` to a chosen system | The test from the row G2 |

**G2a, tested on 2026-12-30** on a copy of the image. Nothing of it is in bsdhop:

- The driver from pull request 517 (commit d2641c518bd3) builds without changes against the kernel sources of our snapshot (9c8d81a3524f). Only the modules `dmabuf`, `ttm`, `drm`, `linuxkpi_virtio` and `virtio` are needed.
- With `hint.vtgpu.1.disabled="1"`, then `kldload virtio_gpu_drm` and `devctl enable vtgpu1`, the driver takes the trial device, and `/dev/dri/card0` and `/dev/dri/renderD128` appear. This worked in every start tried, and the machine shut down normally each time.
- The driver reports `-virgl`, so there is no 3D yet. That is expected, because the trial device offers only 2D.
- The debug kernel sometimes reports a lock order problem in `vtnet` when an IPv6 address is set. Its trace has only network functions, so it does not come from the graphics driver.

**G2b, first test on 2026-12-30** on the Mac alone, without the machine. Nothing of it is in bsdhop:

- virglrenderer 1.3.0 from Homebrew works on macOS 27.2.1 with Apple's own OpenGL. A small program made the OpenGL context with CGL and gave it to the library through callbacks. The library then cleared a picture and drew a triangle with shaders. The pixels read back were right, and the renderer was `Apple M1`, OpenGL 4.1.
- The build from Homebrew has no EGL on macOS, so the program has to supply the context itself.
- Only `libvirglrenderer` and `libepoxy` are loaded. Mesa is a dependency of the Homebrew package, but this path does not use it.
- Apple has marked OpenGL as deprecated and stopped at version 4.1. If it disappears from macOS, the fallback is ANGLE, for example from the tap startergo/homebrew-virglrenderer (not tested).

**G2b, second test on 2026-12-30**: the library connected to the trial graphics device, on a copy of the image. Nothing of it is in bsdhop:

- The driver in FreeBSD reports `+virgl` and two capability sets. A small C program in FreeBSD reads the name `Apple M1` through `/dev/dri/renderD128`.
- The same program cleared a picture and drew the triangle on the Mac's GPU. The picture read back was the same as in the test without the machine, in every run, also after two restarts.
- OpenGL ties a context to a thread, so all calls to the library run on one thread of their own.
- The trial waits for the GPU after every command with a fence, which is simple but slow.

**G2c, tested on 2026-12-30** in a system with FreeBSD 15.2 and Mesa 26.2.2 from `pkg`, on a copy of the image. Nothing of it is in bsdhop:

- `eglinfo` names the renderer `virgl (Apple M1)`. An ordinary OpenGL program with GLSL shaders drew the right picture, run by the ordinary user of the system.
- The user has to be in the group `video`, unless the rule for the device sets the mode 0666. With such a rule in the system, a user outside the group drew the same pictures. The mode in the machine itself does not change.
- Mesa needs `/dev/pci` in addition to `/dev/dri` and `/dev/drm`. Without it, Mesa finds no graphics card, and `eglinfo` falls back to drawing on the processor.
- **`/dev/pci` can be given safely.** libdrm opens it only for reading, to ask which card has a given address. Writing is the dangerous part. With `securelevel = 1` in the settings of the jail, the kernel refuses to open it for writing, and `root` in the system cannot lower the level. A test program in the system confirmed both. Reading registers and memory of devices was also refused. The system can still see the list of PCI devices of the machine.
- With this level, Mesa drew as before, also after the system had started with it. `pkg`, adding a user, restarting a service, `su` and `ping` worked.
- `/dev/dri/renderD128` is enough. `card0`, which controls the screen, is not needed.
- So a system with the GPU needs a rule set of its own: the usual devices, `dri/renderD128`, `drm/128` and `pci`.
- At first Mesa offered only OpenGL 2.1, although the Mac has 4.1. **Solved with a small patch to virglrenderer 1.3.0**, and Mesa now offers OpenGL 4.1 and OpenGL ES 3.0. The cause was in two places of virglrenderer:
  - Apple's OpenGL has `glTexStorage2D`, but not `glTexStorage2DMultisample`. virglrenderer then reported 1 of 91 formats as fit for multisampling, and OpenGL 3.0 requires multisampling. The patch uses `glTexImage2DMultisample` there, which Apple has. Now 61 formats are reported.
  - virglrenderer asks for `GL_ALIASED_POINT_SIZE_RANGE`, which the core profile does not have. The error left behind spoiled the test for 4 samples. The patch asks for `GL_POINT_SIZE_RANGE`.
- With the patch, a program in the system drew a triangle with smoothed edges (4 samples), both through a renderbuffer and through a texture: 409 mixed pixels on the edges, none without smoothing. The earlier programs drew the same picture as before.
- The consequence: bsdhop cannot use virglrenderer from Homebrew as it is. It needs its own build with the patch (MIT license, about 40 files in C), or the patch has to be accepted by the authors first.

**The rest of G2, moving it into bsdhop**, done on 2026-12-30. [Using the GPU](gpu.md) describes the result:

| Step | What changes | What "done" looks like | Cost |
| --- | --- | --- | --- |
| G2d. DONE. The library | `scripts/build-gpu-library.sh` downloads virglrenderer 1.3.0 and libepoxy, checks their SHA-256, adds our patch from `gpu/virglrenderer.patch`, and builds one file, `libbsdhop-gpu.dylib` | The library needs nothing from Homebrew, and reports 4 samples and 61 formats on the Mac | M |
| G2e. DONE. The device | The trial device is rewritten in Swift, with checks of all sizes and numbers that come from FreeBSD. bsdhop loads the library only when a system has the GPU | The trial programs draw the same pictures as before. Wrong commands from FreeBSD get an error and do not stop the machine | L |
| G2f. DONE. The driver | `scripts/build-gpu-driver.sh` builds the modules in FreeBSD, like `build-virtiofs.sh`. The new service `bsdhop_gpu` loads them before the systems start, only if the device is there and the kernel is the right one. `prepare-image.sh` adds `hint.vtgpu.1.disabled=1` | After `bsdhop update`, an older image has `/dev/dri/renderD128`. Without the GPU, the machine starts as before | M |
| G2g. DONE. The command | `bsdhop gpu <system>` gives the GPU to one system, `bsdhop gpu --off` takes it away, and `bsdhop gpu` shows who has it. That system gets its own rule set and `securelevel = 1` | A test program in the chosen system names `virgl`. Another system sees no `dri`, `drm` or `pci` | M |
| G2h. DONE. Tests, licenses, documentation | `scripts/test-gpu.sh`, the notices and sources in the release, a page in `docs/` | All tests pass, also the old ones, and the archive from `package.sh` works on an installation without Homebrew | M |

The order matters: each step can be tested with the trial version of the next ones.

| Decision proposed | Reason |
| --- | --- |
| A library in a separate file, loaded only when needed | The rest of bsdhop did not need macOS 27 at that time; since 2026-12-31 only macOS 27 is supported. The machine also starts without the library |
| The GPU is off by default, and only one system has it | The library reads commands that come from the system. A bug in it could stop the machine, or be used to run code on the Mac with the rights of the user (see S9) |
| The choice is kept in FreeBSD in `/usr/local/bsdhop/.gpu`, and the settings on the Mac hold only whether the device is there | `bsdhop remove` deletes the choice together with the system, so a new system with the same name does not get the GPU. Clones do not get it either |
| A change of the GPU needs a restart of the machine, if the device was not there | A device cannot be added to a running machine in the current code. `bsdhop gpu` says so, and does not stop the machine by itself |
| `bsdhop suspend` refuses to work while the device is there | The state of the device is not saved yet (see "To check later") |
| The driver is published together with its source code | At least 7 of the files that the modules are compiled from are only under GPL-2.0 or later versions of it. Those who publish such modules have to offer their source too. bsdhop itself stays under the MIT license, because the driver is a separate program. This is our reading, not legal advice |
| The module `ttm` is left out | The driver runs without it. The other 4 modules have 1.2 MB together |

What came out of it:

- `hint.vtgpu.1.disabled=1` also works from `loader.env`, so `/boot/loader.conf` does not change.
- The card that macOS always adds has the same class and number as ours. The service `bsdhop_gpu` therefore looks for the device `vtgpu1`, which exists only with the GPU. An earlier version loaded the driver in every machine.
- libepoxy builds as simply as virglrenderer. The library has 0.6 MB and needs nothing from Homebrew.
- The device was tested with damaged commands on the Mac, without the machine: the 130 commands that the test programs send, changed at random and played again in 990 runs, and 72,000 random ones. The library was built with a tool that finds memory errors (AddressSanitizer). None was found in virglrenderer, but two ways to stop the whole program were. The patch corrects both:
  - A copy larger than the memory given for it failed a check that ends the program. The sizes were counted in 32 bits, so a large value could look small.
  - Drawing from a buffer without memory crashes Apple's OpenGL. Such a buffer now always gets some. Reading past the end of an ordinary buffer is safe, it gives zeros.
- This test is not a script in the repository yet. It belongs to S5.
- Programs also need the package `libglvnd`. Mesa alone has no `libGL` and `libEGL`.
- The driver comes from a pull request that is not accepted yet, so its later versions may differ. We keep to commit d2641c518bd3, which also fits our snapshot of FreeBSD.

**To check later** (decided on 2026-12-30): the speed (a task in "Next stages" since 2026-12-31), several programs at once, and suspending the machine while the graphics device is in use.

- G3 is postponed, because the FreeBSD driver has no Vulkan, and the Mac would also need a translator from Vulkan to Metal, such as MoltenVK. We come back to it when a specific program needs Vulkan. OpenGL from G2 does not depend on it.
- Only the GPU uses functions that are new in macOS 27. Since 2026-12-31, all of bsdhop supports only macOS 27.
- Access to the GPU weakens the isolation of a system, so it is turned on for each system separately.
- The FreeBSD driver (drm-kmod pull request 517) is still open (checked on 2026-12-30). It has 2D and OpenGL (virgl), but not Vulkan. Its author tested OpenGL on 16.0-CURRENT arm64 in UTM, not in Virtualization.framework. The description does not mention tests of Vulkan. A fork, VaultBSD/drm-kmod, lists Vulkan support (Venus); this was not checked.
- Rejected on 2026-12-30: ANGLE, which runs OpenGL ES on Metal, in place of Apple's OpenGL. It does not have the whole OpenGL, only OpenGL ES. Known risk: Apple has marked its OpenGL as deprecated, so it may disappear one day.
- Rejected: passing Apple's Metal calls, as metal-virtio does for Linux, because its libraries would have to be ported to FreeBSD. A server on macOS that FreeBSD reaches over the network needs no driver, but gives programs in FreeBSD no GPU.

## Stage 1 in steps

1. DONE. Environment: macOS 27.2.1, arm64 (Apple M1), Swift 6.4.2, Command Line Tools installed
2. DONE. Download the FreeBSD arm64 image `FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz` (624,959,816 bytes) and the file `CHECKSUM.SHA256-20261228-9c8d81a3524f-293284`; compare the checksum. SHA-256: `13e0f04ea80b724eefff8058bd0486a00855ec639e14567527f748e2f953ad92`, matches
3. DONE. Extract the image to a .raw file and add the file `/efi/freebsd/loader.env` to its EFI partition, with one line: `hint.vtgpu.0.disabled=1`
4. DONE. Create the Swift project
5. DONE. Code: VM configuration and start: VZGenericPlatformConfiguration, VZEFIBootLoader with a VZEFIVariableStore file (EFI settings), virtio disk, NAT network, one serial port, graphics device (VZVirtioGraphicsDeviceConfiguration), no USB
6. DONE. Sign the program and run it: `scripts/run.sh images/freebsd.raw` (since stage 3: `scripts/build.sh`, then `bin/bsdhop start images/freebsd.raw`)

Step 1 was checked on 2026-12-29 with the commands `xcode-select -p`, `sw_vers`, `uname -m` and `swift --version`. It is the same as in the Linux plan. Steps 2–6 were done on the same day.

**Disk space:** estimated need: .xz file 0.6 GB + extracted image up to 6.4 GB (5120 MiB file system + 1024 MiB swap, values from release/Makefile.vm), about 7 GB in total. The image files are not stored in the git repository.

## Stage 2 in steps

All steps were done on 2026-12-29.

1. Check building Rust for FreeBSD arm64. Rust 1.100.1 has a ready standard library for aarch64-unknown-freebsd, so the agent is built on macOS. The FreeBSD libraries needed for linking (`sysroot/`) come from the image itself
2. Add the second serial port. FreeBSD shows it as `/dev/ttyV1.0`
3. Write the agent (`agent/`) and an rc.d service that starts it on every boot (`guest/`). daemon(8) restarts the agent if it exits
4. Test with `bin/bsdhop --ping images/freebsd.raw`

The first protocol was one word per line (`ping`, `pong`, `shutdown`). Stage 3 replaced it, because command output can contain any bytes.

| Test | Result |
| --- | --- |
| Ping, 4 runs | pong 15–16 s after machine start |
| Agent killed | daemon(8) started a new one within 3 s |
| Agent disabled | the program gives up after 60 s and ends with exit code 1 |
| Shutdown through the agent, 2 runs | FreeBSD shuts down by itself |
| Shutdown through `VZVirtualMachine.requestStop()`, 2 runs | FreeBSD did not react within 30 s: once during boot, once more than 60 s after the start |

Files are moved between macOS and FreeBSD on the EFI partition of the image, because both systems can read and write it. The machine must be shut down when macOS opens it. This is a temporary method until stage 4.

## Stage 3 in steps

All steps were done on 2026-12-29.

1. Define a binary format for messages, with a command number in each: [protocol.md](protocol.md)
2. Let the agent run commands and pass input, output, error output, signals and the exit code
3. Add `bsdhop start` (the machine and the Unix socket) and `bsdhop <command>`
4. Test with `scripts/test-commands.sh`: 18 checks, 5 runs, all passed. They include 20 MB of random data there and back, 8 commands at once, and interrupted commands. If the agent is killed, its commands end with exit code 255, and the next command works

`bsdhop ls /` took 0.02 s on a running machine.

Two problems found on the way:

| Problem | Cause | Solution |
| --- | --- | --- |
| Input larger than the buffer was partly lost, and the connection stopped | FreeBSD drops input when the buffer of the port is full. The buffer has 1920 bytes by default and at most 23040 (at 115200 baud) | The agent sets 115200 baud, and macOS keeps at most 16384 bytes on the way |
| FreeBSD restarted or froze while receiving random data | The port was marked as a console, and there FreeBSD-CURRENT looks for debugger shortcuts in the input: CR ~ followed by Ctrl-B, Ctrl-P or Ctrl-R | The agent sets `debug.kdb.alt_break_to_debugger=0` before it opens the port. Since stage 5 the port is not a console either |

Limits of this stage:

- Commands run as root in the directory `/`, without a terminal. Full-screen programs such as vi do not work.
- A command is started directly, not through a shell. For pipes and wildcards: `bsdhop sh -c 'ls /etc | wc -l'`.

## Stage 4 in steps

All steps were done on 2026-12-29.

1. Check that the driver from reviews D46295 (version 182276), D46296 (182277) and D55047 (182490) fits the kernel of the snapshot. It does, except for the list of all modules, which is not needed
2. Build the modules in FreeBSD: `scripts/build-virtiofs.sh`. It downloads the kernel source, applies the reviews and our fix, and takes about 1.5 minutes
3. Add `bsdhop start --share <directory>` and a service (`guest/bsdhop_share.rc`) that mounts the directory at boot and unmounts it at shutdown
4. Test with `scripts/test-share.sh <directory>`: 20 checks, 5 runs, all passed. They ignore `.DS_Store` files, which Finder adds to the directory on its own

On the test copy, FreeBSD read 200 MB in 1.0 s and copied 200 MB within the shared directory in 1.5 s.

Problems found in the driver:

| Problem | State |
| --- | --- |
| Adding to a file (`>>`) failed and left zero bytes at its end. FreeBSD reads the last block through a handle opened only for writing, and Apple's server refuses that | Fixed in `guest/virtiofs/bsdhop.patch`: the driver asks for reading and writing |
| Shutdown hangs if the directory is still mounted | Worked around: the service unmounts it first |
| Mounting again after unmounting sometimes fails until the next boot ("Operation already in progress") | Not fixed. The service mounts once per boot |
| Unloading the vtfs module crashes the kernel | Not fixed. The service never unloads it |

Limits of this stage:

- The modules work only with the kernel they were built for. The service checks this and refuses others. After changing the FreeBSD version, the commit in `scripts/build-virtiofs.sh` has to be changed and the modules built again.
- FreeBSD commands run as root, but on macOS the files belong to the user who started bsdhop. FreeBSD can change and delete everything in the shared directory that this user can.
- Turn FreeBSD off with `shutdown`. `halt`, `reboot` and `poweroff` skip the services, so they may hang (an inference, not tested).

## Stage 5 in steps

All steps were done on 2026-12-29.

1. Measure both ways of reaching a server in FreeBSD (table below) and choose
2. Add TCP connections to the protocol and the agent: [protocol.md](protocol.md), section Connections
3. Add `bsdhop start --forward <port>[:<port>]`, which listens on 127.0.0.1 and ::1 in macOS
4. Test with `scripts/test-forward.sh`: 12 checks (13 since stage 7), all passed in the last 5 runs. They include 50 MB in each direction, 30 connections at once, a client that stalls or leaves, and a port without a server

| Measured with 200 MB, 3 runs | Through the agent | TCP to the machine's address |
| --- | --- | --- |
| Speed | 38–59 MB/s | 542–862 MB/s |
| Server that listens only on 127.0.0.1 in FreeBSD | works | connection refused |

Problems found on the way:

| Problem | Cause | Solution |
| --- | --- | --- |
| A server did not notice that its client had left in the middle of a download | The agent waited for permission to send more, and a normal close does not reach a server that waits for buffer space | The agent stops waiting and resets the connection |
| A client was not told when the server finished first, and waited. Found and fixed in stage 7 | The end was sent through a DispatchIO barrier, which also waits for the pending read | The forwarder counts its waiting writes and ends the output after the last one |
| Data of commands was sometimes changed without any error, mostly in the first minute after boot. This problem existed since stage 3 | macOS marked the agent's port as a console, so the kernel wrote its messages into the middle of the data | The port is now an ordinary one (`isConsole = false`). `scripts/test-commands.sh` checks this while the kernel prints messages: 2 of 2 runs failed before the change, 4 of 4 passed after it |

Limits of this stage:

- TCP only, no UDP. Ports are chosen when the machine starts.
- Connections and commands share one serial port, so a large download slows commands down. During a 50 MB download, `bsdhop true` took at most 26 ms.
- The protocol has no checksums.

## Stage 6 in steps

All steps were done on 2026-12-29.

1. Choose how to run in the background: `bsdhop start` starts itself again in a session of its own (`setsid`), so closing the terminal does not reach it. A launchd service could also start after login, but it adds an entry to the macOS settings, and the goal of this stage does not need it
2. `bsdhop start` waits until FreeBSD accepts commands, or prints the error. `bsdhop start --console` stays in the window, as in the earlier stages
3. Add `bsdhop status` and `bsdhop stop`
4. A lock file prevents two machines from starting at the same moment
5. Test with `scripts/test-background.sh images/freebsd.raw`: 15 checks

| Event | What happens |
| --- | --- |
| Terminal closed after `bsdhop start` | The machine keeps running |
| Window with `--console` closed | FreeBSD shuts down cleanly. Before this stage, it was like cutting the power |
| `bsdhop stop` while FreeBSD is starting | It waits for the agent, and then shuts down cleanly |
| `kill <process>` | The same as `bsdhop stop`. A second `kill` stops the machine by force |
| FreeBSD does not shut down in 2 minutes | The machine is stopped by force |

Limits of this stage:

- What happens when macOS itself shuts down or the user logs out was not tested. Run `bsdhop stop` first.
- The machine does not start by itself.
- `machine.log` starts empty at each start in the background, and has no size limit.

## Stage 7 in steps

All steps were done on 2026-12-29.

1. Run two versions in a jail:

   | | 15.2-RELEASE | 16.0-CURRENT |
   | --- | --- | --- |
   | Source | `base.txz`, 156,053,132 bytes | no `base.txz`; 50 packages from the FreeBSD-base repository (set minimal-jail) |
   | Size after unpacking | 699 MB | 164 MB |
   | Works in a jail | yes | yes |
   | Version stays the same | yes | no: the packages move on and become newer than the kernel of the machine |

2. Write `guest/bsdhop-system.sh`, which creates, starts, stops and deletes systems in FreeBSD, and the commands `import`, `-d`, `list`, `stop <name>` and `remove`
3. Add a service that stops the systems before the shared directory is unmounted
4. Test with `scripts/test-systems.sh`: 24 checks

The first command in a stopped system took 0.4 s, and the next one 0.02 s. Importing took 30–64 s.

Problems found on the way:

| Problem | Cause | Solution |
| --- | --- | --- |
| FreeBSD had no DNS server | `/etc/resolv.conf` was empty after a machine was stopped by force in stage 1. FreeBSD does not overwrite a file that it did not write | `resolvconf -u` in FreeBSD, once |
| Archives packed on macOS were refused | They contain attributes that FreeBSD cannot store | The attributes are skipped |

Limits of this stage:

- The systems share the network of the machine, so two servers cannot use the same port.
- Full-screen programs do not work (until stage 8).
- The disk image has room for two systems of this size, with about 0.7 GB left.

## Stage 8 in steps

All steps were done on 2026-12-29.

1. Agent: start a command in a pseudo-terminal when macOS asks for one
2. Protocol: the messages `terminal` and `resize` ([protocol.md](protocol.md)). The protocol version is now 3, so the agent has to be installed again
3. macOS: `bsdhop -d <name>` without a command opens the login shell of root. The terminal goes into raw mode, so every key, also Ctrl-C, reaches FreeBSD
4. Restore the macOS terminal after every ending: `exit`, an error, a killed bsdhop and a stopped machine
5. Commands with plain data work as before. If the input or output is not a terminal, `bsdhop -d <name>` runs the shell without one: `echo ls | bsdhop -d test`
6. Test with `scripts/test-session.sh <name>`: 18 checks

100,000 lines of output arrived in 0.4 s. `top` works too.

Limits of this stage:

- Only the shell gets a terminal (until stage 13).
- If bsdhop is ended with `kill -9`, it cannot restore the terminal. The command `reset` does it.

## Stage 9 in steps

All steps were done on 2026-12-29.

| Command | Before | Now |
| --- | --- | --- |
| `bsdhop` | printed the usage | opens a shell in the default system |
| `bsdhop ls /` | ran in the machine | runs in the default system |
| `bsdhop set-default test` | did not exist | makes `test` the default system |
| `bsdhop --system [command]` | did not exist | opens a shell or runs a command in the machine |
| `bsdhop start` | needed the disk image | without an image, starts the machine as the last time |

1. Add the default system. Its name is stored in the disk image, next to the systems. The first imported system becomes the default; after the default system is removed, bsdhop asks to choose another one
2. Add `--system`, and use it in the scripts and in the README
3. Run commands without `-d` in the default system
4. Remember the disk image, `--share` and `--forward` in `settings.json`, and start the machine when a command needs it. `status` and `stop` never start it
5. Commands that arrive while FreeBSD is starting now wait, together with their input. Before, they failed
6. Test with `scripts/test-default.sh <disk-image.raw> <name>`: 18 checks

Limits of this stage:

- The machine does not stop by itself when it is not used; it runs until `bsdhop stop` (decided 2026-12-29). An automatic stop could end a server that works in the background.
- `bsdhop list` also starts the machine, because the systems are in the disk image.

## Stage 10 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop start --cpus <number>` and `--memory <size>`. The size needs a unit, because 4 alone could mean anything
2. Check the values before the start: at most the processors and the memory of the Mac, and at least 512 MB, with which FreeBSD boots and runs a system
3. Remember both values with the other options, and show them in `bsdhop status`
4. Test with `scripts/test-machine.sh <disk-image.raw>`. The variable `BSDHOP_HOME` gives a test its own settings, so it does not touch the user's machine

## Stage 11 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop export <name> <file>`. FreeBSD packs the system with tar and zstd, and `import` reads such a file. FreeBSD 15.2 takes about 210 MB in it
2. Add `bsdhop clone <name> <new name>`, which copies the files inside FreeBSD
3. Refuse to copy a running system, because its files may change during the copying. A command that arrives in the meantime waits
4. Leave nothing after a failed or interrupted copy, and never replace an existing file or system
5. Test with `scripts/test-systems.sh`. A clone was also compared with its original with mtree(8): the same permissions, owners, flags, links and checksums

`tar --zstd` was not used, because it adds zeros to the end of its standard output (libarchive 3.8.11). FreeBSD could then not read the last 6 files of the archive. The test that imports an exported system found this.

The first export after the machine starts took 105 s on an external drive, and 3 s when the files were already in the memory of FreeBSD.

## Stage 12 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop grow <size>`. It works only while the machine is stopped, and nobody can start the machine while the file changes
2. Make a copy of the image first (`clonefile`). On APFS this takes no time. It is deleted after success
3. Make the file larger, start the machine, and let FreeBSD change the partition (gpart) and the file system (growfs). The root partition is the last one on the disk, so nothing has to be moved
4. Allow the same size again, so that an interrupted change can be finished
5. Test with `scripts/test-machine.sh <disk-image.raw>`. It also checks the whole file system with fsck

The change from 6 GB to 20 GB took 24 s, including the start of the machine. The disk cannot be made smaller, because UFS does not support that.

After the change, fsck reports `SUMMARY BLK COUNT(S) WRONG IN SUPERBLK`, and nothing else. growfs left two counters of free space slightly wrong: 1 fragment (4 kB) and 3 files in the test. They are used for the numbers in `df`; files are not affected.

## Stage 16 in steps

All steps were done on 2026-12-29. The command works since release 0.2.0.

1. `scripts/package.sh` builds an archive (0.5 MB) with the program, the agent and the virtiofs modules, so the user needs neither Swift nor Rust. It adds the licenses of the compiled code, and stops if a file contains a path from the Mac on which it was built
2. `install.sh` downloads the archive, checks it, puts it in `~/.local` and starts `bsdhop setup`
3. `bsdhop setup` downloads the FreeBSD image and `base.txz`, and compares their SHA-256 checksums with those in the source code. Parts of the image that are empty take no space on the Mac
4. The agent is installed without the user: bsdhop logs in on the console and types the command. This also works when the protocol version has changed
5. The disk has 20 GB from the beginning. FreeBSD itself makes its file system fill the disk at the first start
6. A second run of the same command updates the program and the files in FreeBSD, and leaves the systems as they are. An interrupted setup goes on from where it stopped
7. Test with `scripts/test-install.sh`: 14 checks with local files instead of downloads

A whole installation from local files took 86 s, so the rest depends on the speed of the connection.

| Way to install | Decision |
| --- | --- |
| A script, `install.sh` | Chosen: one command, no account or second repository |
| Homebrew | Possible later. It needs a repository of its own (a tap), which can use the same archive |
| An installer package (.pkg) | Rejected: macOS warns about it without a paid Apple developer account |

## Stage 13 in steps

All steps were done on 2026-12-29.

1. Give a single command a terminal if its input, output and error output are all a terminal, and bsdhop is not in the background. In every other case it gets plain data, as before
2. Test with `scripts/test-session.sh <name>`: vi as a single command, a pipe, redirected errors, and a command in the background

A terminal joins the output with the error output and changes the ends of lines. That is why one redirected stream is enough to turn it off.

## Stage 14 in steps

All steps were done on 2026-12-29.

1. bsdhop on macOS compares the current directory with the shared one, after resolving links, and sends the matching directory under `/mnt/mac`
2. The command or shell starts there. Everywhere else, it starts in the home directory of the user
3. If the directory is missing in FreeBSD, for example because the shared directory could not be mounted, the command does not run. In another directory, a command such as `rm` could delete the wrong files
4. Test with `scripts/test-systems.sh`, also with spaces and Polish letters in the name

Commands with `--system` still run in `/`.

## Stage 15 in steps

All steps were done on 2026-12-29.

1. `import` creates an ordinary user with the name and number from macOS. Because of the same number, the user can change files in the shared directory, and they have the right owner on both sides. If FreeBSD cannot use the name, the user is called `user`
2. The name is stored in the system, in `/etc/bsdhop-user`, so a clone and an exported system keep it. A system without this file works as root, as before
3. Add `-u <user>` for one command, and `bsdhop set-user <name> <user>` for all of them
4. Start commands with `jexec -l -U` instead of su: this sets the user, the environment and the directory at once
5. Give the terminal to the user, because programs that open it by its name need that
6. Test with `scripts/test-systems.sh` and `scripts/test-session.sh`

| Decision | Reason |
| --- | --- |
| The user can become root without a password (`su -l`, or `-u root`) | The goal is protection from accidental damage. In WSL 2, `wsl -u root` works the same way |
| Existing systems do not change by themselves | Their files belong to root, and scripts may depend on it |

## Stage 17 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop forward`, which adds, removes and shows ports in a running machine. It talks to the background process, and the agent does not change
2. Remember the changes with the other settings
3. Add `auto`: a loop in FreeBSD looks every second at the ports with a server (sockstat) and reports each change. bsdhop opens the same ports on macOS, and closes them when the servers end
4. Test with `scripts/test-forward.sh`

| Decision | Reason |
| --- | --- |
| `auto` is off until the user turns it on | A server in FreeBSD could otherwise take a port that a macOS program needs later |
| Only servers on 127.0.0.1, ::1 or all addresses are found | Others cannot be reached through the agent |
| An open connection stays when its port is removed | A long download should not break |

Limit: macOS does not let an ordinary user open ports below 1024 on localhost only, so a server on port 80 needs a pair such as `8080:80`.

## Stage 18 in steps

All steps were done on 2026-12-29.

1. Allow `--share` several times. macOS puts the directories together (`VZMultipleDirectoryShare`), so FreeBSD still sees one device and one mounted file system, and nothing changes there
2. One directory stays `/mnt/mac`, as before. Several are `/mnt/mac/<name>`. Two directories with the same name are refused
3. Follow the current directory in each of them. If one is inside another, the closer one counts
4. Test with `scripts/test-machine.sh`. `scripts/test-share.sh` also passes for one of several directories

Limit: the list can change only while the machine is stopped, unlike ports. Changing it in a running machine was not tried.

## Stage 19 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop import --setup <script> <name> <archive>`. A missing script is reported before the import starts
2. Copy the script into the new system and run it there as root, without input. Its first line may name any program, not only sh
3. If it fails, pass on its exit code and keep the system, because its state shows what went wrong
4. Test with `scripts/test-systems.sh`

Multipass uses cloud-init for this, a format for descriptions of a system. A script was chosen because it needs no new format and no program in FreeBSD.

## Stage 20 in steps

All steps were done on 2026-12-29.

1. Add `bsdhop snapshot create`, `list`, `restore` and `remove`. A snapshot is a clone (`clonefile`) of the disk image and of its EFI settings, in a directory next to the image
2. Work only while the machine is stopped, because a running FreeBSD keeps a part of its files in memory
3. Ask before `restore` and `remove`. `restore` prepares the old disk first and replaces the present one in the last step, so an interruption leaves one of them complete
4. Test with `scripts/test-machine.sh`

`VZVirtualMachine.saveMachineStateTo` can also save the memory of a running machine. It was not used for snapshots: it needs macOS 14, and the saved memory works only with the same configuration of the machine. Stage 30 uses it for suspending.

## Stage 21 in steps

All steps were done on 2026-12-30.

1. Add `bsdhop copy <from> <to>`, in which a place in a system is `<name>:<path>`, as in scp
2. Run tar on both sides and connect them through an ordinary command, so neither the agent nor the scripts in FreeBSD change
3. Put the copy in a temporary directory first, and rename it when it is complete. bsdhop deletes nothing after a failure, and says where the files are
4. Test with `scripts/test-systems.sh`

The name is `copy` and not `cp`, because `bsdhop cp a b` runs cp in FreeBSD.

## Stages 22–26 in steps

All steps were done on 2026-12-30. The problems P1–P6 are in the section "Installation, updates and removal".

1. **Stage 22, P1:** `setup --directory` with the directory that is already in use is an update. With another directory, it stops and says where FreeBSD is
2. **Stage 22, P2 and P5:** a new file, `setup-unfinished`, exists from the beginning of an installation until its end, and holds the directory. With it, `bsdhop setup` goes on in the right place. Only an unfinished installation creates the system `freebsd`
3. **Stage 22, P3:** `install.sh` asks the new program, before it is installed, whether the machine is running. If it is, nothing changes
4. **Stage 22, P4, and stage 23:** the README names all files, and its examples are for the installed program. The descriptions of the tests are now in `docs/building.md`. `status` without a machine reads the settings, and still ends with the exit code 1, because scripts use it
5. **Stage 24:** `uninstall` deletes only files from a list of names that bsdhop uses, and shows them first. The program is the last one, so an interrupted removal can be repeated
6. **Stage 25:** `update` reads the newest version from a small file in the release, stops the machine, makes a snapshot, and runs the `install.sh` that came with the installed version
7. **Stage 26:** `import <name>` uses the same download and checksum as `setup`, and deletes the archive at the end. It checks the name before the download
8. Test with `scripts/test-install.sh`. It has two parts: the default directory, and a directory from `--directory`. They have 14 and 29 checks

Limits of these stages:

- `bsdhop update` works from the first release that has it. Its release needs the file `bsdhop-macos-arm64.version`.
- A snapshot from `update` contains the machine, not the old program. After going back to it, `bsdhop setup` puts the files of the present program in FreeBSD.
- `uninstall --all` finds the image that was used last and the one in the default directory. It does not know about other images. It does not delete the directory from `--directory`, because it may be the user's.
- `update` was tested over the internet on 2026-12-30, from 0.4.0 to 0.5.0: the new version, the system with its files, and the snapshot were as expected.

## Stages 27–29 in steps

All steps were done on 2026-12-30.

**Stage 27, aliases:**

1. Add `bsdhop alias`. An alias is a sh script beside `bin/bsdhop`, so it works in every shell and program, without changes in the settings of the shell
2. Mark each script in its second line. bsdhop deletes and lists only files with this mark, and never replaces a file
3. Delete the aliases in `uninstall`, because they do not work without the program
4. Test with `scripts/test-alias.sh`

| Decision | Reason |
| --- | --- |
| Names of macOS commands are refused | An alias for tar, for example, would also reach programs that need the one from macOS |
| Only an installed bsdhop can create aliases | A program that was only built has no directory in which the shell looks |

**Stage 28, the local network:**

1. Add `lan:` before a port, in `forward` and in `start --forward`. The settings keep it
2. Open such a port on all addresses of the Mac, and refuse a client whose address is not in a network that the Mac is connected to directly. This keeps out the internet and VPNs
3. Test with `scripts/test-forward.sh`. The machine itself takes the part of another computer. A real second computer, and the firewall of macOS, were not tested. The rule for addresses from the internet was checked with a separate program

| Decision | Reason |
| --- | --- |
| `auto` never opens ports to the network | The user would not know what is open |
| The port is also opened on localhost separately | bsdhop then notices that another program on the Mac uses it |

Limit: a server in FreeBSD sees all connections as coming from 127.0.0.1.

**Stage 29, an unused machine:**

1. Count the commands, shells and connections in bsdhop on macOS. The agent does not change. The program that looks for servers (`forward auto`) does not count
2. Add `start --stop-after <time>`. The time is measured with a clock that stands still while the Mac sleeps
3. Before each command, bsdhop asks the background process whether the machine is stopping because of this option. If it is, the command waits and starts the machine again. After `bsdhop stop`, a command fails as before
4. Test with `scripts/test-idle.sh`

Limit: a server that works in the background without connections does not keep the machine running. This is why the option is off by default.

## Stages 30–31 in steps

All steps were done on 2026-12-30.

**Stage 30, suspending:**

1. Move the agent to another kind of serial port, because the one used before does not survive (see the table)
2. Add `bsdhop suspend`. It ends all commands and connections, unmounts the shared directory, writes all files to the disk, saves the memory and stops the machine
3. The next start restores the memory, sets the clock and mounts the shared directory again. Other commands wait until this is done
4. Use a saved memory only once, and only if no disk has changed since then. Otherwise FreeBSD would damage its disk. If macOS refuses the memory, FreeBSD starts from the beginning
5. Test with `scripts/test-suspend.sh`

| What was found | What was done |
| --- | --- |
| After restoring, a port from `VZVirtioConsoleDeviceConfiguration` is gone in FreeBSD, and nothing brought it back | The agent uses a port from `VZVirtioConsoleDeviceSerialPortConfiguration`, which survives |
| FreeBSD takes each port of that kind as a console, and writes kernel messages into the data. This cannot be turned off for one port | FreeBSD has room for 4 consoles. Two ports that lead nowhere fill it, so the agent's port is not a console |
| With a mounted shared directory, the kernel stopped with a panic after restoring | Unmounted before, mounted again after |
| The virtiofs driver stopped answering when the directory was mounted for the second time | Fixed in `guest/virtiofs/bsdhop.patch`: the driver turns the interrupts of its queues on again |
| macOS answers "permission denied" when it restores a memory while the screen is locked | The saved memory stays, and the user is asked to unlock the Mac |

**Stage 31, more disks:**

1. Add `bsdhop disk`, `create`, `add` and `remove`. Each disk is a file. FreeBSD finds it by its name (`/dev/diskid/DISK-<name>`), not by its number, which can change
2. Mount the disks in `/mnt/disks` before the systems start, and show them in all systems
3. Format a disk only if its first megabyte is empty
4. Test with `scripts/test-disk.sh`

| Decision | Reason |
| --- | --- |
| New disks have a journal (`newfs -j`) | The machine was killed during writing, on 3 copies. Without a journal, FreeBSD could not repair the disk by itself after the first time, on all 3. With it, the disk was repaired after 5 times on each copy |
| A damaged disk is not repaired by force | `fsck -y` may delete files, so this is the user's decision. bsdhop shows a warning with the command |
| All systems see all disks | It is the same as with shared directories |

### Slow network after a start

DONE on 2026-12-30. FreeBSD got its network address only 14–24 seconds after bsdhop was ready for commands, also in version 0.5.0.

The cause was in bsdhop. The machine had a new random network address (MAC) at each start. FreeBSD first asks for the IP address from the last time. macOS knows that IP address only together with the old MAC, and does not answer. FreeBSD waited 10 to 20 seconds, and then asked for any IP address, which macOS gave at once.

bsdhop now keeps the MAC in the file `network-address` beside the settings.

| Measured, seconds until FreeBSD had an address | Before | After |
| --- | --- | --- |
| Start | 16–24 | 4–5 |
| Internet after `bsdhop suspend` | 6 and 25 | 5–6 |

- The file belongs to the settings and not to the disk image, so that two copies of an image can run at the same time.
- Tried and rejected: starting the agent after the service `netif`. Each start then took 33 seconds instead of 16.
- Test with `scripts/test-machine.sh`

## Stages 32–34: a choice of the FreeBSD version

Not started. Decided on 2026-12-31. The user opens a shell with `bsdhop` and works inside the system, as with `wsl`. This must stay the same on both versions.

**Stage 32, the trial.** On a copy of the image, without changes in bsdhop:

| Step | What is checked | If it fails |
| --- | --- | --- |
| 1 | The official 15.2 image boots (594 MB to download) | Only 16.0 stays |
| 2 | The agent can be installed with one command, without manual steps in FreeBSD | Only 16.0 stays |
| 3 | `bsdhop` opens a shell in which `vi`, Ctrl-C and changes of the window size work as today | Only 16.0 stays |
| 4 | Shared directories and suspending | To be decided after the result |
| 5 | The GPU | 15.2 without the GPU, which then needs 16.0 |

- Step 2 is the hardest. bsdhop installs the agent by logging in on the console, and 15.2 does not have it at first. A possible way is the BASIC-CLOUDINIT image with a configuration disk (not tested).
- Step 3: the shell does not use the console. It is not known yet whether the port of the agent works the same on 15.2, because the use of four ports comes from how 16.0 handles consoles.
- The agent and the modules have to be built for 15.2.

**Stage 33, the choice.** The name of the option is a proposal: `bsdhop setup --freebsd 15.2`.

- `install.sh` already passes its options to `bsdhop setup`, so the installation stays one command.
- The archive needs two sets of kernel modules, and the installation takes the one that fits. Today it has one.
- `bsdhop status` shows the version of the machine.
- The version cannot be changed in place. The user exports the systems, installs again and imports them. bsdhop refuses a change and shows these steps.
- A system must not be newer than the machine, so a system with 16.0 does not work on 15.2.
- Existing installations stay on 16.0. Without the option, a new one gets 16.0 too. Making 15.2 the default can be considered after stage 34.
- With 16.0, bsdhop says that this version gets no fixes.
- Each release has to be tested on both versions.

**Stage 34, the update.** The modules are loaded only into exactly the kernel they were built for (`uname -v`). After an update of the kernel, shared directories and the GPU would stop working. According to Kestilo, modules built from its 15.2 branch work with the stock 15.2 kernel. Whether ours also work after a real update of 15.2 has to be tested before this check is changed.

## Building and signing

No changes from the Linux plan. swift build signs the program ad hoc, but without the com.apple.security.virtualization entitlement. swift run may rebuild the program and remove that entitlement (checked with a test on 2026-12-29). Each build is therefore followed by signing (both are in `scripts/build.sh`, which writes `bin/bsdhop`):

1. swift build
2. `codesign -s - -f --entitlements file.entitlements program`
3. run the program file

- `-s -` means an ad hoc signature, that is, without a certificate and without an Apple developer account.
- The .entitlements file must contain com.apple.security.virtualization set to true.
- Editor: any, for example VS Code with the Swift extension. Debugger: lldb in the terminal.

## Verified on 2026-12-29

Carried over from the Linux plan (not checked again):

- An ad hoc signature with com.apple.security.virtualization works locally: tested on this Mac, an error without the entitlement, validate OK with it.
- Command Line Tools contain the Swift compiler, swift build, the macOS SDK with Virtualization.framework, and lldb. The codesign command is part of macOS (/usr/bin/codesign).

Checked in sources for FreeBSD:

- VZEFIBootLoader requires macOS 13 or later: Apple documentation.
- The arm64 images for 15.2-RELEASE and the 16.0-CURRENT snapshot from 2026-12-28 are on the FreeBSD server.
- The FreeBSD code (main branch from 2026-12-29) has no virtio-vsock or virtiofs driver.
- The virtio disk, network and bus drivers are in the arm64 GENERIC kernel; virtio_console is a module.
- Both console fixes from 2026-12-15 are in the code history of the 2026-12-21 snapshot, and therefore also in the newer one.

Tested on this Mac:

- The 16.0-CURRENT snapshot boots when the virtio-gpu driver is disabled through loader.env.
- macOS opens the image's EFI partition for writing: `hdiutil attach -imagekey diskimage-class=CRawDiskImage -nomount`, then `diskutil mount`.
- First login: account root, no password. The image must not be exposed to a network in this state.
- `shutdown -p now` in FreeBSD ends the program normally.
- The kernel prints "lock order reversal" messages on the console. They come from the diagnostic checks (WITNESS) of the development version and did not stop the boot.

## To be verified


## Licenses

- The WSL code is under the MIT license: it may be read, copied, modified and published.
- When copying WSL code, keep the notice Copyright (c) Microsoft Corporation and the text of the MIT license, for example in THIRD_PARTY_NOTICES.md.
- The MIT license in WSL gives no right to Microsoft's names and logos. The project name should not contain "WSL" or "Windows"; the chosen name, bsdhop, contains neither.
- FreeBSD is under the BSD license: it may be copied, modified and distributed if the copyright notice and license text are kept. Some components have other licenses. It is simpler not to add the image to the repo and to download it separately.
- The name "FreeBSD" is a trademark. The FreeBSD Foundation's rules prohibit using it in a product name. It is allowed to write that a product contains the FreeBSD system.
- BalajeS/WSL-For-FreeBSD: the repository contains an MIT license file, but the README says "TBD" (to be determined). Ask the author before copying code.

## Existing alternatives

Compared on 2026-12-29 and again on 2026-12-31, from documentation only; none of these programs was run. "Not described" means that the documentation that was read does not mention it.

| Project | License | How it runs FreeBSD | What it has and bsdhop does not | Limits compared with bsdhop |
| --- | --- | --- | --- | --- |
| Kestilo | Apache-2.0 | Virtualization.framework, 15.2 with added drivers | OCI containers, a separate machine for each system | The user builds the FreeBSD image. Port forwarding is not described |
| jailrun | BSD-3-Clause | QEMU, many jails in one machine | Installation with Homebrew, a configuration file, snapshots of a single jail, an IP address for each jail | Needs QEMU, Python and Ansible |
| jailmachine | BSD-2-Clause | QEMU, 15.1 | Installation with Homebrew, Docker and Podman clients, suspending an unused machine by itself | Needs QEMU. Jails are managed by hand with bastille |
| bsdkrun | MIT | libkrun (Hypervisor.framework), 15.1 | Installation with Homebrew, an application with windows, other guest systems, a Docker engine in a Linux guest | Sharing macOS directories works only for Linux guests |
| Cube | Apache-2.0 | Its own program on Hypervisor.framework, 14.4 by default | A ready application, a FreeBSD desktop, read-only sharing | Each system is a separate machine. No 3D acceleration |
| Lima | Apache-2.0 | QEMU, experimental since version 2.1 | A large community | No automatic port forwarding. Directory sharing only from FreeBSD 15.1 |
| MacVisor | paid, 30-day trial | Virtualization.framework, 15.1, needs macOS 27 | A ready application, a stable FreeBSD, networks with a firewall | No shared folders and no automatic port forwarding |
| FreeBSD-vz | no license file | Virtualization.framework, a kernel with its own patches | Nothing found | Does almost the same as stage 1 |

- Kestilo is the closest: it has the same goal, and is also written in Swift and Rust.
- No project was found that combines many systems in one machine, a default system and an automatic start on Virtualization.framework. This is what makes bsdhop different.
- OpenGL on the GPU of the Mac is the second difference. The documentation that was read does not mention 3D for FreeBSD in any of these projects, and Cube says that it has none.
- jailrun is the closest in having many jails in one machine, but it uses QEMU.
- The main weakness of bsdhop is the dependence on one snapshot of a development version, which gets no fixes (stages 32–34). The others are the network shared by all systems (stage 35), and no OCI images (stage 36). The installation, a weakness on 2026-12-29, was solved in stage 16.
- FreeBSD-vz is good code to read, but it has no license file, so do not copy the code.
- apple/container runs Linux containers, so it is not an alternative in this variant.

## Sources

FreeBSD:

- Releases and support: https://www.freebsd.org/releases/ (read a summary of the page)
- Source code: https://github.com/freebsd/freebsd-src (checked the virtio driver files, the arm64 kernel configuration, sbin/init/ttys and release/Makefile.vm)
- Fixes: console f434edb4e, port in ttys e5c9a6676, network 5481c2d3a (commit numbers in that repository)
- 15.2 images: https://download.freebsd.org/releases/VM-IMAGES/15.2-RELEASE/aarch64/Latest/ (read the file list)
- Snapshot: https://download.freebsd.org/snapshots/VM-IMAGES/16.0-CURRENT/aarch64/20261228/ (read the file list)
- vsock driver: https://github.com/freebsd/freebsd-src/pull/2607 (read the whole discussion and the change descriptions)
- virtiofs driver: https://reviews.freebsd.org/D46296 and https://reviews.freebsd.org/D46295 (read the whole discussions; the code was not read)
- Jail: https://docs.freebsd.org/en/books/handbook/jails/ (read a fragment)
- The FreeBSD name: https://freebsdfoundation.org/legal/trademark-usage-terms-and-conditions/ (read in full)
- The bsdbox tool in FreeBSD: https://github.com/freebsd/freebsd-src/tree/main/tools/bsdbox (read the README and the file list)
- The older BSDBox system: https://sourceforge.net/projects/bsdbox/ (read only in a search result summary)

Booting FreeBSD on a Mac:

- https://github.com/networkextension/FreeBSD-vz (read the description in the README)
- https://github.com/tjfontaine/freebsd-apple-virtualization (read the device layout description, the investigation report and a large part of the test log)
- https://github.com/nextbsd/nextbsd-kernel/pull/72 (read in full, together with the descriptions of the later changes 73 and 74)
- https://pkgdemon.github.io/nextbsd-apple-virtualization-plan.html (read in full)
- https://scaleninja.com/docs/macvisor/freebsd/ and https://scaleninja.com/macvisor/freebsd/ (read in full; vendor pages)
- https://github.com/ryanparsa/vz/issues/37 (read in full)
- https://github.com/lima-vm/lima (read the template and the page about FreeBSD)
- https://github.com/BalajeS/WSL-For-FreeBSD (read the repository's main page)
- NFS on macOS 26: https://discussions.apple.com/thread/256196701 (unavailable: redirects to the Apple Support home page; the information was removed from the plan)

Similar projects (read on 2026-12-29):

- https://codeberg.org/brechanbech/Kestilo (read the README in full; searched the specification for selected words)
- https://github.com/hyphatech/jailrun and https://github.com/gabrielbelli/jailmachine (read the READMEs in full)
- https://github.com/tsirysndr/bsdkrun and https://github.com/darcyliu/cube (read parts of the READMEs)
- https://cube.neuralengine.net/ and https://lima-vm.io/docs/usage/guests/freebsd/ (read the pages)
- Read again on 2026-12-31: large parts of the READMEs above, and the pages of Cube, Lima and MacVisor
- https://codeberg.org/brechanbech/Kestilo/src/branch/main/images/README.md (read on 2026-12-31, the first part: how its 15.2 image and modules are built)

Apple and Microsoft, read for this variant:

- https://developer.apple.com/documentation/virtualization/vzefibootloader
- https://developer.apple.com/documentation/virtualization/vzlinuxbootloader
- https://developer.apple.com/documentation/virtualization/vznatnetworkdeviceattachment
- https://developer.apple.com/documentation/virtualization/vzdirectorysharingdeviceconfiguration
- https://developer.apple.com/documentation/virtualization/vzgenericplatformconfiguration
- https://developer.apple.com/documentation/virtualization/vzvirtioblockdeviceconfiguration
- https://developer.apple.com/documentation/virtualization/vzvirtiographicsdeviceconfiguration
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.vm.networking
- https://learn.microsoft.com/en-us/windows/wsl/about (read a fragment: shared kernel of distributions)

Comparison with WSL 2 and Multipass, and the GPU (read on 2026-12-29):

- https://learn.microsoft.com/en-us/windows/wsl/basic-commands, https://learn.microsoft.com/en-us/windows/wsl/wsl-config, https://learn.microsoft.com/en-us/windows/wsl/networking and https://learn.microsoft.com/en-us/windows/wsl/filesystems (read in full)
- https://canonical.com/multipass/docs (read only as a summary made by an AI agent)
- `VZCustomVirtioDeviceConfiguration.h` in the macOS SDK (read in full)
- https://github.com/freebsd/drm-kmod/pull/517 (read the description and the comments; the code was not read)
- https://github.com/riftvm/riftvm (MIT) and https://github.com/defilantech/metal-virtio (Apache-2.0): custom graphics devices for Linux (read the README of the first and most of the README of the second)
- https://github.com/VaultBSD/drm-kmod/releases/tag/v0.1.0 (read the list of changes)

Carried over from the Linux plan, not read again:

- https://github.com/microsoft/WSL and its LICENSE file
- https://wsl.dev/dev-loop/ and https://wsl.dev/technical-documentation/
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.virtualization
- https://forums.swift.org/t/is-it-possible-to-codesign-cli-applications-as-part-of-swift-run/83478
- https://blogs.windows.com/windowsdeveloper/2025/05/19/the-windows-subsystem-for-linux-is-now-open-source/

# Using the GPU

Programs in one FreeBSD system can draw with the GPU of the Mac, through OpenGL 4.1. No other system gets it, and at first none has it.

You need macOS 27 or later. The rest of bsdhop works without this.

## Turning it on

Stop the machine, choose the system, here `freebsd`, and install the OpenGL library Mesa in it:

```sh
bsdhop stop
bsdhop gpu freebsd
bsdhop -d freebsd -u root pkg install -y mesa-dri mesa-libs libglvnd
```

Mesa is large, because it needs LLVM: about 340 MB to download and 3 GB on the disk. A new disk image has less free space, so make it [larger](machine.md#a-larger-disk) first, for example with `bsdhop grow 20G`.

To check the result, install `mesa-demos` too and run `eglinfo -B`. It shows `virgl` and the name of your GPU.

| Command | What it does |
| --- | --- |
| `bsdhop gpu` | Shows which system has the GPU |
| `bsdhop gpu <name>` | Gives the GPU to a system, and takes it from the one that had it. If the machine already has a graphics card, only the systems have to be stopped |
| `bsdhop gpu --off` | Removes the graphics card from the machine. Stop the machine first |

A removed system loses the GPU. A clone does not get it.

## What works

- Drawing into memory, without a window, for example with EGL and GBM. bsdhop does not show windows of FreeBSD programs.
- OpenGL 4.1, the newest version that macOS has, and OpenGL ES 3.0. Smoothing uses at most 4 samples.
- An ordinary user can use the GPU, without a special group.

## What does not work

- Vulkan, and computing with OpenCL or CUDA.
- `bsdhop suspend`, as long as the machine has the graphics card.
- The speed and several programs at once were not measured yet.

## Security

The GPU weakens the separation of a system, so give it only to a system whose programs you trust:

- The commands of a program in FreeBSD are carried out by a library in the bsdhop process, which runs on macOS with your rights. An error in this library, or in OpenGL of macOS, could let such a program stop the machine or, at worst, act on macOS as you.
- The system also sees the list of devices of the machine in `/dev/pci`, because Mesa needs it to find the graphics card. It cannot change them, not even as `root`: the system runs with `securelevel` 1.

## How it works

bsdhop adds its own virtio graphics card to the machine. In FreeBSD, a driver that is still under [review](https://github.com/freebsd/drm-kmod/pull/517) passes the OpenGL commands from Mesa to this card. On macOS, the library [virglrenderer](https://gitlab.freedesktop.org/virgl/virglrenderer) carries them out with Apple's OpenGL, which works on top of Metal.

If the library or the driver does not work, the machine starts without the GPU, and bsdhop shows a warning.

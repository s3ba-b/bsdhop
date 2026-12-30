#!/bin/sh
# Runs in FreeBSD. Called by scripts/build-gpu-driver.sh on macOS.
set -eu
source=/var/tmp/bsdhop-src
target=/usr/local/lib/bsdhop
trap 'rm -rf "$source"' EXIT

# The modules have to use the same options as the kernel.
mkdir -p "$source/obj"
cd "$source/sys/arm64/conf"
config -d "$source/obj" GENERIC >/dev/null

cd "$source/drm-kmod"
log=$source/build.log
make -j "$(sysctl -n hw.ncpu)" SYSDIR="$source/sys" KERNBUILDDIR="$source/obj" \
    KMODS="dmabuf ttm drm linuxkpi_virtio virtio" MK_CTF=no DEBUG_FLAGS= NO_XREF=1 >"$log" 2>&1 ||
    { grep -E 'error:|Error code' "$log" | head -20; tail -10 "$log"; exit 1; }

mkdir -p "$target"
# The driver does not use the module ttm.
for module in dmabuf drm linuxkpi_virtio virtio_gpu_drm; do
    install -m 555 "$(find . -name $module.ko | head -n 1)" "$target/"
done
# The service loads the modules only into the kernel they were built for.
uname -v >"$target/kernel"
sync
ls -l "$target"

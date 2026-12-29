#!/bin/sh
# Runs in FreeBSD. Called by scripts/build-virtiofs.sh on macOS.
set -eu
source=/var/tmp/bsdhop-src
target=/usr/local/lib/bsdhop
trap 'rm -rf "$source"' EXIT

# The modules have to use the same options as the kernel.
mkdir -p "$source/obj"
cd "$source/sys/arm64/conf"
config -d "$source/obj" GENERIC >/dev/null

mkdir -p "$target"
for module in fusefs virtio/fs virtiofs; do
    cd "$source/sys/modules/$module"
    log=$source/build.log
    make SRCTOP="$source" SYSDIR="$source/sys" KERNBUILDDIR="$source/obj" \
        MK_CTF=no DEBUG_FLAGS= >"$log" 2>&1 || { tail -30 "$log"; exit 1; }
    install -m 555 ./*.ko "$target/"
done
# The service loads the modules only into the kernel they were built for.
uname -v >"$target/kernel"
sync
ls -l "$target"

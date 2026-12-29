#!/bin/sh
# Copy the guest scripts and the built agent to the EFI partition of a FreeBSD
# image. If FreeBSD left a sysroot there, unpack it into sysroot/. Also add the
# setting that a new image needs to boot.
# The machine that uses the image must be shut down.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
image=${1:?usage: sync-image.sh <disk-image.raw>}
agent=$root/agent/target/aarch64-unknown-freebsd/release/bsdhop-agent

if lsof -- "$image" >/dev/null 2>&1; then
    echo "sync-image.sh: $image is in use; shut the machine down first" >&2
    exit 1
fi

parts=$(hdiutil attach -imagekey diskimage-class=CRawDiskImage -nomount "$image" 2>/dev/null)
disk=$(echo "$parts" | awk 'NR == 1 { print $1 }')
trap 'hdiutil detach "$disk" >/dev/null 2>&1' EXIT
efi=$(echo "$parts" | awk '$2 == "EFI" { print $1 }')
diskutil mount "$efi" >/dev/null
mount=$(diskutil info "$efi" | sed -n 's/^ *Mount Point: *//p')

# Without this, FreeBSD stops during boot: see "Conclusions for stage 1" in
# docs/plan.md.
setting=hint.vtgpu.0.disabled=1
if ! grep -qsx "$setting" "$mount/efi/freebsd/loader.env"; then
    mkdir -p "$mount/efi/freebsd"
    echo "$setting" >>"$mount/efi/freebsd/loader.env"
    echo "added the boot setting"
fi

mkdir -p "$mount/bsdhop"
cp -X "$root"/guest/*.sh "$root"/guest/*.rc "$mount/bsdhop/"
if [ -f "$agent" ]; then
    cp -X "$agent" "$mount/bsdhop/"
    echo "copied the agent"
fi
if [ -f "$mount/bsdhop/sysroot.tgz" ]; then
    mkdir -p "$root/sysroot"
    tar -xzf "$mount/bsdhop/sysroot.tgz" -C "$root/sysroot"
    rm "$mount/bsdhop/sysroot.tgz"
    echo "unpacked the sysroot"
fi

#!/bin/sh
# Copy files to the EFI partition of a FreeBSD image, where FreeBSD finds them in
# /boot/efi/bsdhop. Also add the setting that a new image needs to boot. If
# FreeBSD left a sysroot there, unpack it into the third argument.
# The machine that uses the image must be shut down.
# Usage: prepare-image.sh <disk-image.raw> <directory with files> [<sysroot>]
set -eu
image=${1:?usage: prepare-image.sh <disk-image.raw> <directory> [<sysroot>]}
files=${2:?usage: prepare-image.sh <disk-image.raw> <directory> [<sysroot>]}

if lsof -- "$image" >/dev/null 2>&1; then
    echo "prepare-image.sh: $image is in use; shut the machine down first" >&2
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
# The second one is for the card from `bsdhop gpu`, which has a driver of its own.
for setting in hint.vtgpu.0.disabled=1 hint.vtgpu.1.disabled=1; do
    if ! grep -qsx "$setting" "$mount/efi/freebsd/loader.env"; then
        mkdir -p "$mount/efi/freebsd"
        echo "$setting" >>"$mount/efi/freebsd/loader.env"
        echo "added the boot setting $setting"
    fi
done

mkdir -p "$mount/bsdhop"
cp -RX "$files"/. "$mount/bsdhop/"
if [ $# -gt 2 ] && [ -f "$mount/bsdhop/sysroot.tgz" ]; then
    mkdir -p "$3"
    tar -xzf "$mount/bsdhop/sysroot.tgz" -C "$3"
    rm "$mount/bsdhop/sysroot.tgz"
    echo "unpacked the sysroot"
fi

#!/bin/sh
# Build the kernel modules for the graphics card and install them in FreeBSD.
# Run build-virtiofs.sh first, which downloads the kernel source. Then start the
# machine: bin/bsdhop start images/freebsd.raw
#
# FreeBSD has no driver for the 3D commands of virtio graphics cards yet. This
# script takes one that is still under review, pull request 517 of drm-kmod.
# FreeBSD itself compiles the modules.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
bsdhop=$root/bin/bsdhop
kernel=9c8d81a3524ffb032a8a87f4891f0c310270b784
source=$root/gpu-src/drm-kmod
commit=d2641c518bd38e8a7a665c74e08ba3daa2a5b45f

# Modules must match the kernel exactly; others can crash it.
if ! "$bsdhop" --system uname -v </dev/null | grep -q "$(echo $kernel | cut -c1-12)"; then
    echo "build-gpu-driver.sh: the running FreeBSD is not built from $kernel" >&2
    exit 1
fi
if [ "$(git -C "$root/freebsd-src" rev-parse HEAD 2>/dev/null)" != $kernel ]; then
    echo "build-gpu-driver.sh: there is no kernel source; run scripts/build-virtiofs.sh first" >&2
    exit 1
fi

if [ ! -d "$source/.git" ]; then
    git init -q "$source"
    git -C "$source" remote add origin https://github.com/freebsd/drm-kmod.git
fi
# The drivers for real graphics cards are large, and are not needed.
git -C "$source" sparse-checkout set --no-cone '/*' '!/amd/' '!/i915/' '!/radeon/' \
    '!/drivers/gpu/drm/amd/' '!/drivers/gpu/drm/i915/' '!/drivers/gpu/drm/radeon/'
if ! git -C "$source" cat-file -e "$commit" 2>/dev/null; then
    echo "downloading the driver"
    git -C "$source" fetch -q --depth 1 --filter=blob:none origin "$commit"
fi
git -C "$source" checkout -q --force "$commit"
git -C "$source" clean -fdq

echo "copying the source to FreeBSD"
"$bsdhop" --system sh -c 'rm -rf /var/tmp/bsdhop-src && mkdir -p /var/tmp/bsdhop-src' </dev/null
COPYFILE_DISABLE=1 tar --no-xattrs --exclude=sys/contrib/device-tree --exclude=sys/contrib/dev \
    --exclude=sys/contrib/openzfs --exclude=drm-kmod/.git -cf - \
    -C "$root/freebsd-src" sys -C "$root/gpu-src" drm-kmod |
    "$bsdhop" --system tar -C /var/tmp/bsdhop-src -xf -

echo "building the modules"
"$bsdhop" --system sh -s <"$root/guest/gpu/build.sh"

# A copy for scripts/package.sh and scripts/sync-image.sh.
mkdir -p "$root/modules"
"$bsdhop" --system tar -C /usr/local/lib/bsdhop -cf - . </dev/null | tar -C "$root/modules" -xf -

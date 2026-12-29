#!/bin/sh
# Copy the guest scripts and the built agent from this repository to a FreeBSD
# image, and fetch the sysroot if FreeBSD has exported it. The machine that uses
# the image must be shut down.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
image=${1:?usage: sync-image.sh <disk-image.raw>}
files=$(mktemp -d)
trap 'rm -rf "$files"' EXIT
"$root/scripts/collect-guest.sh" "$files"
"$root/scripts/prepare-image.sh" "$image" "$files" "$root/sysroot"

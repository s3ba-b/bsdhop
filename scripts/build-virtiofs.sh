#!/bin/sh
# Build the virtiofs kernel modules and install them in FreeBSD.
# Start the machine first: bin/bsdhop start images/freebsd.raw
#
# FreeBSD has no virtiofs driver yet. This script takes the kernel source of
# the installed snapshot, adds the driver that is still under review, and adds
# our fix (guest/virtiofs/bsdhop.patch). FreeBSD itself compiles the modules.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
bsdhop=$root/bin/bsdhop
source=$root/freebsd-src
commit=9c8d81a3524ffb032a8a87f4891f0c310270b784

# Modules must match the kernel exactly; others can crash it.
if ! "$bsdhop" --system uname -v </dev/null | grep -q "$(echo $commit | cut -c1-12)"; then
    echo "build-virtiofs.sh: the running FreeBSD is not built from $commit" >&2
    exit 1
fi

if [ ! -d "$source/.git" ]; then
    git init -q "$source"
    git -C "$source" remote add origin https://github.com/freebsd/freebsd-src.git
    git -C "$source" sparse-checkout set sys tests/sys/fs/fusefs
fi
if ! git -C "$source" cat-file -e "$commit" 2>/dev/null; then
    echo "downloading the kernel source (about 600 MB on disk)"
    git -C "$source" fetch -q --depth 1 --filter=blob:none origin "$commit"
fi
git -C "$source" checkout -q --force "$commit"
git -C "$source" clean -fdq

apply_review() { # review, version, SHA-256
    file=$source/.git/$1.$2.diff
    [ -f "$file" ] || curl -fsSL -o "$file" "https://reviews.freebsd.org/$1?id=$2&download=true"
    echo "$3  $file" | shasum -a 256 -c - >/dev/null
    # The list of all modules has changed since the review, and is not needed.
    git -C "$source" apply --whitespace=nowarn --exclude=sys/modules/Makefile "$file"
}
apply_review D46295 182276 051ccd9679f3af9a489e16bdb32a6d8452484bd200b30db8fed581ff1e77b2cf
apply_review D46296 182277 f75b7ba3855deae74d36c7073f68ba47a83f9788950e088a8140786922ff5068
apply_review D55047 182490 ea08c8b9bac2628d95e9f620f1311db925062139099f4bf4537059a805696390
git -C "$source" apply "$root/guest/virtiofs/bsdhop.patch"

echo "copying the source to FreeBSD"
"$bsdhop" --system sh -c 'rm -rf /var/tmp/bsdhop-src && mkdir -p /var/tmp/bsdhop-src' </dev/null
COPYFILE_DISABLE=1 tar -C "$source" --no-xattrs --exclude=sys/contrib/device-tree \
    --exclude=sys/contrib/dev --exclude=sys/contrib/openzfs -cf - sys |
    "$bsdhop" --system tar -C /var/tmp/bsdhop-src -xf -

echo "building the modules"
"$bsdhop" --system sh -s <"$root/guest/virtiofs/build.sh"

# A copy for scripts/package.sh and scripts/sync-image.sh.
mkdir -p "$root/modules"
"$bsdhop" --system tar -C /usr/local/lib/bsdhop -cf - . </dev/null | tar -C "$root/modules" -xf -

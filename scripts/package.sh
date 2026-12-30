#!/bin/sh
# Build the archive that install.sh downloads: dist/bsdhop-macos-arm64.tar.gz, and
# dist/bsdhop-gpu-driver-source.tar.gz, which has to be published with it.
# Needs sysroot/ (see docs/building.md) and modules/ (see build-virtiofs.sh and
# build-gpu-driver.sh).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
name=bsdhop-macos-arm64
package=$root/dist/bsdhop

[ -f "$root/modules/kernel" ] || {
    echo "package.sh: there are no modules; run scripts/build-virtiofs.sh first" >&2
    exit 1
}
[ -f "$root/modules/virtio_gpu_drm.ko" ] && [ -d "$root/gpu-src/drm-kmod" ] || {
    echo "package.sh: there is no graphics driver; run scripts/build-gpu-driver.sh first" >&2
    exit 1
}
"$root/scripts/build.sh"
"$root/scripts/build-gpu-library.sh"
"$root/scripts/build-agent.sh"

rm -rf "$root/dist"
mkdir -p "$package/bin" "$package/share/guest"
cp -X "$root/bin/bsdhop" "$root/bin/libbsdhop-gpu.dylib" "$package/bin/"
"$root/scripts/collect-guest.sh" "$package/share/guest"
rm "$package/share/guest/export-sysroot.sh"
cp -X "$root/scripts/prepare-image.sh" "$root/install.sh" "$package/share/"
cp -X "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.md" "$package/"

# The archive contains compiled code by other authors. Their licenses ask for
# the notices to go with it.
{
    echo "The kernel modules in share/guest/modules are compiled from these files of"
    echo "FreeBSD and of its reviews D46295, D46296 and D55047, changed for bsdhop:"
    cd "$root/freebsd-src"
    for file in sys/fs/fuse/*.[ch] sys/dev/virtio/fs/*.[ch]; do
        printf '\n=== %s\n' "$file"
        # The first comment that names a license or a copyright holder.
        awk '/^\/\*/ {text = ""; inside = 1}
            inside {text = text $0 "\n"}
            /\*\// && inside {inside = 0; if (text ~ /Copyright|SPDX/) {printf "%s", text; exit}}' "$file"
    done
} >"$package/MODULES_NOTICES.txt"
{
    echo "bsdhop-agent contains the standard library of Rust and the crate libc."
    libc=$(cargo metadata --format-version 1 --manifest-path "$root/agent/Cargo.toml" |
        sed -n 's/.*"manifest_path":"\([^"]*\/libc-[^"/]*\)\/Cargo.toml".*/\1/p')
    printf '\n=== libc\n'
    cat "$libc/LICENSE-MIT"
    printf '\n=== The Rust standard library, under the MIT license or the Apache License 2.0\n'
    cat "$(rustc --print sysroot)/share/doc/rust/licenses/MIT.txt"
    printf '\n'
    sed -e 's/<[^>]*>//g' -e '/^[[:space:]]*$/d' "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html"
} >"$package/AGENT_NOTICES.txt"

# Print the comment with the license of each file.
licenses() {
    for file; do
        text=$(awk '/^\/\/ SPDX/ {print}
            /^[[:space:]]*\/\*/ {text = ""; inside = 1}
            inside {text = text $0 "\n"}
            /\*\// && inside {inside = 0; if (text ~ /Copyright|SPDX|Permission/) {printf "%s", text; exit}}' "$file")
        [ -z "$text" ] || printf '\n=== %s\n%s\n' "$file" "$text"
    done
}
driver_files() { find dmabuf drivers include linuxkpi* virtio -name '*.[ch]' | LC_ALL=C sort; }
{
    echo "The kernel modules dmabuf, drm, linuxkpi_virtio and virtio_gpu_drm in"
    echo "share/guest/modules are compiled from the drm-kmod project of FreeBSD,"
    echo "pull request 517, commit $(git -C "$root/gpu-src/drm-kmod" rev-parse HEAD)."
    echo "Some of its files are under the GNU General Public License, version 2, which"
    echo "is at the end of this file. The complete source code and the script that"
    echo "builds the modules are in bsdhop-gpu-driver-source.tar.gz, next to this"
    echo "version at https://github.com/s3ba-b/bsdhop/releases."
    cd "$root/gpu-src/drm-kmod"
    licenses $(driver_files)
    printf '\n=== GNU General Public License, version 2\n'
    cat "$root/gpu/GPL-2.0.txt"
} >"$package/GPU_DRIVER_NOTICES.txt"
{
    echo "bin/libbsdhop-gpu.dylib contains virglrenderer 1.3.0, changed for bsdhop, and"
    echo "libepoxy 1.5.10."
    cd "$root/gpu-src"
    for name_of in virglrenderer-1.3.0 libepoxy-1.5.10; do
        printf '\n=== %s\n' "$name_of/COPYING"
        cat "$name_of/COPYING"
    done
    licenses $(find virglrenderer-1.3.0/src libepoxy-1.5.10/src -name '*.[ch]' | LC_ALL=C sort)
} >"$package/GPU_LIBRARY_NOTICES.txt"

# The source code of the driver, for the release.
source=$root/dist/bsdhop-gpu-driver-source
mkdir -p "$source"
cp -X "$root/guest/gpu/build.sh" "$root/scripts/build-gpu-driver.sh" "$root/gpu/GPL-2.0.txt" "$source/"
COPYFILE_DISABLE=1 tar --no-xattrs --exclude=.git -cf - -C "$root/gpu-src" drm-kmod | tar -xf - -C "$source"
cat >"$source/README.txt" <<EOF
The source code of the kernel modules dmabuf.ko, drm.ko, linuxkpi_virtio.ko and
virtio_gpu_drm.ko in bsdhop $("$root/bin/bsdhop" --version | awk '{print $2}'): drm-kmod, pull request 517,
commit $(git -C "$root/gpu-src/drm-kmod" rev-parse HEAD), unchanged. The drivers
for AMD, Intel and Radeon cards are left out, because the modules do not use them.

build.sh builds the modules in FreeBSD, with the kernel source of FreeBSD from
$(git -C "$root/freebsd-src" rev-parse HEAD). It expects both in
/var/tmp/bsdhop-src, in the directories drm-kmod and sys. build-gpu-driver.sh
does everything from macOS, in a copy of the repository
https://github.com/s3ba-b/bsdhop.
EOF

# The archive must not reveal who built it.
if grep -rlaF -e "$HOME" -e "$root" "$package" "$source"; then
    echo "package.sh: these files contain a path from this Mac" >&2
    exit 1
fi
cd "$root/dist"
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -czf $name.tar.gz bsdhop
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel \
    -czf bsdhop-gpu-driver-source.tar.gz bsdhop-gpu-driver-source
shasum -a 256 $name.tar.gz >$name.tar.gz.sha256
# `bsdhop update` compares this version with its own.
"$package/bin/bsdhop" --version | awk '{print $2}' >$name.version
ls -lh ./*.tar.gz

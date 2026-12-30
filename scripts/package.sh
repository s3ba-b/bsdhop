#!/bin/sh
# Build the archive that install.sh downloads: dist/bsdhop-macos-arm64.tar.gz.
# Needs sysroot/ (see README.md) and modules/ (see build-virtiofs.sh).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
name=bsdhop-macos-arm64
package=$root/dist/bsdhop

[ -f "$root/modules/kernel" ] || {
    echo "package.sh: there are no modules; run scripts/build-virtiofs.sh first" >&2
    exit 1
}
"$root/scripts/build.sh"
"$root/scripts/build-agent.sh"

rm -rf "$root/dist"
mkdir -p "$package/bin" "$package/share/guest"
cp -X "$root/bin/bsdhop" "$package/bin/"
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

# The archive must not reveal who built it.
if grep -rlaF -e "$HOME" -e "$root" "$package"; then
    echo "package.sh: these files contain a path from this Mac" >&2
    exit 1
fi
cd "$root/dist"
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -czf $name.tar.gz bsdhop
shasum -a 256 $name.tar.gz >$name.tar.gz.sha256
# `bsdhop update` compares this version with its own.
"$package/bin/bsdhop" --version | awk '{print $2}' >$name.version
ls -lh $name.tar.gz

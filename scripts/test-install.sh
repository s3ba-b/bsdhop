#!/bin/bash
# Test install.sh and `bsdhop setup` with local files instead of downloads, in a
# temporary directory. Run scripts/package.sh first. Needs 6 GB of free space.
# Usage: scripts/test-install.sh <FreeBSD-16.0...raw.xz> <base.txz>
root=$(cd "$(dirname "$0")/.." && pwd)
usage="usage: test-install.sh <FreeBSD-16.0...raw.xz> <base.txz>"
image=${1:?$usage}
base=${2:?$usage}
work=$(mktemp -d "$(cd "$(dirname "$image")" && pwd)/test-install.XXXXXX") || exit 1
downloads=$work/downloads
# The path of a socket has to be short.
home=$(mktemp -d)
export BSDHOP_HOME=$home BSDHOP_PREFIX=$work/prefix
export BSDHOP_RELEASE=file://$downloads BSDHOP_DOWNLOADS=file://$downloads/
b=$BSDHOP_PREFIX/bin/bsdhop
failed=0

check() { # name, expected, actual
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$2', got '$3'"
        failed=1
    fi
}
clean_up() {
    "$b" stop >/dev/null 2>&1
    rm -rf "$work" "$home"
}
trap clean_up EXIT
install() { sh <"$root/install.sh" >"$work/log" 2>&1; }

mkdir "$downloads"
cp "$root"/dist/bsdhop-macos-arm64.tar.gz* "$downloads/"
cp -c "$image" "$downloads/FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz"

echo damaged >>"$downloads/bsdhop-macos-arm64.tar.gz"
install
check "damaged program" "1 no" "$? $([ -e "$b" ] && echo yes || echo no)"
cp "$root/dist/bsdhop-macos-arm64.tar.gz" "$downloads/"

# Without base.txz, the setup stops in the middle, and can go on later.
install
check "interrupted setup" "1 yes" "$? $(grep -q 'run: bsdhop setup' "$work/log" && echo yes)"
"$b" stop
echo "not an archive" >"$downloads/base.txz"
"$b" setup >"$work/log" 2>&1
check "damaged system" "1 yes" "$? $(grep -q 'checksum of base.txz is wrong' "$work/log" && echo yes)"
"$b" setup >"$work/log" 2>&1
check "running machine" "1 yes" "$? $(grep -q 'bsdhop stop' "$work/log" && echo yes)"
"$b" stop
cp -c "$base" "$downloads/base.txz"
"$b" setup >"$work/log" 2>&1
check "setup goes on" 0 $?
check "first system" "freebsd (default)" "$("$b" list </dev/null | awk '{print $1, $NF}')"
check "command" freebsd "$("$b" hostname </dev/null)"
check "larger disk" yes "$([ "$("$b" --system df -m / </dev/null | awk 'NR == 2 {print $4}')" -gt 12000 ] && echo yes)"
check "no downloads are left" "" "$(ls "$home" | grep -E 'txz|xz|partial')"
"$b" sh -c 'echo kept >~/kept' </dev/null
"$b" --system sh -c 'echo old >/usr/local/libexec/bsdhop-system.old; echo "exit 9" >/usr/local/libexec/bsdhop-system' </dev/null
"$b" stop

install
check "update" 0 $?
lost=0
for _ in 1 2 3 4 5; do
    "$b" true </dev/null 2>/dev/null || lost=$((lost + 1))
    sleep 0.5
done
check "commands right after the update" "0 lost" "$lost lost"
check "the files stay, and the scripts are new" kept "$("$b" sh -c "cat ~/kept" </dev/null)"
"$b" stop
mkdir "$work/share"
"$b" start --share "$work/share" >/dev/null 2>&1
"$b" sh -c 'echo shared >/mnt/mac/file' </dev/null
check "shared directory" shared "$(cat "$work/share/file" 2>/dev/null)"
"$b" stop

mv "$home/freebsd.raw" "$home/moved.raw"
"$b" setup >"$work/log" 2>&1
check "image on a missing drive" "1 yes" "$? $(grep -q 'connect its drive' "$work/log" && echo yes)"
[ $failed = 0 ] || cat "$work/log"
exit $failed

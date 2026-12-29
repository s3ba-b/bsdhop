#!/bin/bash
# Test the options of the machine on a temporary copy of the image, with settings
# of its own. The image must not be in use, but another machine may run.
# Usage: scripts/test-machine.sh images/freebsd.raw
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
image=${1:?usage: test-machine.sh <disk-image.raw>}
lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
work=$(mktemp -d "$(dirname "$image")/test-machine.XXXXXX") || exit 1
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
copy=$work/copy.raw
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
    rm -rf "$work" "$BSDHOP_HOME"
}
trap clean_up EXIT
# A copy on APFS takes no time and no space.
cp -c "$image" "$copy" || exit 1

for option in "--cpus 0" "--cpus 1000" "--cpus x" "--memory 4" "--memory 1M" "--memory 9999G"; do
    # shellcheck disable=SC2086
    "$b" start $option "$copy" >/dev/null 2>&1
    check "wrong value: $option" 2 $?
done
"$b" start --cpus 3 --memory 1536M "$copy" 2>/dev/null
check "processors" 3 "$("$b" --system sysctl -n hw.ncpu </dev/null)"
memory=$("$b" --system sysctl -n hw.physmem </dev/null)
check "memory" yes "$([ "$memory" -gt 1400000000 ] && [ "$memory" -le 1610612736 ] && echo yes)"
check "status" "3 1536M" "$("$b" status | awk '/^(cpus|memory):/ {print $2}' | xargs)"
"$b" stop
check "the same after an automatic start" 3 "$("$b" --system sysctl -n hw.ncpu </dev/null 2>/dev/null)"

"$b" grow 8G 2>/dev/null
check "a running machine cannot be changed" 1 $?
"$b" --system sh -c 'dd if=/dev/random of=/root/data bs=1m count=100 2>/dev/null; sync' </dev/null
sum=$("$b" --system sha256 -q /root/data </dev/null)
"$b" --system sh -c 'cat >/usr/local/libexec/bsdhop-system' <"$(dirname "$b")/../guest/bsdhop-system.sh"
"$b" stop
size=$(stat -f %z "$copy")
"$b" grow 1G 2>/dev/null
check "the disk does not become smaller" "1 $size" "$? $(stat -f %z "$copy")"
new=$((size / 1073741824 + 3))
"$b" grow ${new}G </dev/null >/dev/null 2>&1
check "a larger disk" "0 $((new << 30))" "$? $(stat -f %z "$copy")"
space=$("$b" --system df -m / </dev/null | awk 'NR == 2 {print $2}')
check "FreeBSD uses the new space" yes "$([ "$space" -gt $(((new - 2) * 1000)) ] && echo yes)"
check "the files stay" "$sum" "$("$b" --system sha256 -q /root/data </dev/null)"
"$b" stop
"$b" grow ${new}G </dev/null >/dev/null 2>&1
check "the same size again" 0 $?
check "no backup is left" "" "$(ls "$work" | grep before-grow)"
# fsck reads a snapshot, because the file system is in use.
"$b" --system sh -c 'mkdir -p /.snap && mksnap_ffs /.snap/test && fsck_ffs -n /.snap/test; echo "exit $?"
    rm -f /.snap/test' </dev/null >"$work/fsck" 2>&1
# growfs leaves the counters of free space off by a few, see stage 12 in the plan.
grep -v 'SUMMARY BLK COUNT(S) WRONG IN SUPERBLK' "$work/fsck" >"$work/errors"
check "the file system has no errors" "Phase 5 exit 0 0" \
    "$(grep -o 'Phase 5' "$work/fsck") $(tail -1 "$work/fsck") $(grep -cE 'INCORRECT|BAD|UNREF|CORRUPT|WRONG' "$work/errors")"
"$b" stop
exit $failed

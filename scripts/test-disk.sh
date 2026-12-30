#!/bin/bash
# Test `bsdhop disk` on temporary copies of the image, with settings of their own.
# The image must not be in use, but another machine may run. The parts run at the
# same time, with 1 GB of memory each. Takes about a minute.
# Usage: scripts/test-disk.sh images/freebsd.raw <system> [<part>]
# The system has to work as root, see "Testing" in docs/building.md.
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
usage="usage: test-disk.sh <disk-image.raw> <system>"
image=${1:?$usage}
system=${2:?$usage}
part=${3-}
if [ -z "$part" ]; then
    lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
    parts=()
    for part in use refuse; do
        bash "$0" "$image" "$system" $part &
        parts+=($!)
    done
    failed=0
    for process in "${parts[@]}"; do wait "$process" || failed=1; done
    exit $failed
fi
work=$(mktemp -d "$(dirname "$image")/test-disk.XXXXXX") || exit 1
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
in_bsd() { "$b" --system "$@" </dev/null 2>/dev/null; }
in_system() { "$b" -d "$system" "$@" </dev/null 2>/dev/null; }
mounted() { in_bsd mount -p | awk '{print $2}' | grep -cx "$1"; }
cp -c "$image" "$copy" || exit 1
"$b" start --memory 1G "$copy" 2>/dev/null

case $part in
use)
    "$b" stop
    mkdir "$work/my files"
    "$b" disk create "$work/my files/data.raw" 5G >"$work/log" 2>&1 </dev/null
    check "create" "0 yes" "$? $(grep -q '/mnt/disks/data' "$work/log" && echo yes)"
    check "no warning, and status shows the new disk" "0 1" \
        "$(grep -c warning "$work/log") $("$b" status | grep -c '^attached:.*is /mnt/disks/data')"
    check "the file takes little space" yes "$([ "$(du -m "$work/my files/data.raw" | cut -f1)" -lt 200 ] && echo yes)"
    check "size in FreeBSD" yes "$([ "$(in_bsd df -m /mnt/disks/data | awk 'NR == 2 {print $2}')" -gt 4500 ] && echo yes)"
    check "its owner is the user of macOS" "$(id -u)" "$(in_bsd stat -f %u /mnt/disks/data)"
    in_system sh -c 'echo hello >/mnt/disks/data/file'
    check "a system can use it" hello "$(in_bsd cat /mnt/disks/data/file)"
    "$b" stop
    "$b" disk create "$work/more.img" 1G >/dev/null 2>&1 </dev/null
    check "two disks" "0 1 1" "$? $(mounted /mnt/disks/data) $(mounted /mnt/disks/more)"
    check "list" "data more" "$("$b" disk | sed 's,.*/mnt/disks/\([a-z]*\) .*,\1,' | xargs)"
    check "status" 2 "$("$b" status | grep -c '^attached:')"
    "$b" stop
    "$b" start --cpus 3 "$copy" 2>/dev/null
    check "disks stay with other options" "3 hello" "$(in_bsd sysctl -n hw.ncpu) $(in_system cat /mnt/disks/data/file)"
    "$b" stop
    "$b" disk remove more >/dev/null
    check "remove keeps the file" "0 yes 1" "$? $([ -f "$work/more.img" ] && echo yes) $("$b" disk | wc -l | xargs)"
    "$b" disk remove data >/dev/null
    check "without disks" "0 0" "$(mounted /mnt/disks/data) $("$b" status | grep -c '^attached:')"
    "$b" stop
    "$b" disk add "$work/my files/data.raw" >/dev/null 2>&1 </dev/null
    check "add it again" "0 hello" "$? $(in_system cat /mnt/disks/data/file)"
    "$b" stop
    # Like a power failure in the middle of writing. FreeBSD has to repair the disk.
    in_bsd sh -c 'cp -R /usr/share/man /mnt/disks/data/; sync'
    kill -KILL "$("$b" status | awk '/^process:/ {print $2}')"
    sleep 2
    in_bsd true
    check "the disk was repaired" yes "$(in_bsd dmesg | grep -q 'not properly dismounted' && echo yes)"
    check "after a power failure" "hello 1" "$(in_system cat /mnt/disks/data/file) $(mounted /mnt/disks/data)" ;;
refuse)
    "$b" disk create "$work/data.raw" 1G >/dev/null 2>&1
    check "a running machine" "1 no" "$? $([ -e "$work/data.raw" ] && echo yes || echo no)"
    "$b" stop
    for name in Data.raw a.b.raw 'a b.raw' averyveryverylongname1.raw; do
        "$b" disk create "$work/$name" 1G >/dev/null 2>&1
        check "wrong name: $name" "1 no" "$? $([ -e "$work/$name" ] && echo yes || echo no)"
    done
    for size in 5 1M x; do
        "$b" disk create "$work/data.raw" $size >/dev/null 2>&1
        check "wrong size: $size" 1 $?
    done
    echo mine >"$work/mine.raw"
    "$b" disk create "$work/mine.raw" 1G >/dev/null 2>&1
    check "create does not replace a file" "1 mine" "$? $(cat "$work/mine.raw")"
    "$b" disk add "$work/mine.raw" >/dev/null 2>&1
    check "a file that is not a disk" 1 $?
    "$b" disk add "$work/missing.raw" >/dev/null 2>&1
    check "a missing file" 1 $?
    "$b" disk add "$copy" >/dev/null 2>&1
    check "the disk of the machine" 1 $?
    check "nothing was added" "no additional disks" "$("$b" disk | cut -d';' -f1)"

    # Something that FreeBSD does not know must stay as it is.
    head -c 8388608 /dev/urandom >"$work/foreign.raw"
    sum=$(shasum "$work/foreign.raw")
    "$b" disk add "$work/foreign.raw" >"$work/log" 2>&1 </dev/null
    check "a disk with something else" "1 yes" "$? $(grep -q 'no UFS' "$work/log" && echo yes)"
    in_bsd /usr/local/libexec/bsdhop-system create-disk foreign 501
    check "it is never formatted" "1 $sum" "$? $(shasum "$work/foreign.raw")"
    check "the systems work" "$system" "$(in_system hostname)"
    "$b" stop
    check "a command warns about a disk that is not mounted" "ok yes" \
        "$("$b" --system echo ok 2>"$work/log" </dev/null) $(grep -q 'warning: the disk foreign' "$work/log" && echo yes)"
    check "status shows it" 1 "$("$b" status | grep -c 'is not mounted')"
    "$b" stop
    mv "$work/foreign.raw" "$work/away"
    "$b" start 2>"$work/log"
    check "a missing disk stops the start" "1 yes" "$? $(grep -q 'disk remove foreign' "$work/log" && echo yes)"
    "$b" disk remove foreign >/dev/null
    check "after removing it, the machine starts" "0 ok" "$? $(in_bsd echo ok)" ;;
esac
exit $failed

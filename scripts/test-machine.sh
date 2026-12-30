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
# The network address and the IP address, as soon as there is one.
addresses() {
    "$b" --system sh -c 'i=0; until ifconfig vtnet0 | grep -q "inet " || [ $i -gt 60 ]; do sleep 1; i=$((i + 1)); done
        ifconfig vtnet0 | awk "/ether|inet / {print \$2}"' </dev/null 2>/dev/null | xargs
}
addresses=$(addresses)
"$b" stop
check "the same after an automatic start" 3 "$("$b" --system sysctl -n hw.ncpu </dev/null 2>/dev/null)"
check "the machine keeps its addresses" "2 $addresses" "$(echo "$addresses" | wc -w | xargs) $(addresses)"

"$b" stop

# Several shared directories.
mkdir -p "$work/one/inner" "$work/two ż" "$work/other/one"
echo first >"$work/one/file"
"$b" start --share "$work/one" --share "$work/other/one" "$copy" >/dev/null 2>&1
check "two directories with the same name" 1 $?
"$b" start --share "$work/one" --share "$work/missing" "$copy" >/dev/null 2>&1
check "missing directory" 1 $?
"$b" start --share "$work/one" --share "$work/two ż" "$copy" 2>/dev/null
in_bsd() { "$b" --system sh -c "cd /mnt/mac && $1" </dev/null 2>/dev/null; }
check "several directories" "one two ż" "$(in_bsd ls | xargs)"
check "reading" first "$(in_bsd 'cat one/file')"
in_bsd 'echo second >"two ż/new"'
check "writing" second "$(cat "$work/two ż/new")"
in_bsd 'mv one/file "two ż/moved"'
check "typed name with a Polish letter" second "$(in_bsd 'cat "/mnt/mac/two ż/new"')"
check "moving between directories" "first gone" "$(cat "$work/two ż/moved") $(cat "$work/one/file" 2>/dev/null || echo gone)"
in_bsd 'echo x >top'
check "nothing can be written beside them" 0 "$(in_bsd 'ls top' | wc -l | xargs)"
check "status shows the places" 2 "$("$b" status | grep -cE '^share: .* is /mnt/mac/(one|two ż) in FreeBSD$')"
"$b" stop
"$b" start 2>/dev/null
check "the same directories after a plain start" "one two ż" "$(in_bsd ls | xargs)"
"$b" stop
"$b" start --share "$work/one" "$copy" 2>/dev/null
check "one directory is /mnt/mac itself" inner "$(in_bsd ls | xargs)"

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
"$b" snapshot create running 2>/dev/null
check "no snapshot of a running machine" 1 $?
"$b" --system sh -c 'echo before >/root/state' </dev/null
"$b" stop
"$b" snapshot create first >/dev/null
check "snapshot" "0 first" "$? $("$b" snapshot list | awk '{print $1}')"
"$b" snapshot create first 2>/dev/null
check "a snapshot is not replaced" 1 $?
"$b" snapshot create ../first 2>/dev/null
check "wrong name of a snapshot" 1 $?
"$b" --system sh -c 'echo after >/root/state' </dev/null 2>/dev/null
"$b" snapshot restore --yes first 2>/dev/null
check "a running machine is not replaced" "1 after" "$? $("$b" --system cat /root/state </dev/null)"
"$b" stop
"$b" snapshot create second >/dev/null
"$b" snapshot restore first </dev/null 2>/dev/null
check "restoring asks first" 1 $?
"$b" snapshot restore --yes missing 2>/dev/null
check "unknown snapshot" 1 $?
"$b" snapshot restore --yes first >/dev/null
check "going back" "0 before" "$? $("$b" --system cat /root/state </dev/null 2>/dev/null)"
"$b" stop
"$b" snapshot restore --yes second >/dev/null
check "going forward again" after "$("$b" --system cat /root/state </dev/null 2>/dev/null)"
"$b" stop
"$b" snapshot remove --yes first >/dev/null
check "removing a snapshot" second "$("$b" snapshot list | awk '{print $1}')"
"$b" snapshot remove --yes second >/dev/null
check "no files are left" "" "$(ls "$work" | grep -E 'snapshots|restored')"
exit $failed

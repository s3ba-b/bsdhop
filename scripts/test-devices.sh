#!/bin/bash
# Test which devices a system sees, above all right after FreeBSD has started.
# Uses a temporary copy of the image, with settings of its own. The image must
# not be in use, but another machine may run.
# Usage: scripts/test-devices.sh images/freebsd.raw
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
image=${1:?usage: test-devices.sh <disk-image.raw>}
lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
work=$(mktemp -d "$(dirname "$image")/test-devices.XXXXXX") || exit 1
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
expected="fd null random stderr stdin stdout urandom zero"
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
machine() { "$b" --system sh -c "$1" </dev/null 2>/dev/null; }
devices() { "$b" -d "$1" -u root ls /dev </dev/null 2>/dev/null | xargs; }
# A copy on APFS takes no time and no space.
cp -c "$image" "$work/copy.raw" || exit 1

"$b" start "$work/copy.raw" 2>/dev/null
"$b" --system sh -c 'cat >/usr/local/libexec/bsdhop-system' <"$(dirname "$b")/../guest/bsdhop-system.sh"
# Two small systems from the files of the machine itself.
machine 'd=$(mktemp -d); mkdir -p $d/dev $d/tmp $d/var/run $d/var/log $d/var/tmp
    tar -cf - -C / bin sbin lib libexec etc root usr/bin/id usr/bin/su usr/bin/xargs usr/sbin \
        usr/lib/pam* usr/lib/lib*.so.* usr/include/sys/param.h -C $d dev tmp var; rm -r $d' >"$work/small.tar"
"$b" import test-a "$work/small.tar" >/dev/null 2>&1
"$b" clone test-a test-b </dev/null >/dev/null 2>&1
check "two systems" 2 "$("$b" list </dev/null | grep -c '^test-[ab] ')"

# The first command starts the machine and the system. FreeBSD loads its own
# rules for devices later than that.
for i in 1 2; do
    "$b" stop
    check "the first command after start $i" "$expected" "$(devices test-a)"
done
machine 'i=0; until devfs rule -s 4 show 2>/dev/null | grep -q . || [ $i -gt 60 ]; do sleep 1; i=$((i + 1)); done'
check "the same after FreeBSD has started completely" "$expected" "$(devices test-a)"
check "a system started later" "$expected" "$(devices test-b)"
"$b" -d test-a -u root sh -c ': </dev/vtbd0' </dev/null 2>/dev/null
check "no access to the disk of the machine" 2 $?

# FreeBSD deletes its rules for a moment when it loads them.
"$b" --system sh -c 'while :; do service devfs onestart; done' </dev/null >/dev/null 2>&1 &
loading=$!
wrong=0
for i in 1 2 3 4; do
    "$b" stop test-a </dev/null
    [ "$(devices test-a)" = "$expected" ] || wrong=$((wrong + 1))
done
kill $loading
wait $loading 2>/dev/null
check "starts while FreeBSD loads its rules" "0 wrong" "$wrong wrong"

# Two systems at once, as the first ones after a start.
"$b" stop
"$b" start 2>/dev/null
devices test-a >"$work/a" &
devices test-b >"$work/b" &
wait %2 %3 2>/dev/null || wait
check "two first systems at once" "$expected, $expected" "$(cat "$work/a"), $(cat "$work/b")"

# Without the rules, a system must not start.
"$b" stop
"$b" start 2>/dev/null
machine 'mv /sbin/devfs /sbin/devfs.off'
"$b" -d test-a true </dev/null 2>"$work/error"
check "no start without the rules" "failed, no system" \
    "$([ $? -ne 0 ] && echo failed), $(machine 'jls name | grep -q test-a && echo runs || echo no system')"
check "the message" 1 "$(grep -c 'cannot limit the devices of test-a' "$work/error")"
machine 'mv /sbin/devfs.off /sbin/devfs'
check "it starts when the rules work again" "$expected" "$(devices test-a)"
exit $failed

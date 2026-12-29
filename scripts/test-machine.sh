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
"$b" stop
exit $failed

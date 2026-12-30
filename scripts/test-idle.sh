#!/bin/bash
# Test `bsdhop start --stop-after` on temporary copies of the image, with settings
# of their own. The image must not be in use, but another machine may run. The parts
# run at the same time, with 512 MB of memory each, because each has to wait: the
# shortest time is one minute. Takes about 3 minutes.
# Usage: scripts/test-idle.sh images/freebsd.raw [<part>]
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
image=${1:?usage: test-idle.sh <disk-image.raw>}
part=${2-}
if [ -z "$part" ]; then
    lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
    parts=()
    for part in options command connection restart; do
        bash "$0" "$image" $part &
        parts+=($!)
    done
    failed=0
    for process in "${parts[@]}"; do wait "$process" || failed=1; done
    exit $failed
fi
work=$(mktemp -d "$(dirname "$image")/test-idle.XXXXXX") || exit 1
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
copy=$work/copy.raw
port=18090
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
state() { "$b" status | sed -n 's/^state: *//p'; }
wait_for() { # state, seconds
    for _ in $(seq "$2"); do
        [ "$(state)" = "$1" ] && { echo yes; return; }
        sleep 1
    done
}
cp -c "$image" "$copy" || exit 1

start() { "$b" start --memory 512M "$@" "$copy" 2>/dev/null; }
limit() { "$b" status | sed -n 's/^stops: *//p'; }

case $part in
options)
    for time in 30 0m 30s x 1000h m; do
        "$b" start --stop-after $time "$copy" >/dev/null 2>&1
        check "wrong time: $time" 2 $?
    done
    start
    check "off without the option" "" "$(limit)"
    sleep 80
    check "without the option, an unused machine runs" "ready for commands" "$(state)"
    "$b" stop
    start --stop-after 1m
    "$b" --system sleep 100 </dev/null 2>/dev/null &
    sleep 1
    "$b" stop
    check "bsdhop stop does not wait" stopped "$(state)"
    wait ;;
command)
    start --stop-after 1m
    "$b" --system sleep 80 </dev/null
    check "a long command keeps the machine" "0 ready for commands" "$? $(state)"
    sleep 40
    "$b" --system true </dev/null
    sleep 40
    check "each command starts the time again" "ready for commands" "$(state)" ;;
connection)
    # The program that looks for servers is not a use.
    start --stop-after 1m --forward $port:$port --forward auto
    # In the background of FreeBSD, so that only the connection counts.
    "$b" --system daemon -f nc -l 127.0.0.1 $port </dev/null
    "$b" --system sh -c "while ! sockstat -4lq -p $port | grep -q nc; do sleep 0.2; done" </dev/null
    sleep 80 | nc 127.0.0.1 $port
    check "an open connection keeps the machine" "ready for commands" "$(state)"
    check "after the connection, the machine stops" yes "$(wait_for stopped 120)" ;;
restart)
    start --stop-after 1m
    check "status" "after 1m without use" "$(limit)"
    # Asking about the state is not a use.
    check "an unused machine stops" yes "$(wait_for "shutting down" 80)"
    check "a command during the shutdown waits and starts it again" "0 hello" \
        "$(out=$(echo hello | "$b" --system cat 2>"$work/log"); echo "$? $out")"
    check "it says why" yes "$(grep -q 'was not used' "$work/log" && echo yes)"
    check "the time stays after an automatic start" "after 1m without use" "$(limit)"
    check "it stops again" yes "$(wait_for stopped 120)"
    check "status of a stopped machine" "after 1m without use" "$(limit)"
    check "a command starts it" hello "$("$b" --system echo hello </dev/null 2>/dev/null)" ;;
esac
exit $failed

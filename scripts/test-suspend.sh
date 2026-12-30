#!/bin/bash
# Test `bsdhop suspend` on temporary copies of the image, with settings of their
# own. The image must not be in use, but another machine may run. The screen has to
# stay unlocked. The parts run at
# the same time, with 1 GB of memory each. Takes about a minute.
# Usage: scripts/test-suspend.sh images/freebsd.raw <system> [<part>]
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
if ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q true; then
    echo "unlock the screen first: macOS does not open the saved memory while it is locked"
    exit 1
fi
usage="usage: test-suspend.sh <disk-image.raw> <system>"
image=${1:?$usage}
system=${2:?$usage}
part=${3-}
if [ -z "$part" ]; then
    lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
    parts=()
    for part in programs refuse; do
        bash "$0" "$image" "$system" $part &
        parts+=($!)
    done
    failed=0
    for process in "${parts[@]}"; do wait "$process" || failed=1; done
    exit $failed
fi
work=$(mktemp -d "$(dirname "$image")/test-suspend.XXXXXX") || exit 1
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
copy=$work/copy.raw
port=18095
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
in_bsd() { "$b" --system "$@" </dev/null 2>/dev/null; }
in_system() { "$b" -d "$system" -u root "$@" </dev/null 2>/dev/null; }
files() { ls "$work" | grep -c suspended; }
start() { "$b" start --memory 1G "$@" "$copy" 2>/dev/null; }
# A program that runs until FreeBSD starts again.
mark() { in_bsd daemon -f sleep 5000; }
marked() { in_bsd pgrep -qf '^sleep 5000$' && echo same || echo new; }
cp -c "$image" "$copy" || exit 1

case $part in
programs)
    mkdir "$work/share"
    echo first >"$work/share/file"
    head -c 20000000 /dev/urandom >"$work/data"
    sum=$(shasum -a 256 <"$work/data" | cut -d' ' -f1)
    start --share "$work/share" --forward $port:$port --forward auto
    in_system true
    # A server in the system, and a program that uses the shared directory.
    in_system daemon -f sh -c "while :; do echo alive | nc -N -l 127.0.0.1 $port; done"
    in_bsd daemon -f sh -c 'exec 5</mnt/mac/file; cd /mnt/mac; while :; do sleep 1; date +%s >/tmp/tick; done'
    server=$(in_bsd pgrep -f 'while.*alive')
    "$b" --system sleep 1000 </dev/null 2>"$work/log" &
    client=$!
    sleep 2
    "$b" suspend 2>/dev/null
    check "suspend" "0 suspended 2" "$? $(state) $(files)"
    wait $client
    check "an open command ends with an explanation" "255 yes" \
        "$? $(grep -q 'was suspended' "$work/log" && echo yes)"
    sleep 5
    out=$("$b" -d "$system" -u root cat /mnt/mac/file 2>"$work/log" </dev/null)
    check "the next command resumes it, with the shared directory" "0 first yes" \
        "$? $out $(grep -q resuming "$work/log" && echo yes)"
    check "the saved memory is deleted" 0 "$(files)"
    check "the program in the system still runs" "$server" "$(in_bsd pgrep -f 'while.*alive')"
    check "the server still answers" alive "$(nc 127.0.0.1 $port </dev/null)"
    difference=$(($(in_bsd date +%s) - $(date +%s)))
    check "the clock is right" yes "$([ ${difference#-} -le 2 ] && echo yes || echo $difference)"
    sleep 2
    check "a program that used the shared directory did not stop FreeBSD" yes \
        "$([ $(($(date +%s) - $(in_bsd cat /tmp/tick))) -le 4 ] && echo yes)"
    in_system sh -c 'echo second >/mnt/mac/new'
    check "writing to the shared directory" second "$(cat "$work/share/new")"
    check "20 MB there and back" "$sum" \
        "$("$b" --system cat <"$work/data" | shasum -a 256 | cut -d' ' -f1)"
    # The kernel prints on its consoles; see test-commands.sh.
    in_bsd sh -c 'i=0; while [ $i -lt 60 ]; do kldload /boot/kernel/virtio.ko; sleep 0.02; i=$((i+1)); done' &
    check "kernel messages stay out of the data" "$sum" \
        "$("$b" --system cat <"$work/data" | shasum -a 256 | cut -d' ' -f1)"
    wait
    check "the settings stay" "1G $port auto" \
        "$("$b" status | awk '/^memory:/ {print $2}') $("$b" forward | grep -o "to port $port" | awk '{print $3}') $("$b" forward | grep -q 'by themselves' && echo auto)"
    # FreeBSD may still wait for its address, as after a normal start.
    in_bsd sh -c 'i=0; until fetch -T 3 -qo /dev/null https://www.freebsd.org; do
        i=$((i + 1)); [ $i -lt 60 ] || exit 1; sleep 1; done'
    check "the network works" 0 $?
    "$b" suspend 2>/dev/null
    check "suspend again" "0 suspended" "$? $(state)"
    "$b" stop 2>/dev/null
    check "stop shuts a suspended machine down" "0 stopped 0" "$? $(state) $(files)"
    in_bsd true
    check "the disk is clean" 0 "$(in_bsd dmesg | grep -c 'was not properly dismounted')" ;;
refuse)
    "$b" suspend 2>/dev/null
    check "no machine" 1 $?
    start
    mark
    in_bsd sh -c 'echo data >/root/data'
    # A directory in place of the file makes the saving fail.
    mkdir "$copy.suspended.partial" "$copy.suspended.partial/x"
    "$b" suspend 2>"$work/log"
    check "without room for the file, the machine goes on" "1 ready for commands same" "$? $(state) $(marked)"
    rmdir "$copy.suspended.partial/x" "$copy.suspended.partial"
    "$b" suspend 2>/dev/null
    check "then it works" "0 suspended" "$? $(state)"
    size=$(stat -f %z "$copy")
    "$b" grow 30G 2>/dev/null
    check "grow" "1 $size" "$? $(stat -f %z "$copy")"
    "$b" snapshot create one >/dev/null 2>&1
    check "snapshot" 1 $?
    "$b" disk create "$work/data.raw" 1G >/dev/null 2>&1
    check "disk" "1 no" "$? $([ -e "$work/data.raw" ] && echo yes || echo no)"
    "$b" --ping "$copy" >/dev/null 2>&1
    check "ping" 1 $?
    start --cpus 3
    check "other options" "1 suspended" "$? $(state)"
    "$b" start 2>/dev/null
    check "start resumes" "0 same" "$? $(marked)"
    "$b" suspend 2>/dev/null
    # Somebody else has used the disk.
    touch "$copy"
    check "a changed disk starts FreeBSD again" "data new 0" \
        "$(in_bsd cat /root/data) $(marked) $(files)"
    "$b" suspend 2>/dev/null
    printf wrong >"$copy.suspended"
    check "so does a damaged file" "data 0" "$(in_bsd cat /root/data) $(files)" ;;
esac
exit $failed

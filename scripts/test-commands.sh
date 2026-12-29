#!/bin/bash
# Test running commands in FreeBSD. Start the machine first:
# bin/bsdhop start images/freebsd.raw
root=$(cd "$(dirname "$0")/.." && pwd)
b=$root/bin/bsdhop
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

check() { # name, expected, actual
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$2', got '$3'"
        failed=1
    fi
}

"$b" --system true </dev/null || { echo "the machine is not ready"; exit 1; }

check "system" FreeBSD "$("$b" --system uname -s </dev/null)"
check "ls /" yes "$("$b" --system ls / </dev/null | grep -qx rescue && echo yes)"

"$b" --system sh -c 'echo out; echo err >&2; exit 3' </dev/null >"$work/out" 2>"$work/err"
check "exit code" 3 $?
check "standard output" out "$(cat "$work/out")"
check "error output" err "$(cat "$work/err")"

"$b" --system no-such-program </dev/null 2>/dev/null
check "missing program" 127 $?
"$b" --system /etc/passwd </dev/null 2>/dev/null
check "file that is not a program" 126 $?
check "arguments are not split" "3:a b::ż*" \
    "$("$b" --system sh -c 'echo "$#:$1:$2:$3"' sh 'a b' '' 'ż*' </dev/null)"

# These bytes restart, crash or stop FreeBSD if the kernel looks for them.
check "kernel debugger shortcuts" 9 \
    "$(printf '\r~\022\r~\020\r~\002' | "$b" --system wc -c | tr -d ' ')"
sleep 1

head -c 20000000 /dev/urandom >"$work/data"
sum=$(shasum -a 256 <"$work/data" | cut -d' ' -f1)
check "20 MB of input" "$sum" "$("$b" --system sha256 -q <"$work/data")"
check "20 MB there and back" "$sum" "$("$b" --system cat <"$work/data" | shasum -a 256 | cut -d' ' -f1)"
# The kernel refuses to load a driver it already has, and reports it on its consoles.
"$b" --system sh -c 'i=0; while [ $i -lt 100 ]; do
    kldload /boot/kernel/virtio.ko; sleep 0.02; i=$((i+1)); done' </dev/null 2>/dev/null &
messages=$!
sleep 0.5
check "kernel messages stay out of the data" "$sum" \
    "$("$b" --system cat <"$work/data" | shasum -a 256 | cut -d' ' -f1)"
wait $messages
check "command that ignores its input" 0 "$("$b" --system true <"$work/data"; echo $?)"

for i in 1 2 3 4 5 6 7 8; do
    "$b" --system sh -c "sleep 1; seq $i 20000 | tail -1; echo $i" </dev/null >"$work/many.$i" &
done
wait
check "8 commands at once" "20000 1 20000 2 20000 3 20000 4 20000 5 20000 6 20000 7 20000 8" \
    "$(cat "$work"/many.* | xargs)"

"$b" --system yes 2>/dev/null </dev/null | { sleep 1; "$b" --system echo free </dev/null >"$work/free"; head -1 >/dev/null; }
check "paused output does not block others" free "$(cat "$work/free")"
sleep 1
check "closed pipe ends the command" "" "$("$b" --system pgrep -x yes </dev/null)"

"$b" --system sleep 100 </dev/null &
client=$!
sleep 1
kill -INT $client
wait $client
check "interrupt" 130 $?
check "interrupted command is gone" "" "$("$b" --system pgrep -f '^sleep 100$' </dev/null)"

"$b" --system sleep 100 </dev/null 2>/dev/null &
client=$!
sleep 1
kill -KILL $client
wait $client 2>/dev/null
sleep 1
check "killed client ends the command" "" "$("$b" --system pgrep -f '^sleep 100$' </dev/null)"

exit $failed

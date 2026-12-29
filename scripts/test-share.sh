#!/bin/bash
# Test the directory shared with FreeBSD. Start the machine first:
# bin/bsdhop start --share <directory> images/freebsd.raw
# The tests work in a new subdirectory and remove it at the end.
root=$(cd "$(dirname "$0")/.." && pwd)
b=$root/bin/bsdhop
share=${1:?usage: test-share.sh <shared directory>}
mac=$(mktemp -d "$share/bsdhop-test.XXXXXX") || exit 1
trap 'rm -rf "$mac"' EXIT
# The place depends on how many directories are shared.
place=$("$b" status | sed -n "s|^share: *$(cd "$share" && pwd) is \\(.*\\) in FreeBSD\$|\\1|p")
bsd=${place:-/mnt/mac}/$(basename "$mac")
failed=0

check() { # name, expected, actual
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$2', got '$3'"
        failed=1
    fi
}
sum() { shasum -a 256 "$1" | cut -d' ' -f1; }
run() { "$b" --system sh -c "cd '$bsd' && $1" </dev/null; }

"$b" --system test -d "$bsd" </dev/null || { echo "$share is not mounted in FreeBSD"; exit 1; }

echo "from macOS" >"$mac/a"
check "FreeBSD reads" "from macOS" "$(run 'cat a')"
run 'echo "from FreeBSD" >b'
check "FreeBSD writes" "from FreeBSD" "$(cat "$mac/b")"
check "files belong to the macOS user" "$(id -un)" "$(stat -f %Su "$mac/b")"

echo "changed" >"$mac/a"
check "change on macOS" changed "$(run 'cat a')"
rm "$mac/a"
sleep 1
check "deletion on macOS" gone "$(run 'test -e a || echo gone')"

run 'for i in $(seq 500); do echo "line $i" >>log; done'
check "500 appends" "$(seq 500 | sed 's/^/line /' | shasum -a 256 | cut -d' ' -f1)" "$(sum "$mac/log")"
echo "last" >>"$mac/log"
sleep 2
check "append on macOS" "501 last" "$(run 'echo $(wc -l <log) $(tail -1 log)')"

run 'echo 123456789 >c; truncate -s 5 c; mv c "zażółć gęślą"; ln -s "zażółć gęślą" link; chmod 640 link'
check "truncate, rename, Polish letters" 12345 "$(cat "$mac/zażółć gęślą")"
check "symbolic link" 12345 "$(cat "$mac/link")"
check "chmod" 640 "$(stat -f %Lp "$mac/zażółć gęślą")"
run 'echo x >ro; chmod 444 ro; echo y >>ro' 2>/dev/null
check "read-only file is protected" x "$(cat "$mac/ro")"

head -c 100000000 /dev/urandom >"$mac/big"
want=$(sum "$mac/big")
check "read 100 MB" "$want" "$(run 'sha256 -q big')"
run 'for i in 1 2 3 4; do cp big big$i & done; wait'
for i in 1 2 3 4; do check "copy $i of 4 at once" "$want" "$(sum "$mac/big$i")"; done

run 'mkdir many; for i in $(seq 1000); do echo $i >many/$i; done'
check "1000 small files" "$(seq 1000 | sort | shasum)" "$(cat "$mac"/many/* | sort | shasum)"
check "directory tree" same "$(run 'cp -R /usr/include tree && diff -r -x .DS_Store /usr/include tree && echo same')"
# Finder may add .DS_Store files at any moment, even while rm is working.
run 'rm -r tree many big*' 2>/dev/null
check "rm" "" "$(cd "$mac" && find tree many big* ! -type d ! -name .DS_Store 2>/dev/null)"
check "program runs from the share" works "$(run 'cp /bin/echo e && ./e works')"

exit $failed

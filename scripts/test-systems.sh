#!/bin/bash
# Test separate FreeBSD systems. Start the machine first:
# bin/bsdhop start --share <directory> images/freebsd.raw
# The tests need about 1 GB of free space in FreeBSD. They create the systems
# test-a, test-b and test-c, and remove them at the end.
b=$(cd "$(dirname "$0")/.." && pwd)/bin/bsdhop
share=${1:?usage: test-systems.sh <shared directory> <base.txz>}
archive=${2:?usage: test-systems.sh <shared directory> <base.txz>}
systems=/usr/local/bsdhop
work=$(mktemp -d)
mac=$(mktemp -d "$share/bsdhop-test.XXXXXX") || exit 1
failed=0
imports=()

check() { # name, expected, actual
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$2', got '$3'"
        failed=1
    fi
}
in_a() { "$b" -d test-a -u root "$@" </dev/null; }
in_b() { "$b" -d test-b -u root "$@" </dev/null; }
clean_up() {
    "$b" list </dev/null | awk '/^test-[abc] / {print $1}' | while read -r name; do
        "$b" remove --yes "$name" </dev/null >/dev/null
    done
    rm -rf "$work" "$mac"
}
trap clean_up EXIT

"$b" list </dev/null | grep -q '^test-[abc] ' && { echo "test-a, test-b or test-c already exists"; trap - EXIT; exit 1; }

"$b" import test-a "$archive" 2>/dev/null | sed 's/^/      /'
check "import" test-a "$("$b" list </dev/null | awk '/^test-a / {print $1}')"

# A smaller archive for the other tests, and wrong ones.
"$b" --system tar -C $systems/test-a -cf - --exclude 'usr/lib/*.a' --exclude 'usr/bin/*clang*' \
    --exclude 'usr/bin/*ll*' bin sbin lib libexec etc root tmp var dev mnt usr/bin usr/sbin \
    usr/lib usr/libexec usr/include/sys/param.h </dev/null >"$work/small.tar"
"$b" --system sh -s <<END >"$work/newer.tar"
d=\$(mktemp -d); mkdir -p \$d/bin \$d/etc \$d/usr/include/sys
cp /bin/sh /bin/freebsd-version \$d/bin; cp /etc/rc \$d/etc
echo '#define __FreeBSD_version 9900000' >\$d/usr/include/sys/param.h
tar -C \$d -cf - .; rm -r \$d
END
head -c 20000000 "$work/small.tar" >"$work/cut.tar"
echo "not a system" >"$work/note"
tar -C "$work" -cf "$work/other.tar" note
# These do not depend on each other, so they run at the same time.
wrong_import() { # name of the archive
    "$b" import "test-$1" "$work/$1.tar" 2>&1 >/dev/null | grep -v importing | tail -1 >"$work/$1.txt"
}
for name in newer other cut; do wrong_import $name & imports+=($!); done
"$b" import test-b "$archive" >/dev/null 2>&1 &
interrupted=$!
sleep 4
kill -INT $interrupted
wait "${imports[@]}" $interrupted
sleep 1
check "archive newer than the kernel" "bsdhop: the archive is newer than FreeBSD in the machine" \
    "$(cat "$work/newer.txt")"
check "archive without FreeBSD" "bsdhop: the archive does not contain a FreeBSD system" \
    "$(cat "$work/other.txt")"
check "damaged archive" "bsdhop: cannot unpack the archive" "$(cat "$work/cut.txt")"
check "failed and interrupted imports leave nothing" test-a \
    "$("$b" --system sh -c "ls -A $systems | grep test-" </dev/null)"
check "existing name" "bsdhop: the system test-a already exists" \
    "$("$b" import test-a "$work/small.tar" 2>&1 >/dev/null | grep -v importing)"

"$b" import test-b "$work/small.tar" >/dev/null 2>&1
# The first commands start the system, here two at once.
in_b hostname >"$work/1" &
in_b hostname >"$work/2" &
wait
check "two first commands at once" "test-b test-b" "$(cat "$work/1") $(cat "$work/2")"
check "file permissions and flags" "$(tar -tvf "$archive" ./usr/bin/su | cut -c1-10) schg" \
    "$(in_a sh -c 'ls -lo /usr/bin/su | cut -c1-10; ls -lo /libexec/ld-elf.so.1 | grep -o schg' | xargs)"
check "own host name" test-a "$(in_a hostname)"
in_a sh -c 'echo only-a >/root/file'
check "own files" "only-a missing" "$(in_a cat /root/file) $(in_b sh -c 'cat /root/file 2>/dev/null || echo missing')"
check "own processes" 0 "$(in_a sleep 5 >/dev/null & sleep 0.5; in_b sh -c 'ps ax | grep -c "[s]leep 5"')"
check "no access to the disk of the machine" missing "$(in_a sh -c 'test -e /dev/vtbd0 || echo missing')"
check "input and output" "$(shasum -a 256 <"$work/cut.tar")" \
    "$("$b" -d test-a cat <"$work/cut.tar" | shasum -a 256)"
in_a sh -c 'exit 7'
check "exit code" 7 $?
in_a no-such-program 2>/dev/null
check "unknown program" 127 $?
check "name of a server on the internet" yes \
    "$(in_a sh -c 'getent hosts pkg.freebsd.org >/dev/null && echo yes')"

in_a sh -c 'daemon -f sleep 1000'
check "background programs keep running" 1 "$(in_a sh -c 'ps ax | grep -c "[s]leep 1000"')"
"$b" stop test-a </dev/null
check "stop" stopped "$("$b" list </dev/null | awk '/^test-a / {print $2}')"
check "files stay after a stop" "only-a 0" "$(in_a cat /root/file) $(in_a sh -c 'ps ax | grep -c "[s]leep 1000"')"

# The files of a system survive an export, an import and a clone.
summary() { # name
    "$b" -d "$1" -u root sh -c 'cat /root/kept; ls -lo /root/kept | cut -d" " -f1,3-5 | xargs
        ls -li /root/kept /root/link | cut -d" " -f1 | uniq | wc -l; ls -lo /libexec/ld-elf.so.1 | grep -o schg
        grep -c syslogd_flags /etc/rc.conf; cat /etc/bsdhop-user' </dev/null | xargs
}
in_b sh -c 'echo kept >/root/kept; ln /root/kept /root/link; chmod 640 /root/kept; chown 7:8 /root/kept; chflags uchg /root/kept'
"$b" set-user test-b tester </dev/null >/dev/null
before=$(summary test-b)
"$b" export test-b "$work/b.tzst" </dev/null 2>/dev/null
check "export of a running system" "1 no file" "$? $(ls "$work"/b.tzst* 2>/dev/null || echo no file)"
"$b" stop test-b </dev/null
"$b" export test-b "$work/b.tzst" </dev/null 2>/dev/null
check "export" 0 $?
sum=$(shasum "$work/b.tzst")
"$b" export test-b "$work/b.tzst" </dev/null 2>/dev/null
check "export does not replace a file" "1 $sum" "$? $(shasum "$work/b.tzst")"
"$b" export test-b "$work/cut.tzst" </dev/null 2>/dev/null &
sleep 0.3
kill -TERM $!
wait $!
check "interrupted export leaves nothing" "" "$(ls "$work"/cut.tzst* 2>/dev/null)"
"$b" clone test-b test-c </dev/null >/dev/null
check "clone" "$before" "$(summary test-c)"
"$b" clone test-b test-c </dev/null 2>/dev/null
check "clone does not replace a system" 1 $?
"$b" remove --yes test-b </dev/null >/dev/null
"$b" import test-b "$work/b.tzst" >/dev/null 2>&1
check "import of an exported system" "$before" "$(summary test-b)"

# A script that prepares a new system.
"$b" remove --yes test-b </dev/null >/dev/null
"$b" remove --yes test-c </dev/null >/dev/null
cat >"$work/setup.sh" <<'END'
#!/bin/sh
echo "$(id -un) $BSDHOP_USER $PWD" >/root/setup
read -r line || echo "no input" >>/root/setup
echo done >"/var/tmp/ready-$BSDHOP_USER"
END
(cd "$mac" && "$b" import --setup "$work/setup.sh" test-b "$work/small.tar") >"$work/out" 2>/dev/null
check "setup script" "0 test-b is ready" "$? $(tail -1 "$work/out")"
name=$("$b" -d test-b id -un </dev/null)
check "the script runs as root" "root $name /root no input" "$(in_b cat /root/setup | xargs)"
check "the script changes the system" "done 0" "$(in_b cat "/var/tmp/ready-$name") $(in_b sh -c 'ls /tmp | grep -c bsdhop')"
printf '#!/usr/bin/awk -f\nBEGIN { print "awk"; exit 6 }\n' >"$work/fail.awk"
output=$("$b" import --setup "$work/fail.awk" test-c "$work/small.tar" 2>"$work/err")
check "script that fails, in another language" "6 awk" "$? $(echo "$output" | tail -1)"
check "the system stays after that" "yes test-c" \
    "$(grep -q 'exit code 6' "$work/err" && echo yes) $("$b" list </dev/null | awk '/^test-c / {print $1}')"
"$b" remove --yes test-c </dev/null >/dev/null
"$b" import --setup "$work/missing" test-c "$work/small.tar" >/dev/null 2>&1
check "missing script" "1 " "$? $("$b" list </dev/null | awk '/^test-c / {print $1}')"

# Commands run as an ordinary user, with the number that the user has on macOS.
user() { "$b" -d test-a "$@" </dev/null; }
check "ordinary user" "$(id -u) 20" "$(user sh -c 'echo $(id -u) $(id -g)')"
check "home directory" "$(user id -un) yes" "$(user sh -c 'basename "$PWD"; echo x >file && echo yes' | xargs)"
user sh -c 'echo x >/etc/file' 2>/dev/null
check "no access to the files of the system" "2 missing" "$? $(in_a sh -c 'cat /etc/file 2>/dev/null || echo missing')"
check "root on request" root "$(user -u root id -un)"
check "user without a home directory" "nobody /" "$(user -u nobody sh -c 'echo $(id -un) $PWD')"
user -u nobodyx true 2>/dev/null
check "unknown user" 255 $?
"$b" set-user test-a another </dev/null >/dev/null
check "set-user" another "$(user id -un)"
"$b" set-user test-a '../x' </dev/null 2>/dev/null
check "wrong name of a user" "1 another" "$? $(user id -un)"

# Copies without a shared directory.
copies=$work/copies
mkdir -p "$copies/tree/ż ó" "$copies/back"
head -c 5000000 /dev/urandom >"$copies/big"
printf '#!/bin/sh\necho runs\n' >"$copies/tree/ż ó/program"
chmod 755 "$copies/tree/ż ó/program"
ln -s program "$copies/tree/ż ó/link"
echo x >"$copies/-dash"
echo y >"$copies/@at"
copy() { (cd "$copies" && "$b" copy "$@" </dev/null 2>"$work/err"); }
copy big test-a:
check "copy to FreeBSD" "0 $(shasum -a 256 <"$copies/big" | cut -d' ' -f1)" "$? $(user sha256 -q big)"
check "the copy belongs to the user" another "$(user stat -f %Su big)"
copy test-a:big back/new
check "copy to macOS" "0 $(shasum <"$copies/big")" "$? $(shasum <"$copies/back/new")"
copy tree test-a:
check "copy of a directory" "0 runs" "$? $(user "tree/ż ó/link")"
copy test-a:tree back
check "a directory there and back" "0 " "$? $(diff -r "$copies/tree" "$copies/back/tree" 2>&1)"
copy tree test-a:
check "a directory is not replaced" "1 yes" "$? $(grep -q 'already exists' "$work/err" && echo yes)"
copy ./-dash test-a:/tmp && copy ./@at test-a:/tmp/at
check "unusual names" "0 x y" "$? $(user sh -c 'cat /tmp/-dash /tmp/at' | xargs)"
copy big test-a:/etc/big
check "no permission" "1 missing" "$? $(user sh -c 'cat /etc/big 2>/dev/null || echo missing')"
copy -u root ./@at test-a:/etc/at
check "copy as root" "0 root" "$? $(user stat -f %Su /etc/at)"
copy big test-a:/missing/big
check "missing directory in FreeBSD" "1 bsdhop: there is no directory /missing" "$? $(cat "$work/err")"
copy test-a:big missing/big
check "missing directory on macOS" 1 $?
copy test-a:missing back
check "missing file" "1 bsdhop: there is no missing" "$? $(cat "$work/err")"
copy big back/other
check "a place in a system is needed" 1 $?
check "no unfinished copies" "big 0" "$(ls -A "$copies/back" | grep -c bsdhop-copy | sed 's/^/big /')"

# Commands run in the current directory, if it is shared.
mkdir "$mac/a b ż"
shared=/mnt/mac/$(basename "$mac")
check "current directory" "$shared/a b ż" "$(cd "$mac/a b ż" && user pwd)"
check "file from the current directory" yes \
    "$(cd "$mac" && user sh -c 'echo x >new; chmod 600 new' && [ -O new ] && echo yes)"
check "shell in the current directory" "$shared" "$(cd "$mac" && echo pwd | "$b" -d test-a)"
check "directory that is not shared" "$(user pwd)" "$(cd /usr && user pwd)"

echo "from macOS" >"$mac/file"
check "shared directory" "from macOS" "$(in_a cat "/mnt/mac/$(basename "$mac")/file")"
"$b" remove test-a </dev/null 2>/dev/null
check "remove asks first" 1 $?
in_a sh -c "cd /mnt/mac/$(basename "$mac") && exec sleep 100" &
sleep 0.5
check "remove" "removed test-a" "$("$b" remove --yes test-a </dev/null | head -1)"
wait
check "remove keeps the files of macOS" "from macOS" "$(cat "$mac/file")"
check "nothing is left" "" "$("$b" --system sh -c "ls -d $systems/*test-a* /var/run/bsdhop-test-a.conf 2>/dev/null; mount | grep test-a" </dev/null)"
exit $failed

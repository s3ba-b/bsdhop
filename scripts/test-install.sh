#!/bin/bash
# Test install.sh, `bsdhop setup`, `update`, `uninstall` and `import` without an
# archive, with local files instead of downloads, in temporary directories. Run
# scripts/package.sh first. Needs 6 GB of free space.
# Usage: scripts/test-install.sh <FreeBSD-16.0...raw.xz> <base.txz> [<part>]
# The parts are `default` and `directory`. Without one, both run. They can also run
# at the same time, in two terminal windows, if there is memory for two machines.
root=$(cd "$(dirname "$0")/.." && pwd)
usage="usage: test-install.sh <FreeBSD-16.0...raw.xz> <base.txz>"
image=${1:?$usage}
base=${2:?$usage}
part=${3-}
if [ -z "$part" ]; then
    failed=0
    for part in default directory; do
        bash "$0" "$image" "$base" $part || failed=1
    done
    exit $failed
fi
work=$(mktemp -d "$(cd "$(dirname "$image")" && pwd)/test-install.XXXXXX") || exit 1
downloads=$work/downloads
# The path of a socket has to be short.
home=$(mktemp -d)
export BSDHOP_HOME=$home BSDHOP_PREFIX=$work/prefix
export BSDHOP_RELEASE=file://$downloads BSDHOP_DOWNLOADS=file://$downloads/
b=$BSDHOP_PREFIX/bin/bsdhop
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
    rm -rf "$work" "$home"
}
trap clean_up EXIT
install() { sh -s -- "$@" <"$root/install.sh" >"$work/log" 2>&1; }

mkdir "$downloads"
cp "$root"/dist/bsdhop-macos-arm64.* "$downloads/"
image_name=FreeBSD-16.0-CURRENT-arm64-aarch64-ufs-20261228-9c8d81a3524f-293284.raw.xz

test_directory() {
    # The path has a space, and the user has a file there.
    files="$work/my files"
    mkdir "$files"
    echo mine >"$files/mine"
    ln -s "$files" "$work/link"
    in_bsd() { "$b" --system "$@" </dev/null 2>/dev/null; }
    running() { "$b" status | sed -n 's/^state: *//p'; }

    install --directory "$files"
    check "interrupted download" "1 yes" "$? $(grep -q 'run: bsdhop setup' "$work/log" && echo yes)"
    check "status of an unfinished setup" "1 yes" \
        "$("$b" status >"$work/log"; echo $?) $(grep -q 'not finished' "$work/log" && echo yes)"
    cp -c "$image" "$downloads/$image_name"
    "$b" setup >"$work/log" 2>&1
    check "setup remembers the directory" "1 yes no" \
        "$? $([ -f "$files/freebsd.raw" ] && echo yes) $([ -e "$home/freebsd.raw" ] && echo yes || echo no)"
    "$b" stop
    cp -c "$base" "$downloads/base.txz"
    "$b" setup >"$work/log" 2>&1
    check "setup goes on in the directory" "0 freebsd" "$? $("$b" list </dev/null | awk '{print $1}')"
    check "no downloads are left in the directory" "" "$(ls "$files" | grep -E 'txz|xz|partial')"

    touch "$BSDHOP_PREFIX/lib/bsdhop/old"
    install --directory "$files"
    check "a running machine stops the update before any change" "1 yes ready for commands" \
        "$? $([ -e "$BSDHOP_PREFIX/lib/bsdhop/old" ] && echo yes) $(running)"
    "$b" remove --yes freebsd >/dev/null </dev/null
    in_bsd sh -c 'echo "exit 9" >/usr/local/libexec/bsdhop-system'
    "$b" stop
    install --directory "$work"
    check "another directory" "1 yes" "$? $(grep -q 'already in' "$work/log" && echo yes)"
    install --directory "$work/link"
    check "the same command is an update" "0 no" "$? $([ -e "$BSDHOP_PREFIX/lib/bsdhop/old" ] && echo yes || echo no)"
    check "removed systems do not come back" "no systems" "$("$b" list </dev/null | cut -d';' -f1)"

    "$b" import Wrong 2>/dev/null </dev/null
    check "import checks the name first" 1 $?
    printf '#!/bin/sh\necho "$BSDHOP_USER" >/root/script\n' >"$work/script"
    "$b" import --setup "$work/script" web >"$work/log" 2>&1 </dev/null
    check "import with a download and a script" "0 web yes" \
        "$? $("$b" hostname </dev/null) $([ -n "$("$b" -u root cat /root/script </dev/null)" ] && echo yes)"
    check "import deletes the download" "" "$(ls "$files" | grep txz)"
    "$b" import web 2>"$work/log" </dev/null
    check "import into an existing system" "1 yes" "$? $(grep -q 'already exists' "$work/log" && echo yes)"

    version=$("$b" --version | awk '{print $2}')
    check "status of a running machine" "0 $version 20G" \
        "$("$b" status >"$work/log"; echo $?) $(awk '/^version:/ {print $2} /^disk:/ {print $2}' "$work/log" | tr -d , | xargs)"
    "$b" update >"$work/log" 2>&1 </dev/null
    check "nothing to update" "0 yes" "$? $(grep -q 'newest version' "$work/log" && echo yes)"
    echo ../../wrong >"$downloads/bsdhop-macos-arm64.version"
    "$b" update >"$work/log" 2>&1 </dev/null
    check "wrong version" 1 $?
    # The archive is the same, but update only looks at this file.
    echo 99.0.0 >"$downloads/bsdhop-macos-arm64.version"
    "$b" update >"$work/log" 2>&1 </dev/null
    check "update asks before it stops the machine" "1 ready for commands" "$? $(running)"
    in_bsd sh -c 'echo "exit 9" >/usr/local/libexec/bsdhop-system'
    touch "$BSDHOP_PREFIX/lib/bsdhop/old"
    "$b" update --yes >"$work/log" 2>&1 </dev/null
    check "update" "0 no" "$? $([ -e "$BSDHOP_PREFIX/lib/bsdhop/old" ] && echo yes || echo no)"
    check "the system works after the update" web "$("$b" hostname </dev/null)"
    check "update makes a snapshot" before-update-to-99.0.0 "$("$b" snapshot list | awk '{print $1}')"

    "$b" uninstall --yes >/dev/null 2>&1
    check "a running machine is not deleted" "1 yes" "$? $([ -e "$b" ] && echo yes)"
    "$b" stop
    "$b" help >"$work/log" </dev/null
    check "help does not start the machine" "0 yes stopped" "$? $(grep -q '^usage:' "$work/log" && echo yes) $(running)"
    check "status of a stopped machine" "1 $version 20G" \
        "$("$b" status >"$work/log"; echo $?) $(awk '/^version:/ {print $2} /^disk:/ {print $2}' "$work/log" | tr -d , | xargs)"
    "$b" uninstall --all </dev/null >/dev/null 2>&1
    check "uninstall asks first" "1 yes" "$? $([ -e "$b" ] && [ -e "$files/freebsd.raw" ] && echo yes)"
    expect -c "spawn {$b} uninstall --all; expect confirm:; send no\r; expect eof" >"$work/log"
    check "the answer no" "yes yes" \
        "$(grep -q 'nothing was deleted' "$work/log" && echo yes) $([ -e "$b" ] && [ -e "$files/freebsd.raw" ] && echo yes)"
    "$b" uninstall --yes >"$work/log" 2>&1
    check "uninstall keeps FreeBSD" "0 yes" \
        "$? $([ ! -e "$BSDHOP_PREFIX/lib/bsdhop" ] && [ -e "$files/freebsd.raw" ] && echo yes)"
    install --directory "$files"
    check "installing again finds the systems" "0 web" "$? $("$b" hostname </dev/null)"
    "$b" stop
    expect -c "spawn {$b} uninstall --all; expect confirm:; send yes\r; expect eof" >"$work/log"
    check "uninstall --all leaves only the user's file" "mine" "$(ls -A "$files")"
    check "uninstall --all leaves nothing else" "" "$(ls -d "$home" 2>/dev/null; find "$BSDHOP_PREFIX" ! -type d)"
}
if [ "$part" = directory ]; then
    test_directory
    [ $failed = 0 ] || cat "$work/log"
    exit $failed
fi
cp -c "$image" "$downloads/$image_name"

echo damaged >>"$downloads/bsdhop-macos-arm64.tar.gz"
install
check "damaged program" "1 no" "$? $([ -e "$b" ] && echo yes || echo no)"
cp "$root/dist/bsdhop-macos-arm64.tar.gz" "$downloads/"

# Without base.txz, the setup stops in the middle, and can go on later.
install
check "interrupted setup" "1 yes" "$? $(grep -q 'run: bsdhop setup' "$work/log" && echo yes)"
"$b" stop
echo "not an archive" >"$downloads/base.txz"
"$b" setup >"$work/log" 2>&1
check "damaged system" "1 yes" "$? $(grep -q 'checksum of base.txz is wrong' "$work/log" && echo yes)"
"$b" setup >"$work/log" 2>&1
check "running machine" "1 yes" "$? $(grep -q 'bsdhop stop' "$work/log" && echo yes)"
"$b" stop
cp -c "$base" "$downloads/base.txz"
"$b" setup >"$work/log" 2>&1
check "setup goes on" 0 $?
check "first system" "freebsd (default)" "$("$b" list </dev/null | awk '{print $1, $NF}')"
check "command" freebsd "$("$b" hostname </dev/null)"
check "larger disk" yes "$([ "$("$b" --system df -m / </dev/null | awk 'NR == 2 {print $4}')" -gt 12000 ] && echo yes)"
check "no downloads are left" "" "$(ls "$home" | grep -E 'txz|xz|partial')"
"$b" sh -c 'echo kept >~/kept' </dev/null
"$b" --system sh -c 'echo old >/usr/local/libexec/bsdhop-system.old; echo "exit 9" >/usr/local/libexec/bsdhop-system' </dev/null
"$b" stop

install
check "update" 0 $?
lost=0
for _ in 1 2 3 4 5; do
    "$b" true </dev/null 2>/dev/null || lost=$((lost + 1))
    sleep 0.5
done
check "commands right after the update" "0 lost" "$lost lost"
check "the files stay, and the scripts are new" kept "$("$b" sh -c "cat ~/kept" </dev/null)"
"$b" stop
mkdir "$work/share"
"$b" start --share "$work/share" >/dev/null 2>&1
"$b" sh -c 'echo shared >/mnt/mac/file' </dev/null
check "shared directory" shared "$(cat "$work/share/file" 2>/dev/null)"
"$b" stop

mv "$home/freebsd.raw" "$home/moved.raw"
"$b" setup >"$work/log" 2>&1
check "image on a missing drive" "1 yes" "$? $(grep -q 'connect its drive' "$work/log" && echo yes)"
[ $failed = 0 ] || cat "$work/log"
exit $failed

#!/bin/bash
# Test `bsdhop alias` with an installation and settings in temporary directories
# and a temporary copy of the image. The image must not be in use.
# Usage: scripts/test-alias.sh images/freebsd.raw <name of a system>
root=$(cd "$(dirname "$0")/.." && pwd)
usage="usage: test-alias.sh <disk-image.raw> <name of a system>"
image=${1:?$usage}
system=${2:?$usage}
lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
work=$(mktemp -d "$(dirname "$image")/test-alias.XXXXXX") || exit 1
work=$(cd "$work" && pwd)
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
# The path has a space and an apostrophe, which the scripts have to quote.
prefix="$work/it's here"
bin=$prefix/bin
b=$bin/bsdhop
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
    "$root/bin/bsdhop" stop >/dev/null 2>&1
    rm -rf "$work" "$BSDHOP_HOME"
}
trap clean_up EXIT
says() { grep -q "$1" "$work/log" && echo yes; }

"$root/bin/bsdhop" alias >"$work/log" 2>&1
check "a program that was only built" "1 yes" "$? $(says install.sh)"

# The same files as install.sh creates, as far as the program looks at them.
mkdir -p "$bin" "$prefix/lib/bsdhop/bin" "$prefix/lib/bsdhop/share/guest"
cp "$root/bin/bsdhop" "$prefix/lib/bsdhop/bin/bsdhop"
touch "$prefix/lib/bsdhop/share/guest/bsdhop-agent"
ln -s ../lib/bsdhop/bin/bsdhop "$b"

"$b" alias >"$work/log" 2>&1
check "no aliases" "0 yes" "$? $(says 'no aliases')"
for words in "../x" "-x" "a/b" "x -d" "x -y" "x --" "--remove"; do
    # shellcheck disable=SC2086
    "$b" alias $words >/dev/null 2>&1
    check "wrong: alias $words" yes "$([ $? != 0 ] && echo yes)"
done
"$b" alias tar >"$work/log" 2>&1
check "the name of a macOS command" "1 yes" "$? $(says 'already has the command tar in /usr/bin')"
echo mine >"$bin/mine"
"$b" alias mine ls >"$work/log" 2>&1
check "a file of the user is not replaced" "1 mine" "$? $(cat "$bin/mine")"
"$b" alias --remove mine >/dev/null 2>&1
check "a file of the user is not deleted" "1 mine" "$? $(cat "$bin/mine")"
"$b" alias bsdhop ls >/dev/null 2>&1
check "bsdhop itself is not replaced" "1 yes" "$? $([ -L "$b" ] && echo yes)"
"$b" alias --remove bsdhop >/dev/null 2>&1
check "bsdhop itself is not deleted" "1 yes" "$? $([ -L "$b" ] && echo yes)"

"$b" alias freebsd-version >"$work/log" 2>&1
check "alias with the same name" "0 yes" "$? $(says 'does not look for programs')"
PATH=$bin:$PATH "$b" alias bsd-args -d "$system" -u root printf '<%s>' "a b" "it's" '$HOME' '' >"$work/log"
check "alias with options" "0 " "$? $(says 'does not look for programs')"
"$b" alias bsd-lines echo "one
touch '$work/wrong'" >/dev/null
check "a line break in an argument" 0 $?
"$b" alias bsd-id -u root id -un >/dev/null
"$b" alias bsd-status status >/dev/null
"$b" alias bsd-sh sh -c 'cat; exit 7' >/dev/null
"$b" alias freebsd-version ls >"$work/log" 2>&1
check "an alias is not replaced" "1 yes" "$? $(says 'already exists')"
check "list" "bsd-args         -d $system -u root printf '<%s>' 'a b' 'it'\\''s' '\$HOME' ''" "$("$b" alias | head -1)"
check "list shows each alias once" 6 "$("$b" alias | wc -l | xargs)"
check "the machine has not started" 1 "$("$b" status >/dev/null; echo $?)"

cp -c "$image" "$work/copy.raw" || exit 1
"$b" start "$work/copy.raw" 2>/dev/null
"$b" set-default "$system" >/dev/null
export PATH=$bin:$PATH
check "running an alias" "$("$b" freebsd-version </dev/null)" "$(freebsd-version </dev/null)"
check "arguments stay exact" "<a b><it's><\$HOME><><x  y><*>" "$(bsd-args "x  y" "*" </dev/null)"
check "a line break stays an argument" "one touch '$work/wrong'" "$(bsd-lines </dev/null | xargs -0 | tr '\n' ' ' | sed 's/ *$//')"
check "nothing ran on macOS" no "$([ -e "$work/wrong" ] && echo yes || echo no)"
check "another user" root "$(bsd-id </dev/null)"
bsd-status >/dev/null 2>&1 </dev/null
check "a command with the name of a bsdhop command" 127 $?
check "input and exit code" "data 7" "$(echo data | bsd-sh | xargs echo -n; echo " ${PIPESTATUS[1]}")"
"$b" stop
check "an alias starts the machine" root "$(bsd-id </dev/null 2>/dev/null)"
"$b" stop

"$b" alias --remove bsd-id >/dev/null
check "removing" "0 5 no" "$? $("$b" alias | wc -l | xargs) $([ -e "$bin/bsd-id" ] && echo yes || echo no)"
"$b" alias --remove bsd-id >/dev/null 2>&1
check "removing again" 1 $?
"$b" uninstall --yes >"$work/log" 2>&1
check "uninstall deletes the aliases and nothing else" "0 yes mine" "$? $(says bsd-args) $(ls "$bin")"
exit $failed

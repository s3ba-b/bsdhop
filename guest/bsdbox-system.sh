#!/bin/sh
# Runs in FreeBSD as root. Manages separate FreeBSD systems, each in a jail.
# bsdbox on macOS calls it; see "Separate systems" in README.md.
set -u
root=/usr/local/bsdbox
share=/mnt/mac

fail() { echo "bsdbox: $*" >&2; exit 1; }

check_name() {
    case $1 in
    '' | [!a-z]* | *[!a-z0-9_-]*)
        fail "a name has to start with a-z and contain only a-z, 0-9, - and _" ;;
    esac
    [ ${#1} -le 32 ] || fail "the name is longer than 32 characters"
}

check_exists() {
    check_name "$1"
    [ -d "$root/$1" ] || fail "there is no system $1; see: bsdbox list"
}

is_running() { jls -j "$1" jid >/dev/null 2>&1; }

# Deletes a directory, but never what is mounted in it, such as the macOS files.
delete() {
    if mount -p | awk '{print $2}' | grep -q "^$1/"; then
        fail "something is still mounted in $1; nothing was deleted"
    fi
    chflags -R -x 0 "$1" 2>/dev/null
    rm -rfx "$1"
}

import() { # name; the archive comes from the standard input
    check_name "$1"
    [ ! -e "$root/$1" ] || fail "the system $1 already exists"
    new=$root/.new-$1
    mkdir -p "$root" && chmod 700 "$root"
    [ ! -e "$new" ] || delete "$new"
    mkdir "$new" || exit 1
    trap 'delete "$new"' EXIT
    trap 'exit 1' HUP INT TERM

    # macOS adds attributes to archives that FreeBSD cannot store. The option
    # has to come after -p, which turns them on.
    tar -C "$new" -xpf - --no-xattrs || fail "cannot unpack the archive"
    [ -x "$new/bin/freebsd-version" ] && [ -x "$new/bin/sh" ] && [ -f "$new/etc/rc" ] ||
        fail "the archive does not contain a FreeBSD system"
    # Programs newer than the kernel may not work.
    version=$(awk '$1 == "#define" && $2 == "__FreeBSD_version" {print $3; exit}' \
        "$new/usr/include/sys/param.h" 2>/dev/null)
    [ "${version:-0}" -le "$(sysctl -n kern.osreldate)" ] ||
        fail "the archive is newer than FreeBSD in the machine"

    # All systems share the network of the machine, so only one may use port 514.
    echo 'syslogd_flags="-ss"' >>"$new/etc/rc.conf"
    mkdir -p "$new$share"
    sync
    mv "$new" "$root/$1" || exit 1
    trap - EXIT
    echo "imported $1: FreeBSD $("$root/$1/bin/freebsd-version" -u)"
}

start() {
    is_running "$1" && return
    mounts=
    if mount -p | awk '{print $2}' | grep -qx "$share"; then
        mounts="mount += \"$share $root/$1$share nullfs rw 0 0\";"
        mkdir -p "$root/$1$share"
    fi
    # `jail -r` needs the same file to undo the mounts.
    cat >"/var/run/bsdbox-$1.conf" <<END
"$1" {
    path = "$root/$1";
    host.hostname = "$1";
    ip4 = inherit;
    ip6 = inherit;
    allow.raw_sockets;
    mount.devfs;
    devfs_ruleset = 4;
    $mounts
    exec.clean;
    exec.consolelog = "/var/log/bsdbox-$1.log";
    exec.start = "/bin/sh /etc/rc";
    exec.stop = "/bin/sh /etc/rc.shutdown jail";
    stop.timeout = 10;
    persist;
}
END
    cp /etc/resolv.conf "$root/$1/etc/resolv.conf"
    jail -q -f "/var/run/bsdbox-$1.conf" -c "$1" </dev/null >/dev/null ||
        fail "cannot start $1; see /var/log/bsdbox-$1.log in FreeBSD"
}

stop() {
    is_running "$1" || return 0
    jail -q -f "/var/run/bsdbox-$1.conf" -r "$1" </dev/null >/dev/null ||
        fail "cannot stop $1"
}

# Two commands may need the same system at the same moment.
locked() { # start or stop, name
    lockf -k "/var/run/bsdbox-$2.lock" "$0" "locked-$1" "$2"
}

case ${1-} in
import)
    import "$2" ;;
run)
    check_exists "$2"
    system=$2
    shift 2
    is_running "$system" || locked start "$system" || exit 255
    # sh gives the usual exit codes 126 and 127 for programs that cannot run.
    # shellcheck disable=SC2016
    exec jexec -l "$system" /bin/sh -c 'exec "$0" "$@"' "$@" ;;
shell)
    check_exists "$2"
    is_running "$2" || locked start "$2" || exit 255
    # su opens the login shell that the user has in this system.
    exec jexec -l "$2" /usr/bin/su -l root ;;
list)
    for directory in "$root"/*/; do
        [ -d "$directory" ] || { echo "no systems; add one with: bsdbox import <name> <base.txz>"; exit; }
        name=$(basename "$directory")
        is_running "$name" && state=running || state=stopped
        printf '%-16s %-8s FreeBSD %s\n' "$name" $state "$("${directory}bin/freebsd-version" -u)"
    done ;;
stop)
    check_exists "$2"
    locked stop "$2" ;;
stop-all)
    for name in $(jls name); do
        [ -d "$root/$name" ] && locked stop "$name" &
    done
    wait ;;
remove)
    check_exists "$2"
    locked stop "$2" || exit 1
    delete "$root/$2"
    [ ! -e "$root/$2" ] || fail "cannot delete all files of $2"
    rm -f "/var/run/bsdbox-$2.conf" "/var/log/bsdbox-$2.log"
    echo "removed $2" ;;
locked-start)
    start "$2" ;;
locked-stop)
    stop "$2" ;;
*)
    fail "wrong use of bsdbox-system" ;;
esac

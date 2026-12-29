#!/bin/sh
# Runs in FreeBSD as root. Manages separate FreeBSD systems, each in a jail.
# bsdhop on macOS calls it; see "Separate systems" in README.md.
set -u
root=/usr/local/bsdhop
share=/mnt/mac
# Holds the name of the system for commands that name none.
default_file=$root/.default
# In each system, holds the user for commands that name none. It is a part of the
# system, so that copies of the system have the same user.
user_file=etc/bsdhop-user

fail() { echo "bsdhop: $*" >&2; exit 1; }

check_name() {
    case $1 in
    '' | [!a-z]* | *[!a-z0-9_-]*)
        fail "a name has to start with a-z and contain only a-z, 0-9, - and _" ;;
    esac
    [ ${#1} -le 32 ] || fail "the name is longer than 32 characters"
}

check_exists() {
    check_name "$1"
    [ -d "$root/$1" ] || fail "there is no system $1; see: bsdhop list"
}

default_name() { cat "$default_file" 2>/dev/null; }

set_default() {
    echo "$1" >"$default_file"
    sync
}

# Sets $system. The name @default stands for the default system.
choose() {
    system=$1
    if [ "$system" = @default ]; then
        system=$(default_name)
        if [ -z "$system" ]; then
            if ls -d "$root"/*/ >/dev/null 2>&1; then
                fail "there is no default system; choose one from: bsdhop list; with: bsdhop set-default <name>"
            fi
            fail "there is no system yet; add one with: bsdhop import <name> <base.txz>"
        fi
    fi
    check_exists "$system"
}

is_user_name() {
    case $1 in
    '' | [!a-z_]* | *[!a-z0-9_-]*) return 1 ;;
    esac
    [ ${#1} -le 32 ]
}

# Systems from before this file existed work as root.
default_user() { # directory of the system
    # Programs in the system could replace the file with a link to another one.
    if [ -f "$1/$user_file" ] && [ ! -L "$1/$user_file" ]; then
        name=$(head -n 1 "$1/$user_file")
        is_user_name "$name" && echo "$name" && return
    fi
    echo root
}

# Makes an ordinary user the default one, and creates it if it does not exist.
set_user() { # directory of the system, user, preferred number
    is_user_name "$2" || fail "$2 cannot be the name of a user in FreeBSD"
    if ! pw -R "$1" usershow -n "$2" >/dev/null 2>&1; then
        # The group wheel may use su. The group staff has the same number on macOS.
        set -- "$1" "$2" "$3" -g staff -G wheel -m -s /bin/sh -w no -c "$2"
        directory=$1 user=$2 number=$3
        shift 3
        # With the number from macOS, files in the shared directory belong to this user.
        pw -R "$directory" useradd -n "$user" -u "$number" "$@" 2>/dev/null ||
            pw -R "$directory" useradd -n "$user" "$@" || fail "cannot create the user $user"
        set -- "$directory" "$user"
    fi
    rm -f "$1/$user_file"
    echo "$2" >"$1/$user_file"
}

# Replaces this script with a command, or with a login shell if there is none.
enter() { # system, user, directory, command ...
    choose "$1"
    user=$2 directory=$3
    shift 3
    [ -n "$user" ] || user=$(default_user "$root/$system")
    is_running "$system" || locked start "$system" || exit 255
    entry=$(pw -R "$root/$system" usershow -n "$user" 2>/dev/null) || {
        echo "bsdhop: there is no user $user in $system" >&2
        exit 255
    }
    # Programs such as tmux open the terminal by its name, so it has to belong to
    # the user, as after a login.
    login=
    if terminal=$(tty); then
        login=-l
        chown "$(echo "$entry" | cut -d: -f3)" "$root/$system$terminal"
    fi
    if [ $# = 0 ]; then
        shell=${entry##*:}
        # A login shell may print a greeting, which does not belong in a pipe.
        set -- "${shell:-/bin/sh}" $login
    fi
    if [ -z "$directory" ]; then
        # Accounts of servers often have no home directory.
        [ -d "$root/$system$(echo "$entry" | cut -d: -f9)" ] || directory=/
    fi
    if [ -n "$directory" ]; then
        # Running the command somewhere else could be dangerous.
        [ -d "$directory" ] || {
            echo "bsdhop: $directory is missing in FreeBSD; is the shared directory mounted?" >&2
            exit 255
        }
        set -- -d "$directory" -U "$user" "$system" /bin/sh -c 'exec "$0" "$@"' "$@"
    else
        set -- -U "$user" "$system" /bin/sh -c 'exec "$0" "$@"' "$@"
    fi
    # sh gives the usual exit codes 126 and 127 for programs that cannot run.
    exec jexec -l "$@"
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

# Creates a system in a hidden directory first, so that a failure leaves nothing.
create() { # name, command that fills the directory $new
    check_name "$1"
    [ ! -e "$root/$1" ] || fail "the system $1 already exists"
    new=$root/.new-$1
    mkdir -p "$root" && chmod 700 "$root"
    [ ! -e "$new" ] || delete "$new"
    mkdir "$new" || exit 1
    trap 'delete "$new"' EXIT
    trap 'exit 1' HUP INT TERM

    "$2" || exit 1
    [ -x "$new/bin/freebsd-version" ] && [ -x "$new/bin/sh" ] && [ -f "$new/etc/rc" ] ||
        fail "the archive does not contain a FreeBSD system"
    # Programs newer than the kernel may not work.
    version=$(awk '$1 == "#define" && $2 == "__FreeBSD_version" {print $3; exit}' \
        "$new/usr/include/sys/param.h" 2>/dev/null)
    [ "${version:-0}" -le "$(sysctl -n kern.osreldate)" ] ||
        fail "the archive is newer than FreeBSD in the machine"

    # All systems share the network of the machine, so only one may use port 514.
    # An exported system has this line already.
    grep -qs '^syslogd_flags=' "$new/etc/rc.conf" ||
        echo 'syslogd_flags="-ss"' >>"$new/etc/rc.conf"
    mkdir -p "$new$share"
    sync
    mv "$new" "$root/$1" || exit 1
    trap - EXIT
    echo "created $1: FreeBSD $("$root/$1/bin/freebsd-version" -u)"
    [ -n "$(default_name)" ] || { set_default "$1" && echo "$1 is now the default system"; }
}

# Makes the root file system fill the disk. Can be repeated after an interruption.
grow() {
    partition=$(gpart show -l vtbd0 | awk '$4 == "rootfs" {print $3}')
    [ -n "$partition" ] || fail "the disk has no partition named rootfs"
    # The copy of the partition table has to move to the new end of the disk.
    gpart recover vtbd0 >/dev/null && gpart resize -i "$partition" vtbd0 >/dev/null ||
        fail "cannot change the partition"
    # growfs also fails if there is nothing left to do.
    if ! output=$(growfs -y /dev/gpt/rootfs 2>&1); then
        case $output in
        *"not enough new space"* | *"is equal to the current"*) ;;
        *) fail "cannot change the file system: $output" ;;
        esac
    fi
    sync
    df -h / | awk 'NR == 2 {print "the disk of the machine has " $2 "B, and " $4 "B are free"}'
}

# Prints the TCP ports that have a server on this machine, one list per line, each
# time the list changes. Includes the servers of all systems.
watch_ports() {
    last=none
    while :; do
        # Servers on other addresses cannot be reached through localhost.
        list=$(sockstat -46lq -P tcp | awk '{print $(NF - 1)}' |
            sed -nE 's/^(\*|127\.0\.0\.1|\[?::1\]?):([0-9]+)$/\2/p' | sort -nu | xargs)
        if [ "$list" != "$last" ]; then
            echo "$list" || exit
            last=$list
        fi
        sleep 1
    done
}

unpack() {
    # macOS adds attributes to archives that FreeBSD cannot store. The option
    # has to come after -p, which turns them on.
    tar -C "$new" -xpf - --no-xattrs || fail "cannot unpack the archive"
}

unpack_with_user() {
    unpack
    # An exported system may have its user already. Archives that are not a
    # complete system are refused by create.
    if [ ! -e "$new/$user_file" ] && [ -f "$new/etc/master.passwd" ]; then
        set_user "$new" "$user" "$number"
    fi
}

# Files of a running program may change while they are being copied.
check_stopped() {
    ! is_running "$1" || fail "$1 is running; stop it first with: bsdhop stop $1"
}

pack() { tar -C "$root/$1" --one-file-system -cf - .; }

copy() {
    set -o pipefail
    pack "$source" | tar -C "$new" -xpf - || fail "cannot copy $source"
}

start() {
    is_running "$1" && return
    mounts=
    if mount -p | awk '{print $2}' | grep -qx "$share"; then
        mounts="mount += \"$share $root/$1$share nullfs rw 0 0\";"
        mkdir -p "$root/$1$share"
    fi
    # `jail -r` needs the same file to undo the mounts.
    cat >"/var/run/bsdhop-$1.conf" <<END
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
    exec.consolelog = "/var/log/bsdhop-$1.log";
    exec.start = "/bin/sh /etc/rc";
    exec.stop = "/bin/sh /etc/rc.shutdown jail";
    stop.timeout = 10;
    persist;
}
END
    cp /etc/resolv.conf "$root/$1/etc/resolv.conf"
    jail -q -f "/var/run/bsdhop-$1.conf" -c "$1" </dev/null >/dev/null ||
        fail "cannot start $1; see /var/log/bsdhop-$1.log in FreeBSD"
}

stop() {
    is_running "$1" || return 0
    jail -q -f "/var/run/bsdhop-$1.conf" -r "$1" </dev/null >/dev/null ||
        fail "cannot stop $1"
}

# Two commands may need the same system at the same moment.
locked() { # start, stop, export or clone; name; more arguments
    action=$1
    shift
    lockf -k "/var/run/bsdhop-$1.lock" "$0" "locked-$action" "$@"
}

case ${1-} in
import) # system, user for a system that has none, preferred number
    user=$3 number=$4
    create "$2" unpack_with_user ;;
export)
    check_exists "$2"
    locked export "$2" ;;
clone)
    check_exists "$2"
    locked clone "$2" "$3" ;;
run) # system, user or nothing, directory or nothing, command ...
    shift
    enter "$@" ;;
shell) # system, user or nothing, directory or nothing
    enter "$2" "$3" "$4" ;;
set-user) # system, user, preferred number
    check_exists "$2"
    set_user "$root/$2" "$3" "$4"
    sync
    echo "commands in $2 now run as $3" ;;
set-default)
    check_exists "$2"
    set_default "$2"
    echo "$2 is now the default system" ;;
list)
    for directory in "$root"/*/; do
        [ -d "$directory" ] || { echo "no systems; add one with: bsdhop import <name> <base.txz>"; exit; }
        name=$(basename "$directory")
        is_running "$name" && state=running || state=stopped
        [ "$name" = "$(default_name)" ] && mark=' (default)' || mark=
        printf '%-16s %-8s FreeBSD %-16s user %s%s\n' "$name" $state \
            "$("${directory}bin/freebsd-version" -u)" "$(default_user "${directory%/}")" "$mark"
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
    rm -f "/var/run/bsdhop-$2.conf" "/var/log/bsdhop-$2.log"
    echo "removed $2"
    if [ "$(default_name)" = "$2" ]; then
        rm "$default_file"
        echo "it was the default system; choose another one with: bsdhop set-default <name>"
    fi ;;
grow)
    grow ;;
watch-ports)
    watch_ports ;;
locked-start)
    start "$2" ;;
locked-stop)
    stop "$2" ;;
locked-export)
    check_stopped "$2"
    # `tar --zstd` adds zeros to the end of its standard output, and then tar
    # cannot read the last files.
    set -o pipefail
    pack "$2" | zstd -q -T0 || fail "cannot read all files of $2" ;;
locked-clone)
    check_stopped "$2"
    source=$2
    create "$3" copy ;;
*)
    fail "wrong use of bsdhop-system" ;;
esac

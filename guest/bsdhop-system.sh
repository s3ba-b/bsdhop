#!/bin/sh
# Runs in FreeBSD as root. Manages separate FreeBSD systems, each in a jail.
# bsdhop on macOS calls it; see docs/systems.md.
set -u
root=/usr/local/bsdhop
share=/mnt/mac
# Each additional disk is in it, under its own name.
disks=/mnt/disks
# Holds the name of the system for commands that name none.
default_file=$root/.default
# In each system, holds the user for commands that name none. It is a part of the
# system, so that copies of the system have the same user.
user_file=etc/bsdhop-user
# The devices that a system sees, as rules for devfs. These are the devices of
# rule set 4 of FreeBSD. That one cannot be used: a system may start before
# FreeBSD has loaded it, and an empty set hides nothing. The first rule hides
# everything, so a set that is not complete shows too little, not too much.
device_set=1000
device_rules='100 hide
200 path null unhide
300 path zero unhide
400 path crypto unhide
500 path random unhide
600 path urandom unhide
700 path pty[l-sL-S]* unhide
800 path tty[l-sL-S]* unhide
900 path ptmx unhide
1000 path pts unhide
1100 path pts/* unhide
1200 path fd unhide
1300 path fd/* unhide
1400 path stdin unhide
1500 path stdout unhide
1600 path stderr unhide
1700 path fuse unhide
1800 path zfs unhide'
# Holds the name of the system that may use the GPU of the Mac.
gpu_file=$root/.gpu
gpu_device=/dev/dri/renderD128
# That system also sees the graphics card, but not its screen. It needs /dev/pci
# only for reading: Mesa asks which card this is. Everybody in it may draw.
gpu_set=1001
gpu_rules="$device_rules
1900 path dri unhide
2000 path dri/renderD128 unhide mode 666
2100 path drm unhide
2200 path drm/128 unhide mode 666
2300 path pci unhide"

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

# Prints the directories that every system can use.
shared_places() {
    mount -p | awk '{print $2}' | grep -xE "$share|$disks/[a-z0-9_-]+"
}

# The device of an additional disk. The disk with FreeBSD has no name there.
disk_device() { echo "/dev/diskid/DISK-$1"; }

mount_disk() { # name
    device=$(disk_device "$1")
    mount -p | awk '{print $2}' | grep -qx "$disks/$1" && return
    if [ "$(fstyp "$device" 2>/dev/null)" != ufs ]; then
        echo "bsdhop: the disk $1 has no UFS file system, so it is not mounted; in the machine, it is $device" >&2
        return 1
    fi
    # Repairs the disk if the machine did not shut down properly.
    if ! output=$(fsck_ffs -p "$device" 2>&1); then
        echo "bsdhop: the disk $1 is damaged; repair it with: bsdhop --system fsck_ffs -y $device" >&2
        echo "$output" >&2
        return 1
    fi
    mkdir -p "$disks/$1" && mount -t ufs "$device" "$disks/$1"
}

mount_disks() {
    for device in /dev/diskid/DISK-*; do
        [ -c "$device" ] || continue
        mount_disk "${device#/dev/diskid/DISK-}"
    done
}

unmount_disks() {
    for place in $(shared_places | grep "^$disks/"); do umount "$place" || umount -f "$place"; done
}

describe_disk() { # name
    df -h "$disks/$1" | awk -v name="$1" 'NR == 2 {
        print "the disk " name " is ready: " $6 " in FreeBSD, with " $4 "B free"}'
}

first_megabyte() { dd if="$1" bs=1m count=1 2>/dev/null | sha256 -q; }

# Creates the file system on a new disk. Never touches a disk that holds anything.
# With a journal, FreeBSD can repair the disk by itself after a sudden stop.
create_disk() { # name, number of the user who may write to it
    device=$(disk_device "$1")
    [ -c "$device" ] || fail "FreeBSD does not see the disk $1"
    # Partition tables and file systems start in the first megabyte. If the disk
    # cannot be read, the checksums differ too, and nothing happens.
    [ "$(first_megabyte "$device")" = "$(first_megabyte /dev/zero)" ] ||
        fail "the disk $1 is not empty, so it was not formatted"
    output=$(newfs -j "$device" 2>&1) || fail "cannot create a file system: $output"
    mount_disk "$1" || exit 1
    # The group staff has the same number on macOS.
    chown "$2:20" "$disks/$1" && sync
}

# Waits until all files are on the disk, at most 5 seconds. If macOS cannot use the
# saved memory, FreeBSD has only the disk. sync does not wait, and some changes
# need several rounds.
write_all() {
    round=0 empty=0
    while [ $round -lt 25 ] && [ $empty -lt 2 ]; do
        sync
        sleep 0.2
        if [ "$(sysctl -n vfs.numdirtybuffers)" -eq 0 ]; then empty=$((empty + 1)); else empty=0; fi
        round=$((round + 1))
    done
}

# Prepares FreeBSD for saving its memory. After that, macOS does not know the open
# files of the shared directory any more, and FreeBSD would crash when it used them.
suspend() {
    for name in $(jls name); do
        if mount -p | awk '{print $2}' | grep -qx "$root/$name$share"; then
            umount -f "$root/$name$share" || fail "cannot unmount $share in $name"
        fi
    done
    if mount -p | awk '{print $2}' | grep -qx "$share"; then
        umount -f "$share" || fail "cannot unmount $share"
    fi
    write_all
}

resume() { # the time on macOS
    # The clock of FreeBSD stood still.
    date -f %s "$1" >/dev/null
    service bsdhop_share onestart
    mount -p | awk '{print $2}' | grep -qx "$share" || return 0
    for name in $(jls name); do
        [ -d "$root/$name$share" ] || continue
        mount -p | awk '{print $2}' | grep -qx "$root/$name$share" ||
            mount -t nullfs "$share" "$root/$name$share"
    done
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

has_device_rules() { [ "$(devfs rule -s "$1" show 2>/dev/null)" = "$2" ]; }

load_device_rules() { # number of the set
    rules=$device_rules
    [ "$1" != $gpu_set ] || rules=$gpu_rules
    has_device_rules "$1" "$rules" && return
    devfs rule -s "$1" delset 2>/dev/null
    echo "$rules" | devfs rule -s "$1" add -
    has_device_rules "$1" "$rules"
}

gpu_system() { cat "$gpu_file" 2>/dev/null; }

# Fails with a message if the machine has no graphics card.
check_gpu() {
    [ -c $gpu_device ] || fail "FreeBSD has no driver for the graphics card; see: bsdhop --system service bsdhop_gpu start"
}

# Never two systems at once, so neither the old nor the new one may be running.
set_gpu() { # name
    check_gpu
    old=$(gpu_system)
    [ "$old" != "$1" ] || { echo "$1 already has the GPU"; return; }
    check_stopped "$1"
    [ -z "$old" ] || check_stopped "$old"
    echo "$1" >"$gpu_file"
    sync
    echo "$1 has the GPU now; for OpenGL, it needs: bsdhop -d $1 -u root pkg install -y mesa-dri mesa-libs libglvnd"
}

start() {
    is_running "$1" && return
    set=$device_set limits=
    if [ "$(gpu_system)" = "$1" ] && [ -c $gpu_device ]; then
        # With this level, nobody in the system can open /dev/pci for writing, which
        # would give control over the devices of the machine.
        set=$gpu_set limits="securelevel = 1;"
    fi
    # Two systems may start at the same moment.
    lockf -k /var/run/bsdhop-devices.lock "$0" load-device-rules $set ||
        fail "cannot limit the devices of $1, so it does not start"
    mounts=
    for place in $(shared_places); do
        mounts="$mounts mount += \"$place $root/$1$place nullfs rw 0 0\";"
        mkdir -p "$root/$1$place"
    done
    # `jail -r` needs the same file to undo the mounts.
    cat >"/var/run/bsdhop-$1.conf" <<END
"$1" {
    path = "$root/$1";
    host.hostname = "$1";
    ip4 = inherit;
    ip6 = inherit;
    allow.raw_sockets;
    mount.devfs;
    devfs_ruleset = $set;
    $limits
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
    # Otherwise a new system with this name would get the GPU.
    [ "$(gpu_system)" != "$2" ] || rm "$gpu_file"
    echo "removed $2"
    if [ "$(default_name)" = "$2" ]; then
        rm "$default_file"
        echo "it was the default system; choose another one with: bsdhop set-default <name>"
    fi ;;
grow)
    grow ;;
create-disk) # name, number of the user
    create_disk "$2" "$3"
    describe_disk "$2" ;;
check-disk)
    mount_disk "$2" || exit 1
    describe_disk "$2" ;;
mount-disks)
    mount_disks ;;
unmount-disks)
    unmount_disks ;;
suspend)
    suspend ;;
resume)
    resume "$2" ;;
watch-ports)
    watch_ports ;;
load-device-rules)
    load_device_rules "$2" ;;
gpu)
    name=$(gpu_system)
    [ -n "$name" ] || { echo "no system has the GPU; give it to one with: bsdhop gpu <name>"; exit; }
    echo "$name has the GPU" ;;
set-gpu)
    check_exists "$2"
    locked set-gpu "$2" ;;
check-gpu)
    check_gpu ;;
locked-set-gpu)
    set_gpu "$2" ;;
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

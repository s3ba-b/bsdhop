#!/bin/bash
# Test `bsdhop gpu`: which system gets the graphics card, and drawing with it.
# Uses a temporary copy of the image, with settings of its own. The image must not
# be in use, but another machine may run. Run build-gpu-library.sh and
# build-gpu-driver.sh first. If the system has no Mesa, downloads it with pkg, about
# 340 MB; this can take 10 minutes.
# Usage: scripts/test-gpu.sh images/freebsd.raw test
root=$(cd "$(dirname "$0")/.." && pwd)
b=$root/bin/bsdhop
usage="usage: test-gpu.sh <disk-image.raw> <system>"
image=${1:?$usage}
system=${2:?$usage}
lsof -- "$image" >/dev/null 2>&1 && { echo "$image is in use; stop the machine first"; exit 1; }
[ -f "$root/modules/virtio_gpu_drm.ko" ] || { echo "there is no driver; run scripts/build-gpu-driver.sh first"; exit 1; }
work=$(mktemp -d "$(dirname "$image")/test-gpu.XXXXXX") || exit 1
export BSDHOP_HOME
BSDHOP_HOME=$(mktemp -d)
expected="fd null random stderr stdin stdout urandom zero"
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
machine() { "$b" --system sh -c "$1" </dev/null 2>/dev/null; }
devices() { "$b" -d "$1" -u root ls /dev </dev/null 2>/dev/null | xargs; }
as_root() { "$b" -d "$system" -u root "$@" </dev/null 2>/dev/null; }
quiet() { "$b" "$@" </dev/null >"$work/log" 2>&1; }
said() { grep -c "$1" "$work/log"; }
# A copy on APFS takes no time and no space.
cp -c "$image" "$work/copy.raw" || exit 1
"$root/scripts/sync-image.sh" "$work/copy.raw" >/dev/null 2>&1

quiet start "$work/copy.raw"
machine 'sh /boot/efi/bsdhop/install.sh' >/dev/null
# The image may remember an earlier choice.
machine 'rm -f /usr/local/bsdhop/.gpu'
sleep 3
# A small second system from the files of the machine itself.
machine 'd=$(mktemp -d); mkdir -p $d/dev $d/tmp $d/var/run $d/var/log $d/var/tmp
    tar -cf - -C / bin sbin lib libexec etc root usr/bin/id usr/bin/su usr/bin/xargs usr/sbin \
        usr/lib/pam* usr/lib/lib*.so.* usr/include/sys/param.h -C $d dev tmp var; rm -r $d' >"$work/small.tar"
quiet import other "$work/small.tar"
quiet gpu
check "nobody has the GPU at first" "0 1" "$? $(said 'no system has the GPU')"
check "no graphics card without it" "none" "$(machine 'ls /dev/dri || echo none')"
quiet gpu "$system"
check "the machine has to stop first" "1 1" "$? $(said 'stop it first with: bsdhop stop')"

"$b" stop
# Mesa needs LLVM, which is large.
quiet grow 20G
quiet stop
quiet gpu nobody
check "a system that does not exist" "1 1" "$? $(said 'there is no system nobody')"
quiet gpu "$system"
check "giving the GPU" "0 1" "$? $(said "$system has the GPU now")"
quiet gpu
check "the owner" "0 $system has the GPU" "$? $(cat "$work/log")"
check "status" 1 "$("$b" status | grep -c '^gpu: *Apple')"
check "devices of the owner" "dri drm fd null pci random stderr stdin stdout urandom zero" "$(devices "$system")"
check "only the part of the card that draws" "128 renderD128" "$(as_root sh -c 'ls /dev/drm; ls /dev/dri' | xargs)"
check "devices of another system" "$expected" "$(devices other)"
quiet gpu other
check "not while the owner runs" "1 1" "$? $(said 'is running; stop it first')"
quiet suspend
check "no suspending" "1 1" "$? $(said 'cannot be suspended')"
check "the machine goes on after that" 1 "$("$b" status | grep -c 'ready for commands')"

if ! as_root sh -c 'pkg -N && pkg info -e mesa-dri mesa-libs libglvnd' >/dev/null; then
    # The network needs a few seconds after a start.
    machine 'i=0; until host -W 2 pkg.freebsd.org >/dev/null || [ $i -gt 20 ]; do sleep 1; i=$((i + 1)); done'
    as_root env ASSUME_ALWAYS_YES=yes pkg install mesa-dri mesa-libs libglvnd >"$work/log" 2>&1 || tail -3 "$work/log"
fi
"$b" -d "$system" -u root sh -c 'cat >/tmp/gpu.c && cc -I/usr/local/include -L/usr/local/lib -o /usr/local/bin/test-gpu \
    /tmp/gpu.c -lEGL -lgbm -lGL' <"$root/scripts/test-gpu.c" || failed=1
check "the PCI bus, as root" "read yes, write no, level 1 stays" "$(as_root test-gpu pci)"
as_root pw useradd plain
# This user is in no special group.
as_root su -m plain -c 'HOME=/tmp test-gpu' >"$work/drawn"
for line in "virgl (Apple .*), OpenGL 4.1, 4 samples" "no smoothing: error 0, red right, mixed no, other 0" \
    "4 samples: error 0, red right, mixed yes, other 0" \
    "4 samples in a texture: error 0, red right, mixed yes, other 0"; do
    check "drawing: ${line%%:*}" 1 "$(grep -cx "$line" "$work/drawn")"
done
"$b" stop "$system" </dev/null
check "drawing after a restart of the system" 4 "$(as_root test-gpu | grep -cE 'OpenGL 4.1|red right')"

"$b" stop "$system" </dev/null
"$b" stop other </dev/null
quiet gpu other
check "giving it to another system" "0 1" "$? $(said 'other has the GPU now')"
check "the first one has lost it" "$expected" "$(devices "$system")"
check "the other one has it" "dri drm" "$(devices other | cut -d' ' -f1-2)"
quiet remove --yes other
quiet import other "$work/small.tar"
check "a new system with an old name does not have it" "$expected" "$(devices other)"
quiet gpu
check "nobody has it after that" 1 "$(said 'no system has the GPU')"

"$b" stop
quiet gpu --off
check "removing it from the machine" 0 $?
check "status without it" 0 "$("$b" status | grep -c '^gpu')"
check "no graphics card any more" "none" "$(machine 'ls /dev/dri || echo none')"
check "no driver any more" 0 "$(machine kldstat | grep -c -e drm -e gpu)"

# The machine is more important than the GPU.
"$b" stop
quiet gpu "$system"
"$b" stop
mkdir "$work/bin"
cp "$b" "$work/bin/"
"$work/bin/bsdhop" start >"$work/log" 2>&1
check "a start without the library" "0 1" "$? $(said 'warning: the GPU does not work: cannot load')"
check "the owner works without the GPU" "$expected" "$(devices "$system")"
exit $failed

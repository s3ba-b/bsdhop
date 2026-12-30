#!/bin/sh
# Runs in FreeBSD as root. Installs the agent, the services that mount the shared
# directory and additional disks and load the driver for the GPU, and the program
# for separate systems with its service.
set -eu
source=$(cd "$(dirname "$0")" && pwd)
mkdir -p /usr/local/sbin /usr/local/etc/rc.d
install -m 755 "$source/bsdhop-agent" /usr/local/sbin/bsdhop-agent
install -m 755 "$source/bsdhop_agent.rc" /usr/local/etc/rc.d/bsdhop_agent
install -m 755 "$source/bsdhop_share.rc" /usr/local/etc/rc.d/bsdhop_share
install -m 755 "$source/bsdhop_disks.rc" /usr/local/etc/rc.d/bsdhop_disks
install -m 755 "$source/bsdhop_gpu.rc" /usr/local/etc/rc.d/bsdhop_gpu
install -m 755 "$source/bsdhop_systems.rc" /usr/local/etc/rc.d/bsdhop_systems
mkdir -p /usr/local/libexec
install -m 755 "$source/bsdhop-system.sh" /usr/local/libexec/bsdhop-system
# The modules work only with the kernel they were built for.
if [ -f "$source/modules/kernel" ] && [ "$(cat "$source/modules/kernel")" = "$(uname -v)" ]; then
    mkdir -p /usr/local/lib/bsdhop
    install -m 555 "$source"/modules/*.ko /usr/local/lib/bsdhop/
    install -m 644 "$source/modules/kernel" /usr/local/lib/bsdhop/kernel
fi
sysrc bsdhop_agent_enable=YES bsdhop_share_enable=YES bsdhop_disks_enable=YES bsdhop_gpu_enable=YES \
    bsdhop_systems_enable=YES
sync
# This script may be running through the agent itself. A detached restart lets
# it finish first; otherwise nothing would start the agent again.
/usr/sbin/daemon -f sh -c 'sleep 1; service bsdhop_agent restart'
echo "installed; the agent restarts in a moment"

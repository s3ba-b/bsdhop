#!/bin/sh
# Runs in FreeBSD as root. Installs the agent and the service that mounts the
# shared directory. Both start on every boot.
set -eu
source=$(cd "$(dirname "$0")" && pwd)
mkdir -p /usr/local/sbin /usr/local/etc/rc.d
install -m 755 "$source/bsdbox-agent" /usr/local/sbin/bsdbox-agent
install -m 755 "$source/bsdbox_agent.rc" /usr/local/etc/rc.d/bsdbox_agent
install -m 755 "$source/bsdbox_share.rc" /usr/local/etc/rc.d/bsdbox_share
sysrc bsdbox_agent_enable=YES bsdbox_share_enable=YES
sync
# This script may be running through the agent itself. A detached restart lets
# it finish first; otherwise nothing would start the agent again.
/usr/sbin/daemon -f sh -c 'sleep 1; service bsdbox_agent restart'
echo "installed; the agent restarts in a moment"

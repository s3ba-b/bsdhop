#!/bin/sh
# Runs in FreeBSD as root. Installs the agent and starts it on every boot.
set -eu
source=$(cd "$(dirname "$0")" && pwd)
mkdir -p /usr/local/sbin /usr/local/etc/rc.d
install -m 755 "$source/bsdbox-agent" /usr/local/sbin/bsdbox-agent
install -m 755 "$source/bsdbox_agent.rc" /usr/local/etc/rc.d/bsdbox_agent
sysrc bsdbox_agent_enable=YES
service bsdbox_agent restart

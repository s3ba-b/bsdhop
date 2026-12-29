#!/bin/sh
# Collect in a directory everything that has to be installed in FreeBSD: the
# scripts and, if they have been built, the agent and the virtiofs modules.
# Usage: collect-guest.sh <directory>
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: collect-guest.sh <directory>}
agent=$root/agent/target/aarch64-unknown-freebsd/release/bsdhop-agent
cp -X "$root"/guest/*.sh "$root"/guest/*.rc "$target/"
[ ! -f "$agent" ] || cp -X "$agent" "$target/"
if [ -f "$root/modules/kernel" ]; then
    mkdir -p "$target/modules"
    cp -X "$root"/modules/kernel "$root"/modules/*.ko "$target/modules/"
fi

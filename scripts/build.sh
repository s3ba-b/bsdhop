#!/bin/sh
# Build bsdhop and sign it with the virtualization entitlement as bin/bsdhop.
# The new file replaces the old one in a single step, so a running machine
# is not disturbed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
swift build -c release --package-path "$root"
built=$(swift build -c release --package-path "$root" --show-bin-path)/bsdhop
mkdir -p "$root/bin"
cp "$built" "$root/bin/.bsdhop.new"
# Information for debuggers contains paths from this Mac.
strip -S "$root/bin/.bsdhop.new"
codesign -s - -f --entitlements "$root/bsdhop.entitlements" "$root/bin/.bsdhop.new"
mv "$root/bin/.bsdhop.new" "$root/bin/bsdhop"

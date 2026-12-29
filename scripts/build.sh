#!/bin/sh
# Build bsdbox and sign it with the virtualization entitlement as bin/bsdbox.
# The new file replaces the old one in a single step, so a running machine
# is not disturbed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
swift build -c release --package-path "$root"
built=$(swift build -c release --package-path "$root" --show-bin-path)/bsdbox
mkdir -p "$root/bin"
cp "$built" "$root/bin/.bsdbox.new"
codesign -s - -f --entitlements "$root/bsdbox.entitlements" "$root/bin/.bsdbox.new"
mv "$root/bin/.bsdbox.new" "$root/bin/bsdbox"

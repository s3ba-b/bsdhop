#!/bin/sh
# Build, sign with the virtualization entitlement, and run bsdbox.
# `swift run` is not used because it may rebuild the program and drop the entitlement.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
swift build --package-path "$root" >&2
program=$(swift build --package-path "$root" --show-bin-path)/bsdbox
codesign -s - -f --entitlements "$root/bsdbox.entitlements" "$program" >&2
exec "$program" "$@"

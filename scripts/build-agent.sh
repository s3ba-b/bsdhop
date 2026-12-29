#!/bin/sh
# Build the FreeBSD agent on macOS. Needs the Rust target aarch64-unknown-freebsd
# and sysroot/ (see guest/export-sysroot.sh and scripts/sync-image.sh).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
host=$(rustc -vV | sed -n 's/^host: //p')
lld=$(rustc --print sysroot)/lib/rustlib/$host/bin/gcc-ld/ld.lld

export CARGO_TARGET_AARCH64_UNKNOWN_FREEBSD_LINKER=/usr/bin/clang
export CARGO_ENCODED_RUSTFLAGS=$(printf '%s\037%s\037%s\037%s' \
    "-Clink-arg=--target=aarch64-unknown-freebsd16.0" \
    "-Clink-arg=--sysroot=$root/sysroot" \
    "-Clink-arg=-fuse-ld=$lld" \
    "--remap-path-prefix=$HOME=~")
cargo build --release --target aarch64-unknown-freebsd --manifest-path "$root/agent/Cargo.toml"

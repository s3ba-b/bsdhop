#!/bin/sh
# Runs in FreeBSD. Copies the files needed to link programs for FreeBSD
# to the EFI partition, where macOS can read them.
set -eu
cd /
files=$(ls usr/lib/*crt*.o usr/lib/libc_nonshared.a usr/lib/libssp_nonshared.a \
    usr/lib/libgcc.a usr/lib/libgcc_eh.a usr/lib/libcompiler_rt.a)
for name in c sys thr pthread m rt util gcc_s execinfo kvm memstat procstat devstat; do
    files="$files $(ls usr/lib/lib$name.so* lib/lib$name.so* 2>/dev/null || true)"
done
tar -czf /boot/efi/bsdbox/sysroot.tgz $files
ls -l /boot/efi/bsdbox/sysroot.tgz

#!/bin/sh
# Build bin/libbsdhop-gpu.dylib, which draws on the Mac what a FreeBSD system asks
# for. It holds virglrenderer with our fix (gpu/virglrenderer.patch), libepoxy and
# gpu/library.c. bsdhop loads it only when a system has the GPU.
#
# Meson is not needed: the few settings that it would find out are in gpu/config.h.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$root/gpu-src

fetch() { # name of the file, address, SHA-256
    if ! echo "$3  $work/$1" | shasum -a 256 -c - >/dev/null 2>&1; then
        echo "downloading $1"
        curl -fsSL -o "$work/$1" "$2"
        echo "$3  $work/$1" | shasum -a 256 -c - >/dev/null
    fi
    tar -xf "$work/$1" -C "$work"
}

mkdir -p "$work"
rm -rf "$work/virglrenderer-1.3.0" "$work/libepoxy-1.5.10" "$work/pyyaml-6.0.3" "$work/build"
# The address contains the SHA-1 of the file. The server of the authors does not
# allow automatic downloads.
fetch virglrenderer-1.3.0.tar.bz2 \
    https://snapshot.debian.org/file/168bf4f20928d601d72782c7fc9d60d18ede68da \
    088040d130eaa0458a978fe7867fbfb1fcf1fdff52bf3b27a00658828bc4189f
fetch libepoxy-1.5.10.tar.gz \
    https://github.com/anholt/libepoxy/archive/refs/tags/1.5.10.tar.gz \
    a7ced37f4102b745ac86d6a70a9da399cc139ff168ba6b8002b4d8d43c900c15
# Only a script of virglrenderer needs it, for the table of picture formats.
fetch pyyaml-6.0.3.tar.gz \
    https://files.pythonhosted.org/packages/source/p/pyyaml/pyyaml-6.0.3.tar.gz \
    d76623373421df22fb4cf8817020cbb7ef15c725b9d5e45f17e189bfc384190f
patch -s -d "$work/virglrenderer-1.3.0" -p1 <"$root/gpu/virglrenderer.patch"

mkdir -p "$work/build/objects" "$work/build/include/epoxy"
cp "$root/gpu/config.h" "$root/gpu/library.c" "$work/build/"
cd "$work"
epoxy=libepoxy-1.5.10
virgl=virglrenderer-1.3.0
util=$virgl/src/gallium/auxiliary/util
export PYTHONDONTWRITEBYTECODE=1
python3 $epoxy/src/gen_dispatch.py --source --header --srcdir=build --includedir=build/include/epoxy \
    $epoxy/registry/gl.xml
for table in u_format_gen.h:--enums u_format_table.c:; do
    PYTHONPATH=pyyaml-6.0.3/lib python3 $util/u_format_table.py $util/u_format.yaml ${table#*:} >build/${table%%:*}
done
sed -e 's/@VIRGL_MAJOR_VERSION@/1/' -e 's/@VIRGL_MINOR_VERSION@/3/' -e 's/@VIRGL_MICRO_VERSION@/0/' \
    $virgl/src/virgl-version.h.meson >build/include/virgl-version.h

# The commands come from FreeBSD, so the checks of the code itself (assert) stay,
# and the compiler adds its own.
common="-std=gnu11 -O2 -mmacosx-version-min=13.0 -fvisibility=hidden -fno-strict-aliasing -w
    -fstack-protector-strong -D_FORTIFY_SOURCE=2 -ftrivial-auto-var-init=zero
    -I$epoxy/include -Ibuild/include -Ibuild"
includes=
for directory in src src/drm/drm-uapi src/vrend src/venus src/drm src/proxy src/mesa src/mesa/compat \
    src/mesa/pipe src/mesa/util src/gallium/include src/gallium/auxiliary src/gallium/auxiliary/util; do
    includes="$includes -I$virgl/$directory"
done
{
    for file in dispatch_common.c; do echo "$epoxy/src/$file"; done
    echo build/gl_generated_dispatch.c
} >build/epoxy.txt
{
    sed -n "s,^ *'\(auxiliary/.*\.c\)'.*,$virgl/src/gallium/\1,p" $virgl/src/gallium/meson.build
    for file in anon_file bitscan hash_table os_file os_misc ralloc u_cpu_detect u_debug u_math; do
        echo "$virgl/src/mesa/util/$file.c"
    done
    for file in virgl_context virgl_fence virgl_resource virgl_util virglrenderer vrend/iov vrend/vrend_blitter \
        vrend/vrend_debug vrend/vrend_decode vrend/vrend_formats vrend/vrend_object vrend/vrend_renderer \
        vrend/vrend_shader vrend/vrend_tweaks vrend/vrend_winsys; do
        echo "$virgl/src/$file.c"
    done
    echo build/u_format_table.c
    echo build/library.c
} >build/virgl.txt

compile() { # list of files, options
    echo "$common $2" >"$1.options"
    xargs -P 4 -n 1 sh -c 'exec clang "@$1.options" -c "$2" -o "build/objects/$(echo "$2" | tr / _).o"' _ "$1" <"$1"
}
printf '#define ENABLE_GLX 0\n#define ENABLE_EGL 0\n#define ENABLE_X11 0\n#define EPOXY_PUBLIC extern\n' >build/epoxy-config.h
# On macOS, one type of OpenGL is a pointer, and libepoxy treats it as a number.
compile build/epoxy.txt "-Wno-int-conversion -include build/epoxy-config.h -I$epoxy/src"
compile build/virgl.txt "-imacros build/config.h -DHAVE_CONFIG_H=1 $includes"

mkdir -p "$root/bin"
clang -dynamiclib -mmacosx-version-min=13.0 -Wl,-dead_strip -exported_symbols_list "$root/gpu/exports.txt" \
    -install_name @rpath/libbsdhop-gpu.dylib -framework OpenGL -o build/libbsdhop-gpu.dylib build/objects/*.o
strip -S -x build/libbsdhop-gpu.dylib
codesign -s - -f build/libbsdhop-gpu.dylib
mv build/libbsdhop-gpu.dylib "$root/bin/libbsdhop-gpu.dylib"
ls -l "$root/bin/libbsdhop-gpu.dylib"

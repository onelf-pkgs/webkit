#!/bin/sh
# Builds the WebKitGTK dependency set for this machine's architecture
# into dist/:
#
#   webkit-<arch>.onelf, webkit-<arch>.onelf.blake3
#
# The set is a tree as `onelf sysroot pack-set` takes it: lib/ with
# libwebkit2gtk-4.1, libjavascriptcoregtk-4.1, the WebKit helper
# executables and injected bundle under lib/webkit2gtk-4.1/, and every
# library they need apart from glibc and GL, plus the GIO TLS modules
# libsoup loads. Each .onelf is that tree packed, with its BLAKE3 in a
# .blake3 beside it.
#
# Usage: build.sh
#
# Runs as root in a Void Linux (glibc) container with this directory as
# the working directory and onelf on PATH. JOBS caps the parallel
# compile jobs; WebKit's largest translation units want several
# gigabytes each, so keep it modest on small machines.
set -eu
cd "$(dirname "$0")"

arch=$(uname -m)
case $arch in
x86_64 | aarch64) ;;
*)
    echo "unsupported architecture: $arch" >&2
    exit 1
    ;;
esac

xbps-install -Syu xbps > /dev/null
xbps-install -Syu > /dev/null
xbps-install -y \
    base-devel cmake ninja pkg-config \
    python3 ruby gperf flex bison unifdef \
    clang lld wayland-protocols \
    gtk+3-devel libsoup3-devel glib-devel cairo-devel pango-devel \
    atk-devel at-spi2-core-devel gdk-pixbuf-devel harfbuzz-devel \
    icu-devel libjpeg-turbo-devel libpng-devel libwebp-devel \
    libavif-devel libxml2-devel libxslt-devel sqlite-devel \
    libsecret-devel libmanette-devel libtasn1-devel libgcrypt-devel \
    expat-devel fontconfig-devel freetype-devel lcms2-devel \
    libepoxy-devel libdrm-devel libglvnd-devel wayland-devel \
    zlib-devel libseccomp-devel \
    gstreamer1-devel gst-plugins-base1-devel gst-plugins-bad1-devel \
    enchant2-devel \
    woff2-devel \
    bubblewrap xdg-dbus-proxy gst-plugins-good1 hyphen \
    findutils file curl tar xz zstd > /dev/null

toml() {
    python3 -c '
import sys, tomllib
value = tomllib.load(open("package.toml", "rb"))
for key in sys.argv[1].split("."):
    value = value[key]
print(value)
' "$1"
}

# fetch <source>: download a source into build/src once, and check it.
fetch() {
    version=$(toml "sources.$1.version")
    url=$(toml "sources.$1.url" | sed "s/{version}/$version/g")
    file=build/src/${url##*/}
    mkdir -p build/src
    if [ ! -f "$file" ]; then
        curl -fL --retry 3 -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    echo "$(toml "sources.$1.sha256")  $file" | sha256sum -c - > /dev/null
    echo "$file"
}

source=$(fetch webkit)

root=$PWD
work=$root/build/work

# WebKit's unified-source translation units want several gigabytes of
# compiler memory each; cap the default so a many-core machine does not
# run out of RAM. JOBS overrides it.
cpus=$(nproc)
[ "$cpus" -gt 6 ] && cpus=6
jobs=${JOBS:-$cpus}

# The compile tree survives reruns so an interrupted build resumes;
# only the extracted source and the install outputs are refreshed.
mkdir -p "$work"
rm -rf "$work/src" "$work/prefix" "$work/tree"
mkdir -p "$work/src"
tar -xJf "$source" -C "$work/src" --strip-components=1
cd "$work/src"

# The cuts pkgforge-dev's webkit2gtk-4.1-mini applies to the Arch
# package: no FTL JIT tier (JavaScript still JITs through DFG), no
# WebGL, WebDriver, minibrowser, speech or developer features. WebRTC
# is off too: it is the only consumer of the GStreamer bad plugins and
# friends, and an export helper does not need it.
#
# The DEVELOPER_MODE guards come out so WEBKIT_EXEC_PATH and
# WEBKIT_INJECTED_BUNDLE_PATH are honored in a release build; the set
# is mounted somewhere else on every host, so the compiled-in paths
# cannot be right. The JSC patches follow from ENABLE_FTL_JIT=OFF:
# unified source groups reshuffle and two declarations that FTL used to
# pull in have to be named explicitly.
sed -i 's|#if ENABLE(DEVELOPER_MODE)|#if 1|' \
    Source/WebKit/Shared/glib/ProcessExecutablePathGLib.cpp \
    Source/WebKit/UIProcess/Launcher/glib/BubblewrapLauncher.cpp
sed -i '/#include "CodeBlock.h"/a #include "CompilationResult.h"' \
    Source/JavaScriptCore/runtime/ScriptExecutable.cpp
sed -i 's|^#if !PLATFORM(PLAYSTATION) && ENABLE(JIT)$|#if !PLATFORM(PLAYSTATION) \&\& ENABLE(JIT) \&\& ENABLE(B3_JIT)|' \
    Source/JavaScriptCore/wasm/WasmAddressType.h \
    Source/JavaScriptCore/wasm/WasmAddressType.cpp

# With Clang each helper gets a prefix header of its own, and two of them
# lean on includes that only a WebRTC build brings in.
sed -i '/#include "GPUConnectionToWebProcess.h"/i #include <WebCore/VideoFrame.h>' \
    Source/WebKit/WebKitGPUProcessPrefix.h
sed -i '/#include "NetworkConnectionToWebProcessMessages.h"/i \
#include <WebCore/BlobPart.h>\
#include <WebCore/CaptureDeviceWithCapabilities.h>\
#include <WebCore/ResourceLoadStatistics.h>' \
    Source/WebKit/WebKitWebProcessPrefix.h

# Upstream prefers Clang, and its output is smaller. JITted code crashes
# under CET, and the size cuts match the rest of the org's packages.
export CC=clang CXX=clang++
export CFLAGS="-fcf-protection=none -fno-exceptions -fno-asynchronous-unwind-tables"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-fuse-ld=lld"

cmake -S . -B "$work/build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$work/prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_LIBEXECDIR=lib \
    -DCMAKE_SKIP_RPATH=ON \
    -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF \
    -DPORT=GTK \
    -DUSE_GTK4=OFF -DUSE_SOUP2=OFF \
    -DENABLE_DOCUMENTATION=OFF -DENABLE_MINIBROWSER=OFF \
    -DENABLE_INTROSPECTION=OFF -DENABLE_GTK_DOC=OFF \
    -DENABLE_SPEECH_SYNTHESIS=OFF -DUSE_FLITE=OFF \
    -DENABLE_FTL_JIT=OFF -DENABLE_JAVASCRIPT_SHELL=OFF \
    -DENABLE_SAMPLING_PROFILER=OFF -DENABLE_WEBDRIVER=OFF \
    -DUSE_SYSPROF_CAPTURE=OFF -DENABLE_WEBGL=OFF \
    -DENABLE_JOURNALD_LOG=OFF -DENABLE_WEB_RTC=OFF \
    -DUSE_JPEGXL=OFF -DUSE_LIBBACKTRACE=OFF -DUSE_WOFF2=ON \
    -DUSE_LIBHYPHEN=OFF

cmake --build "$work/build" --parallel "$jobs"
cmake --install "$work/build"
cd "$root"

# The set tree: the install prefix flattened to its root, like every
# other set. CMAKE_INSTALL_PREFIX is the tree's root already, so lib/
# and share/ land where the set expects them. pkgconfig, cmake data,
# static archives, headers and the WebKitGTK .mo translations are
# build leftovers no launch reads.
tree=$work/tree
rm -rf "$tree"
mkdir -p "$tree/lib" "$tree/share"
cp -a "$work/prefix/lib/." "$tree/lib/"
if [ -d "$work/prefix/share" ]; then
    cp -a "$work/prefix/share/." "$tree/share/"
    rm -rf "$tree/share/locale"
fi
find "$tree" \( -name '*.pc' -o -name '*.a' -o -name '*.la' -o -name '*.cmake' -o -name 'pkgconfig' -o -name 'cmake' \) -exec rm -rf {} + 2>/dev/null || :

# libsoup reaches TLS through GLib's TLS modules, which are dlopened
# from gio/modules. The built-in gio rule wires GIO_MODULE_DIR at
# launch, so carrying the modules here is enough.
if [ -d /usr/lib/gio/modules ]; then
    mkdir -p "$tree/lib/gio/modules"
    for module in libgiognutls.so libgiolibproxy.so libgiognomeproxy.so; do
        [ -e "/usr/lib/gio/modules/$module" ] && \
            cp -L "/usr/lib/gio/modules/$module" "$tree/lib/gio/modules/"
    done
fi

# glibc stays with the package that uses the set; everything else a
# library or helper in the tree needs is copied in. The WebKit*
# executables count as objects too: their own DT_NEEDED entries can
# name libraries no shared object reaches.
is_glibc() {
    case $1 in
    ld-linux*.so.* | libc.so.* | libm.so.* | libmvec.so.* | libpthread.so.* | \
        libdl.so.* | librt.so.* | libresolv.so.* | libutil.so.* | libanl.so.*)
        return 0
        ;;
    esac
    return 1
}

set -- /usr/lib/ld-linux-*.so.*
loader=$1

# GL comes from the host or from the GL build a package pins. A set that
# carries any of it passes for a GL stack, and the runtime then never
# fetches that build. libgbm and libdrm do not count as one and stay,
# since WebKit links them and a host may lack them.
is_gl() {
    case $1 in
    libGL.so.* | libGLX.so.* | libEGL.so.* | libGLdispatch.so.* | libOpenGL.so.* | \
        libGLESv*.so.*)
        return 0
        ;;
    esac
    return 1
}

# close <tree>: copy into <tree>/lib every library its objects need.
close() {
    while :; do
        added=0
        find "$1/lib" \( -name '*.so*' -o -name 'WebKit*' \) -type f > "$work/objects"
        while read -r object; do
            "$loader" --library-path "$1/lib:/usr/lib" --list "$object" > "$work/list" 2>/dev/null || continue
            awk '$2 == "=>" && $3 ~ /^\// { print $1, $3 }' "$work/list" > "$work/needs"
            while read -r soname path; do
                # An executable lists its loader by path, not by soname.
                case $soname in
                */*) continue ;;
                esac
                if is_glibc "$soname" || is_gl "$soname" || [ -e "$1/lib/$soname" ]; then
                    continue
                fi
                cp -L "$path" "$1/lib/$soname"
                added=1
            done < "$work/needs"
        done < "$work/objects"
        [ "$added" -eq 1 ] || break
    done
}

close "$tree"

# GTK and gdk-pixbuf reach their loaders, input-method modules, print
# backends and the ICU data package through dlopen and compiled-in
# paths, so the dependency walk above never saw them. Carry the module
# trees with their caches; the caches name absolute /usr/lib paths
# that would resolve to the host's incompatible modules again, so
# rewrite them cache-relative. onelf-rt absolutises relative module
# paths against the set at launch through GDK_PIXBUF_MODULE_FILE and
# GTK_IM_MODULE_FILE.
for base in gdk-pixbuf-2.0 gtk-3.0; do
    src=$(ls -d /usr/lib/$base/*/ 2>/dev/null | head -n 1)
    [ -n "$src" ] || continue
    mkdir -p "$tree/lib/$base"
    cp -a "$src" "$tree/lib/$base/"
done
for cache in "$tree"/lib/gdk-pixbuf-2.0/*/loaders.cache; do
    [ -e "$cache" ] || continue
    sed -i 's|"/[^"]*/\([^"]*\.so\)"|"loaders/\1"|g' "$cache"
done
for cache in "$tree"/lib/gtk-3.0/*/immodules.cache; do
    [ -e "$cache" ] || continue
    sed -i 's|"/[^"]*/\([^"]*\.so\)"|"immodules/\1"|g' "$cache"
done

# WebKit's ICU is the stub-data build: the real tables live in the
# icudt*.dat package, found through ICU_DATA. Carry the one WebKit links
# and let the runtime rule name the directory, since the compiled-in
# /usr/share/icu path is the host's. Void may link libxml2 and harfbuzz
# to an older ICU, but what they take from it needs no data file.
icu=$(readelf -d "$tree/lib/libjavascriptcoregtk-4.1.so.0" |
    sed -n 's/.*\[libicuuc\.so\.\([0-9]*\)\].*/\1/p')
mkdir -p "$tree/share/icu"
cp /usr/share/icu/"$icu".*/icudt"$icu"*.dat "$tree/share/icu/"

# The loaders the walks above just added can name libraries nothing
# else reaches (librsvg for the SVG pixbuf loader, libwmf for io-wmf).
close "$tree"

find "$tree/lib" -name '*.so*' -type f -exec strip --strip-unneeded {} +
find "$tree/lib" -name 'WebKit*' -type f -exec strip --strip-unneeded {} + 2>/dev/null || :

rm -rf dist
mkdir -p dist
out=dist/webkit-$arch.onelf
onelf sysroot pack-set "$tree" -o "$out" --name webkit | tee "$work/pack.log"
hash=$(grep -o '[0-9a-f]\{64\}' "$work/pack.log" | tail -n 1)
if [ -z "$hash" ]; then
    echo "pack-set printed no hash for $out" >&2
    exit 1
fi
echo "$hash" > "$out.blake3"

ls -l dist

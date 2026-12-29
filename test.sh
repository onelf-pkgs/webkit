#!/bin/sh
# Verifies the WebKitGTK set build.sh packed. Runs in the same
# container, right after it.
#
# Usage: test.sh
set -eu
cd "$(dirname "$0")"

arch=$(uname -m)

packed=dist/webkit-$arch.onelf
onelf verify "$packed"

list=$(onelf list "$packed")
for path in \
    "lib/libwebkit2gtk-4.1.so.0" \
    "lib/libjavascriptcoregtk-4.1.so.0" \
    "lib/webkit2gtk-4.1/WebKitWebProcess" \
    "lib/webkit2gtk-4.1/WebKitNetworkProcess" \
    "lib/gio/modules/libgiognutls.so" \
    "lib/gtk-3.0/3.0.0/printbackends/libprintbackend-file.so" \
    "share/icu/icudt"
do
    case $list in
    *"$path"*) : ;;
    *)
        echo "the set is missing $path" >&2
        exit 1
        ;;
    esac
done

# A GL library in the set keeps the runtime from fetching the GL build a
# package pins, which leaves a host without drivers with no Vulkan.
case $list in
*lib/libGL.so* | *lib/libEGL.so* | *lib/libGLESv2.so* | *lib/libvulkan.so*)
    echo "the set carries a GL library, which belongs to the host" >&2
    exit 1
    ;;
esac

# The injected bundle is what the WebProcess loads; its exact directory
# is whatever the install laid out, so look for the file by name.
case $list in
*injected-bundle*.so*) : ;;
*)
    echo "the set is missing the injected bundle" >&2
    exit 1
    ;;
esac

# The runtime joins each module path in a cache onto the cache's own
# directory, so every path must be relative and name a module the set
# carries from there.
extract=$(mktemp -d)
trap 'rm -rf "$extract"' EXIT
onelf extract "$packed" -o "$extract" > /dev/null
for cache in "$extract"/lib/gdk-pixbuf-2.0/*/loaders.cache "$extract"/lib/gtk-3.0/*/immodules.cache; do
    modules=$(sed -n 's/^"\([^"]*\.so\)"[[:space:]]*$/\1/p' "$cache")
    if [ -z "$modules" ]; then
        echo "${cache#"$extract"/} names no modules" >&2
        exit 1
    fi
    for module in $modules; do
        if [ ! -f "$(dirname "$cache")/$module" ]; then
            echo "${cache#"$extract"/} names $module, which is not beside it" >&2
            exit 1
        fi
    done
done

echo "webkit-$arch: verify, contents and caches ok"

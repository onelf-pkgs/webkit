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
    "lib/webkit2gtk-4.1/WebKitNetworkProcess"
do
    case $list in
    *"$path"*) : ;;
    *)
        echo "the set is missing $path" >&2
        exit 1
        ;;
    esac
done

# The injected bundle is what the WebProcess loads; its exact directory
# is whatever the install laid out, so look for the file by name.
case $list in
*injected-bundle*.so*) : ;;
*)
    echo "the set is missing the injected bundle" >&2
    exit 1
    ;;
esac

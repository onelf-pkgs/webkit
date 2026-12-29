# webkit

[WebKitGTK 4.1](https://webkitgtk.org) built for
[onelf](https://github.com/QaidVoid/onelf), as a shared dependency set.

`[sysroot.sets.webkit]`, fetched at launch and shared by every package
that pins it, the same way the
[gtk3 set](https://github.com/onelf-pkgs/gtk) works. Applications
`dlopen` `libwebkit2gtk-4.1.so.0` for HTML rendering, printing and
snapshots; only entrypoints that select the set ever download it.

## What the set holds

- `libwebkit2gtk-4.1.so.0` and `libjavascriptcoregtk-4.1.so.0`;
- the `WebKitWebProcess` and `WebKitNetworkProcess` helpers and the
  injected bundle under `lib/webkit2gtk-4.1/`;
- the GIO TLS modules (`libgiognutls`, `libgiolibproxy`,
  `libgiognomeproxy`) libsoup loads for HTTPS;
- GTK's print backends and input methods and the gdk-pixbuf loaders,
  with caches that name them relative to themselves;
- the data file of the ICU that WebKit links, under `share/icu`;
- the closure of every library they need apart from glibc and GL,
  which comes from the host or from the GL build a package pins.

The build is the upstream tarball with the feature cuts
[pkgforge-dev's `webkit2gtk-4.1-mini`](https://github.com/pkgforge-dev/archlinux-pkgs-debloated/blob/main/webkit2gtk-4.1-mini.sh)
applies to the Arch package: no FTL JIT tier (the baseline and DFG tiers
stay, so JavaScript still JITs), no WebGL, WebDriver, minibrowser, speech,
WebRTC, documentation or introspection data. Two patches make
`WEBKIT_EXEC_PATH` and `WEBKIT_INJECTED_BUNDLE_PATH` work in a release
build, so the WebKit helpers run from wherever the set is mounted
instead of the compiled-in `/usr/lib` path.

A package using the set needs a runtime rule that points
`WEBKIT_EXEC_PATH` and `WEBKIT_INJECTED_BUNDLE_PATH` at the set's
helper and injected-bundle directories, and `ICU_DATA` at its
`share/icu`. The rule travels with the package recipe
(`[bundle] rules`), not with this repository.

WebKitGTK's Bubblewrap sandbox is not usable inside a set — the
sandboxed process could not find `bwrap` — so launches disable it with
`WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`, the escape hatch upstream
provides for exactly this. The WebProcess then renders unsandboxed;
it only ever sees content the application hands it.

Hyphenation dictionaries are not in the set: WebKit reads
`/usr/share/hyphen` from the host directly.

## Building

```sh
podman run --rm -v "$PWD:/src" -v "$(command -v onelf):/usr/local/bin/onelf:ro" -w /src \
  ghcr.io/void-linux/void-glibc:latest sh build.sh
```

Versions and hashes are in `package.toml`; the
[control repository](https://github.com/onelf-pkgs/.github) bumps them
when upstream releases.

Tagged `v<webkit version>-<release>`, where `release` counts rebuilds
of the recipe. Assets:

| Asset | Holds |
| --- | --- |
| `webkit-<arch>.onelf` | the set packed by `onelf sysroot pack-set` |
| `webkit-<arch>.onelf.blake3` | its BLAKE3, what a recipe pins |

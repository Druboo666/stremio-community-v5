#!/bin/bash
# Adds motion interpolation to the bundled mpv (run after ./fetch-deps.sh).
#
# IINA's libmpv has no VapourSynth filter and is older, so this builds mpv with
# it, against the IINA libraries already in vendor/mpv-libs. mpv 0.42 needs a newer
# libplacebo than IINA has, so that is built too and linked into libmpv. It adds:
#   libinterpolation.dylib   interpolation/interpolation.c, replaces VSScript + Python
#   libvapoursynth*.dylib    VapourSynth core and built-in filters (PyPI wheel, LGPL-2.1)
#   libmvtools.dylib         MVTools and its FFTW (PyPI wheel, GPL-2.0)
#   libsvpflow1/2_vs.dylib   open-svpflow, an open-source SVPflow (PyPI wheel, Apache-2.0)
# Only headers are taken from the conda-forge packages. Builds for this Mac's
# architecture; needs the Command Line Tools and a Python 3.14 or newer.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
LIBS="$ROOT/vendor/mpv-libs"
MPV_TAG="v0.42.0"
PLACEBO="7.387.0"
A="$(uname -m)"
PY="${PYTHON:-python3}"
[ "$A" = x86_64 ] || { echo "Only tested and pinned for Intel Macs so far"; exit 1; }
"$PY" -I -c 'import compression.zstd' 2>/dev/null || { echo "Needs Python 3.14+ (set PYTHON=/path/to/python3)"; exit 1; }
[ -f "$LIBS/libmpv.2.dylib" ] || { echo "Run ./fetch-deps.sh first"; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
DL="$ROOT/vendor/build-mpv-downloads"  # kept, so a rebuild downloads nothing
mkdir -p "$DL" "$TMP/pc" "$TMP/hdr" "$TMP/mpv" "$TMP/tools" "$TMP/lib" "$TMP/placebo"

get() { # sha256 url name
  [ -f "$DL/$3" ] || curl -fsSL -o "$DL/$3" "$2"
  echo "$1  $DL/$3" | shasum -a 256 -c - >/dev/null || { rm -f "$DL/$3"; echo "Checksum mismatch: $2"; exit 1; }
}
echo "==> Downloading"
. "$ROOT/interpolation/downloads.sh"

echo "==> Preparing"
"$PY" -m venv "$TMP/tools"
"$TMP/tools/bin/pip" -q --disable-pip-version-check install --no-index --find-links "$DL" meson ninja pkgconf
tar -xzf "$DL/mpv-0.42.0.tar.gz" -C "$TMP/mpv" --strip-components=1
# 0.42 uses a class here that it only compiles with Vulkan; its parent class does the same job.
sed -i '' 's/layer as? MetalLayer/layer as? CAMetalLayer/' "$TMP/mpv/video/out/mac/view.swift"
# It also looks for VapourSynth by name now. Ours sits next to libmpv.
sed -i '' 's/"libvapoursynth-script.dylib"/"@loader_path\/libinterpolation.dylib"/' "$TMP/mpv/video/filter/vf_vapoursynth.c"
grep -q '@loader_path/libinterpolation.dylib' "$TMP/mpv/video/filter/vf_vapoursynth.c"
tar -xzf "$DL/libplacebo.tar.gz" -C "$TMP/placebo" --strip-components=1
for m in fast_float glad jinja markupsafe vulkan-headers; do
  mkdir -p "$TMP/placebo/3rdparty/$m"
  tar -xzf "$DL/$m.tar.gz" -C "$TMP/placebo/3rdparty/$m" --strip-components=1
done
mv "$TMP/placebo/3rdparty/vulkan-headers" "$TMP/placebo/3rdparty/Vulkan-Headers"  # headers only, Vulkan stays off
"$PY" -I "$ROOT/interpolation/headers.py" "$TMP/hdr" "$DL"/*.conda "$DL"/*.whl "$DL/libbluray.tar.xz"
I="$TMP/hdr/include"
cp "$DL/uchardet.h" "$I/"
sed -i '' 's/\(define JPEG_LIB_VERSION *\)80/\162/' "$I/jconfig.h"  # IINA builds libjpeg-turbo with the v6b ABI

pc() { # name version library cflags
  printf 'includedir=%s\nName: %s\nDescription: %s\nVersion: %s\nLibs: %s\nCflags: -I%s %s\n' \
    "$I" "$1" "$1" "$2" "$3" "$I" "${4:-}" > "$TMP/pc/$1.pc"
}
current() { otool -arch "$A" -L "$1" | sed -n '2s/.*current version \([0-9.]*\)).*/\1/p'; }
for l in avcodec avdevice avfilter avformat avutil swresample swscale; do
  f=$(ls "$LIBS"/lib$l.*.dylib); pc "lib$l" "$(current "$f")" "$f"
done
pc libass 0.17.4 "$LIBS/libass.9.dylib"
pc luajit 2.1.0 "$LIBS/libluajit-5.1.2.dylib" "-I$I/luajit-2.1"
pc mujs 1.3.0 "$LIBS/libmujs.dylib"
pc lcms2 2.18 "$LIBS/liblcms2.2.dylib"
pc libarchive 3.8.0 "$LIBS/libarchive.13.dylib"
pc libbluray 1.4.0 "$LIBS/libbluray.3.dylib"
pc uchardet 0.0.8 "$LIBS/libuchardet.0.dylib" "-I$I"
pc rubberband 4.0.0 "$LIBS/librubberband.3.dylib"
pc zimg 3.0.0 "$LIBS/libzimg.2.dylib"
pc libjpeg 62.4.0 "$LIBS/libjpeg.62.dylib"
pc vapoursynth 82 ""
pc vapoursynth-script 82 "$TMP/lib/libinterpolation.dylib"

echo "==> Interpolation library"
clang -O2 -Wall -Wno-unused-parameter -arch "$A" -mmacosx-version-min=11.0 -dynamiclib -fvisibility=hidden \
  -DVS_CORE_EXPORTS -DVSSCRIPT_EXPORTS -I "$I" interpolation/interpolation.c \
  -install_name @rpath/libinterpolation.dylib -o "$TMP/lib/libinterpolation.dylib"

export PATH="$TMP/tools/bin:$PATH" PKG_CONFIG_LIBDIR="$TMP/pc" MACOSX_DEPLOYMENT_TARGET=11.0
log="$TMP/mpv.log"
build() { "$@" >> "$log" 2>&1 || { tail -40 "$log"; cp "$log" "${TMPDIR:-/tmp}/build-mpv.log"; exit 1; }; }
echo "==> libplacebo $PLACEBO"
# Same features as IINA's: OpenGL and lcms2. Vulkan is not used on macOS here.
build meson setup "$TMP/pl" "$TMP/placebo" --prefix "$TMP/plout" --libdir lib -Dbuildtype=release -Ddefault_library=static \
  -Dvulkan=disabled -Dopengl=enabled -Dglslang=disabled -Dshaderc=disabled -Dlcms=enabled -Ddovi=enabled -Dlibdovi=disabled \
  -Dxxhash=disabled -Dunwind=disabled -Ddemos=false -Dtests=false
build meson install -C "$TMP/pl"
export PKG_CONFIG_LIBDIR="$TMP/pc:$TMP/plout/lib/pkgconfig"

echo "==> mpv $MPV_TAG"
{ meson setup "$TMP/build" "$TMP/mpv" -Dbuildtype=release -Ddefault_library=shared -Dlibmpv=true -Dcplayer=false \
    -Dmacos-cocoa-cb=disabled -Dmacos-touchbar=disabled -Dmacos-media-player=disabled -Dmanpage-build=disabled \
    -Dtests=false -Dlua=luajit -Djavascript=enabled -Dlcms2=enabled -Dvulkan=disabled -Dgl=enabled -Dzimg=enabled -Dlibcurl=disabled \
    -Dlibbluray=enabled -Dlibarchive=enabled -Duchardet=enabled -Djpeg=enabled -Drubberband=enabled \
    -Dvapoursynth=enabled "-Dswift-flags=-target $A-apple-macosx11.0" &&
  meson compile -C "$TMP/build"; } >> "$log" 2>&1 || { tail -40 "$log"; cp "$log" "${TMPDIR:-/tmp}/build-mpv.log"; exit 1; }

echo "==> Installing into vendor/mpv-libs"
cp "$TMP/build/libmpv.2.dylib" "$TMP/lib/"
cp "$TMP"/hdr/lib/*.dylib "$TMP/lib/"
chmod u+w "$TMP"/lib/*
install_name_tool -id @rpath/libmpv.2.dylib "$TMP/lib/libmpv.2.dylib"
otool -L "$TMP/lib/libmpv.2.dylib" | awk '/mpv-libs\// {print $1}' | while read -r p; do
  install_name_tool -change "$p" "@rpath/$(basename "$p")" "$TMP/lib/libmpv.2.dylib"
done
otool -l "$TMP/lib/libmpv.2.dylib" | awk '/LC_RPATH/ {f=1} f && / path / {print $2; f=0}' | while read -r r; do
  install_name_tool -delete_rpath "$r" "$TMP/lib/libmpv.2.dylib"
done
old=$(otool -L "$TMP/lib/libmvtools.dylib" | awk '/libfftw3f/ {print $1}')
install_name_tool -id @rpath/libmvtools.dylib -change "$old" @loader_path/libfftw3f.3.dylib "$TMP/lib/libmvtools.dylib"
install_name_tool -id @rpath/libfftw3f.3.dylib "$TMP/lib/libfftw3f.3.dylib"
strip -x "$TMP/lib/libmpv.2.dylib" 2>/dev/null
codesign --force --sign - "$TMP"/lib/*.dylib 2>/dev/null
cp "$TMP"/lib/*.dylib "$LIBS/"
rm -f "$LIBS/libplacebo.360.dylib"  # now inside libmpv
mkdir -p vendor/licenses && cp "$TMP"/hdr/licenses/* vendor/licenses/
cp "$TMP/placebo/LICENSE" vendor/licenses/libplacebo-LICENSE
echo "==> Done"

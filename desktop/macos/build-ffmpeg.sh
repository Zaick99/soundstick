#!/bin/bash
# Builds a self-contained ffmpeg/ffprobe with only what SoundStick needs.
# Needs: brew install x264 webp opus lame mpg123 nasm meson ninja pkgconf
# Usage: build-ffmpeg.sh <output folder>
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
FFMPEG=9.1
FFMPEG_SHA=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
DAV1D=1.5.5
DAV1D_SHA=ca96b1d0ba3f01f55de7231d775892b64994ba061aaeeaaa4f662a390b3abf9e
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

fetch() { curl -fsSL --retry 3 -o "$2" "$1"; echo "$3  $2" | shasum -a 256 -c - >/dev/null; tar xf "$2"; }
fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG.tar.xz" ffmpeg.tar.xz "$FFMPEG_SHA" & A=$!
fetch "https://downloads.videolan.org/pub/videolan/dav1d/$DAV1D/dav1d-$DAV1D.tar.xz" dav1d.tar.xz "$DAV1D_SHA" & B=$!
wait $A; wait $B

# Only the static libraries are visible to the linker, so nothing points to Homebrew afterwards
mkdir -p deps/lib/pkgconfig
BREW=$(brew --prefix)
for lib in x264 webp webpmux webpdemux sharpyuv opus mp3lame mpg123; do cp -L "$BREW/lib/lib$lib.a" deps/lib/; done
(cd "dav1d-$DAV1D" && meson setup build --prefix="$WORK/deps" --libdir=lib --default-library=static --buildtype=release -Denable_tools=false -Denable_tests=false >/dev/null && ninja -C build install >/dev/null)
sed -E "s|^libdir=.*|libdir=$WORK/deps/lib|" "$BREW/opt/x264/lib/pkgconfig/x264.pc" > deps/lib/pkgconfig/x264.pc
sed -E "s|^libdir=.*|libdir=$WORK/deps/lib|" "$BREW/opt/opus/lib/pkgconfig/opus.pc" > deps/lib/pkgconfig/opus.pc
for pc in libwebp libwebpmux libwebpdemux libsharpyuv; do
  sed -E "s|^libdir=.*|libdir=$WORK/deps/lib|" "$BREW/opt/webp/lib/pkgconfig/$pc.pc" > "deps/lib/pkgconfig/$pc.pc"
done

cd "ffmpeg-$FFMPEG"
PKG_CONFIG_LIBDIR="$WORK/deps/lib/pkgconfig" ./configure --prefix="$WORK/out" \
  --pkg-config-flags=--static --extra-cflags="-I$BREW/opt/lame/include" --extra-ldflags="-L$WORK/deps/lib" --extra-libs="-lmpg123" \
  --disable-autodetect --disable-doc --disable-ffplay --disable-debug --enable-gpl --enable-zlib \
  --enable-libx264 --enable-libwebp --enable-libopus --enable-libmp3lame --enable-libdav1d > configure.log || { tail -30 configure.log ffbuild/config.log; exit 1; }
make -j"$(sysctl -n hw.ncpu)" ffmpeg ffprobe > make.log 2>&1 || { tail -40 make.log; exit 1; }
strip ffmpeg ffprobe
cp ffmpeg ffprobe "$OUT/"
if otool -L "$OUT/ffmpeg" "$OUT/ffprobe" | grep -E '/opt/|/usr/local/'; then echo "Not self-contained"; exit 1; fi

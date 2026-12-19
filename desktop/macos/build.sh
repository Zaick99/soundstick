#!/bin/bash
# Builds dist/SoundStick.app and the .dmg (Apple Silicon).
# Usage: desktop/macos/build.sh <folder with ffmpeg and ffprobe>
set -euo pipefail
FFMPEG_DIR=$(cd "$1" && pwd)
cd "$(dirname "$0")/../.."
VERSION=$(node -p 'require("./package.json").version')
NODE=v26.15.1
MIN_MACOS=${MIN_MACOS:-15.0}
APP=dist/SoundStick.app
RES=$APP/Contents/Resources
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
rm -rf dist/SoundStick.app dist/SoundStick-*.dmg
mkdir -p "$APP/Contents/MacOS" "$RES/runtime/yt-dlp" "$RES/app"

# Runtime, each file checked against the list published with it
(cd "$WORK"
  curl -fsSLO --retry 3 "https://nodejs.org/dist/$NODE/node-$NODE-darwin-arm64.tar.gz"
  curl -fsSL --retry 3 "https://nodejs.org/dist/$NODE/SHASUMS256.txt" | grep " node-$NODE-darwin-arm64.tar.gz$" | shasum -a 256 -c -
  tar xzf node-*.tar.gz) & A=$!
(cd "$WORK"
  BASE=https://github.com/yt-dlp/yt-dlp/releases/latest/download
  curl -fsSLO --retry 3 "$BASE/yt-dlp_macos.zip"
  curl -fsSL --retry 3 "$BASE/SHA2-256SUMS" | grep " yt-dlp_macos.zip$" | shasum -a 256 -c -) & B=$!
wait $A; wait $B
cp "$WORK/node-$NODE-darwin-arm64/bin/node" "$FFMPEG_DIR/ffmpeg" "$FFMPEG_DIR/ffprobe" "$RES/runtime/"
ditto -xk "$WORK/yt-dlp_macos.zip" "$RES/runtime/yt-dlp"

# The app itself
cp -R src public package.json package-lock.json LICENSE "$RES/app/"
mkdir "$RES/app/desktop" && cp desktop/parent.mjs desktop/THIRD-PARTY.md "$RES/app/desktop/"
(cd "$RES/app" && npm ci --omit=dev --no-fund --no-audit --loglevel=error)

# Icon and launcher
ICONSET=$WORK/AppIcon.iconset
mkdir "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s assets/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) assets/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"
sips -z 80 80 assets/icon.png --out "$RES/icon.png" >/dev/null
swiftc -O -swift-version 5 -target "arm64-apple-macos$MIN_MACOS" desktop/macos/main.swift -o "$APP/Contents/MacOS/SoundStick"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SoundStick</string>
  <key>CFBundleIdentifier</key><string>io.github.zaick99.soundstick</string>
  <key>CFBundleExecutable</key><string>SoundStick</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$RES/runtime/ffmpeg" "$RES/runtime/ffprobe"
codesign --force -s - "$APP"
codesign --verify --strict "$APP"

mkdir "$WORK/dmg" && cp -R "$APP" "$WORK/dmg/" && ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -quiet -volname SoundStick -srcfolder "$WORK/dmg" -format ULFO "dist/SoundStick-$VERSION-macos-arm64.dmg"
du -sh "$APP" dist/*.dmg

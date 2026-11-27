#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/Clash Route Watch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
export MACOSX_DEPLOYMENT_TARGET=13.0
art="$(mktemp -d)"
trap 'rm -rf "$art"' EXIT
for arch in arm64 x86_64; do
    xcrun --sdk macosx swiftc -O -target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
        -module-cache-path "${TMPDIR:-/tmp}/route-watch-swift-cache" \
        native/{App,Core,Monitor}.swift -o "$art/RouteWatch-$arch"
done
xcrun lipo -create "$art/RouteWatch-arm64" "$art/RouteWatch-x86_64" -output "$art/RouteWatch"
xcrun lipo "$art/RouteWatch" -verify_arch arm64 x86_64
mv "$art/RouteWatch" "$app/Contents/MacOS/RouteWatch"
python3 - "$app/Contents/Info.plist" <<'PY'
import plistlib,sys
from pathlib import Path
with open(sys.argv[1],'wb') as f:
    plistlib.dump(dict(CFBundleName='Clash Route Watch',CFBundleIdentifier='local.clashroutewatch.app',CFBundlePackageType='APPL',CFBundleExecutable='RouteWatch',CFBundleVersion='7',CFBundleShortVersionString='1.6',LSUIElement=True,LSMinimumSystemVersion='13.0',CFBundleDevelopmentRegion='en',CFBundleLocalizations=['en','zh-Hans'],CFBundleIconFile='Monitor',InitialConfig=str(Path('config.json').resolve())),f)
PY
xcrun swift -module-cache-path "${TMPDIR:-/tmp}/route-watch-swift-cache" native/Icon.swift "$art/icon.png"
python3 - "$art/icon.png" "$app/Contents/Resources/Monitor.icns" <<'PYICON'
import struct,sys
from pathlib import Path
png=Path(sys.argv[1]).read_bytes()
Path(sys.argv[2]).write_bytes(b'icns'+struct.pack('>I',16+len(png))+b'ic09'+struct.pack('>I',8+len(png))+png)
PYICON
codesign --force --sign - "$app"
codesign --verify --strict "$app"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    source scripts/clt-env.sh
fi
# Restricted build hosts may already run SwiftPM inside a sandbox.
build=(swift build -c release)
if [[ "${CADENCE_NESTED_SANDBOX:-${ORDERBOARD_NESTED_SANDBOX:-0}}" == 1 ]]; then
    build+=(--disable-sandbox)
fi
"${build[@]}" -debug-info-format none
bin=$("${build[@]}" --show-bin-path)
app=dist/Cadence.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Cadence" "$app/Contents/MacOS/Cadence"
iconset=.build/AppIcon.iconset
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
icon="$app/Contents/Resources/AppIcon.icns"
if ! iconutil -c icns "$iconset" -o "$icon"; then
    # Some sandboxed hosts cannot run the icon services helper. ICNS supports PNG chunks directly.
    python3 - "$iconset" "$icon" <<'PYTHON'
from pathlib import Path
from struct import pack
import sys

def chunk(tag, data):
    return pack(">4sI", tag, len(data) + 8) + data

images = []
for size, standard, retina in [(16, b"icp4", b"ic11"), (32, b"icp5", b"ic12"),
                               (128, b"ic07", b"ic13"), (256, b"ic08", b"ic14"),
                               (512, b"ic09", b"ic10")]:
    for suffix, tag in [("", standard), ("@2x", retina)]:
        png = Path(sys.argv[1], f"icon_{size}x{size}{suffix}.png").read_bytes()
        images.append(chunk(tag, png))
Path(sys.argv[2]).write_bytes(chunk(b"icns", b"".join(images)))
PYTHON
fi
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.jimmylau.Cadence</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Cadence</string>
    <key>CFBundleDisplayName</key><string>Cadence</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleExecutable</key><string>Cadence</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>zh-Hant</string><string>zh_CN</string><string>en</string></array>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
for lang in zh-Hans zh-Hant zh_CN en Base; do
    mkdir -p "$app/Contents/Resources/${lang}.lproj"
    cat > "$app/Contents/Resources/${lang}.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "Cadence";
"CFBundleName" = "Cadence";
STRINGS
    plutil -convert binary1 "$app/Contents/Resources/${lang}.lproj/InfoPlist.strings"
done
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
install -m 755 scripts/cadence dist/cadence
echo "$app"

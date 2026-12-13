#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    source scripts/clt-env.sh
fi
# Restricted build hosts may already run SwiftPM inside a sandbox.
if [[ "${ORDERBOARD_NESTED_SANDBOX:-0}" == 1 ]]; then
    swift package --disable-sandbox describe >/dev/null
fi
swift build -c release -debug-info-format none
bin=$(swift build -c release --show-bin-path)
app=dist/OrderBoard.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/OrderBoard" "$app/Contents/MacOS/OrderBoard"
iconset=.build/AppIcon.iconset
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.jimmylau.OrderBoard</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>OrderBoard</string>
    <key>CFBundleDisplayName</key><string>OrderBoard</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleExecutable</key><string>OrderBoard</string>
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
"CFBundleDisplayName" = "业务看板";
"CFBundleName" = "业务看板";
STRINGS
    plutil -convert binary1 "$app/Contents/Resources/${lang}.lproj/InfoPlist.strings"
done
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
install -m 755 scripts/orderboard dist/orderboard
echo "$app"

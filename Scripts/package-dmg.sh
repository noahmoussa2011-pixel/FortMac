#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BIN="$ROOT/.build/release/FortMac"
BOOT_SHIM="$ROOT/build/BootShim.dylib"
INPUT_SHIM="$ROOT/build/InputBridge.dylib"
RECIPES="$ROOT/Recipes/recipes.v1.json"
DEFAULT_PROFILE="$ROOT/Config/default-input-profile.json"

APP_DIR="$ROOT/build/FortMac.app"
DMG_STAGE="$ROOT/build/dmg-stage"
DMG_OUT="$ROOT/build/FortMac.dmg"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[[ -f "$BIN" ]]             || fail "Missing release binary $BIN (run 'swift build -c release --product FortMac')"
[[ -f "$BOOT_SHIM" ]]       || fail "Missing $BOOT_SHIM (run 'make shim')"
[[ -f "$INPUT_SHIM" ]]      || fail "Missing $INPUT_SHIM (run 'make input-shim')"
[[ -f "$RECIPES" ]]         || fail "Missing $RECIPES"
[[ -f "$DEFAULT_PROFILE" ]] || fail "Missing $DEFAULT_PROFILE"

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR" "$DMG_STAGE" "$DMG_OUT"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN" "$APP_DIR/Contents/MacOS/FortMac"
chmod 755 "$APP_DIR/Contents/MacOS/FortMac"

cp "$BOOT_SHIM" "$APP_DIR/Contents/Resources/BootShim.dylib"
cp "$INPUT_SHIM" "$APP_DIR/Contents/Resources/InputBridge.dylib"
cp "$RECIPES" "$APP_DIR/Contents/Resources/recipes.v1.json"
cp "$DEFAULT_PROFILE" "$APP_DIR/Contents/Resources/default-input-profile.json"

cat > "$APP_DIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>FortMac</string>
    <key>CFBundleExecutable</key>
    <string>FortMac</string>
    <key>CFBundleIdentifier</key>
    <string>com.fortmac.launcher</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>FortMac</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing FortMac.app (inside-out, SIP enabled)"
codesign --force --sign - "$APP_DIR/Contents/Resources/BootShim.dylib"
codesign --force --sign - "$APP_DIR/Contents/Resources/InputBridge.dylib"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaging $DMG_OUT"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/FortMac.app"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create \
    -volname "FortMac" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_OUT"

rm -rf "$DMG_STAGE"

echo "==> DMG ready"
ls -lh "$DMG_OUT"
shasum -a 256 "$DMG_OUT"

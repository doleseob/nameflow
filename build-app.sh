#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUTPUT_DIR="$PROJECT_DIR/dist"
BUILD_DIR="$PROJECT_DIR/.build/swift-build"
CACHE_DIR="$PROJECT_DIR/.build/spm-cache"
MODULE_DIR="$PROJECT_DIR/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="$MODULE_DIR"
export SWIFTPM_MODULECACHE_OVERRIDE="$MODULE_DIR"
cd "$PROJECT_DIR"
swift build -c release -debug-info-format none --disable-sandbox --scratch-path "$BUILD_DIR" --cache-path "$CACHE_DIR" -Xswiftc -module-cache-path -Xswiftc "$MODULE_DIR"
BIN_DIR="$(swift build -c release -debug-info-format none --disable-sandbox --scratch-path "$BUILD_DIR" --cache-path "$CACHE_DIR" --show-bin-path)"
APP_DIR="$OUTPUT_DIR/nameflow.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/NameFlow" "$APP_DIR/Contents/MacOS/NameFlow"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
for bundle in "$BIN_DIR"/NameFlow_*.bundle; do
    [ -d "$bundle" ] || continue
    ditto "$bundle" "$APP_DIR/Contents/Resources/$(basename "$bundle")"
done
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NameFlow</string>
<key>CFBundleIdentifier</key><string>local.personal.nameflow</string>
<key>CFBundleName</key><string>nameflow</string>
<key>CFBundleDisplayName</key><string>nameflow</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ja</string><string>ko</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleVersion</key><string>3</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticTermination</key><false/>
</dict></plist>
PLIST
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"
codesign --force --sign - "$APP_DIR"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$OUTPUT_DIR/nameflow-v1.2-macOS-$(uname -m).zip"
printf 'Built: %s\n' "$APP_DIR"

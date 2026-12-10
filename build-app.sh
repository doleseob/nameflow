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
VERSION="$(cat Tools/Version.txt)"
BUILD_NUMBER="$(cat Tools/BuildNumber.txt)"
UPDATE_KEY="$(cat Tools/UpdatePublicKey.txt)"
test -n "$UPDATE_KEY"
swift build -c release -debug-info-format none --disable-sandbox --scratch-path "$BUILD_DIR" --cache-path "$CACHE_DIR" -Xswiftc -module-cache-path -Xswiftc "$MODULE_DIR"
BIN_DIR="$(swift build -c release -debug-info-format none --disable-sandbox --scratch-path "$BUILD_DIR" --cache-path "$CACHE_DIR" --show-bin-path)"
APP_DIR="$OUTPUT_DIR/nameflow.app"
mkdir -p "$OUTPUT_DIR"
APP_STAGE="$(mktemp -d "$OUTPUT_DIR/.nameflow-build.XXXXXX")"
trap 'rm -rf "$APP_STAGE"' EXIT
APP_DIR="$APP_STAGE/nameflow.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/NameFlow" "$APP_DIR/Contents/MacOS/NameFlow"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
RESOURCE_BUNDLE="NameFlow_NameFlow.bundle"
ditto "$BIN_DIR/$RESOURCE_BUNDLE" "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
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
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
<key>NameFlowUpdatePublicKey</key><string>$UPDATE_KEY</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticTermination</key><false/>
</dict></plist>
PLIST
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"
if [[ -n "${APP_SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$APP_SIGN_IDENTITY" "$APP_DIR"
else
    codesign --force --sign - "$APP_DIR"
fi
codesign --verify --strict "$APP_DIR"
RELEASE_DIR="$OUTPUT_DIR/v$VERSION"
mkdir -p "$RELEASE_DIR"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$OUTPUT_DIR/nameflow-v$VERSION-macOS-$(uname -m).zip"
ditto "$APP_DIR" "$RELEASE_DIR/nameflow.app"
printf 'Built: %s\n' "$RELEASE_DIR/nameflow.app"

"$PROJECT_DIR/Tools/build-package.sh" "$RELEASE_DIR/nameflow.app"

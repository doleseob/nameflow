#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(cat "$PROJECT_DIR/Tools/Version.txt")"
BUILD="$(cat "$PROJECT_DIR/Tools/BuildNumber.txt")"
APP="${1:-$PROJECT_DIR/dist/v$VERSION/nameflow.app}"
OUTPUT_DIR="$PROJECT_DIR/dist"
ARCH="${PACKAGE_ARCH:-$(uname -m)}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD" =~ ^[0-9]+$ ]]
[[ "$ARCH" == "arm64" || "$ARCH" == "x86_64" || "$ARCH" == "universal" ]]
[[ -d "$APP" && ! -L "$APP" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" == "local.personal.nameflow" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" == "$VERSION" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")" == "$BUILD" ]]
/usr/bin/codesign --verify --strict "$APP"
mkdir -p "$OUTPUT_DIR"
STAGE="$(mktemp -d "$OUTPUT_DIR/.nameflow-package.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/root/Applications"
/usr/bin/ditto "$APP" "$STAGE/root/Applications/nameflow.app"
# Fixed install location prevents Installer from relocating a previous workspace copy.
cat > "$STAGE/components.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array><dict>
<key>RootRelativeBundlePath</key><string>Applications/nameflow.app</string>
<key>BundleIsRelocatable</key><false/>
<key>BundleHasStrictIdentifier</key><true/>
<key>BundleIsVersionChecked</key><true/>
<key>BundleOverwriteAction</key><string>upgrade</string>
</dict></array></plist>
PLIST
PACKAGE="$OUTPUT_DIR/nameflow-v$VERSION-macOS-$ARCH.pkg"
/usr/bin/pkgbuild --root "$STAGE/root" --component-plist "$STAGE/components.plist" \
    --scripts "$PROJECT_DIR/Tools/InstallerScripts" --identifier local.personal.nameflow.pkg \
    --version "$VERSION.$BUILD" --install-location / --ownership recommended "$STAGE/nameflow-component.pkg"
HOST_ARCH="$ARCH"
if [[ "$ARCH" == "universal" ]]; then HOST_ARCH="arm64,x86_64"; fi
cat > "$STAGE/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
<title>nameflow $VERSION</title>
<options customize="never" require-scripts="true" rootVolumeOnly="true" hostArchitectures="$HOST_ARCH"/>
<domains enable_localSystem="true" enable_currentUserHome="false" enable_anywhere="false"/>
<choices-outline><line choice="default"/></choices-outline>
<choice id="default" visible="false"><pkg-ref id="local.personal.nameflow.pkg"/></choice>
<pkg-ref id="local.personal.nameflow.pkg" version="$VERSION.$BUILD" onConclusion="none">nameflow-component.pkg</pkg-ref>
</installer-gui-script>
XML
if [[ -n "${INSTALLER_SIGN_IDENTITY:-}" ]]; then
    /usr/bin/productbuild --distribution "$STAGE/Distribution.xml" --package-path "$STAGE" --sign "$INSTALLER_SIGN_IDENTITY" --timestamp "$STAGE/nameflow.pkg"
else
    /usr/bin/productbuild --distribution "$STAGE/Distribution.xml" --package-path "$STAGE" "$STAGE/nameflow.pkg"
fi
/usr/sbin/pkgutil --expand-full "$STAGE/nameflow.pkg" "$STAGE/expanded"
[[ -x "$STAGE/expanded/nameflow-component.pkg/Payload/Applications/nameflow.app/Contents/MacOS/NameFlow" ]]
[[ ! -e "$STAGE/expanded/nameflow-component.pkg/Payload/Applications/nameflow.app/Contents/Helpers/UpdateInstaller" ]]
[[ -x "$STAGE/expanded/nameflow-component.pkg/Scripts/preinstall" && -x "$STAGE/expanded/nameflow-component.pkg/Scripts/postinstall" ]]
/usr/bin/codesign --verify --strict "$STAGE/expanded/nameflow-component.pkg/Payload/Applications/nameflow.app"
/usr/bin/ditto "$STAGE/nameflow.pkg" "$PACKAGE"
printf 'Built installer: %s\n' "$PACKAGE"

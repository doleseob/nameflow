#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHIVE="${1:?Specify the built archive or package}"
case "$ARCHIVE" in
    *.pkg) MANIFEST_NAME=nameflow-package-update ;;
    *.zip) MANIFEST_NAME=nameflow-update ;;
    *) echo "Expected a .pkg or .zip file." >&2; exit 1 ;;
esac
VERSION="$(cat Tools/Version.txt)"
BUILD="$(cat Tools/BuildNumber.txt)"
mkdir -p .build/module-cache
python3 - "$ARCHIVE" "$VERSION" "$BUILD" "$MANIFEST_NAME" <<'PY'
import hashlib
import json
import pathlib
import sys
archive = pathlib.Path(sys.argv[1])
manifest = {
    "version": sys.argv[2],
    "build": int(sys.argv[3]),
    "asset": archive.name,
    "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
    "notes": json.loads(pathlib.Path("Tools/ReleaseNotes.json").read_text()),
}
(archive.parent / (sys.argv[4] + ".json")).write_text(
    json.dumps(manifest, ensure_ascii=False, sort_keys=True) + "\n"
)
PY
MANIFEST="$(dirname "$ARCHIVE")/$MANIFEST_NAME.json"
SIGNATURE="$(dirname "$ARCHIVE")/$MANIFEST_NAME.sig"
KEY="$(swift -module-cache-path "$PWD/.build/module-cache" Tools/UpdateKeys.swift init)"
test "$KEY" = "$(cat Tools/UpdatePublicKey.txt)"
swift -module-cache-path "$PWD/.build/module-cache" Tools/UpdateKeys.swift sign "$MANIFEST" "$SIGNATURE"

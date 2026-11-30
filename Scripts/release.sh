#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/Resources/Info.plist")}"
TAG="v${VERSION#v}"
ZIP_PATH="${ROOT_DIR}/dist/SkillShelf-${TAG}.zip"

cd "${ROOT_DIR}"

echo "Running Swift tests..."
swift test

echo "Packaging SkillShelf ${TAG}..."
./Scripts/package_app.sh release

rm -f "${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${ROOT_DIR}/dist/SkillShelf.app" "${ZIP_PATH}"

SHA256="$(shasum -a 256 "${ZIP_PATH}" | awk '{print $1}')"
echo ""
echo "Release archive: ${ZIP_PATH}"
echo "SHA-256:         ${SHA256}"
echo ""
echo "Publish with:"
echo "  gh release create ${TAG} \"${ZIP_PATH}\" --title \"SkillShelf ${TAG}\" --generate-notes"

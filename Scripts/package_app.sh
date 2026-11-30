#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="release"
INSTALL_TO_APPLICATIONS=false

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_TO_APPLICATIONS=true
      ;;
    debug|release)
      CONFIG="$arg"
      ;;
  esac
done

APP_NAME="SkillShelf"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

# Auto-detect Developer ID Application identity unless SIGN_IDENTITY is explicitly set.
if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)"
fi

echo "Building SkillShelf (${CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${CONFIG}" --product SkillShelf
swift build -c "${CONFIG}" --product skillshelf-cli

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}/bin"

cp "${BIN_DIR}/SkillShelf" "${MACOS_DIR}/SkillShelf"
cp "${BIN_DIR}/skillshelf-cli" "${RESOURCES_DIR}/bin/skillshelf"
chmod +x "${MACOS_DIR}/SkillShelf" "${RESOURCES_DIR}/bin/skillshelf"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

ICONSET_TMP="$(mktemp -d)/AppIcon.iconset"
swift "${ROOT_DIR}/Scripts/generate_icon.swift" "${ICONSET_TMP}"
iconutil -c icns "${ICONSET_TMP}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_TMP}")"

echo -n "APPL????" > "${CONTENTS_DIR}/PkgInfo"

if [ -n "${SIGN_IDENTITY}" ]; then
  echo "Signing with: ${SIGN_IDENTITY}"
  codesign --force --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${RESOURCES_DIR}/bin/skillshelf"
  codesign --force --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${MACOS_DIR}/SkillShelf"
  codesign --force --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
  codesign --verify --deep --strict "${APP_BUNDLE}"
else
  echo "No Developer ID Application certificate found; using ad-hoc signing."
  codesign --force --sign - "${RESOURCES_DIR}/bin/skillshelf" >/dev/null 2>&1 || true
  codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
fi

echo "Packaged: ${APP_BUNDLE}"
echo "CLI binary: ${RESOURCES_DIR}/bin/skillshelf"

if [ "${INSTALL_TO_APPLICATIONS}" = true ]; then
  DEST_APP="/Applications/${APP_NAME}.app"
  rm -rf "${DEST_APP}"
  ditto "${APP_BUNDLE}" "${DEST_APP}"
  if [ -z "${SIGN_IDENTITY}" ]; then
    codesign --force --deep --sign - "${DEST_APP}" >/dev/null 2>&1 || true
  fi
  echo "Installed: ${DEST_APP}"
fi

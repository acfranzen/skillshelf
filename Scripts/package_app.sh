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
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}/bin" "${CONTENTS_DIR}/Frameworks"
sparkle="${CONTENTS_DIR}/Frameworks/Sparkle.framework"
ditto "${BIN_DIR}/Sparkle.framework" "$sparkle"

cp "${BIN_DIR}/SkillShelf" "${MACOS_DIR}/SkillShelf"
# Some SwiftPM toolchains add an absolute build-machine search path.
if otool -l "${MACOS_DIR}/SkillShelf" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | grep -Fxq "$BIN_DIR/PackageFrameworks"; then
  install_name_tool -delete_rpath "$BIN_DIR/PackageFrameworks" "${MACOS_DIR}/SkillShelf"
fi
cp "${BIN_DIR}/skillshelf-cli" "${RESOURCES_DIR}/bin/skillshelf"
chmod +x "${MACOS_DIR}/SkillShelf" "${RESOURCES_DIR}/bin/skillshelf"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

ICONSET_TMP="$(mktemp -d)/AppIcon.iconset"
swift "${ROOT_DIR}/Scripts/generate_icon.swift" "${ICONSET_TMP}"
iconutil -c icns "${ICONSET_TMP}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_TMP}")"

echo -n "APPL????" > "${CONTENTS_DIR}/PkgInfo"

sign_args=(--force --sign "${SIGN_IDENTITY:--}")
if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
  sign_args+=(--options runtime --timestamp)
else
  echo "Packaging an ad-hoc development build."
fi

# Sign nested code before sealing the surrounding framework and application.
sparkle_version="$sparkle/Versions/Current"
for target in "$sparkle_version"/XPCServices/*.xpc "$sparkle_version/Updater.app" \
    "$sparkle_version/Autoupdate" "$sparkle" "$RESOURCES_DIR/bin/skillshelf" "$APP_BUNDLE"; do
  codesign "${sign_args[@]}" "$target"
done
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Packaged: ${APP_BUNDLE}"
echo "CLI binary: ${RESOURCES_DIR}/bin/skillshelf"

if [ "${INSTALL_TO_APPLICATIONS}" = true ]; then
  DEST_APP="/Applications/${APP_NAME}.app"
  rm -rf "${DEST_APP}"
  ditto "${APP_BUNDLE}" "${DEST_APP}"
  codesign --verify --deep --strict "${DEST_APP}"
  echo "Installed: ${DEST_APP}"
fi

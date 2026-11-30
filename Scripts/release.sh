#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION=""
NOTARIZE=false
NOTARY_PROFILE="${NOTARY_PROFILE:-skillshelf-notary}"

for arg in "$@"; do
  case "$arg" in
    --notarize)
      NOTARIZE=true
      ;;
    *)
      VERSION="$arg"
      ;;
  esac
done

if [ -z "${VERSION}" ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/Resources/Info.plist")"
fi
TAG="v${VERSION#v}"
APP_BUNDLE="${ROOT_DIR}/dist/SkillShelf.app"
ZIP_PATH="${ROOT_DIR}/dist/SkillShelf-${TAG}.zip"

cd "${ROOT_DIR}"

echo "Running Swift tests..."
swift test

echo "Packaging SkillShelf ${TAG}..."
./Scripts/package_app.sh release

rm -f "${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

if [ "${NOTARIZE}" = true ]; then
  echo "Submitting ${ZIP_PATH} to Apple notarization (profile: ${NOTARY_PROFILE})..."
  notary_args=(--keychain-profile "${NOTARY_PROFILE}" --wait --output-format json)
  if [ -n "${NOTARY_KEYCHAIN:-}" ]; then notary_args+=(--keychain "${NOTARY_KEYCHAIN}"); fi
  response=$(xcrun notarytool submit "${ZIP_PATH}" "${notary_args[@]}")
  printf '%s\n' "${response}"
  [[ "$(plutil -extract status raw -o - - <<< "${response}")" == Accepted ]]

  echo "Stapling notarization ticket to ${APP_BUNDLE}..."
  xcrun stapler staple "${APP_BUNDLE}"
  xcrun stapler validate "${APP_BUNDLE}"

  rm -f "${ZIP_PATH}"
  ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

  echo "Verifying Gatekeeper assessment..."
  spctl --assess --type execute -vv "${APP_BUNDLE}"
fi

SHA256="$(shasum -a 256 "${ZIP_PATH}" | awk '{print $1}')"
echo ""
echo "Release archive: ${ZIP_PATH}"
echo "SHA-256:         ${SHA256}"
echo ""
echo "Publish with:"
echo "  gh release create ${TAG} \"${ZIP_PATH}\" --title \"SkillShelf ${TAG}\" --generate-notes"

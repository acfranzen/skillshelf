#!/usr/bin/env bash
set -euo pipefail

# Reuse a downloaded feed unchanged when retrying an already published release.
archive=${1:?expected the downloaded release ZIP}
feed_dir=${2:?expected a directory for appcast.xml}
prefix=${3:?expected the release download URL prefix, including trailing slash}
tools="$(cd "$(dirname "$0")/.." && pwd)/.build/artifacts/sparkle/Sparkle/bin"
feed="$feed_dir/appcast.xml"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$feed_dir"
name=$(basename "$archive")
if [[ ! -f "$feed" ]]; then
  cp "$archive" "$stage/$name"
  "$tools/generate_appcast" --ed-key-file - --download-url-prefix "$prefix" \
    -o "$feed" "$stage" <<< "${SPARKLE_PRIVATE_KEY:?missing Sparkle release key}"
fi

# Verify both signatures, the immutable download URL, and the exact byte count.
"$tools/sign_update" --verify --ed-key-file - "$feed" <<< "${SPARKLE_PRIVATE_KEY:?missing Sparkle release key}"
enclosure='/rss/channel/item/enclosure'
[[ "$(xmllint --xpath "count($enclosure)" "$feed")" == 1 ]]
[[ "$(xmllint --xpath "string($enclosure/@url)" "$feed")" == "$prefix$name" ]]
[[ "$(xmllint --xpath "string($enclosure/@length)" "$feed")" == "$(stat -f%z "$archive")" ]]
signature=$(xmllint --xpath "string($enclosure/@*[local-name()='edSignature'])" "$feed")
[[ -n "$signature" ]]
# The installed app trusts its embedded public key, independently of the CI secret.
unzip -p "$archive" SkillShelf.app/Contents/Info.plist > "$stage/bundle.plist"
public_key=$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$stage/bundle.plist")
xcrun swift - "$archive" "$signature" "$public_key" <<'SWIFT'
import Foundation
import CryptoKit

let args = CommandLine.arguments
let archive = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
guard let signature = Data(base64Encoded: args[2]), let keyData = Data(base64Encoded: args[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      key.isValidSignature(signature, for: archive) else {
    FileHandle.standardError.write(Data("The ZIP signature does not match the app's embedded public key.\n".utf8))
    exit(1)
}
SWIFT

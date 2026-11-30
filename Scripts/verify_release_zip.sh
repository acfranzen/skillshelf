#!/usr/bin/env bash
set -euo pipefail

tag=${1:?expected a release tag}
archive=${2:?expected a ZIP path}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto -x -k "$archive" "$stage"
app="$stage/SkillShelf.app"
plist="$app/Contents/Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == com.skillemetry.skillshelf ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" == "${tag#v}" ]]
for target in "$app" "$app/Contents/Resources/bin/skillshelf" "$app/Contents/Frameworks/Sparkle.framework"; do
  codesign --verify --deep --strict -R '=anchor apple generic and certificate leaf[subject.OU] = "D578L2X347" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$target"
done
for binary in "$app/Contents/MacOS/SkillShelf" "$app/Contents/Resources/bin/skillshelf"; do
  lipo "$binary" -verify_arch arm64
done
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"

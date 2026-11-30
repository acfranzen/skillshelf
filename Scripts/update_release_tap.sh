#!/usr/bin/env bash
set -euo pipefail

tag=${1:?expected release tag}
sha=${2:?expected release checksum}
[[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ && "$sha" =~ ^[0-9a-f]{64}$ ]]
tap_token=${TAP_TOKEN:?missing tap-only token}
unset TAP_TOKEN GH_TOKEN
repo=acfranzen/homebrew-tap
branch="codex/skillshelf-$tag"
file=Casks/skillshelf.rb
brew tap acfranzen/tap
cd "$(brew --repository acfranzen/tap)"
git fetch origin main
git switch --detach origin/main

state=$(ruby - "$file" "${tag#v}" "$sha" <<'RUBY'
require "rubygems"
file, release, digest = ARGV
body = File.read(file)
current = body.match(/^  version "(\d+\.\d+\.\d+)"$/) or abort "Missing SkillShelf version"
checksum = body.match(/^  sha256 "([0-9a-f]{64})"$/) or abort "Missing SkillShelf checksum"
case Gem::Version.new(release) <=> Gem::Version.new(current[1])
when -1 then puts "newer"
when 0
  abort "Published and cask checksums disagree" unless checksum[1] == digest
  puts "current"
else
  File.write(file, body.sub(current[0], %(  version "#{release}")).sub(checksum[0], %(  sha256 "#{digest}")))
  puts "update"
end
RUBY
)
if [[ "$state" == newer ]]; then echo "The tap already serves a newer version."; exit 0; fi

# Exercise the real download URL before merging the candidate cask into the public tap.
appdir="$RUNNER_TEMP/SkillShelf-brew-test"
mkdir -p "$appdir"
env -u HOMEBREW_CASK_OPTS brew install --cask --appdir="$appdir" acfranzen/tap/skillshelf
app="$appdir/SkillShelf.app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "${tag#v}" ]]
xattr -p com.apple.quarantine "$app"
spctl --assess --type execute -vv "$app"
"$(brew --prefix)/bin/skillshelf" probe "$appdir" --json >/dev/null
if [[ "$state" == current ]]; then exit 0; fi

# An interrupted release can reuse its existing branch and PR.
export GH_TOKEN="$tap_token"
gh auth setup-git --hostname github.com
existing=$(git ls-remote --heads origin "refs/heads/$branch")
if [[ -n "$existing" ]]; then
  git fetch origin "refs/heads/$branch"
  git diff --quiet FETCH_HEAD -- "$file"
  [[ "$(git diff --name-only origin/main...FETCH_HEAD)" == "$file" ]]
  head=$(git rev-parse FETCH_HEAD)
else
  git switch -c "$branch"
  git add -- "$file"
  git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m "Update SkillShelf to ${tag#v}"
  git push origin "$branch"
  head=$(git rev-parse HEAD)
fi
pr=$(gh pr list --repo "$repo" --head "$branch" --base main --json number --jq '.[0].number // empty')
if [[ -z "$pr" ]]; then
  pr=$(gh pr create --repo "$repo" --head "$branch" --base main --title "Update SkillShelf to ${tag#v}" --body "Verified the notarized GitHub ZIP and installed the cask with quarantine enabled. SHA-256: $sha")
fi
gh pr merge "$pr" --repo "$repo" --merge --match-head-commit "$head"
[[ "$(gh pr view "$pr" --repo "$repo" --json state --jq .state)" == MERGED ]]

#!/bin/zsh
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_dir"

if [[ -n "$(git status --porcelain)" ]]; then
  print -u2 "Release stopped: commit or stash your changes first."
  exit 1
fi

version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v${version}"
dmg="dist/iapp-${version}.dmg"

print "Publishing iapp ${version}..."
git push origin main
make release-dmg
make notarize-dmg

if gh release view "$tag" >/dev/null 2>&1; then
  gh release upload "$tag" "$dmg" --clobber
else
  gh release create "$tag" "$dmg" --target main --title "iapp ${version}" --generate-notes
fi

print "Published ${tag}: ${dmg}"

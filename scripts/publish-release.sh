#!/bin/zsh
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_dir"

if [[ -n "$(git status --porcelain)" ]]; then
  print -u2 "Release stopped: commit or stash your changes first."
  exit 1
fi

version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
build="$(plutil -extract CFBundleVersion raw Info.plist)"
tag="v${version}"

# A version that already has a GitHub release is complete. Advance it before
# preparing the next release, so publishing never requires hand-editing plist
# values. If a version has not yet been released, publish it as-is instead.
if gh release view "$tag" >/dev/null 2>&1; then
  version_parts=(${(s:.:)version})
  if (( ${#version_parts} != 3 )); then
    print -u2 "Release stopped: expected a semantic version such as 0.1.3, got ${version}."
    exit 1
  fi
  next_version="${version_parts[1]}.${version_parts[2]}.$((version_parts[3] + 1))"
  next_build=$((build + 1))
  plutil -replace CFBundleShortVersionString -string "$next_version" Info.plist
  plutil -replace CFBundleVersion -string "$next_build" Info.plist
  git add Info.plist
  git commit -m "Release ${next_version}"
  version="$next_version"
  tag="v${version}"
fi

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

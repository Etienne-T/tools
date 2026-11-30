#!/bin/sh
# Prints CHANGELOG.md's section for a version, without its heading: the
# release notes. Fails when the section is missing or empty.
#   packaging/changelog-section.sh VERSION
set -eu
cd "$(dirname "$0")/.."
version=$1
changes=$(awk -v heading="## [$version]" \
  'index($0, heading) == 1 { found = 1; next } found && /^## \[/ { exit } found' \
  CHANGELOG.md)
if [ -z "$(printf '%s' "$changes" | tr -d '[:space:]')" ]; then
  echo "CHANGELOG.md has no section for $version" >&2
  exit 1
fi
printf '%s\n' "$changes"

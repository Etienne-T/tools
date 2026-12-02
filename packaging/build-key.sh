#!/bin/bash
# The build key of a commit: a hash of everything the published files are
# built from, without the workspace's version. The nightly records it
# (BUILD-KEY); a release whose key is the nightly's promotes that nightly's
# files instead of building them again (.github/workflows/release.yml).
#
# What counts: the sources, the vendored crates, the iPad companion, the
# packaging and install scripts, the toolchain and the workflow that builds
# them (its commands and settings). Not the version: a version pull request
# changes only Cargo.toml's version, the workspace crates' versions in
# Cargo.lock and CHANGELOG.md, and none of them reaches a built file except
# through the version slot that promotion writes (packaging/set-version.sh).
# Not docs, the changelog or the other notes either.
#   packaging/build-key.sh [COMMIT]      default: HEAD
set -euo pipefail
cd "$(dirname "$0")/.."
commit=${1:-HEAD}
paths=(crates vendor companion packaging install.sh rust-toolchain.toml .github/workflows/release.yml)
git rev-parse --verify --quiet "$commit^{commit}" >/dev/null || { echo "build-key.sh: no commit $commit" >&2; exit 1; }
[[ -n "$(git ls-tree -r --name-only "$commit" -- crates | head -1)" ]] || { echo "build-key.sh: $commit has no sources" >&2; exit 1; }
{
  echo 'orchard tools build key 1'
  # Every file by its blob hash and mode.
  git ls-tree -r "$commit" -- "${paths[@]}"
  # The manifests, less the workspace's version and the workspace crates'.
  git show "$commit:Cargo.toml" | sed '/^\[workspace\.package\]/,/^\[/{/^version = /d;}'
  git show "$commit:Cargo.lock" | awk '
    /^\[\[package\]\]/ { name = "" }
    /^name = / { name = $3 }
    /^version = / && name ~ /^"orchard-/ { next }
    { print }'
} | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-40

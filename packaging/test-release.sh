#!/bin/bash
# The release's two halves, with stand-ins for the built programs:
# - build-key.sh: a version pull request (Cargo.toml's version, the workspace
#   crates' versions in Cargo.lock, CHANGELOG.md) keeps the key, so the
#   release promotes the nightly; a change to a source changes it.
# - promote.sh (macOS): every program, app and archive of a nightly gets the
#   version in its slot and Info.plist, signatures stay valid, and a file
#   that doesn't match the nightly's checksums stops it.
#   packaging/test-release.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# build-key.sh in a repository of this one's manifests, changelog and a source.
repo=$work/repo
mkdir -p "$repo/packaging" "$repo/crates/cli/src"
for file in Cargo.toml Cargo.lock CHANGELOG.md packaging/build-key.sh crates/cli/src/main.rs; do
  cp "$here/../$file" "$repo/$file"
done
git -C "$repo" init -q && git -C "$repo" add -A
commit() { git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "$1" --allow-empty; "$repo/packaging/build-key.sh"; }
base=$(commit base)
old=$(sed -n 's/^version = "\(.*\)"/\1/p' "$repo/Cargo.toml" | head -1)
sed -i.bak "s/^version = \"$old\"/version = \"99.0.0\"/" "$repo/Cargo.toml"
awk -v old="\"$old\"" '/^name = "orchard-/ { o = 1 } o && $0 == "version = " old { $0 = "version = \"99.0.0\""; o = 0 } { print }' \
  "$repo/Cargo.lock" > "$repo/Cargo.lock.new" && mv "$repo/Cargo.lock.new" "$repo/Cargo.lock"
printf '\n## [99.0.0]\n' >> "$repo/CHANGELOG.md"
rm "$repo/Cargo.toml.bak"
grep -q '"99.0.0"' "$repo/Cargo.lock"
[[ "$(commit version)" == "$base" ]] || { echo 'a version change changed the build key' >&2; exit 1; }
echo '// changed' >> "$repo/crates/cli/src/main.rs"
[[ "$(commit source)" != "$base" ]] || { echo 'a source change kept the build key' >&2; exit 1; }
echo "ok: build key"

[[ "$(uname -s)" == Darwin ]] || exit 0
# A stand-in program: a script that stops before its version slot.
program() { { printf '#!/bin/sh\necho program\nexit 0\n@@ORCHARD-VERSION-SLOT@@'; head -c 40 /dev/zero; } > "$1"; chmod 755 "$1"; }
nightly=$work/nightly stage=$work/stage
mkdir -p "$nightly" "$stage"
for name in orchard-macos orchard-{,installer-}linux-{x86_64,aarch64}; do program "$nightly/$name"; done
codesign --force --sign - "$nightly/orchard-macos"
for arch in x86_64 aarch64; do
  rm -rf "$stage"/* && program "$stage/orchard-launcher" && mkdir "$stage/applications"
  tar -C "$stage" -czf "$nightly/Orchard-linux-$arch.tar.gz" .
done
for app in "Orchard Installer:orchard-installer:Orchard-Installer-macOS.zip" "Orchard:orchard-launcher:Orchard-macOS.zip"; do
  IFS=: read -r name exe zip <<< "$app"
  rm -rf "${stage:?}"/* && mkdir -p "$stage/$name.app/Contents/MacOS"
  program "$stage/$name.app/Contents/MacOS/$exe"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>%s</string><key>CFBundleShortVersionString</key><string>0.1.0</string><key>CFBundleVersion</key><string>0.1.0</string></dict></plist>\n' "$exe" > "$stage/$name.app/Contents/Info.plist"
  codesign --force --sign - --timestamp=none "$stage/$name.app"
  (cd "$stage" && ditto -c -k --sequesterRsrc --keepParent "$name.app" "$nightly/$zip")
done
echo 0123456789abcdef > "$nightly/BUILD"
(cd "$nightly" && shasum -a 256 ./* | sed 's|  \./|  |' > SHA256SUMS)

"$here/promote.sh" 12.34.56 "$nightly" "$work/out" >/dev/null
out=$work/out
has() { LC_ALL=C grep -aq "@@ORCHARD-VERSION-SLOT@@12.34.56" "$1" || { echo "$1 has no version" >&2; exit 1; }; }
for name in orchard-macos orchard-{,installer-}linux-{x86_64,aarch64}; do has "$out/$name"; done
codesign --verify --strict "$out/orchard-macos"
[[ "$("$out/orchard-linux-x86_64")" == program ]]
for arch in x86_64 aarch64; do
  rm -rf "${stage:?}"/* && tar -C "$stage" -xzf "$out/Orchard-linux-$arch.tar.gz"
  has "$stage/orchard-launcher" && [[ -x "$stage/orchard-launcher" && -d "$stage/applications" ]]
done
for app in "Orchard Installer:orchard-installer:Orchard-Installer-macOS.zip" "Orchard:orchard-launcher:Orchard-macOS.zip"; do
  IFS=: read -r name exe zip <<< "$app"
  rm -rf "${stage:?}"/* && ditto -x -k "$out/$zip" "$stage"
  has "$stage/$name.app/Contents/MacOS/$exe"
  codesign --verify --strict "$stage/$name.app"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$stage/$name.app/Contents/Info.plist")" == 12.34.56 ]]
done
[[ "$(cat "$out/VERSION")" == 12.34.56 && "$(cat "$out/BUILD")" == 0123456789abcdef ]]
echo "ok: promote"

# A changed nightly file is refused.
printf x >> "$nightly/orchard-linux-aarch64"
if "$here/promote.sh" 12.34.56 "$nightly" "$work/bad" >/dev/null 2>&1; then
  echo 'promote.sh took a file that does not match the checksums' >&2
  exit 1
fi
echo "ok: promote refuses a changed file"

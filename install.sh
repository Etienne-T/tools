#!/bin/sh
# Install orchard, the Orchard command line, or replace it with its latest
# release:
#   curl -fsSL https://github.com/OrchardLinux/tools/releases/latest/download/install.sh | sh
# It goes into ~/.local/bin (ORCHARD_BIN names another directory); then, on
# Linux, `orchard setup --ask` offers what this computer lacks for installing
# (usbmuxd; in WSL usbipd-win), asking first. `orchard update` replaces it later.
#   sh -s -- --nightly   the newest build of main instead of the release
#   sh -s -- --window    also the libraries the installer's window needs
#                        (the distributions' install.sh passes it)
set -eu
NAME=orchard
BUILDS=${ORCHARD_BUILDS_URL:-https://github.com/OrchardLinux/tools/releases/latest/download}
bin=${ORCHARD_BIN:-$HOME/.local/bin}
needs="usbmuxd usbipd"
nightly=

say() { printf '%s\n' "$*"; }
for arg in "$@"; do
    case "$arg" in
        --nightly) nightly=1; BUILDS=${ORCHARD_BUILDS_URL:-https://github.com/OrchardLinux/tools/releases/download/nightly} ;;
        --window) needs="usbmuxd usbipd window" ;;
        *) say "Unknown option $arg (--nightly, --window)." >&2; exit 1 ;;
    esac
done
fail() { say "$*" >&2; exit 1; }

case "$(uname -s)" in
    Darwin) asset=$NAME-macos ;;
    Linux)
        case "$(uname -m)" in
            x86_64|amd64) asset=$NAME-linux-x86_64 ;;
            aarch64|arm64) asset=$NAME-linux-aarch64 ;;
            *) fail "No build for this computer ($(uname -m))." ;;
        esac ;;
    *) fail "No build for $(uname -s): macOS and Linux only." ;;
esac
command -v curl >/dev/null 2>&1 || fail 'curl is needed to download it.'
if command -v sha256sum >/dev/null 2>&1; then
    sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
    sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
    fail 'sha256sum or shasum is needed to check the download.'
fi

# Whether version $1 is at least $2 ("0.10.0" > "0.9.3").
at_least() {
    [ -n "$1" ] && [ -n "$2" ] && awk -v a="$1" -v b="$2" 'BEGIN {
        n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
        for (i = 1; i <= n; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
        exit 0 }'
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# An installed orchard as new as the release, or newer (a nightly), stays;
# --nightly always takes the newest build of main.
have=$([ -x "$bin/$NAME" ] && "$bin/$NAME" --version 2>/dev/null | awk '{print $2}' || true)
want=$([ -n "$nightly" ] || curl -fsSL "$BUILDS/VERSION" 2>/dev/null || true)
if [ -z "$nightly" ] && at_least "$have" "$want"; then
    say "orchard $have is installed already (the latest release is $want)."
else
curl -fsSL -o "$work/SHA256SUMS" "$BUILDS/SHA256SUMS" || fail "Couldn't download the build's checksums."
curl -fL --progress-bar -o "$work/$asset" "$BUILDS/$asset" || fail "Couldn't download $asset."
expected=$(awk -v name="$asset" '$2 == name || $2 == "./" name {print $1}' "$work/SHA256SUMS")
[ -n "$expected" ] || fail "The build lists no $asset."
[ "$(sha256 "$work/$asset")" = "$expected" ] || fail "$asset does not match the build's checksum; nothing was installed."

# Beside its place first, so that taking it is one rename, also while the
# old one runs.
mkdir -p "$bin"
chmod 755 "$work/$asset"
cp "$work/$asset" "$bin/.$NAME-$$"
mv -f "$bin/.$NAME-$$" "$bin/$NAME"
say "Installed $("$bin/$NAME" --version) in $bin."
fi
case ":$PATH:" in
    *":$bin:"*)
        # Another program of the name earlier on PATH would be run instead.
        found=$(command -v "$NAME" 2>/dev/null || true)
        [ -z "$found" ] || [ "$found" = "$bin/$NAME" ] || say "Your shell finds $found first: remove it, or put $bin before it on PATH." ;;
    *) say "$bin is not on your PATH: add it, or run $bin/$NAME." ;;
esac
# The launcher this replaces kept its downloaded nightlies, which nothing reads now.
old=${XDG_CACHE_HOME:-$HOME/.cache}/orchard/tooling
[ ! -d "$old" ] || say "The earlier launcher's downloaded nightlies are still in $old; nothing uses them any more."
# What installing on a device needs from this computer, offered before the
# first install (asks on the terminal; never fails this script).
if [ "$(uname -s)" = Linux ] && "$bin/$NAME" setup --help 2>/dev/null | grep -q -- --ask; then
    "$bin/$NAME" setup --ask $needs || true
fi

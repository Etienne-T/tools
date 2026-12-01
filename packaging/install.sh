#!/bin/sh
# Install @NAME@ on an iPad or iPhone:
#   curl -fsSL @URL@ | sh
#     the installer in its own window, and Orchard (the launcher, which starts
#     the installed system later); on Linux without a display, the terminal
#   curl -fsSL @URL@ | sh -s -- --cli
#     the installer in this terminal
# Both first install orchard, the command line, with its own install.sh, which
# also offers what this computer lacks (usbmuxd; the window's libraries for
# the window), asking first.
# macOS: the apps into ~/Applications (curl sets no quarantine flag, so they
# open without Gatekeeper's prompt). Linux: into ~/.local/bin, with desktop
# entries and icons in ~/.local/share.
# (A template: packaging/stamp.py fills in the distribution, its release index
# and where the apps are.)
set -eu
# Where the installer and the launcher are; empty for a distribution without them.
BASE=${ORCHARD_RELEASE_URL:-@BASE@}
INDEX=@INDEX@
TOOLS_SCRIPT=${ORCHARD_TOOLS_SCRIPT:-https://github.com/OrchardLinux/tools/releases/latest/download/install.sh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

say() { printf '%s\n' "$*"; }
fetch() { curl -fL --progress-bar -o "$2" "$BASE/$1" || { say "Couldn't download $1."; exit 1; }; }
# The launcher this release carries; an installed one as new or newer stays
# (every distribution's installer shares it, as the installer itself does).
LAUNCHER_VERSION=@LAUNCHER_VERSION@
# Whether version $1 is at least $2 ("0.10.0" > "0.9.3").
at_least() {
    [ -n "$1" ] && awk -v a="$1" -v b="$2" 'BEGIN {
        n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
        for (i = 1; i <= n; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
        exit 0 }'
}
# orchard, the command line, and what this computer lacks (tools' install.sh).
orchard_cli() {
    command -v curl >/dev/null 2>&1 || { say 'curl is needed to download orchard.'; exit 1; }
    curl -fsSL -o "$work/install-orchard.sh" "$TOOLS_SCRIPT" || { say "Couldn't download orchard's install.sh."; exit 1; }
    sh "$work/install-orchard.sh" "$@"
}
orchard=${ORCHARD_BIN:-$HOME/.local/bin}/orchard

terminal() {
    orchard_cli
    # Next to a local build, its own index.
    case "$0" in
        install.sh|*/install.sh)
            here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
            [ ! -f "$here/index.toml" ] || INDEX="$here/index.toml" ;;
    esac
    # The installer asks on the terminal, also when this script came through a pipe.
    if [ -t 0 ] || ! (: </dev/tty) 2>/dev/null; then
        exec "$orchard" install "$INDEX"
    fi
    exec "$orchard" install "$INDEX" </dev/tty
}

case "${1:-}" in
    --cli) terminal ;;
    "") ;;
    *) say "Unknown option $1 (--cli: the installer in this terminal)."; exit 1 ;;
esac
[ -n "$BASE" ] || terminal
if [ "$(uname -s)" = Linux ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ]; then
    say "No display here: the installer runs in this terminal."
    terminal
fi
case "$(uname -s)" in
    Linux) orchard_cli --window ;;
    *) orchard_cli ;;
esac

case "$(uname -s)" in
Darwin)
    fetch Install-@SLUG@-macOS.zip "$work/app.zip"
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Install @NAME@.app"
    ditto -x -k "$work/app.zip" "$HOME/Applications"
    say "Installed Install @NAME@ in ~/Applications."
    have=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$HOME/Applications/Orchard.app/Contents/Info.plist" 2>/dev/null || true)
    if at_least "$have" "$LAUNCHER_VERSION"; then
        say "Orchard $have is in ~/Applications already."
    else
        fetch Orchard-macOS.zip "$work/launcher.zip"
        rm -rf "$HOME/Applications/Orchard.app"
        ditto -x -k "$work/launcher.zip" "$HOME/Applications"
        say "Installed Orchard, the launcher, in ~/Applications."
    fi
    open "$HOME/Applications/Install @NAME@.app"
    ;;
Linux)
    case "$(uname -m)" in
        x86_64|amd64) arch=x86_64 ;;
        aarch64|arm64) arch=aarch64 ;;
        *) say "This computer ($(uname -m)) isn't supported."; exit 1 ;;
    esac
    fetch "Install-@SLUG@-linux-$arch.tar.gz" "$work/app.tar.gz"
    tar -C "$work" -xzf "$work/app.tar.gz"
    bin="$HOME/.local/bin"
    share="${XDG_DATA_HOME:-$HOME/.local/share}"
    exe="$bin/install-@SLUG_LOWER@"
    mkdir -p "$bin" "$share/applications" "$share/icons"
    install -m 755 "$work/install-@SLUG_LOWER@" "$exe"
    # The menu entry by full path: ~/.local/bin may not be on PATH.
    sed "s|^Exec=.*|Exec=$exe|" "$work/applications/install-@SLUG_LOWER@.desktop" > "$share/applications/install-@SLUG_LOWER@.desktop"
    cp -R "$work/icons/hicolor" "$share/icons/"
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$share/applications" >/dev/null 2>&1 || true
    say "Installed $exe."
    launcher="$bin/orchard-launcher"
    version_file="$share/orchard/version"
    have=$([ -x "$launcher" ] && cat "$version_file" 2>/dev/null || true)
    if at_least "$have" "$LAUNCHER_VERSION"; then
        say "Orchard $have is installed already."
    else
        fetch "Orchard-linux-$arch.tar.gz" "$work/launcher.tar.gz"
        mkdir -p "$work/launcher"
        tar -C "$work/launcher" -xzf "$work/launcher.tar.gz"
        # Beside its place first: a running launcher keeps working.
        install -m 755 "$work/launcher/orchard-launcher" "$bin/.orchard-launcher-$$"
        mv -f "$bin/.orchard-launcher-$$" "$launcher"
        sed "s|^Exec=.*|Exec=$launcher|" "$work/launcher/applications/orchard.desktop" > "$share/applications/orchard.desktop"
        cp -R "$work/launcher/icons/hicolor" "$share/icons/"
        mkdir -p "$share/orchard"
        printf '%s\n' "$LAUNCHER_VERSION" > "$version_file"
        say "Installed Orchard, the launcher, as $launcher."
        command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$share/applications" >/dev/null 2>&1 || true
    fi
    (setsid "$exe" >/dev/null 2>&1 &) || "$exe" &
    ;;
*)
    say "This system ($(uname -s)) isn't supported."
    exit 1
    ;;
esac

#!/bin/sh
# The install scripts as the distributions stamp them, run with stand-ins
# for curl and orchard: each must stamp, parse, install orchard with tools'
# install.sh first and then run `orchard install` for its index; and tools'
# install.sh puts its directory on PATH for new terminals, once.
#   packaging/test-install-scripts.sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin" "$work/out"
sh -n "$here/../install.sh"
# curl -o FILE URL writes tools' install.sh stand-in, which "installs" an
# orchard that records how it was called.
cat > "$work/tools.sh" <<'TOOLS'
printf 'tools %s\n' "$*" >> "$LOG"
printf '#!/bin/sh\nprintf "orchard %%s\\n" "$*" >> "$LOG"\n' > "$ORCHARD_BIN/orchard"
chmod 755 "$ORCHARD_BIN/orchard"
TOOLS
printf '#!/bin/sh\nout=; while [ $# -gt 0 ]; do [ "$1" = -o ] && { out=$2; shift; }; shift; done\ncp "$HOME/tools.sh" "$out"\n' > "$work/bin/curl"
chmod 755 "$work/bin/curl"
check() {
    name=$1 release=$2 mode=$3
    rm -f "$work/log" "$work/out/install.sh"
    python3 -I "$here/stamp.py" --script-only --out "$work/out" --name "$name" --release "$release" \
        --launcher-version 0.3.5 --index https://example.org/latest/index.toml --url https://example.org/latest/install.sh >/dev/null
    sh -n "$work/out/install.sh"
    env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work" LOG="$work/log" ORCHARD_BIN="$work/bin" \
        sh "$work/out/install.sh" $mode </dev/null >/dev/null 2>&1
    expected="tools 
orchard install https://example.org/latest/index.toml"
    [ "$(cat "$work/log")" = "$expected" ] || { echo "$name $mode: got"; cat "$work/log"; exit 1; }
    echo "ok: $name ${mode:-default}"
}
check 'Omarchy A' https://example.org/releases/download/installer --cli
check 'Minimal Linux' '' ''
check 'Minimal Linux' '' --cli

# tools' own install.sh puts ~/.local/bin on PATH for new terminals, once.
# An orchard as new as the release is installed already, so nothing is
# downloaded; curl answers only the release's version.
mkdir "$work/cli"
printf '#!/bin/sh\necho 9.9.9\n' > "$work/cli/curl"
chmod 755 "$work/cli/curl"
cli() {
    login=$1 path=$2
    env -i PATH="$path:$work/cli:/usr/bin:/bin" HOME="$work/home" SHELL="$login" \
        sh "$here/../install.sh" </dev/null > "$work/said" 2>&1 || { cat "$work/said"; exit 1; }
}
fresh() {
    rm -rf "$work/home"
    mkdir -p "$work/home/.local/bin"
    printf '#!/bin/sh\necho "orchard 9.9.9"\n' > "$work/home/.local/bin/orchard"
    chmod 755 "$work/home/.local/bin/orchard"
}
once() {
    [ "$(grep -c "added by orchard's install.sh" "$work/home/$1" 2>/dev/null)" = 1 ] || {
        echo "$1: expected the PATH line once"; cat "$work/home/$1" 2>/dev/null; exit 1; }
}
said() { grep -qF "$1" "$work/said" || { echo "expected: $1"; cat "$work/said"; exit 1; }; }

# bash: ~/.bashrc for terminals and ~/.profile for logins; a rerun adds nothing.
fresh
cli /bin/bash ""
once .bashrc; once .profile
said 'New terminals find orchard; in this one, run: export PATH="$HOME/.local/bin:$PATH"'
cli /bin/bash ""
once .bashrc; once .profile
# The line works, and read twice it puts the directory on PATH once.
got=$(env -i PATH=/usr/bin:/bin HOME="$work/home" sh -c '. "$HOME/.profile"; . "$HOME/.bashrc"; command -v orchard; echo "$PATH"')
[ "$got" = "$work/home/.local/bin/orchard
$work/home/.local/bin:/usr/bin:/bin" ] || { echo "the PATH line gave: $got"; exit 1; }
echo "ok: install.sh, bash"
# An existing ~/.bash_profile is what bash logins read instead of ~/.profile.
fresh
: > "$work/home/.bash_profile"
cli /bin/bash ""
once .bash_profile
[ ! -e "$work/home/.profile" ] || { echo "wrote ~/.profile beside ~/.bash_profile"; exit 1; }
# zsh: ~/.zshrc.
fresh
cli /bin/zsh ""; cli /bin/zsh ""
once .zshrc
echo "ok: install.sh, zsh"
# fish: a file of its own in conf.d.
fresh
cli /usr/bin/fish ""; cli /usr/bin/fish ""
once .config/fish/conf.d/orchard.fish
said 'in this one, run: set -gx PATH "$HOME/.local/bin" $PATH'
echo "ok: install.sh, fish"
# Already on PATH: nothing is written.
fresh
cli /bin/bash "$work/home/.local/bin"
[ -z "$(ls -A "$work/home" | grep -v '^\.local$')" ] || { echo "wrote into the home directory although on PATH:"; ls -A "$work/home"; exit 1; }
! grep -q 'New terminals' "$work/said" || { echo "said it changed PATH"; exit 1; }
echo "ok: install.sh, already on PATH"

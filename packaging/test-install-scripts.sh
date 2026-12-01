#!/bin/sh
# The install scripts as the distributions stamp them, run with stand-ins
# for curl and orchard: each must stamp, parse, install orchard with tools'
# install.sh first and then run `orchard install` for its index.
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

#!/bin/bash
# Writes the release's version into built programs: the slot after the
# marker that crates/version leaves empty, padded with NUL bytes to its fixed
# length, so nothing else in the file moves. On macOS the programs are signed
# again afterwards (codesign --force). A universal program has one slot in
# each architecture's half; every one is written.
#   packaging/set-version.sh VERSION PROGRAM...
set -euo pipefail
version=${1:?usage: set-version.sh VERSION PROGRAM...}
shift
[[ $# -gt 0 ]] || { echo "usage: set-version.sh VERSION PROGRAM..." >&2; exit 1; }
# crates/version/src/lib.rs: MARKER and SLOT.
marker='@@ORCHARD-VERSION-SLOT@@' slot=40
[[ "$version" =~ ^[0-9A-Za-z.+-]+$ ]] || { echo "set-version.sh: unexpected version '$version'" >&2; exit 1; }
(( ${#version} <= slot )) || { echo "set-version.sh: '$version' is longer than $slot bytes" >&2; exit 1; }
for program in "$@"; do
  # One slot for each architecture the program holds.
  MARKER=$marker SLOT=$slot VERSION=$version perl -0777 -pi -e '
    BEGIN { binmode STDIN; binmode STDOUT }
    my $value = $ENV{VERSION} . ("\0" x ($ENV{SLOT} - length $ENV{VERSION}));
    my $n = s/\Q$ENV{MARKER}\E.{$ENV{SLOT}}/$ENV{MARKER}$value/gs;
    die "found no version slot\n" unless $n >= 1;
  ' "$program" || { echo "set-version.sh: $program has no version slot" >&2; exit 1; }
done

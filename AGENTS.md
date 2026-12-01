# Agent instructions

## Read orchard's AGENTS.md first

Every agent working in any OrchardLinux repository reads OrchardLinux/orchard's
AGENTS.md before it starts, every session, whatever the task:
https://github.com/OrchardLinux/orchard/blob/main/AGENTS.md
(raw: https://raw.githubusercontent.com/OrchardLinux/orchard/main/AGENTS.md).
Fetch it even without a local orchard checkout. Its rules apply here too,
above all: every build goes through `orchard build`, never a producer or a
build script run by hand. Where this file says more, both apply.

## Releasing

A version change on main releases itself. Releasing is one pull request
(the fix's own, or one of its own) that raises `version` in Cargo.toml and
renames `[Unreleased]` in CHANGELOG.md to that version and date. Its checks
fail if the section is missing or the version isn't newer than the last
release. Once it is merged, the main run (`.github/workflows/release.yml`)
builds every asset, tags its commit `v<version>`, publishes the release
with that section as its notes; Omarchy A's half-hourly schedule stamps
its installer from it.
No tag, draft or manual step; every other main run only updates `nightly`.
A tag pushed by hand still releases the same way.

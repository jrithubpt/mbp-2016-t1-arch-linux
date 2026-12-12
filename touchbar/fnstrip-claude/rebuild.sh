#!/bin/bash
# Rebuild fnstrip 0.4.0 with the Claude Touch Bar button (no sudo needed).
#   bash rebuild.sh            build, test and install into ~/.local/bin/fnstrip
#   bash rebuild.sh --release  go back to the original verified release binary
# Pieces: fnstrip-0.4.0-claude.patch (this folder), ~/.local/bin/claude-touchbar-status
# (Claude Code statusLine in ~/.claude/settings.json), [[extras]] icon = "claude" in
# ~/.config/fnstrip/config.toml. The release binary simply skips that button.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$HOME/.local/bin
RELEASE=$BIN/fnstrip-0.4.0-release
RELEASE_SHA=8b2ffde96d80c03d31a73c49e4f992adce02f9a69420b9e3c1666726d1c4c447
TARBALL_SHA=f5bb9042d2cdc9f3c7297c97c6fb8c16727ea565913edcafcde2edec2985d17b
URL=https://github.com/acmccubbin/fnstrip/archive/refs/tags/v0.4.0.tar.gz

swap() {  # atomically replace the running renderer binary, then restart the bar
  install -m755 "$1" "$BIN/.fnstrip.tmp" && mv -f "$BIN/.fnstrip.tmp" "$BIN/fnstrip"
  systemctl --user restart t1-touchbar.service
  sleep 5; systemctl --user is-active t1-touchbar.service
}

if [ "${1:-}" = "--release" ]; then
  echo "$RELEASE_SHA  $RELEASE" | sha256sum -c - && swap "$RELEASE"
  echo "Original fnstrip 0.4.0 restored (the Claude button is skipped)."; exit 0
fi

export PATH=$HOME/.cargo/bin:$PATH
command -v cargo >/dev/null || { echo "Rust missing: install rustup (https://rustup.rs) first"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
curl -fsSL --max-time 120 -o "$W/src.tar.gz" "$URL"
echo "$TARBALL_SHA  $W/src.tar.gz" | sha256sum -c -
mkdir "$W/fnstrip" && tar -xzf "$W/src.tar.gz" -C "$W/fnstrip" --strip-components=1
cd "$W/fnstrip" && patch -p1 --no-backup-if-mismatch < "$HERE/fnstrip-0.4.0-claude.patch"
cargo test --release --locked 2>&1 | grep -E '^test result: ok. [1-9]' || { echo "tests FAILED - nothing installed"; exit 1; }
cargo build --release --locked
./target/release/fnstrip --check | grep -E 'claude|✗' || true
swap ./target/release/fnstrip
cp -p "$BIN/fnstrip" "$BIN/fnstrip-claude"
echo "fnstrip with the Claude button installed. Double-tap Fn to see it."

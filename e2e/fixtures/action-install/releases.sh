#!/usr/bin/env bash
# Writes the release assets the stub gh serves, one folder per release:
# good, tampered (its .sha256 is another file's), unsigned (no .sha256),
# broken (its enocone fails) and none (no assets).
set -eu
asset=enocone-x86_64-unknown-linux-gnu.tar.gz
pack() {
  local pkg
  pkg=$(mktemp -d)
  mkdir -p "$1" "$pkg/playwright-driver/package"
  touch "$pkg/playwright-driver/package/cli.js"
  printf '#!/bin/sh\n%s\n' "$2" > "$pkg/enocone"
  chmod +x "$pkg/enocone"
  tar -czf "$1/$asset" -C "$pkg" enocone playwright-driver
  rm -rf "$pkg"
  shasum -a 256 "$1/$asset" | cut -d' ' -f1 > "$1/$asset.sha256"
}
pack "$1/good" 'echo "enocone released"'
pack "$1/broken" 'exit 1'
pack "$1/unsigned" 'echo "enocone released"'
rm "$1/unsigned/$asset.sha256"
pack "$1/tampered" 'echo "enocone released"'
shasum -a 256 "$0" | cut -d' ' -f1 > "$1/tampered/$asset.sha256"
mkdir -p "$1/none"

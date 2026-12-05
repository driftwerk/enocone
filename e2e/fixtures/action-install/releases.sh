#!/usr/bin/env bash
# Writes the release assets the stub gh serves, one folder per release:
# good, listed (its .sha256 in `sha256sum` format), tampered (its .sha256 is
# another file's), unsigned (no .sha256), broken (its enocone fails), stale
# (its enocone is another version) and none (no assets).
set -eu
asset=enocone-x86_64-unknown-linux-gnu.tar.gz
version=$(sed -n 's/^version = "\(.*\)"/\1/p' "$(dirname "$0")/../../../Cargo.toml" | head -1)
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
pack "$1/good" "echo enocone $version"
pack "$1/listed" "echo enocone $version"
(cd "$1/listed" && shasum -a 256 "$asset" > "$asset.sha256")
pack "$1/broken" 'exit 1'
pack "$1/stale" 'echo enocone 0.0.1'
pack "$1/unsigned" "echo enocone $version"
rm "$1/unsigned/$asset.sha256"
pack "$1/tampered" "echo enocone $version"
shasum -a 256 "$0" | cut -d' ' -f1 > "$1/tampered/$asset.sha256"
mkdir -p "$1/none"

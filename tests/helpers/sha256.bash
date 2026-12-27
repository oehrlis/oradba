#!/usr/bin/env bash
# Portable sha256 for tests: GNU sha256sum, else shasum -a 256 (macOS without coreutils).
# Output format is identical ("<hash>  <file>").
sha256_cmd() {
    if command -v sha256sum > /dev/null 2>&1; then
        sha256sum "$@"
    else
        shasum -a 256 "$@"
    fi
}

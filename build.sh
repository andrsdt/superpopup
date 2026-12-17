#!/bin/bash
# Builds bin/superpopup (universal). Needs Xcode. `./build.sh test` builds a scriptable one into test/ instead.
set -euo pipefail
cd "$(dirname "$0")"
out=bin/superpopup; flags=(-O); [ "${1:-}" = test ] && { out=test/superpopup; flags=(-Onone -D TESTING); }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
archs=(arm64 x86_64); [ "${1:-}" = test ] && archs=("$(uname -m)")
for a in "${archs[@]}"; do swiftc "${flags[@]}" -swift-version 5 -target "$a-apple-macosx14.0" src/*.swift -o "$tmp/$a"; done
lipo -create "${archs[@]/#/$tmp/}" -output "$out"
strip -x "$out"; codesign --force --sign - "$out"
"$out" --selftest

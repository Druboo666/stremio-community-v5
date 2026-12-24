#!/bin/bash
# Builds and runs the plugin API checks. ./test.sh online also calls the real rating and skip services.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc -Onone -swift-version 5 -import-objc-header Sources/Bridge.h -I vendor/include -L vendor/mpv-libs -lmpv.2 \
  -Xlinker -rpath -Xlinker "$PWD/vendor/mpv-libs" -suppress-warnings \
  $(ls Sources/*.swift | grep -v /main.swift) Tests/main.swift -o "$OUT/tests"
# A home folder of its own, so the real settings are never touched.
mkdir "$OUT/home"
CFFIXED_USER_HOME="$OUT/home" "$OUT/tests" "$@" & SWIFT=$!
mkdir "$OUT/nuvio"
cp -R Resources/nuvio/. vendor/nuvio/node_modules "$OUT/nuvio/"
vendor/node/node Tests/nuvio.js "$OUT/nuvio"
wait $SWIFT

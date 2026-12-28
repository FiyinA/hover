#!/bin/bash
# Self-tests without XCTest (the Command Line Tools ship none): compiles Tests/SelfTest against
# a debug DiveKit and runs it. Offline by default. See bench/regression/README.md.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(scripts/compile.sh debug | tail -1)
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target "arm64-apple-macos${HOVER_MACOS:-14.0}" -Onone -g -j"$(sysctl -n hw.ncpu)" -module-name SelfTest \
  -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/SelfTest" Tests/SelfTest/*.swift
# A crash prints where it happened. macOS lets the program be inspected only with this entitlement; without it the tests run the same.
echo '<plist version="1.0"><dict><key>com.apple.security.get-task-allow</key><true/></dict></plist>' > "$OUT/SelfTest.entitlements"
codesign --force --sign - --entitlements "$OUT/SelfTest.entitlements" "$OUT/SelfTest" 2>/dev/null || echo "Not signed: a crash will not say where it happened."
SWIFT_BACKTRACE=enable=yes,color=no,interactive=no,threads=crashed,registers=none,images=none "$OUT/SelfTest"
bench/regression/suite.sh "$@"

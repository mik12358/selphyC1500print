#!/usr/bin/env bash
# Builds and tests the portable clients of PhotoPrism and Immich (Sources/PhotoServerClient) on
# Linux, in a small package of its own (the app's package needs macOS). With PHOTOPRISM_LIVE_URL and
# PHOTOPRISM_LIVE_PASSWORD, or IMMICH_LIVE_URL and IMMICH_LIVE_KEY, set, the live tests run against
# that server too.
# Needs a Swift 6.4 toolchain (e.g. the swift:latest Docker image).
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources" "$work/Tests"
cp -R "$repo/Sources/PhotoServerClient" "$work/Sources/"
cp -R "$repo/Tests/PhotoServerClientTests" "$work/Tests/"
cat > "$work/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PhotoServerClientLinux",
    targets: [
        .target(name: "PhotoServerClient"),
        .testTarget(name: "PhotoServerClientTests", dependencies: ["PhotoServerClient"])
    ],
    swiftLanguageModes: [.v6]
)
MANIFEST
cd "$work"
swift test 2>&1

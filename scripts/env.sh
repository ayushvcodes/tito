# Shared settings for the build scripts. Sourced, not run.
#
# Why not `swift build`: on this Mac the Command Line Tools ship a SwiftPM binary that
# fails to launch (dyld: missing BuildServerProtocol symbol), and `xcrun` picks a beta
# macOS 27 SDK built for Swift 6.4 while the compiler is 6.3.3. So the scripts call
# `swiftc` directly against the macOS 26.5 SDK. Package.swift stays for when Xcode or a
# fixed toolchain is installed.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLT=/Library/Developer/CommandLineTools
# With Xcode selected (xcode-select -p), its compiler and SDK match, so use them. Without it,
# pin the Command Line Tools' 26.5 SDK, which matches their Swift 6.3 compiler.
if [[ "$(xcode-select -p 2>/dev/null)" == *Xcode*.app* ]]; then
  export SDKROOT="${SDKROOT:-$(xcrun --show-sdk-path)}"
else
  export SDKROOT="${SDKROOT:-$CLT/SDKs/MacOSX26.5.sdk}"
fi
TARGET="arm64-apple-macosx26.0"
BUILD="$ROOT/.build/manual"
TESTING_FW="$CLT/Library/Developer/Frameworks"

mkdir -p "$BUILD"

core_sources() { find "$ROOT/Sources/TitoCore" -name '*.swift' | sort; }
app_sources()  { find "$ROOT/Sources/Tito" -name '*.swift' | sort; }
test_sources() { find "$ROOT/Tests/TitoCoreTests" -name '*.swift' | sort; }

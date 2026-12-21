#!/usr/bin/env bash
# Compile TitoCore and its tests with swiftc, then run the tests.
source "$(dirname "$0")/env.sh"

OUT="$BUILD/tests"
mkdir -p "$OUT"

# Tests use `@testable import TitoCore`, so the core is built with testing enabled.
swiftc -target "$TARGET" -sdk "$SDKROOT" -swift-version 6 -enable-testing \
  -parse-as-library -emit-module -emit-library -static \
  -module-name TitoCore -emit-module-path "$OUT/TitoCore.swiftmodule" \
  -o "$OUT/libTitoCore.a" $(core_sources)

swiftc -target "$TARGET" -sdk "$SDKROOT" -swift-version 6 \
  -I "$OUT" -L "$OUT" -lTitoCore \
  -module-name TitoCoreTests -parse-as-library \
  -o "$OUT/TitoCoreTests" $(test_sources)

"$OUT/TitoCoreTests" "$@"

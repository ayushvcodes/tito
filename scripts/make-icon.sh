#!/usr/bin/env bash
# Regenerate Support/AppIcon.icns, the flat fallback icon, from Support/AppIcon.icon.
#
# Tito's icon is an Icon Composer file (Support/AppIcon.icon: the owl's eyes, 5 Dec). Edit it in
# Icon Composer (open -a "Icon Composer" Support/AppIcon.icon), then run this so builds on a Mac
# without Xcode still get the new design (flat, without Liquid Glass). build.sh compiles the .icon
# itself when Xcode is installed. Needs Xcode 26 or later (actool).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
xcrun actool --compile "$WORK" --platform macosx --minimum-deployment-target 26.0 \
  --app-icon AppIcon --output-partial-info-plist "$WORK/partial.plist" \
  --output-format human-readable-text "$ROOT/Support/AppIcon.icon" >/dev/null
cp "$WORK/AppIcon.icns" "$ROOT/Support/AppIcon.icns"
echo "Wrote $ROOT/Support/AppIcon.icns"

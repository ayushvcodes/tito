#!/usr/bin/env bash
# Build Tito.app: compile with swiftc, assemble the bundle, sign it with the sandbox
# entitlements (no network permission).
#
#   ./scripts/build.sh            build into .build/manual/Tito.app
#   ./scripts/build.sh --open     build, then launch it
#   ./scripts/build.sh --install  build a test copy for this Mac into .build/install/Tito.app;
#                                 scripts/install.sh runs this and puts it in Applications
#   ./scripts/build.sh --release  build the public download: .build/release/Tito-<version>.dmg
#
# Two paths (9 Dec): --install is for trying a change on your own Mac, as often as you like. It
# signs with your Developer ID like a release, so macOS keeps Tito's permissions from one test
# build to the next, but never contacts Apple and makes no DMG: a copy you build yourself isn't
# marked as downloaded, so macOS doesn't ask for notarization. --release is only for publishing
# a version (docs/DEVELOPMENT.md, "Releasing"): each one sends two files to Apple.
#
# --release builds into its own folder, so it's safe while Tito is running; it never restarts
# your background helper. It signs with your Developer ID Application certificate, has Apple
# notarize the app and then the DMG, and staples Apple's ticket to both, so a downloaded copy
# opens with a double-click, offline too. It needs that certificate in your keychain and
# notarization credentials saved as a keychain profile (default tito-notary):
#   xcrun notarytool store-credentials tito-notary --apple-id <you> --team-id <team>
# TITO_RELEASE_IDENTITY and TITO_NOTARY_PROFILE override them. (An Apple Development
# certificate is never used for a release: it's named after its owner's email.)
source "$(dirname "$0")/env.sh"
RELEASE=0
INSTALL=0
APP_FLAGS=()
[[ "${1:-}" == "--release" ]] && RELEASE=1 && BUILD="$ROOT/.build/release" && APP_FLAGS=(-D TITO_RELEASE)
[[ "${1:-}" == "--install" ]] && INSTALL=1 && BUILD="$ROOT/.build/install" && APP_FLAGS=(-D TITO_RELEASE)
DEVELOPER_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"

# A release is signed, so it must be exactly a commit: no edits or new files in what ships
# (security review, 8 Dec: an untracked bridge/*.py would have been copied in and signed).
if (( RELEASE )); then
  DIRTY="$(git -C "$ROOT" status --porcelain --untracked-files=all -- Sources Support bridge scripts Package.swift)"
  if [[ -n "$DIRTY" ]]; then
    echo "Uncommitted changes in what ships; commit or remove them first:" >&2
    echo "$DIRTY" >&2
    exit 1
  fi
  COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
  # A version is published once. Its tag exists once it's out, so building it again would only
  # send Apple the same app twice; raise the version in a release PR instead.
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Support/Info.plist")"
  if git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
    echo "v$VERSION is already released (tag v$VERSION). Raise CFBundleShortVersionString in Support/Info.plist in a release PR." >&2
    exit 1
  fi
  # Checked before compiling, so it stops in seconds, before anything goes to Apple.
  if [[ -e "$BUILD/Tito-$VERSION.dmg" ]]; then
    echo "$BUILD/Tito-$VERSION.dmg already exists. To rebuild an unpublished version, move it out of $BUILD first." >&2
    exit 1
  fi

  # Signing and notarizing, checked before compiling so a missing piece fails in seconds.
  RELEASE_IDENTITY="${TITO_RELEASE_IDENTITY:-$DEVELOPER_ID}"
  NOTARY_PROFILE="${TITO_NOTARY_PROFILE:-tito-notary}"
  if [[ -z "$RELEASE_IDENTITY" ]]; then
    echo "No valid Developer ID Application certificate in your keychain, so no release." >&2
    echo "  Create one at developer.apple.com (Certificates, +, Developer ID Application) and import it" >&2
    echo "  into the login keychain. If it's there but not valid, add Apple's Developer ID G2 intermediate:" >&2
    echo "  https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer" >&2
    exit 1
  fi
  if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "Notarization credentials \"$NOTARY_PROFILE\" aren't in your keychain or don't work. Save them with:" >&2
    echo "  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <your Apple ID> --team-id <team ID>" >&2
    exit 1
  fi
fi

# Sends a zip or DMG to Apple's notary service and waits (usually a few minutes). On a refusal,
# prints Apple's log, which names each file and what was wrong with it.
notarize() {
  local file="$1" out id status
  echo "Notarizing $(basename "$file")…"
  out="$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)" || true
  id="$(plutil -extract id raw - <<<"$out" 2>/dev/null || true)"
  status="$(plutil -extract status raw - <<<"$out" 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    echo "Apple didn't accept $(basename "$file") (status: ${status:-no answer})." >&2
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2
    [[ -z "$id" ]] && echo "$out" >&2
    exit 1
  fi
  echo "  accepted (submission $id)"
}

OUT="$BUILD/app"
APP="$BUILD/Tito.app"
mkdir -p "$OUT"

# Replacing a running app's signed files makes macOS stop it mid-meeting (it happened twice on
# 26 Nov). Refuse instead, and say what to do.
# Only the app itself: TitoHelper (…/MacOS/TitoHelper) runs from the same folder all the time.
if pgrep -f "^$APP/Contents/MacOS/Tito( |$)" >/dev/null; then
  echo "Tito is running. Quit it first (⌘Q in Tito), then build again." >&2
  echo "(Building now would replace its files and macOS would stop it, losing up to a minute of an open meeting.)" >&2
  exit 1
fi

swiftc -target "$TARGET" -sdk "$SDKROOT" -swift-version 6 -O \
  -parse-as-library -emit-module -emit-library -static \
  -module-name TitoCore -emit-module-path "$OUT/TitoCore.swiftmodule" \
  -o "$OUT/libTitoCore.a" $(core_sources)

swiftc -target "$TARGET" -sdk "$SDKROOT" -swift-version 5 -O \
  -I "$OUT" -L "$OUT" -lTitoCore \
  -module-name Tito -parse-as-library ${APP_FLAGS[@]+"${APP_FLAGS[@]}"} \
  -o "$OUT/Tito" $(app_sources)

# Tito Helper: what macOS starts for the background helper, so its file access is its own
# (Sources/TitoHelper/main.swift). Its name and identity are built into the executable.
swiftc -target "$TARGET" -sdk "$SDKROOT" -swift-version 5 -O \
  -module-name TitoHelper -o "$OUT/TitoHelper" "$ROOT/Sources/TitoHelper/main.swift" \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$ROOT/Support/TitoHelper-Info.plist"

# Every build starts from an empty bundle. Assembling over the last one kept files the source no
# longer has, and signed them in: the SMAppService plist removed in #57 was still in every build
# folder on 9 Dec, so in the installed app too. The old bundle goes to a new temporary folder,
# which macOS clears by itself.
if [[ -e "$APP" ]]; then
  mv "$APP" "$(mktemp -d)/"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bridge"
cp "$OUT/Tito" "$APP/Contents/MacOS/Tito"
cp "$OUT/TitoHelper" "$APP/Contents/MacOS/TitoHelper"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
# The build number: the time it was built (UTC, e.g. 202612091530), so every build is newer than
# the last, across both repos and both paths. The About window shows it: Version 0.1.0 (202612091530).
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date -u +%Y%m%d%H%M)" "$APP/Contents/Info.plist"
# A test build says so, with the commit it came from: defaults read <app>/Contents/Info TitoBuild
if (( INSTALL )); then
  LABEL="dev $(git -C "$ROOT" rev-parse --short HEAD)"
  [[ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no -- Sources Support bridge scripts)" ]] && LABEL+=" with changes"
  /usr/libexec/PlistBuddy -c "Add :TitoBuild string $LABEL" "$APP/Contents/Info.plist"
fi
# The app icon: Support/AppIcon.icon (Icon Composer, the owl's eyes, 5 Dec), compiled by Xcode's actool
# into Assets.car (the Liquid Glass icon macOS 26 draws) and AppIcon.icns (a flat fallback).
# Without Xcode there's no actool: the committed flat Support/AppIcon.icns is used instead.
if xcrun --find actool >/dev/null 2>&1; then
  xcrun actool --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 26.0 \
    --app-icon AppIcon --output-partial-info-plist "$OUT/icon-partial.plist" \
    --output-format human-readable-text "$ROOT/Support/AppIcon.icon" >/dev/null
else
  echo "No Xcode actool: using the flat Support/AppIcon.icns (no Liquid Glass)."
  cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
# The helper: the Python bridge, started by macOS as a background item.
# Every helper module except tests (a fixed list here missed two new modules on 26 Nov, and the
# helper crashed at start with "No module named 'pipeline'").
for module in "$ROOT"/bridge/*.py; do
  [[ "$(basename "$module")" == test_* ]] || cp -p "$module" "$APP/Contents/Resources/bridge/"
done
cp -p "$ROOT/bridge/run.sh" "$APP/Contents/Resources/bridge/"
cp -p "$ROOT/bridge/tito-git" "$APP/Contents/Resources/bridge/"
# Each ACP adapter's pnpm project, installed by the helper into ~/.tito/adapters/<provider>
# when you choose that provider (adapters.py).
for project in "$ROOT"/bridge/adapters/*/; do
  name="$(basename "$project")"
  mkdir -p "$APP/Contents/Resources/bridge/adapters/$name"
  cp -p "$project/package.json" "$project/pnpm-lock.yaml" "$project/pnpm-workspace.yaml" \
    "$APP/Contents/Resources/bridge/adapters/$name/"
done
# Terminal runs a script when asked to open it only if it ends in .command. Used when macOS
# won't run the helper in the background (Show it in Finder, then double-click).
cp -p "$ROOT/bridge/run.sh" "$APP/Contents/Resources/bridge/Start Tito helper.command"
# macOS doesn't let a sandboxed app register a background item that runs outside the sandbox
# (SMAppServiceErrorDomain 1; tested 9 Dec, signature makes no difference), so a one-time
# installer you double-click installs the helper as your own background item. The helper
# removes it again when Tito is deleted, or on Turn off answers or Uninstall Tito… (removal.py).
cp -p "$ROOT/bridge/install-helper.sh" "$APP/Contents/Resources/bridge/Install Tito helper.command"
cp -p "$ROOT/bridge/uninstall-helper.sh" "$APP/Contents/Resources/bridge/Uninstall Tito helper.command"
# What "Show the installer" opens: a folder holding only these three, each running the real one
# beside the helper's code. Before, Finder opened among a dozen Python files (clean-account
# test, 21 Dec).
mkdir -p "$APP/Contents/Resources/Helper"
for name in "Install Tito helper" "Uninstall Tito helper" "Start Tito helper"; do
  printf '#!/bin/sh\n# Runs the real one, kept with the helper'"'"'s code.\nexec "$(dirname "$0")/../bridge/%s.command" "$@"\n' "$name" \
    > "$APP/Contents/Resources/Helper/$name.command"
  chmod 755 "$APP/Contents/Resources/Helper/$name.command"
done

# Sign with an Apple Development certificate when there is one (a free personal team in
# Xcode > Settings > Accounts is enough). macOS refuses Tito's background helper for
# ad-hoc signed builds (SMAppServiceErrorDomain 1, seen 26 Nov). TITO_SIGN_IDENTITY overrides.
TIMESTAMP=()
if (( RELEASE )); then
  # A secure timestamp from Apple: notarization requires it.
  IDENTITY="$RELEASE_IDENTITY"
  TIMESTAMP=(--timestamp)
elif (( INSTALL )) && [[ -n "${TITO_RELEASE_IDENTITY:-$DEVELOPER_ID}" ]]; then
  # The same signer as releases: macOS ties microphone, call audio and Documents access to who
  # signed the app, so test builds and releases share them. No timestamp: nothing goes to Apple.
  IDENTITY="${TITO_RELEASE_IDENTITY:-$DEVELOPER_ID}"
else
IDENTITY="${TITO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="-"
  if security find-identity -p codesigning 2>/dev/null | grep -q "Apple Development"; then
    # Seen 26 Nov: the certificate existed but macOS marked it invalid, because Apple's
    # intermediate certificate (WWDR G3) wasn't installed ("unable to build chain to self-signed root").
    echo "Signing ad hoc: your Apple Development certificate isn't trusted yet. Install Apple's intermediate"
    echo "  certificate once: download https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer and double-click it."
  else
    echo "Signing ad hoc: no Apple Development certificate found. The background helper won't be allowed;"
    echo "  use Show it in Finder in the app, or add your Apple ID in Xcode > Settings > Accounts and create one."
  fi
fi
fi
# The helper first, without the app's sandbox: it runs outside it (it's the part that goes online).
codesign --force --sign "$IDENTITY" --options runtime ${TIMESTAMP[@]+"${TIMESTAMP[@]}"} \
  --identifier dev.ayvy.Tito.helper "$APP/Contents/MacOS/TitoHelper"
codesign --force --sign "$IDENTITY" --options runtime ${TIMESTAMP[@]+"${TIMESTAMP[@]}"} \
  --entitlements "$ROOT/Support/Tito.entitlements" "$APP"

echo "Built: $APP"
codesign -dv "$APP" 2>&1 | grep -E "^Authority=(Apple Development|Developer ID Application)|TeamIdentifier" | head -2
codesign -d --entitlements - "$APP" 2>/dev/null | grep -E "app-sandbox|audio-input|network" || true

# No helper restart here: the installed helper runs from /Applications, never from a build folder,
# and restarting it from a build killed it mid-test on 9 Dec. scripts/install.sh reloads it.

# macOS opens any copy of Tito it knows about when something asks for Tito (seen 9 Dec: an old
# build copy opened as Tito). Only the one in Applications should count: forget this one, unless
# it's about to be opened.
if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
else
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true
fi

# The public download: the app and a shortcut to Applications on a disk image. A DMG that
# already exists for this version is left alone; raise the version in Support/Info.plist.
#
# The app is notarized and stapled first, so the copy inside the DMG carries its own ticket.
# The DMG's window has a background (scripts/dmg-background.swift) showing the drag to
# Applications. Finder lays the window out, told by AppleScript, so the first --release asks
# to let Terminal control Finder.
if (( RELEASE )); then
  DMG="$BUILD/Tito-$VERSION.dmg"
  ZIP="$(mktemp -d)/Tito.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  xcrun stapler staple -q "$APP"
  if ! spctl -a -t exec -vv "$APP" 2>&1 | grep -q "source=Notarized Developer ID"; then
    echo "Gatekeeper doesn't accept the notarized app:" >&2
    spctl -a -t exec -vv "$APP" >&2
    exit 1
  fi
  STAGE="$(mktemp -d)"
  ART="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  mkdir "$STAGE/.background"
  swift "$ROOT/scripts/dmg-background.swift" "$ART" >/dev/null
  # One TIFF with both sizes, so the picture is sharp on Retina screens.
  tiffutil -cathidpicheck "$ART/background.png" "$ART/background@2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null
  NAME="Tito $VERSION"
  if [[ -d "/Volumes/$NAME" ]]; then
    echo "A disk named \"$NAME\" is already open. Eject it, then build again." >&2
    exit 1
  fi
  RW="$ART/rw.dmg"
  hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -format UDRW -fs HFS+ "$RW"
  hdiutil attach -quiet -readwrite -noverify -noautoopen "$RW"
  # Window: 660 x 300 points of content (the background's size) plus the title bar.
  if ! osascript >/dev/null <<APPLESCRIPT
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 448}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Tito.app" of container window to {170, 150}
    set position of item "Applications" of container window to {490, 150}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
  then
    hdiutil detach -quiet "/Volumes/$NAME"
    echo "Finder didn't lay out the DMG window. Allow Terminal to control Finder (System Settings › Privacy & Security › Automation), then build again." >&2
    exit 1
  fi
  sync
  hdiutil detach -quiet "/Volumes/$NAME"
  hdiutil convert -quiet "$RW" -format UDZO -o "$DMG"
  codesign --force --sign "$RELEASE_IDENTITY" --timestamp "$DMG"
  notarize "$DMG"
  xcrun stapler staple -q "$DMG"
  if ! spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | grep -q "source=Notarized Developer ID"; then
    echo "Gatekeeper doesn't accept the notarized DMG:" >&2
    spctl -a -t open --context context:primary-signature -vv "$DMG" >&2
    exit 1
  fi
  echo "Release: $DMG"
  echo "  signed by: $RELEASE_IDENTITY, notarized and stapled (app and DMG)"
  echo "  commit: $COMMIT"
  echo "  size: $(du -h "$DMG" | cut -f1)   sha256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
  echo "Next: tag and publish it (docs/DEVELOPMENT.md, Releasing):"
  echo "  git tag v$VERSION $COMMIT && git push origin v$VERSION"
  echo "  gh release create v$VERSION \"$DMG\" --title \"Tito $VERSION\" --notes-file <notes>"
fi

#!/usr/bin/env bash
# Installs a test build of Tito on this Mac, from what's in this folder now:
#
#   ./scripts/install.sh
#
# For trying a change in the real app, as often as you like. Nothing goes to Apple and no DMG is
# made (that's ./scripts/build.sh --release, only for publishing a version). It does what an
# install by hand needs, in order, so no step is forgotten (9 Dec: four hand installs in a day
# left the helper running from a moved copy, and old copies that macOS opened as Tito):
#   1. stops if Tito is recording;
#   2. builds and signs with your Developer ID (build.sh --install);
#   3. quits Tito;
#   4. keeps one previous copy, in .build/install/previous (the one before goes to the Bin);
#   5. puts the new one in /Applications and tells macOS to forget the build-folder copies;
#   6. reloads Tito's helper, if it's installed, so it runs the new code;
#   7. opens Tito.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="/Applications/Tito.app"
NEW="$ROOT/.build/install/Tito.app"
PREVIOUS="$ROOT/.build/install/previous"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
HELPER="gui/$(id -u)/dev.ayvy.Tito.helper.user"

# 1. A meeting being recorded holds its .m4a files open for writing. Quitting now would cut it.
recording() {
  local pid
  pid="$(pgrep -x Tito || true)"
  [[ -n "$pid" ]] && lsof -p "$pid" 2>/dev/null | awk '$4 ~ /^[0-9]+[wu]$/ && /\.m4a$/' | grep -q .
}
if recording; then
  echo "Tito is recording a meeting. Stop listening first, then run this again." >&2
  exit 1
fi

# 2.
"$ROOT/scripts/build.sh" --install

# 3. Checked again: a call may have started while it built.
if recording; then
  echo "Tito started recording while this built. The new build is in $NEW; run this again after the meeting." >&2
  exit 1
fi
if pgrep -x Tito >/dev/null; then
  osascript -e 'quit app "Tito"' >/dev/null
  for _ in $(seq 1 30); do pgrep -x Tito >/dev/null || break; sleep 0.5; done
  if pgrep -x Tito >/dev/null; then
    echo "Tito didn't quit. Quit it (⌘Q in Tito), then run this again." >&2
    exit 1
  fi
fi

# 4. One previous copy only. The one before goes to the Bin, through Finder, so it can be put back.
mkdir -p "$PREVIOUS"
if [[ -e "$PREVIOUS/Tito.app" ]]; then
  "$LSREGISTER" -u "$PREVIOUS/Tito.app" 2>/dev/null || true
  if ! osascript -e "tell application \"Finder\" to delete POSIX file \"$PREVIOUS/Tito.app\"" >/dev/null; then
    echo "Couldn't move the older copy in $PREVIOUS to the Bin. Allow Terminal to control Finder" >&2
    echo "(System Settings › Privacy & Security › Automation), or move it yourself, then run this again." >&2
    exit 1
  fi
fi
if [[ -e "$DEST" ]]; then
  mv "$DEST" "$PREVIOUS/Tito.app"
  "$LSREGISTER" -u "$PREVIOUS/Tito.app" 2>/dev/null || true
fi

# 5. macOS opens any copy of Tito it knows about when asked for Tito; only /Applications should count.
ditto "$NEW" "$DEST"
"$LSREGISTER" -u "$NEW" 2>/dev/null || true
"$LSREGISTER" -f "$DEST" 2>/dev/null || true

# 6. The helper keeps running the moved copy's code until it restarts. Unload and load it from its
# file: `launchctl kickstart -k` waited forever on a job launchd had given up starting (9 Dec,
# after Tito had been moved away and its program was missing).
AGENT="$HOME/Library/LaunchAgents/dev.ayvy.Tito.helper.user.plist"
if [[ -f "$AGENT" ]]; then
  launchctl bootout "$HELPER" 2>/dev/null || true
  # Loading again while the old job is still stopping fails ("Bootstrap failed: 5", 10 Dec), and
  # left answers off. Wait for it to go, then try a few times.
  for _ in $(seq 1 20); do launchctl print "$HELPER" >/dev/null 2>&1 || break; sleep 0.5; done
  loaded=false
  for _ in 1 2 3 4 5; do
    if launchctl bootstrap "gui/$(id -u)" "$AGENT" 2>/dev/null; then loaded=true; break; fi
    sleep 1
  done
  if $loaded; then
    echo "Reloaded Tito's helper with the new code."
  else
    echo "Couldn't start Tito's helper again. Answers are off until it starts: run" >&2
    echo "  launchctl bootstrap gui/$(id -u) \"$AGENT\"" >&2
  fi
fi

# 7.
open "$DEST"
INFO="$DEST/Contents/Info"
echo "Installed: $DEST"
echo "  version $(defaults read "$INFO" CFBundleShortVersionString) ($(defaults read "$INFO" CFBundleVersion)), $(defaults read "$INFO" TitoBuild 2>/dev/null || echo "test build")"
echo "  previous copy: $PREVIOUS/Tito.app"

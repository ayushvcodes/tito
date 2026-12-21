#!/bin/bash
# Stops Tito's background helper and stops it starting at login. Double-click
# "Uninstall Tito helper" in Finder. Nothing is deleted: the background-item file is moved
# to ~/.tito/ so you can see what was there, and remove it yourself if you want.
set -euo pipefail

LABEL="dev.ayvy.Tito.helper.user"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [[ -f "$PLIST" ]]; then
  mkdir -p "$HOME/.tito"
  mv "$PLIST" "$HOME/.tito/$LABEL.removed-$(date +%Y%m%d-%H%M%S).plist"
fi

echo
echo "Tito's background helper is stopped and won't start at login."
echo "Transcription keeps working; answers are off until you install it again."
echo
echo "You can close this window."

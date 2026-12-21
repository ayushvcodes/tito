#!/bin/bash
# Starts Tito's helper by hand ("Start Tito helper" in Finder, or ./scripts/bridge.sh). Installed
# in the background, macOS runs Tito Helper (Contents/MacOS/TitoHelper) instead.
# Background items start with a bare PATH, so add the places claude, gh and git live.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
cd "$(dirname "$0")"
# tito-git (next to this file) is the only command the agent may run.
export PATH="$(pwd):$PATH"
exec /usr/bin/python3 -u tito_bridge.py

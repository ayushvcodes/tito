#!/bin/bash
# Installs Tito's helper as a background item for your user, once. Double-click
# "Install Tito helper" (this file, bundled in Tito.app) in Finder.
#
# Why this exists: macOS doesn't let a sandboxed app register a background item that runs
# outside the sandbox (SMAppServiceErrorDomain 1, "Operation not permitted"; tested 9 Dec with
# signed and notarized test apps, signature makes no difference). A file you run yourself can,
# because it runs outside the sandbox. The helper takes this file away again when Tito is
# deleted, and on Turn off answers or Uninstall Tito… (removal.py).
#
# What it does: first checks for Apple's command-line tools (the helper runs on their Python and
# git) and, if they're missing, opens Apple's installer for them and stops. Then writes
# ~/Library/LaunchAgents/dev.ayvy.Tito.helper.user.plist, which tells macOS to run Tito's helper
# (Tito Helper in the app, or run.sh next to this file in an older build) in the background,
# restart it if it stops, and start it when you log in. Output goes to ~/.tito/helper.out and
# helper.err. What it found goes to ~/.tito/shared/Bridge/install-check.json for Tito's setup.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$(cd "$HERE/../../.." && pwd)"

# The helper must point at a Tito that stays put. Run from the disk image (/Volumes/...) or
# from a copy macOS moved aside on first open (AppTranslocation), it would keep pointing at a
# place that disappears (security review, 8 Dec).
case "$APP" in
  /Volumes/*|*/AppTranslocation/*)
    echo
    echo "Move Tito to your Applications folder first, open it from there, then run this again."
    echo
    echo "You can close this window."
    exit 1 ;;
esac

# Paths go into a plist (XML) and a JSON file; a folder name with & < > or a quote broke both.
xml() { local s="${1//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; printf '%s' "$s"; }
json() { local s="${1//\\/\\\\}"; s="${s//\"/\\\"}"; printf '%s' "$s"; }
LABEL="dev.ayvy.Tito.helper.user"
AGENTS="$HOME/Library/LaunchAgents"
PLIST="$AGENTS/$LABEL.plist"
DOMAIN="gui/$(id -u)"
CHECK="$HOME/.tito/shared/Bridge/install-check.json"

mkdir -p "$AGENTS" "$HOME/.tito" "$(dirname "$CHECK")"
# Readable only by you: other accounts on the Mac can look inside your home folder (21 Dec).
[[ -L "$HOME/.tito" ]] || chmod 700 "$HOME/.tito"

# Apple's command-line tools: without them /usr/bin/python3 and git are placeholders that only
# offer to install them, and the helper never starts (5 Dec).
TOOLS=true
if ! xcode-select -p >/dev/null 2>&1 || ! /usr/bin/python3 -c "import sys" >/dev/null 2>&1 \
   || ! /usr/bin/git --version >/dev/null 2>&1; then
  TOOLS=false
fi
printf '{"at": %s, "tools": %s, "app": "%s"}\n' "$(date +%s)" "$TOOLS" "$(json "$APP")" > "$CHECK"
if [[ "$TOOLS" == false ]]; then
  xcode-select --install >/dev/null 2>&1 || true
  echo
  echo "Tito's helper needs Apple's command-line tools (they give your Mac Python and git)."
  echo "Apple's installer has opened in a separate window: click Install there."
  echo "When it finishes, double-click \"Install Tito helper\" again."
  echo
  echo "You can close this window."
  exit 1
fi

# Tito Helper starts the helper so macOS asks about file access for it alone; older builds
# have only run.sh.
if [[ -x "$APP/Contents/MacOS/TitoHelper" ]]; then
  PROGRAM="<string>$(xml "$APP")/Contents/MacOS/TitoHelper</string>"
else
  PROGRAM="<string>/bin/bash</string>
		<string>$(xml "$HERE")/run.sh</string>"
fi
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		$PROGRAM
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>30</integer>
	<!-- Interactive, not Background: macOS throttles Background processes' CPU and disk, and
	     answers took 118 s instead of about 11 s (seen 26 Nov). -->
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>StandardOutPath</key>
	<string>$(xml "$HOME")/.tito/helper.out</string>
	<key>StandardErrorPath</key>
	<string>$(xml "$HOME")/.tito/helper.err</string>
</dict>
</plist>
EOF

# Replace an earlier install, if any, then start this one.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"

echo
echo "Done. Tito's helper is installed. It runs in the background now and starts when you log in."
echo "If your repos are in Documents, Desktop or Downloads, macOS asks whether Tito may read them: click Allow."
echo "If a helper is already running in a Terminal window, close that window: this one takes over within a minute."
echo "It removes itself when you delete Tito, turn off answers, or choose Uninstall Tito… in the Tito menu."
echo
echo "You can close this window."

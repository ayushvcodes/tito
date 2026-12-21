#!/usr/bin/env bash
# Start the Tito bridge: answers questions from the panel and keeps the repo index fresh.
# Leave it running in a terminal during meetings; Ctrl-C stops it.
#
# Settings (environment variables, all optional):
#   TITO_WORKSPACE          folder holding your repo clones (default ~/Developer)
#   TITO_ASK_MODEL          model for in-meeting answers (default sonnet)
#   TITO_INDEX_MODEL        model for the repo index (default sonnet)
#   TITO_REFRESH_MINUTES    how often to check repos for new commits (default 30)
set -euo pipefail
cd "$(dirname "$0")/../bridge"
exec python3 -u tito_bridge.py "$@"

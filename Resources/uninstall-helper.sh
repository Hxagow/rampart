#!/bin/zsh
# Uninstalls the Rampart daemon. Refuses while a block is running.
set -euo pipefail

LABEL="ch.flo.rempart.daemon"
DST_BIN="/Library/PrivilegedHelperTools/$LABEL"
DST_PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [[ -x "$DST_BIN" ]]; then
  "$DST_BIN" --cleanup
fi

launchctl bootout "system/$LABEL" 2>/dev/null || true
rm -f "$DST_PLIST" "$DST_BIN" /var/run/ch.flo.rempart.sock
rm -rf "/Library/Application Support/Rempart"

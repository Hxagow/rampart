#!/bin/zsh
# Installs the Rampart root daemon. Run by the app through an administrator prompt.
# Usage: install-helper.sh /path/to/Rampart.app
set -euo pipefail

APP="$1"
LABEL="ch.flo.rempart.daemon"
SRC_BIN="$APP/Contents/Helpers/$LABEL"
SRC_PLIST="$APP/Contents/Resources/$LABEL.plist"
DST_BIN="/Library/PrivilegedHelperTools/$LABEL"
DST_PLIST="/Library/LaunchDaemons/$LABEL.plist"
SUPPORT="/Library/Application Support/Rempart"

[[ -x "$SRC_BIN" ]] || { echo "Service binary not found: $SRC_BIN" >&2; exit 1; }
[[ -f "$SRC_PLIST" ]] || { echo "Service plist not found: $SRC_PLIST" >&2; exit 1; }

mkdir -p /Library/PrivilegedHelperTools "$SUPPORT"
chown root:wheel "$SUPPORT"
chmod 755 "$SUPPORT"

install -o root -g wheel -m 755 "$SRC_BIN" "$DST_BIN.new"
/usr/bin/xattr -c "$DST_BIN.new" 2>/dev/null || true
mv -f "$DST_BIN.new" "$DST_BIN"
install -o root -g wheel -m 644 "$SRC_PLIST" "$DST_PLIST"

launchctl bootout "system/$LABEL" 2>/dev/null || true
for attempt in {1..20}; do
  if launchctl bootstrap system "$DST_PLIST" 2>/dev/null; then
    launchctl enable "system/$LABEL"
    exit 0
  fi
  sleep 0.5
done
launchctl bootstrap system "$DST_PLIST"

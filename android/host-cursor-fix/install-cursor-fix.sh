#!/usr/bin/env bash
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then
  echo "Run this script with sudo."
  exit 1
fi
bundle='/home/nostar/Documents/Default Project/rsutdesk/flutter/build/linux/x64/release/bundle'
destination=/usr/share/rustdesk
backup="/usr/share/rustdesk-backup-$(date +%Y%m%d-%H%M%S)"
test -x "$bundle/rustdesk"
test -f "$bundle/lib/librustdesk.so"
test -d "$destination"
expected=74890fa9bca61437a31fab003611b2b1f46d77f098521bcbb9d06af12c96285e
test "$(sha256sum "$bundle/lib/librustdesk.so" | cut -d' ' -f1)" = "$expected"
cp -a "$destination" "$backup"
echo "Backup: $backup"
stage=$(mktemp -d /usr/share/rustdesk-cursor-stage.XXXXXX)
cp -a "$destination/." "$stage/"
cp -a "$bundle/." "$stage/"
chown -R root:root "$stage"
chmod -R go-w "$stage"
chmod 755 "$stage"
systemctl stop rustdesk
pkill -x rustdesk || true
rollback() {
  echo "Installation failed; restoring $backup"
  cp -a "$backup/." "$destination/"
  systemctl start rustdesk || true
}
trap rollback ERR
cp -a "$stage/." "$destination/"
systemctl start rustdesk
systemctl is-active --quiet rustdesk
trap - ERR
rm -rf "$stage"
echo "Cursor-fix bundle installed. Reopen RustDesk and reconnect the phone."

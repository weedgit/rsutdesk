#!/usr/bin/env bash
set -euo pipefail
test "$(id -u)" = 0
rule=/home/nostar/99-rustdesk-vmware-mouse.rules
device=/dev/input/by-id/usb-VMware_VMware_Virtual_USB_Mouse-event-mouse
test -f "$rule"
test -e "$device"
command -v setfacl >/dev/null || { echo "Install the acl package first."; exit 1; }
install -m 644 "$rule" /etc/udev/rules.d/99-rustdesk-vmware-mouse.rules
udevadm control --reload-rules
udevadm trigger --action=change "$(readlink -f "$device")"
setfacl -m u:nostar:r-- "$(readlink -f "$device")"
device=/dev/input/by-path/platform-i8042-serio-1-event-mouse
if [ -e "$device" ]; then
  udevadm trigger --action=change "$(readlink -f "$device")"
  setfacl -m u:nostar:r-- "$(readlink -f "$device")"
fi
echo "Read access granted to nostar for the VMware mouse devices only."

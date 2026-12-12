#!/bin/bash
# Install the patched brcmfmac driver (github.com/Bogdan7c/macbook-bcm43602-wifi-fix, commit 35dd57c,
# reviewed copy next to this script). Removes the earlier NVRAM/modprobe files that would conflict.
# Undo: sudo bash "macbook-bcm43602-wifi-fix/uninstall.sh"
set -euo pipefail
DIR="$(dirname "$(readlink -f "$0")")"; FIX="$DIR/macbook-bcm43602-wifi-fix"
MODEL=$(cat /sys/class/dmi/id/product_name)
echo "==> Removing conflicting files from earlier attempts"
# board-specific NVRAM is loaded BEFORE the generic one, so it would hide the new file
sudo rm -fv "/lib/firmware/brcm/brcmfmac43602-pcie.Apple Inc.-$MODEL.txt"
# same option is written by the installer (plus roamoff/fixed_regdom)
sudo rm -fv /etc/modprobe.d/90-brcmfmac.conf
echo "==> Running installer (builds driver from kernel.org source, ~2-5 min)"
sudo bash "$FIX/install.sh"
echo; echo "==> Status"
echo "fixed_regdom=$(cat /sys/module/brcmfmac/parameters/fixed_regdom 2>/dev/null)  bands=$(iw phy | grep -c 'Band ')"
sleep 5; nmcli dev wifi rescan 2>/dev/null; sleep 6
nmcli -f SSID,CHAN,SIGNAL,SECURITY dev wifi list | head -15
if [ -n "${WIFI_5G_SSID:-}" ]; then
  echo; echo "==> Connecting to $WIFI_5G_SSID (enter the Wi-Fi password if asked)"
  nmcli --ask --wait 40 dev wifi connect "$WIFI_5G_SSID" && iw dev wlan0 link | grep -E 'SSID|freq|signal|bitrate'
else
  echo; echo "Connect to your 5 GHz network now (or rerun with WIFI_5G_SSID=<name>)."
fi

#!/bin/bash
# Make the BCM43602 5 GHz Wi-Fi setup robust across reboots and kernel updates.
#  1. NetworkManager: prefer your 5 GHz network, stop autoconnecting to 2.4 GHz profiles that the
#     chip can't join (they cause the "password required" pop-ups at boot).
#  2. Self-heal service: at boot, if the patched brcmfmac is missing for the running kernel
#     (e.g. the rebuild after a kernel update failed), rebuild it and reload the driver.
# Usage: WIFI_5G_SSID="<your 5 GHz network name>" bash mbp13-3-wifi-persist.sh
set -euo pipefail
NET5="${WIFI_5G_SSID:?set WIFI_5G_SSID to the name of your 5 GHz Wi-Fi network}"

echo "==> 1/2 NetworkManager profiles"
nmcli -t -f NAME,UUID,TYPE con show | grep ':802-11-wireless$' | while IFS=: read -r name uuid _; do
  if [ "$name" = "$NET5" ]; then
    sudo nmcli con modify "$uuid" connection.autoconnect yes connection.autoconnect-priority 20 \
      wifi-sec.psk-flags 0
    echo "  $name: autoconnect, priority 20"
  elif nmcli -g 802-11-wireless.band,802-11-wireless.ssid con show "$uuid" | grep -qiE '5g|^a$'; then
    echo "  $name: left as is (5 GHz)"
  else
    sudo nmcli con modify "$uuid" connection.autoconnect no
    echo "  $name: autoconnect OFF (2.4 GHz network - connect manually / via wifi-band.sh)"
  fi
done
if ! sudo nmcli -s -g 802-11-wireless-security.psk con show "$NET5" | grep -q .; then
  read -rsp "  Password for $NET5 (stored system-wide so it connects before login): " P; echo
  sudo nmcli con modify "$NET5" wifi-sec.psk "$P" wifi-sec.psk-flags 0
fi

echo "==> 2/2 Self-heal service for kernel updates"
sudo tee /usr/local/sbin/bcm43602-selfheal >/dev/null <<'EOF'
#!/bin/bash
# Rebuild the patched brcmfmac if the running kernel doesn't have it, then reload the driver.
[ "$(cat /sys/module/brcmfmac/parameters/fixed_regdom 2>/dev/null)" = Y ] && exit 0
modinfo -F parm brcmfmac 2>/dev/null | grep -q '^fixed_regdom' || {
  echo "patched brcmfmac missing for $(uname -r), rebuilding"
  for i in 1 2 3; do bash /usr/local/lib/bcm43602-wifi-fix/install.sh --rebuild-only && break; sleep 60; done
}
modinfo -F parm brcmfmac | grep -q '^fixed_regdom' || { echo "rebuild failed"; exit 1; }
modprobe -r brcmfmac_wcc brcmfmac; modprobe brcmfmac; sleep 3; systemctl restart wpa_supplicant
echo "patched brcmfmac active: fixed_regdom=$(cat /sys/module/brcmfmac/parameters/fixed_regdom)"
EOF
sudo chmod 755 /usr/local/sbin/bcm43602-selfheal
sudo tee /etc/systemd/system/bcm43602-selfheal.service >/dev/null <<'EOF'
[Unit]
Description=Rebuild patched brcmfmac (BCM43602 Wi-Fi fix) if missing for this kernel
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/bcm43602-selfheal
TimeoutStartSec=900

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable bcm43602-selfheal.service
sudo systemctl start bcm43602-selfheal.service && journalctl -u bcm43602-selfheal -n 3 --no-pager -o cat

echo; echo "Done. Reboot now; after login check:"
echo "  cat /sys/module/brcmfmac/parameters/fixed_regdom   -> Y"
echo "  iw dev wlan0 link | grep SSID                       -> $NET5"

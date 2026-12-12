#!/bin/bash
# Fix: Wi-Fi dead after boot since the normal (host-only) initramfs is used.
# Cause: dracut put brcmfmac in the initramfs without its vendor module brcmfmac_wcc ->
#        "brcmf_fwvid_request_module: mod=wcc: failed" -> firmware crash at boot.
# Fix:   1. keep all Broadcom Wi-Fi modules OUT of the initramfs (they load from the root fs,
#           complete, like before);
#        2. watchdog: if brcmfmac is loaded but no Wi-Fi interface exists after boot, reload it.
# Does NOT touch the running Wi-Fi driver. Usage: bash mbp13-3-wifi-boot-fix.sh
set -euo pipefail
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

log "1/3 Keep Wi-Fi modules out of the initramfs"
echo 'omit_drivers+=" brcmfmac brcmfmac_wcc brcmfmac-wcc brcmfmac_bca brcmfmac-bca brcmfmac_cyw brcmfmac-cyw brcmutil "' \
  | sudo tee /etc/dracut.conf.d/91-no-brcmfmac.conf >/dev/null
sudo reinstall-kernels

log "2/3 Verify initramfs contents (must list NO brcm modules)"
ESP=$(sudo bootctl --print-esp-path); MID=$(cat /etc/machine-id); bad=0
for d in "$ESP/$MID"/*/; do
  k=$(basename "$d"); f="$d/initrd"
  sudo test -f "$f" || continue
  n=$(sudo lsinitrd "$f" 2>/dev/null | grep -c 'brcm' || true)
  echo "  $k: brcm files in initramfs = $n"; [ "$n" = 0 ] || bad=1
done
[ $bad = 0 ] || { echo "!! Wi-Fi modules still in an initramfs - stopping, send me this output"; exit 1; }

log "3/3 Wi-Fi watchdog"
sudo tee /usr/local/sbin/bcm43602-watchdog >/dev/null <<'EOF'
#!/bin/bash
# If brcmfmac is loaded but no Wi-Fi interface came up, reload the driver (up to 3 tries).
has_if(){ for n in /sys/class/net/*; do
  [ "$(basename "$(readlink -f "$n/device/driver" 2>/dev/null)")" = brcmfmac ] && return 0; done; return 1; }
for i in $(seq 1 20); do has_if && exit 0; sleep 1; done
for t in 1 2 3; do
  logger -t bcm43602-watchdog "no Wi-Fi interface - reloading brcmfmac (try $t)"
  modprobe -r brcmfmac_wcc brcmfmac 2>/dev/null; sleep 2; modprobe brcmfmac
  for i in $(seq 1 15); do has_if && { logger -t bcm43602-watchdog "Wi-Fi interface is up"; exit 0; }; sleep 1; done
done
logger -t bcm43602-watchdog "Wi-Fi still down after 3 reloads"; exit 1
EOF
sudo chmod 755 /usr/local/sbin/bcm43602-watchdog
sudo tee /etc/systemd/system/bcm43602-watchdog.service >/dev/null <<'EOF'
[Unit]
Description=Reload the BCM43602 Wi-Fi driver if no Wi-Fi interface came up at boot
After=NetworkManager.service systemd-modules-load.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/bcm43602-watchdog
TimeoutStartSec=120

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable bcm43602-watchdog.service
sudo systemctl start bcm43602-watchdog.service   # no-op now: Wi-Fi is up
echo; echo "Done. Wi-Fi was not touched. Reboot to confirm; then run:"
echo "  journalctl -b -k | grep -E 'brcmf.*(crash|failed)'   -> nothing"
echo "  iw dev wlan0 link | grep SSID"

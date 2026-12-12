#!/bin/bash
# MacBookPro13,3: make the Wi-Fi / Touch Bar / Intel-graphics / hibernate setup survive updates.
#  1. Boot: stop generating "fallback" entries (they sort above the normal kernel and become the
#     default); show the boot menu 3 s so the LTS kernel is always reachable for recovery.
#  2. Pacman hook after every kernel install/upgrade: build ALL DKMS modules (Touch Bar,
#     patched Wi-Fi) for EVERY installed kernel and print a clear warning if anything is missing.
#  3. Boot guard service: re-asserts the Intel GPU preference (macOS can reset it), repairs the
#     hibernate resume offset if the swap file moved, re-enables swap.
#  4. Backup of every custom file to ~/mbp13-3-config-backup.tar.gz (for a reinstall).
# Usage: bash mbp13-3-resilience.sh
set -euo pipefail
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
MID=$(cat /etc/machine-id)

log "1/4 Boot entries"
C=/etc/kernel-install-for-dracut.conf
if grep -q '^NO_DRACUT_FALLBACK=' $C; then sudo sed -i 's/^NO_DRACUT_FALLBACK=.*/NO_DRACUT_FALLBACK="true"/' $C
else echo 'NO_DRACUT_FALLBACK="true"' | sudo tee -a $C >/dev/null; fi
ESP=$(sudo bootctl --print-esp-path 2>/dev/null || echo /efi)
echo "current loader.conf:"; sudo cat "$ESP/loader/loader.conf" 2>/dev/null || true
echo "removing old fallback entries:"
sudo find "$ESP/loader/entries" -name '*-fallback.conf' -print -delete
sudo find "$ESP/$MID" -name 'initrd-fallback' -print -delete
LC="$ESP/loader/loader.conf"
if sudo grep -q '^timeout' "$LC"; then sudo sed -i 's/^timeout.*/timeout 3/' "$LC"; else echo 'timeout 3' | sudo tee -a "$LC" >/dev/null; fi
sudo sed -i '/^default/d' "$LC"   # newest normal kernel is the default
echo "loader.conf:"; sudo cat "$LC"

log "2/4 Post-kernel-update check hook"
sudo tee /usr/local/sbin/mbp-kernel-check >/dev/null <<'EOF'
#!/bin/bash
# Build every DKMS module for every installed kernel, then verify the MacBook fixes are present.
ok=1
for v in /usr/lib/modules/*/vmlinuz; do
  k=$(basename "$(dirname "$v")")
  dkms autoinstall -k "$k" >/dev/null 2>&1 || true
  modinfo -k "$k" -F parm brcmfmac 2>/dev/null | grep -q '^fixed_regdom' \
    || { echo "!! MacBook: patched Wi-Fi driver MISSING for $k (bcm43602-selfheal will retry at boot)"; ok=0; }
  modinfo -k "$k" -n apple-ibridge >/dev/null 2>&1 \
    || { echo "!! MacBook: Touch Bar driver MISSING for $k"; ok=0; }
done
[ $ok = 1 ] && echo "MacBook fixes OK for all kernels"
exit 0
EOF
sudo chmod 755 /usr/local/sbin/mbp-kernel-check
sudo mkdir -p /etc/pacman.d/hooks
sudo tee /etc/pacman.d/hooks/95-mbp-kernel-check.hook >/dev/null <<'EOF'
[Trigger]
Operation = Install
Operation = Upgrade
Type = Path
Target = usr/lib/modules/*/vmlinuz

[Action]
Description = MacBook: checking Wi-Fi / Touch Bar drivers for all kernels...
When = PostTransaction
Exec = /usr/local/sbin/mbp-kernel-check
Depends = dkms
EOF
sudo /usr/local/sbin/mbp-kernel-check

log "3/4 Boot guard"
sudo tee /usr/local/sbin/mbp-guard >/dev/null <<'EOF'
#!/bin/bash
# Re-check the MacBook setup at every boot and repair what can drift.
V=/sys/firmware/efi/efivars/gpu-power-prefs-fa4ce28d-b62f-4c99-9cc3-6815686e30f9
cur=$(od -An -tx1 -j4 -N1 "$V" 2>/dev/null | tr -d ' ')
if [ "$cur" != 01 ]; then
  /usr/local/sbin/mbp-gpu-prefs intel >/dev/null
  logger -t mbp-guard "gpu-power-prefs was '$cur' (macOS boot?), set back to Intel - takes effect after the next full power-off"
fi
swapon --show=NAME --noheadings | grep -qx /swapfile || swapon -p 10 /swapfile
OFF=$(filefrag -v /swapfile 2>/dev/null | awk '$1=="0:"{sub(/\.\./,"",$4); print $4}')
CUR=$(grep -o 'resume_offset=[0-9]*' /etc/kernel/cmdline | cut -d= -f2)
if [ -n "$OFF" ] && [ "$OFF" != "$CUR" ]; then
  sed -i -E "s/resume_offset=[0-9]*/resume_offset=$OFF/" /etc/kernel/cmdline
  reinstall-kernels >/dev/null 2>&1
  logger -t mbp-guard "swap file moved: resume_offset $CUR -> $OFF, boot entries rebuilt"
fi
logger -t mbp-guard "checked: gpu=intel swap=on resume_offset=${OFF:-?}"
EOF
sudo chmod 755 /usr/local/sbin/mbp-guard
sudo tee /etc/systemd/system/mbp-guard.service >/dev/null <<'EOF'
[Unit]
Description=MacBookPro13,3: re-check GPU preference, swap and hibernate settings
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/mbp-guard

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now mbp-guard.service
journalctl -t mbp-guard -n 2 --no-pager -o cat

log "4/4 Backup of the custom configuration"
B=~/mbp13-3-config-backup.tar.gz
sudo tar -czf "$B" --ignore-failed-read \
  /etc/kernel/cmdline /etc/kernel-install-for-dracut.conf /etc/modprobe.d /etc/dracut.conf.d \
  /etc/systemd/sleep.conf.d /etc/systemd/logind.conf.d /etc/udev/rules.d /etc/pacman.d/hooks \
  /etc/systemd/system/touchbar.service /etc/systemd/system/mbp-*.service \
  /etc/systemd/system/bcm43602-selfheal.service /etc/systemd/system/nm-sae-to-psk.service \
  /usr/lib/systemd/system-sleep /usr/local/sbin /usr/local/lib/bcm43602-wifi-fix \
  /usr/src/appleibridge-0.1 /lib/firmware/brcm/brcmfmac43602-pcie.txt \
  "$HOME/.config/powerdevilrc" 2>/dev/null || true
sudo chown "$USER": "$B"; ls -lh "$B"

log "Rebuilding boot entries (without fallback)"
sudo reinstall-kernels
echo; echo "Done. Reboot once: the boot menu shows for 3 s and the normal kernel is the default."

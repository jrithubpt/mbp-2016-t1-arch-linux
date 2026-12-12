#!/bin/bash
# fnstrip extras that need root (fnstrip itself is already installed for your user).
#   bash mbp13-3-fnstrip.sh            install
#   bash mbp13-3-fnstrip.sh --revert   remove these + switch the Touch Bar back to T1Bridge's built-in bar
#  1. brightnessctl            -> brightness + keyboard light sliders work
#  2. v4l2loopback (official)  -> virtual camera "T1 camera (browser)" for video calls (on demand)
#  3. kernel-update check also checks the virtual camera driver
# Touches NO Wi-Fi settings, no boot image, no kernel cmdline. No reboot needed.
set -uo pipefail
ok(){ printf '  \033[32m✔\033[0m %s\n' "$*"; }; bad(){ printf '  \033[31m✘\033[0m %s\n' "$*"; }
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
[ "$EUID" -eq 0 ] && { echo "Run as your normal user (it calls sudo)."; exit 1; }
sudo -v || exit 1
MP=/etc/modprobe.d/v4l2loopback.conf; ML=/etc/modules-load.d/v4l2loopback.conf
KC=/usr/local/sbin/mbp-kernel-check

if [ "${1:-}" = --revert ]; then
  log "Removing fnstrip extras"
  systemctl --user stop t1-webcam.service 2>/dev/null
  rm -f ~/.config/t1bridge/renderer; systemctl --user restart t1-touchbar.service
  ok "Touch Bar back to T1Bridge's built-in bar (fnstrip files stay in ~/.local/bin, unused)"
  sudo modprobe -r v4l2loopback 2>/dev/null
  sudo rm -f "$MP" "$ML"
  pacman -Q v4l2loopback-dkms >/dev/null 2>&1 && sudo pacman -R --noconfirm v4l2loopback-dkms
  sudo sed -i '/v4l2loopback/d' "$KC"; bash -n "$KC" && ok "kernel-update check restored"
  exit 0
fi

log "1/3 Packages (official Arch repositories)"
sudo pacman -S --needed brightnessctl v4l2loopback-dkms || { bad "package install failed - nothing else changed"; exit 1; }
for v in /usr/lib/modules/*/vmlinuz; do k=$(basename "$(dirname "$v")")
  modinfo -k "$k" -n v4l2loopback >/dev/null 2>&1 && ok "$k: virtual camera driver built" || bad "$k: virtual camera driver missing (browser camera only)"
done

log "2/3 Virtual camera"
printf '%s\n' '# Virtual webcam for browsers: the T1 camera only sends H.264, which browsers refuse.' \
  '# ~/.config/systemd/user/t1-webcam.service decodes it into /dev/video10 while the Touch Bar camera button is lit.' \
  'options v4l2loopback devices=1 video_nr=10 card_label="T1 camera (browser)" exclusive_caps=1' | sudo tee "$MP" >/dev/null
echo v4l2loopback | sudo tee "$ML" >/dev/null
sudo modprobe -r v4l2loopback 2>/dev/null; sudo modprobe v4l2loopback
sleep 1; [ -e /dev/video10 ] && ok "/dev/video10 \"$(cat /sys/class/video4linux/video10/name)\" ready (loads at every boot)" || bad "virtual camera did not appear"

log "3/3 Kernel-update check"
if ! grep -q v4l2loopback "$KC"; then
  sudo sed -i '/^  modinfo -k "\$k" -n apple-ibridge >\/dev\/null 2>&1 \\$/i\
  modinfo -k "$k" -n v4l2loopback >/dev/null 2>&1 || { echo "!! MacBook: browser camera driver (v4l2loopback) MISSING for $k"; ok=0; }  # v4l2loopback' "$KC"
fi
bash -n "$KC" && grep -q v4l2loopback "$KC" && ok "kernel-update check also checks the virtual camera" || bad "could not update the kernel-update check"
sudo "$KC" | tail -3 | sed 's/^/    /'

echo
systemctl --user restart t1-touchbar.service
iw dev wlan0 link | grep -q Connected && ok "Wi-Fi still connected" || bad "Wi-Fi not connected (this script did not touch it)"
echo "Done. Brightness sliders work now. Camera: double-tap Fn, tap the camera button, then in the browser pick \"T1 camera (browser)\"."

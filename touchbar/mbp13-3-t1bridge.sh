#!/bin/bash
# MacBookPro13,3: switch the Touch Bar to T1Bridge (custom-drawn bar) - or back.
# Run in Konsole as your user:
#   bash mbp13-3-t1bridge.sh            install (then FULL shut down + power on)
#   bash mbp13-3-t1bridge.sh --revert   back to the previous Touch Bar driver (then reboot)
#
# What install does (Wi-Fi, speakers, graphics are NOT touched):
#  1. installs the verified T1Bridge 0.1.12 packages from ./t1bridge/ (no third-party repo)
#  2. puts its USB selector (t1_cfgsel) in the boot image (dracut) - checks Wi-Fi stays OUT of it
#  3. disables (does not remove) the old Touch Bar service + its hibernate hook
#  4. Esc fallback: if T1Bridge fails at boot, the old Touch Bar driver starts by itself
#  5. starts the Touch Bar program with every KDE login (fixes upstream bug #35)
# Touch ID packages are NOT installed (separate step later).
set -uo pipefail
HERE=$(dirname "$(readlink -f "$0")"); P=$HERE/t1bridge
PKG1=t1bridge-0.1.12-1-x86_64.pkg.tar.zst;      SHA1=2fe61a31d3b639f4e99c0f380788bfbd0e4fd07ebd90642ea3d742cd1a147cbb
PKG2=t1bridge-dkms-0.1.12-1-x86_64.pkg.tar.zst; SHA2=41e5f93a49cbe2a27283e1af60c4f185c96eca60549c8d85b33ad274c49ea374
L=/usr/local/lib/mbp-t1bridge            # keeps originals for --revert
FLAG=/etc/mbp-t1bridge
DRACUT=/etc/dracut.conf.d/93-t1bridge.conf
HOOK=/usr/lib/systemd/system-sleep/50-touchbar
ok(){ printf '  \033[32m✔\033[0m %s\n' "$*"; }; bad(){ printf '  \033[31m✘\033[0m %s\n' "$*"; }
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die(){ bad "$*"; echo "  Nothing more was changed. See the README (troubleshooting)."; exit 1; }
[ "$EUID" -eq 0 ] && { echo "Run as your normal user (it calls sudo)."; exit 1; }
sudo -v || exit 1
ESP=$(sudo bootctl --print-esp-path)
kernels(){ for v in /usr/lib/modules/*/vmlinuz; do basename "$(dirname "$v")"; done; }
initrd_of(){ sudo find "$ESP" /boot -maxdepth 3 \( -path "*/$1/initrd" -o -name "initramfs-$1.img" \) 2>/dev/null | head -1; }
LS=$(mktemp); trap 'rm -f "$LS"' EXIT
initrd_has(){ grep -cE "$2" "$LS" || true; }   # $1 unused (listing already loaded)
check_initrds(){ # $1 = yes/no: must t1_cfgsel be inside?
  local k img f=0
  for k in $(kernels); do
    img=$(initrd_of "$k")
    [ -n "$img" ] || { bad "$k: no boot image found"; f=1; continue; }
    sudo lsinitrd "$img" > "$LS" 2>/dev/null
    [ "$(wc -l < "$LS")" -gt 100 ] || { bad "$k: cannot read boot image $img"; f=1; continue; }
    [ "$(initrd_has "$k" '/brcm[a-z_-]*\.ko')" = 0 ] && ok "$k: Wi-Fi driver not in boot image (correct)" || { bad "$k: Wi-Fi driver IN boot image - DO NOT REBOOT"; f=1; }
    [ "$(initrd_has "$k" 'apple-ib|apple_ib')" = 0 ] || { bad "$k: old Touch Bar driver in boot image - DO NOT REBOOT"; f=1; }
    if [ "$1" = yes ]; then [ "$(initrd_has "$k" t1_cfgsel)" -gt 0 ] && ok "$k: T1 selector in boot image" || { bad "$k: T1 selector MISSING from boot image"; f=1; }
    else [ "$(initrd_has "$k" t1_cfgsel)" = 0 ] && ok "$k: T1 selector removed from boot image" || { bad "$k: T1 selector still in boot image"; f=1; }; fi
  done; return $f; }

KCHECK_NEW='#!/bin/bash
# Build every DKMS module + the speaker driver for every installed kernel, then verify.
ok=1
ESP=$(bootctl --print-esp-path 2>/dev/null)
for v in /usr/lib/modules/*/vmlinuz; do
  k=$(basename "$(dirname "$v")")
  dkms autoinstall -k "$k" >/dev/null 2>&1 || true
  if [ -e /usr/local/lib/mbp-speakers/enabled ] && ! modinfo -k "$k" -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/; then
    /usr/local/sbin/mbp-speaker-build "$k" || true
  fi
  modinfo -k "$k" -F parm brcmfmac 2>/dev/null | grep -q "^fixed_regdom" \
    || { echo "!! MacBook: patched Wi-Fi driver MISSING for $k (bcm43602-selfheal will retry at boot)"; ok=0; }
  if [ -e /etc/mbp-t1bridge ]; then
    modinfo -k "$k" -n t1_cfgsel 2>/dev/null | grep -q /updates/ \
      || { echo "!! MacBook: T1Bridge Touch Bar driver MISSING for $k (Esc fallback will use the old driver)"; ok=0; }
    img=$(find "$ESP" /boot -maxdepth 3 \( -path "*/$k/initrd" -o -name "initramfs-$k.img" \) 2>/dev/null | head -1)
    if [ -z "$img" ] || ! lsinitrd "$img" 2>/dev/null | grep -q t1_cfgsel; then
      echo "!! MacBook: T1 selector not in boot image for $k (run: sudo reinstall-kernels)"; ok=0; fi
  fi
  modinfo -k "$k" -n apple-ibridge >/dev/null 2>&1 \
    || { echo "!! MacBook: old Touch Bar driver MISSING for $k (needed as fallback)"; ok=0; }
  if [ -e /usr/local/lib/mbp-speakers/enabled ]; then
    modinfo -k "$k" -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/ \
      || { echo "!! MacBook: speaker driver MISSING for $k (run: sudo mbp-speaker-build $k)"; ok=0; }
  fi
done
[ $ok = 1 ] && echo "MacBook fixes OK for all kernels"
exit 0'

# ------------------------------------------------------------------ revert
if [ "${1:-}" = --revert ]; then
  log "Switching back to the previous Touch Bar driver"
  systemctl --user stop t1-webcam.service 2>/dev/null; rm -f ~/.config/t1bridge/renderer   # fnstrip off
  systemctl --user disable --now t1-touchbar.service 2>/dev/null
  rm -f ~/.config/systemd/user/graphical-session.target.wants/t1-touchbar.service; systemctl --user daemon-reload
  sudo systemctl disable --now mbp-touchbar-fallback.service t1-touchbar-hw.service t1-touchbar-hw.socket 2>/dev/null
  sudo rm -f /etc/systemd/system/mbp-touchbar-fallback.service /usr/local/sbin/mbp-touchbar-fallback "$DRACUT" "$FLAG"
  pacman -Q t1bridge-dkms t1bridge >/dev/null 2>&1 && { sudo pacman -R --noconfirm t1bridge t1bridge-dkms || die "package removal failed"; }
  [ -f "$L/50-touchbar" ] && sudo install -m 755 "$L/50-touchbar" "$HOOK"
  [ -f "$L/mbp-kernel-check" ] && sudo install -m 755 "$L/mbp-kernel-check" /usr/local/sbin/mbp-kernel-check
  sudo rm -f /usr/lib/systemd/system-sleep/50-mbp-touchbar
  sudo systemctl daemon-reload; sudo systemctl enable touchbar.service
  log "Rebuilding boot images"
  sudo reinstall-kernels || die "boot image rebuild failed - DO NOT REBOOT"
  check_initrds no || die "boot image check failed - DO NOT REBOOT"
  log "Reverted. Reboot now; the Touch Bar comes back with the old driver."
  exit 0
fi

# ------------------------------------------------------------------ install
log "1/7 Checks"
grep -q MacBookPro13,3 /sys/class/dmi/id/product_name || die "not a MacBookPro13,3"
lsusb | grep -qi 05ac:8600 || die "T1 (05ac:8600) not found (recovery mode?)"
pacman -Q usbmuxd >/dev/null 2>&1 && die "usbmuxd is installed: it forces the T1 back to the old mode (upstream issue #64). Remove it first."
echo "$SHA1  $P/$PKG1" | sha256sum -c --quiet && echo "$SHA2  $P/$PKG2" | sha256sum -c --quiet || die "package checksum mismatch in $P"
ok "packages verified"
for k in $(kernels); do [ -e "/usr/lib/modules/$k/build" ] || die "no kernel headers for $k"; done; ok "kernel headers present for all kernels"
[ -e "$FLAG" ] && echo "  (already installed - re-running safely)"

log "2/7 Backup of the current setup"
sudo mkdir -p "$L"
[ -f "$L/50-touchbar" ] || { [ -f "$HOOK" ] && sudo cp -a "$HOOK" "$L/50-touchbar"; }
[ -f "$L/mbp-kernel-check" ] || sudo cp -a /usr/local/sbin/mbp-kernel-check "$L/mbp-kernel-check"
sudo tar -czf ~/mbp-pre-t1bridge-backup.tar.gz --ignore-failed-read /etc/kernel/cmdline /etc/dracut.conf.d /etc/modprobe.d \
  /etc/systemd/system /usr/lib/systemd/system-sleep /usr/local/sbin 2>/dev/null; sudo chown "$USER": ~/mbp-pre-t1bridge-backup.tar.gz
ok "saved ~/mbp-pre-t1bridge-backup.tar.gz and originals in $L"

log "3/7 Installing T1Bridge (drivers are compiled for every kernel - a few minutes)"
sudo pacman -U --needed "$P/$PKG1" "$P/$PKG2" || die "package install failed"
for k in $(kernels); do
  modinfo -k "$k" -n t1_cfgsel 2>/dev/null | grep -q /updates/ && modinfo -k "$k" -n appletbdrm 2>/dev/null | grep -q /updates/ \
    && ok "$k: T1Bridge drivers built" || die "$k: T1Bridge drivers did not build (see: dkms status). Run --revert."
done

log "4/7 Boot image: T1 selector in, Wi-Fi out"
echo '# T1Bridge: the T1 USB selector must load before the iBridge enumerates (dracut equivalent of its mkinitcpio drop-in)
force_drivers+=" t1_cfgsel "' | sudo tee "$DRACUT" >/dev/null
sudo reinstall-kernels || die "boot image rebuild failed - DO NOT REBOOT, run --revert"
check_initrds yes || die "boot image check failed - DO NOT REBOOT, run --revert"

log "5/7 Old Touch Bar off (kept for fallback / revert)"
sudo systemctl disable touchbar.service >/dev/null 2>&1; ok "touchbar.service disabled (stays active until reboot)"
sudo rm -f "$HOOK"; ok "old hibernate hook removed (copy in $L)"
echo "$KCHECK_NEW" | sudo tee /usr/local/sbin/mbp-kernel-check >/dev/null; sudo chmod 755 /usr/local/sbin/mbp-kernel-check
bash -n /usr/local/sbin/mbp-kernel-check && ok "kernel-update check now also checks T1Bridge" || { sudo cp -a "$L/mbp-kernel-check" /usr/local/sbin/; bad "kernel check update failed - kept the old one"; }

log "6/7 Esc fallback + services"
sudo tee /usr/local/sbin/mbp-touchbar-fallback >/dev/null <<'EOF'
#!/bin/bash
# If T1Bridge did not take the T1 (still USB configuration 1), start the old Touch Bar driver so Esc always works.
# Never touches a T1 that is in T1Bridge's configuration (that would be an unsupported live switch).
cfg(){ for d in /sys/bus/usb/devices/*; do [ "$(cat $d/idVendor 2>/dev/null)$(cat $d/idProduct 2>/dev/null)" = 05ac8600 ] && cat $d/bConfigurationValue && return; done; }
for i in $(seq 40); do [ -e /dev/dri/touchbar ] && { logger -t mbp-touchbar "T1Bridge owns the Touch Bar (config $(cfg))"; exit 0; }; sleep 1; done
c=$(cfg)
if [ "$c" = 1 ]; then
  logger -t mbp-touchbar "T1Bridge did not take the T1 (config 1) - starting the old Touch Bar driver as fallback"
  exec /usr/local/sbin/touchbar-enable.sh
fi
logger -t mbp-touchbar "no T1Bridge display and T1 in config '${c:-none}' - leaving it alone"
EOF
sudo chmod 755 /usr/local/sbin/mbp-touchbar-fallback
sudo tee /etc/systemd/system/mbp-touchbar-fallback.service >/dev/null <<'EOF'
[Unit]
Description=MacBook Touch Bar: old-driver fallback if T1Bridge fails
After=multi-user.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/mbp-touchbar-fallback
RemainAfterExit=yes
TimeoutStartSec=240
[Install]
WantedBy=multi-user.target
EOF
printf '#!/bin/sh\n# after hibernate: re-run the Touch Bar fallback check\n[ "$1" = post ] || exit 0\n( sleep 5; systemctl restart mbp-touchbar-fallback.service ) &\n' \
  | sudo tee /usr/lib/systemd/system-sleep/50-mbp-touchbar >/dev/null; sudo chmod 755 /usr/lib/systemd/system-sleep/50-mbp-touchbar
sudo systemd-sysusers /usr/lib/sysusers.d/t1bridge.conf
sudo systemd-tmpfiles --create /usr/lib/tmpfiles.d/t1bridge.conf
sudo usermod -aG t1bridge "$USER"
sudo systemctl daemon-reload
sudo systemctl enable mbp-touchbar-fallback.service >/dev/null 2>&1
# t1-touchbar-hw is started by its udev rule when the display appears; NOT enabled at boot (upstream #51: 90 s boot stall)
ok "fallback installed; hardware service starts on demand"
systemctl --user daemon-reload
systemctl --user add-wants graphical-session.target t1-touchbar.service >/dev/null 2>&1 \
  && ok "Touch Bar program starts with every KDE login" || bad "could not set up the Touch Bar program for login"
sudo touch "$FLAG"

log "7/7 Safety check"
modinfo -F parm brcmfmac | grep -q '^fixed_regdom' && ok "Wi-Fi driver untouched" || bad "Wi-Fi driver check failed"
iw dev wlan0 link | grep -q Connected && ok "Wi-Fi connected" || bad "Wi-Fi not connected"
echo
echo "Done. Now SHUT DOWN fully (not restart), wait 10 s, power on."
echo "After login run:  bash mbp-tools.sh camera-test"
echo "Undo anytime:     bash \"$HERE/mbp13-3-t1bridge.sh\" --revert"

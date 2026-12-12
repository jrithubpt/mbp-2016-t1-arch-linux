#!/bin/bash
# MacBookPro13,3 speakers (Cirrus CS8409 + Apple amps) on Arch/EndeavourOS.
# Driver: davidjo/snd_hda_macbookpro @1931615 (checksummed copy in ./mbp-speakers), ported to the
# jack-table change in kernels 6.18.66 / 7.3 (port_jacktbl.py). Test-built for both installed kernels.
#   bash mbp13-3-speakers.sh            install (then reboot)
#   bash mbp13-3-speakers.sh --revert   back to the stock driver (then reboot)
# Wi-Fi safety: does not touch brcmfmac; the initramfs is only rebuilt if the audio driver is in it,
# and then it re-checks that no Wi-Fi module went into it.
set -euo pipefail
DIR="$(dirname "$(readlink -f "$0")")/mbp-speakers"
L=/usr/local/lib/mbp-speakers
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
kernels(){ for v in /usr/lib/modules/*/vmlinuz; do basename "$(dirname "$v")"; done; }
initrd_count(){ # $1 = pattern ; prints max count over all initramfs files
  local ESP MID n max=0; ESP=$(sudo bootctl --print-esp-path); MID=$(cat /etc/machine-id)
  for f in "$ESP/$MID"/*/initrd; do sudo test -f "$f" || continue
    n=$(sudo lsinitrd "$f" 2>/dev/null | grep -c "$1" || true); [ "$n" -gt "$max" ] && max=$n; done; echo $max; }

if [ "${1:-}" = "--revert" ]; then
  sudo rm -f /usr/lib/modules/*/updates/codecs/cirrus/snd-hda-codec-cs8409.ko
  for k in $(kernels); do sudo depmod -a "$k"; done
  sudo systemctl disable mbp-audio-resume.service 2>/dev/null || true
  sudo rm -f "$L/enabled"
  echo "Stock audio driver restored. Reboot."; exit 0
fi

log "1/5 Install build tools and files"
sudo pacman -S --needed --noconfirm base-devel python curl
sudo install -d "$L"
sudo install -m 644 "$DIR/snd_hda_macbookpro-1931615.tar.gz" "$DIR/port_jacktbl.py" "$L/"
sudo install -m 755 "$DIR/mbp-speaker-build" /usr/local/sbin/mbp-speaker-build
sudo touch "$L/enabled"

log "2/5 Build the speaker driver for every installed kernel"
for k in $(kernels); do sudo /usr/local/sbin/mbp-speaker-build "$k"; done

log "3/5 Make sure the stock audio driver is not in the initramfs"
if [ "$(initrd_count cs8409)" != 0 ]; then
  echo 'omit_drivers+=" snd_hda_codec_cs8409 snd-hda-codec-cs8409 "' | sudo tee /etc/dracut.conf.d/92-no-cs8409.conf >/dev/null
  sudo reinstall-kernels
  [ "$(initrd_count brcm)" = 0 ] || { echo "!! Wi-Fi module found in initramfs - STOP, send me this output"; exit 1; }
fi
echo "  initramfs: cs8409=$(initrd_count cs8409) brcm=$(initrd_count brcm)  (both must be 0)"

log "4/5 Rebuild the speaker driver automatically after kernel updates"
sudo tee /usr/local/sbin/mbp-kernel-check >/dev/null <<'EOF'
#!/bin/bash
# Build every DKMS module + the speaker driver for every installed kernel, then verify.
ok=1
for v in /usr/lib/modules/*/vmlinuz; do
  k=$(basename "$(dirname "$v")")
  dkms autoinstall -k "$k" >/dev/null 2>&1 || true
  if [ -e /usr/local/lib/mbp-speakers/enabled ] && ! modinfo -k "$k" -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/; then
    /usr/local/sbin/mbp-speaker-build "$k" || true
  fi
  modinfo -k "$k" -F parm brcmfmac 2>/dev/null | grep -q '^fixed_regdom' \
    || { echo "!! MacBook: patched Wi-Fi driver MISSING for $k (bcm43602-selfheal will retry at boot)"; ok=0; }
  modinfo -k "$k" -n apple-ibridge >/dev/null 2>&1 \
    || { echo "!! MacBook: Touch Bar driver MISSING for $k"; ok=0; }
  if [ -e /usr/local/lib/mbp-speakers/enabled ]; then
    modinfo -k "$k" -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/ \
      || { echo "!! MacBook: speaker driver MISSING for $k (run: sudo mbp-speaker-build $k)"; ok=0; }
  fi
done
[ $ok = 1 ] && echo "MacBook fixes OK for all kernels"
exit 0
EOF
sudo chmod 755 /usr/local/sbin/mbp-kernel-check
sudo /usr/local/sbin/mbp-kernel-check

log "5/5 Re-initialise the speakers after hibernate"
sudo install -m 755 "$DIR/mbp-audio-reinit" /usr/local/sbin/mbp-audio-reinit
sudo install -m 644 "$DIR/mbp-audio-resume.service" /etc/systemd/system/mbp-audio-resume.service
sudo systemctl daemon-reload
sudo systemctl enable mbp-audio-resume.service

echo
echo "Done. The running audio was not touched; the new driver loads at the next boot."
echo "BEFORE rebooting: turn the volume down to about 20% (these speakers are fragile)."
echo "After reboot:  speaker-test -c 2 -t wav -l 1     (Ctrl+C to stop)"

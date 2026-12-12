#!/bin/bash
# MacBookPro13,3 (EndeavourOS, systemd-boot + dracut): Intel-only graphics + hibernate on lid close.
# Adapted from github.com/newOnahtaN/macbookpro13-3-linux (commit 9f0b1b8, reviewed copy in
# ./macbookpro13-3-linux), which has this working on the same model.
#
#   bash mbp13-3-hibernate.sh install        set everything up, then SHUT DOWN and power on
#   bash mbp13-3-hibernate.sh status         check that everything is active
#   bash mbp13-3-hibernate.sh test           hibernate now (press power to come back)
#   bash mbp13-3-hibernate.sh revert-gpu     back to the AMD GPU (then shut down + power on)
#
# BLACK SCREEN after power-on? Hold Cmd+Option+P+R at power-on (NVRAM reset) -> the Mac goes back
# to the AMD GPU and you get a basic picture; then run: bash mbp13-3-hibernate.sh revert-gpu
set -euo pipefail
DIR="$(dirname "$(readlink -f "$0")")"; R="$DIR/macbookpro13-3-linux"
CMD=/etc/kernel/cmdline
SWAP=/swapfile
LID_DELAY=${LID_DELAY:-300}   # seconds the lid must stay closed before hibernating
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
rebuild(){ if command -v reinstall-kernels >/dev/null; then sudo reinstall-kernels; else sudo dracut --regenerate-all -f; fi; }
cmdline_set(){ # $1 = key (e.g. resume), $2 = full "key=value" or "" to remove
  sudo sed -i -E "s/ ?\b$1=[^ ]*//g" "$CMD"
  [ -n "$2" ] && sudo sed -i "s|\$| $2|" "$CMD"; true; }

install_gpu(){
  log "Graphics: Intel GPU drives the screen, AMD driver never loads, AMD card powered off"
  sudo install -m 755 "$R/intel-graphics/mbp-gpu-prefs" /usr/local/sbin/mbp-gpu-prefs
  sudo install -m 755 "$R/amd-gpu-off/mbp-dgpu" /usr/local/sbin/mbp-dgpu
  sudo install -m 644 "$R/amd-gpu-off/mbp-dgpu-off.service" "$R/amd-gpu-off/mbp-dgpu-resume.service" /etc/systemd/system/
  sudo /usr/local/sbin/mbp-gpu-prefs intel
  printf 'blacklist amdgpu\ninstall amdgpu /bin/false\n' | sudo tee /etc/modprobe.d/91-mbp-no-amdgpu.conf >/dev/null
  [ -f /etc/dracut.conf.d/eos_amd_amdgpu.conf ] && sudo mv /etc/dracut.conf.d/eos_amd_amdgpu.conf /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled
  cmdline_set modprobe.blacklist "modprobe.blacklist=apple_ibridge,apple_ib_tb,apple_ib_als,amdgpu"
  sudo systemctl daemon-reload
  sudo systemctl enable mbp-dgpu-off.service mbp-dgpu-resume.service
}

install_hibernate(){
  log "Hibernate: swap file, resume settings, sleep hooks"
  sudo pacman -S --needed --noconfirm nvme-cli
  if [ ! -f "$SWAP" ]; then
    sudo fallocate -l 20G "$SWAP"; sudo chmod 600 "$SWAP"; sudo mkswap "$SWAP" >/dev/null
  fi
  swapon --show=NAME --noheadings | grep -qx "$SWAP" || sudo swapon -p 10 "$SWAP"
  grep -q "^$SWAP " /etc/fstab || echo "$SWAP none swap defaults,pri=10 0 0" | sudo tee -a /etc/fstab >/dev/null
  OFF=$(sudo filefrag -v "$SWAP" | awk '$1=="0:"{sub(/\.\./,"",$4); print $4}')
  ROOTUUID=$(findmnt -no UUID /)
  [ -n "$OFF" ] && [ -n "$ROOTUUID" ] || { echo "could not compute resume offset"; exit 1; }
  cmdline_set resume "resume=UUID=$ROOTUUID"
  cmdline_set resume_offset "resume_offset=$OFF"
  cmdline_set mem_sleep_default ""
  echo 'add_dracutmodules+=" resume "' | sudo tee /etc/dracut.conf.d/90-resume.conf >/dev/null
  echo "kernel cmdline: $(cat $CMD)"

  sudo mkdir -p /etc/systemd/sleep.conf.d /etc/systemd/logind.conf.d
  sudo tee /etc/systemd/sleep.conf.d/90-mbp-hibernate.conf >/dev/null <<'EOF'
# MacBookPro13,3: S3/s2idle never resume (AMD GPU, T1, 5 GHz Wi-Fi). Hibernate = save + power off.
[Sleep]
AllowSuspend=no
AllowHibernation=yes
AllowHybridSleep=no
AllowSuspendThenHibernate=no
HibernateMode=shutdown
EOF
  sudo rm -f /etc/systemd/sleep.conf.d/90-mbp-no-sleep.conf /etc/systemd/logind.conf.d/90-mbp-lid-lock.conf
  sudo install -m 644 "$R/lid/10-mac-lid.conf" /etc/systemd/logind.conf.d/10-mac-lid.conf
  # Sleep hooks: Wi-Fi unbind/bind (resume dies without it), SSD write cache off while writing the image
  sudo install -m 755 "$R/hibernate/mbp-brcmfmac" "$R/hibernate/mbp-nvme-cache" /usr/lib/systemd/system-sleep/
  sudo install -m 755 "$R/lid/mbp-lid-hibernate" /usr/local/sbin/mbp-lid-hibernate
  sed "s|^ExecStart=.*|ExecStart=/usr/local/sbin/mbp-lid-hibernate --delay $LID_DELAY|" "$R/lid/mbp-lid-hibernate.service" \
    | sudo tee /etc/systemd/system/mbp-lid-hibernate.service >/dev/null
  sudo systemctl daemon-reload
  sudo systemctl enable mbp-lid-hibernate.service
}

case "${1:-}" in
install)
  [ -d "$R" ] || { echo "Missing $R"; exit 1; }
  install_gpu; install_hibernate
  log "Rebuilding boot files"; rebuild
  log "Done. Now SHUT DOWN completely (not restart), wait 5 s, then power on."
  echo "The graphics switch only takes effect after a full power-off. Then run: bash \"$0\" status" ;;
status)
  echo "GPU pref:     $(od -An -tx1 /sys/firmware/efi/efivars/gpu-power-prefs-fa4ce28d-b62f-4c99-9cc3-6815686e30f9)  (… 01 00 00 00 = Intel)"
  for c in /sys/class/drm/card*-eDP-*; do echo "Panel:        $(basename "$c") $(cat "$c/status") on $(basename "$(readlink -f "$c/device/device/driver")")"; done
  echo "amdgpu:       $(grep -qw amdgpu /proc/modules && echo LOADED || echo not loaded)"
  echo "AMD power:    $(sudo /usr/local/sbin/mbp-dgpu status | head -1)"
  echo "swap:         $(swapon --show=NAME,SIZE --noheadings | tr '\n' ' ')"
  echo "resume:       $(grep -o 'resume[^ ]*' /proc/cmdline | tr '\n' ' ')"
  echo "can hibernate: $(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanHibernate 2>/dev/null | cut -d' ' -f2)"
  echo "lid watcher:  $(systemctl is-active mbp-lid-hibernate)"
  echo "Wi-Fi:        $(iw dev wlan0 link | grep -E 'SSID' | xargs)" ;;
test)
  echo "boot id before: $(cat /proc/sys/kernel/random/boot_id)" | tee "$DIR/hibernate-test.txt"
  echo "Hibernating. When it's off, press the power button. Your session should come back."
  sync; sleep 2; systemctl hibernate ;;
revert-gpu)
  sudo /usr/local/sbin/mbp-gpu-prefs default
  sudo systemctl disable mbp-dgpu-off.service mbp-dgpu-resume.service || true
  sudo rm -f /etc/modprobe.d/91-mbp-no-amdgpu.conf
  [ -f /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled ] && sudo mv /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled /etc/dracut.conf.d/eos_amd_amdgpu.conf
  cmdline_set modprobe.blacklist "modprobe.blacklist=apple_ibridge,apple_ib_tb,apple_ib_als"
  rebuild
  echo "AMD GPU restored. Shut down fully, then power on." ;;
*) sed -n '2,13p' "$0"; exit 2 ;;
esac

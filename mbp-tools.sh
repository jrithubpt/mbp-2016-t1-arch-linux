#!/bin/bash
# MacBookPro13,3 quick tools.   bash mbp-tools.sh   (menu)   or   bash mbp-tools.sh <command>
#   status          health check of everything (no changes)
#   touchbar        Touch Bar details (T1Bridge status + recent log)
#   camera-test     check the camera streams (light on ~3 s) + browser test link
#   update          SAFE system update (use this instead of plain pacman -Syu / yay)
#   gpu-amd         AMD graphics: for EXTERNAL MONITORS (USB-C). Lid only locks (no hibernate).
#   gpu-intel       Intel graphics (normal): better battery + hibernate on lid close
#   wifi-reload     restart the Wi-Fi driver if Wi-Fi is stuck
#   speakers        rebuild the speaker driver for the running kernel (if sound is gone after an update)
#   backup          refresh ~/mbp13-3-config-backup.tar.gz
#   power           battery draw (watts), hours left, power profile, turbo, Touch Bar timeouts
#   battery-test    real capacity/runtime test: start at 100%, unplug, use normally; 'battery-test report' anytime
#   turbo-battery   toggle turbo boost on battery (off by default = longer battery)
# GPU switches need a FULL power-off + power-on (not restart). Black screen after a switch?
# Hold Cmd+Option+P+R at power-on, then run: bash mbp-tools.sh gpu-amd
set -uo pipefail
CMD=/etc/kernel/cmdline
GPUVAR=/sys/firmware/efi/efivars/gpu-power-prefs-fa4ce28d-b62f-4c99-9cc3-6815686e30f9
ok(){ printf '  \033[32m✔\033[0m %s\n' "$*"; }; bad(){ printf '  \033[31m✘\033[0m %s\n' "$*"; }
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
blacklist(){ sudo sed -i -E "s/ ?\bmodprobe\.blacklist=[^ ]*//" "$CMD"; sudo sed -i "s|\$| modprobe.blacklist=$1|" "$CMD"; }
wifi_guard(){ # after any initramfs rebuild: Wi-Fi modules must stay out of it
  local ESP k img lst; ESP=$(sudo bootctl --print-esp-path)
  for v in /usr/lib/modules/*/vmlinuz; do
    k=$(basename "$(dirname "$v")")
    img=$(sudo find "$ESP" /boot -maxdepth 3 \( -path "*/$k/initrd" -o -name "initramfs-$k.img" \) 2>/dev/null | head -1)
    [ -n "$img" ] || { bad "$k: boot image not found - do NOT reboot, ask for help"; return 1; }
    lst=$(sudo lsinitrd "$img" 2>/dev/null)
    [ "$(echo "$lst" | wc -l)" -gt 100 ] || { bad "$k: cannot read boot image - do NOT reboot, ask for help"; return 1; }
    [ "$(echo "$lst" | grep -cE '/brcm[a-z_-]*\.ko' || true)" = 0 ] || { bad "$k: Wi-Fi driver in boot image - do NOT reboot, ask for help"; return 1; }
    ok "$k: boot image OK (Wi-Fi driver not inside)"
  done; }

guard_mode(){ # boot guard must respect the chosen GPU mode (it re-asserts Intel otherwise)
  sudo sed -i 's/^if \[ "\$cur" != 01 \]; then$/if [ "$cur" != 01 ] \&\& [ ! -e \/etc\/mbp-gpu-amd ]; then/' /usr/local/sbin/mbp-guard
  grep -q 'mbp-gpu-amd' /usr/local/sbin/mbp-guard && ok "boot guard respects GPU mode" || bad "could not update boot guard"; }

status(){
  log "MacBook status ($(uname -r))"
  g=$(od -An -tx1 -j4 -N1 "$GPUVAR" 2>/dev/null | tr -d ' ')
  [ "$g" = 01 ] && ok "GPU preference: Intel" || ok "GPU preference: AMD/default"
  for c in /sys/class/drm/card*-eDP-*; do ok "screen on $(basename "$(readlink -f "$c/device/device/driver")")"; done
  iw dev wlan0 link 2>/dev/null | grep -q Connected && ok "Wi-Fi: $(iw dev wlan0 link | awk -F': ' '/SSID/{print $2}')" || bad "Wi-Fi not connected"
  [ "$(cat /sys/module/brcmfmac/parameters/fixed_regdom 2>/dev/null)" = Y ] && ok "Wi-Fi patched driver active" || bad "Wi-Fi patched driver NOT active"
  modinfo -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/ && ok "speaker driver installed" || bad "speaker driver missing (run: speakers)"
  if [ -e /etc/mbp-t1bridge ]; then
    if [ -e /dev/dri/touchbar ]; then ok "Touch Bar: T1Bridge (program: $(systemctl --user is-active t1-touchbar))"
    else bad "Touch Bar: T1Bridge did not start - fallback: $(grep -q '^apple_ib_tb ' /proc/modules && echo 'old driver running, Esc works' || echo 'none')"; fi
  else systemctl is-active -q touchbar && ok "Touch Bar service" || bad "Touch Bar service not running"; fi
  swapon --show=NAME --noheadings | grep -qx /swapfile && ok "swap/hibernate file active" || bad "swap file not active"
  systemctl is-active -q mbp-lid-hibernate && ok "lid: lock, hibernate after 5 min" || ok "lid: lock only (no hibernate)"
  grep -q initrd-fallback /proc/cmdline && bad "booted the fallback entry" || ok "normal boot entry"
  log "Drivers for all kernels"; sudo /usr/local/sbin/mbp-kernel-check
}

gpu_amd(){
  log "Switching to AMD graphics (external monitors)"
  guard_mode; sudo touch /etc/mbp-gpu-amd
  sudo /usr/local/sbin/mbp-gpu-prefs default
  kwriteconfig6 --file powerdevilrc --group BatteryManagement --key BatteryCriticalAction 8   # shut down
  sudo systemctl disable --now mbp-dgpu-off.service mbp-dgpu-resume.service 2>/dev/null || true
  sudo systemctl disable --now mbp-lid-hibernate.service   # hibernate is only proven with Intel graphics
  sudo rm -f /etc/modprobe.d/91-mbp-no-amdgpu.conf
  [ -f /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled ] && sudo mv /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled /etc/dracut.conf.d/eos_amd_amdgpu.conf
  blacklist apple_ibridge,apple_ib_tb,apple_ib_als
  sudo reinstall-kernels && wifi_guard || return 1
  log "Done. SHUT DOWN fully, then power on. Lid now only locks (no hibernate)."
  echo "Back to normal later: bash mbp-tools.sh gpu-intel"
}

gpu_intel(){
  log "Switching to Intel graphics (normal mode)"
  guard_mode; sudo rm -f /etc/mbp-gpu-amd
  sudo /usr/local/sbin/mbp-gpu-prefs intel
  kwriteconfig6 --file powerdevilrc --group BatteryManagement --key BatteryCriticalAction 2   # hibernate
  printf 'blacklist amdgpu\ninstall amdgpu /bin/false\n' | sudo tee /etc/modprobe.d/91-mbp-no-amdgpu.conf >/dev/null
  [ -f /etc/dracut.conf.d/eos_amd_amdgpu.conf ] && sudo mv /etc/dracut.conf.d/eos_amd_amdgpu.conf /etc/dracut.conf.d/eos_amd_amdgpu.conf.disabled
  blacklist apple_ibridge,apple_ib_tb,apple_ib_als,amdgpu
  sudo systemctl enable mbp-dgpu-off.service mbp-dgpu-resume.service mbp-lid-hibernate.service
  sudo reinstall-kernels && wifi_guard || return 1
  log "Done. SHUT DOWN fully, then power on. Lid hibernates again after 5 min closed."
}

wifi_reload(){
  log "Reloading Wi-Fi driver"
  sudo modprobe -r brcmfmac_wcc brcmfmac; sleep 2; sudo modprobe brcmfmac; sleep 8
  iw dev wlan0 link | grep -E 'SSID|freq' || echo "not connected yet - pick the network in the tray"
}

power(){
  log "Power (measuring 20 s - keep using the laptop normally)"
  local B=/sys/class/power_supply/BAT0 s=0 i
  for i in $(seq 10); do s=$(( s + $(cat $B/current_now)/1000 * $(cat $B/voltage_now)/1000 / 1000 )); sleep 2; done
  local mw=$((s/10)) wh=$(( $(cat $B/charge_now)/1000 * $(cat $B/voltage_now)/1000 / 1000 ))
  if [ "$(cat /sys/class/power_supply/ADP1/online)" = 1 ]; then ok "on charger ($(cat $B/capacity)%)"
  else ok "draw: $((mw/1000)).$(( (mw%1000)/100 )) W  -> about $((wh*10/mw/10)).$((wh*10/mw%10)) h left ($(cat $B/capacity)%)"; fi
  ok "battery health: $(( $(cat $B/charge_full)*100 / $(cat $B/charge_full_design) ))% of new, $(cat $B/cycle_count) cycles"
  ok "power profile: $(powerprofilesctl get)"
  ok "turbo boost: $([ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)" = 0 ] && echo on || echo off)"
  local d; d=$(readlink -f /sys/bus/hid/devices/0003:05AC:8600.0001 2>/dev/null)
  [ -e "$d/idle_timeout" ] && ok "Touch Bar: dim $(cat $d/dim_timeout) s, off $(cat $d/idle_timeout) s (-1 = never)"
}

battery_test(){
  local B=/sys/class/power_supply/BAT0 f
  case "${1:-start}" in
  start)
    systemctl --user -q is-active mbp-battery-test && { ok "test already running - 'battery-test report' to see it"; return; }
    [ "$(cat /sys/class/power_supply/ADP1/online)" = 0 ] || { bad "unplug the charger first (test starts on battery)"; return 1; }
    [ "$(cat $B/capacity)" -ge 95 ] || echo "  note: battery at $(cat $B/capacity)% - for the full capacity result start at 100%"
    f=~/battery-test-$(date +%Y%m%d-%H%M).csv
    systemd-run --user -q --unit=mbp-battery-test --collect bash "$(readlink -f "$0")" _battlog "$f" || return 1
    ok "logging to $f"
    echo "  Use the laptop normally on battery. Keep the lid OPEN (closed = hibernate; that time is skipped)."
    echo "  It stops by itself when you plug the charger in, or when it hibernates at critical battery."
    echo "  Results anytime: bash mbp-tools.sh battery-test report" ;;
  _log) # internal
    f=$2; echo "t,pct,charge_uAh,volt_uV,curr_uA,mW" > "$f"
    while [ "$(cat /sys/class/power_supply/ADP1/online)" = 0 ]; do
      local c v; c=$(cat $B/current_now); v=$(cat $B/voltage_now)
      echo "$(date +%s),$(cat $B/capacity),$(cat $B/charge_now),$v,$c,$(( c/1000 * v/1000 / 1000 ))" >> "$f"; sleep "${INT:-30}"
    done ;;
  report)
    f=$(ls -t ~/battery-test-*.csv 2>/dev/null | head -1); [ -n "$f" ] || { bad "no test found - run: battery-test"; return 1; }
    log "Battery test: $(basename "$f") $(systemctl --user -q is-active mbp-battery-test && echo '(still running)' || echo '(finished)')"
    awk -F, -v full="$(cat $B/charge_full)" -v design="$(cat $B/charge_full_design)" -v gap="$(( ${INT:-30}*3 ))" '
      NR==2{t0=$1;p0=$2;q0=$3} NR>2{dt=$1-pt; if(dt>0 && dt<=gap){E+=pm*dt; T+=dt}}
      NR>1{pt=$1;pm=$6;p=$2;q=$3;V+=$4;n++}
      END{ if(n<4 || T<300){print "  not enough data yet (need 5+ minutes on battery)"; exit}
        v=V/n/1e6; wh=E/3.6e6; w=E/T/1000; drop=p0-p
        printf "  on battery: %dh%02dm   battery %d%% -> %d%%   average draw %.1f W\n", T/3600, (T%3600)/60, p0, p, w
        printf "  energy actually used: %.1f Wh   (battery gauge says %.1f Wh)\n", wh, (q0-q)/1e6*v
        if(drop>=20){ cap=wh*100/drop
          printf "  MEASURED usable capacity: %.0f Wh = %.0f%% of new (gauge says %.0f%%, new = %.0f Wh)\n", cap, cap*100/(design/1e6*v), full*100/design, design/1e6*v
          printf "  real runtime at this use: %dh%02dm from 100%%\n", cap/w, (cap/w-int(cap/w))*60 }
        else printf "  capacity needs a drop of 20%%+ (now %d%%) - keep going; full-charge runtime estimate: %dh%02dm\n", drop, full/1e6*v/w, (full/1e6*v/w-int(full/1e6*v/w))*60
      }' "$f" ;;
  stop) systemctl --user stop mbp-battery-test 2>/dev/null; ok "stopped" ;;
  esac
}

# ---------- safe system update ----------
WF=/usr/local/lib/bcm43602-wifi-fix
up_ver(){ local v=${1%%-*}; v=${v%%.arch*}; [[ $v =~ ^[0-9]+\.[0-9]+$ ]] && v=$v.0; echo "$v"; }  # 7.3.7.arch1-1 -> 7.3.7
stage_wifi(){ # pre-fetch + patch Wi-Fi driver source for kernel $1 so the pacman hook needs no network
  local ver=$1 tag src t ref missing
  tag=v$ver; [[ $ver =~ ^([0-9]+\.[0-9]+)\.0$ ]] && tag=v${BASH_REMATCH[1]}
  src=/usr/src/brcmfmac-regfix-$ver
  [ -f "$src/dkms.conf" ] && { ok "Wi-Fi driver source $ver already staged"; return 0; }
  echo "  fetching Wi-Fi driver source $tag from kernel.org (1-3 min)..."
  t=$(mktemp -d); mkdir "$t/s"
  bash "$WF/tools/fetch-brcm80211.sh" "$tag" "$t/s" >/dev/null 2>&1 || { rm -rf "$t"; bad "could not download Wi-Fi source $tag (kernel.org unreachable?)"; return 1; }
  ref=$(ls -d /usr/src/brcmfmac-regfix-*/ 2>/dev/null | sort -V | tail -1)
  if [ -n "$ref" ]; then  # same file set as the working version, or the download was incomplete
    missing=$(comm -23 <(cd "$ref" && find . -type f \( -name '*.[ch]' ! -name '*.mod.c' -o -name Makefile \) | sort) \
                       <(cd "$t/s" && find . -type f \( -name '*.[ch]' -o -name Makefile \) | sort))
    [ -z "$missing" ] || { rm -rf "$t"; bad "Wi-Fi source $tag incomplete (missing: $(echo $missing | head -c 120))"; return 1; }
  fi
  sed -i 's|^obj-\$(CONFIG_BRCMSMAC)|#&|' "$t/s/Makefile"
  ( cd "$t/s" && patch -s -p1 --forward < "$WF/files/fixed_regdom.patch" ) || { rm -rf "$t"; bad "Wi-Fi fix does not apply to $tag"; return 1; }
  sed -e "s|@VERSION@|$ver|" "$WF/files/dkms.conf.in" > "$t/s/dkms.conf"
  sudo cp -r "$t/s" "$src" && sudo chown -R root:root "$src"; rm -rf "$t"
  ok "Wi-Fi driver source $ver staged in $src"
}
post_check(){ # every installed kernel must have all MacBook drivers
  local k fail=0
  for k in $(ls /usr/lib/modules); do
    [ -e "/usr/lib/modules/$k/vmlinuz" ] || continue
    modinfo -k "$k" -F parm brcmfmac 2>/dev/null | grep -q '^fixed_regdom' && ok "$k: Wi-Fi fix" || { bad "$k: Wi-Fi fix MISSING"; fail=1; }
    if [ -e /etc/mbp-t1bridge ]; then
      modinfo -k "$k" -n t1_cfgsel 2>/dev/null | grep -q /updates/ && ok "$k: Touch Bar (T1Bridge)" || { bad "$k: T1Bridge driver missing"; fail=1; }
    fi
    modinfo -k "$k" -n apple_ib_tb >/dev/null 2>&1 && ok "$k: Touch Bar$([ -e /etc/mbp-t1bridge ] && echo ' fallback')" || { bad "$k: Touch Bar driver missing"; fail=1; }
    pacman -Q v4l2loopback-dkms >/dev/null 2>&1 && { modinfo -k "$k" -n v4l2loopback >/dev/null 2>&1 && ok "$k: browser camera" || bad "$k: browser camera driver missing (camera only)"; }
    modinfo -k "$k" -n snd_hda_codec_cs8409 2>/dev/null | grep -q /updates/ && ok "$k: speakers" || bad "$k: speakers missing (sound only - fix later: speakers)"
  done
  return $fail
}
update(){
  log "Safe system update"
  sudo -v || { bad "run this in Konsole (needs your password)"; return 1; }
  local ups ign="" running_pkg
  ups=$(checkupdates 2>/dev/null); echo "  $(echo -n "$ups" | grep -c .) updates available"
  [ -n "$ups" ] || { ok "system is up to date"; return 0; }
  local lnew lts; lnew=$(awk '$1=="linux"{print $4}' <<<"$ups"); lts=$(awk '$1=="linux-lts"{print $4}' <<<"$ups")
  # LTS only updates when the main kernel is not changing AND we are running the installed main kernel (it booted fine)
  running_pkg=$(cat "/usr/lib/modules/$(uname -r)/pkgbase" 2>/dev/null)
  if [ -n "$lts" ] && { [ -n "$lnew" ] || [ "$running_pkg" != linux ]; }; then
    ign="--ignore linux-lts,linux-lts-headers"; lts=""
    ok "LTS kernel held back as a known-good backup (updates on a later run, after the new kernel has booted)"
  fi
  [ -n "$lnew" ] && { stage_wifi "$(up_ver "$lnew")" || { bad "update CANCELLED - nothing changed. Try again later."; return 1; }; }
  [ -n "$lts" ]  && { stage_wifi "$(up_ver "$lts")"  || { bad "update CANCELLED - nothing changed. Try again later."; return 1; }; }
  log "Updating packages"
  sudo pacman -Syu $ign || { bad "pacman did not finish - check the messages above"; return 1; }
  command -v yay >/dev/null && { log "AUR packages"; yay -Sua; }
  log "Checking drivers for all kernels"
  if ! post_check; then
    echo "  retrying Wi-Fi / Touch Bar build..."; sudo bash "$WF/install.sh" --rebuild-only; sudo dkms autoinstall
    post_check || { bad "DO NOT REBOOT - a driver is missing. See the README (troubleshooting)"; return 1; }
  fi
  wifi_guard || return 1
  log "Update OK. Reboot when convenient, then run: bash mbp-tools.sh status"
}

touchbar(){
  log "Touch Bar"
  if [ ! -e /etc/mbp-t1bridge ]; then systemctl status touchbar --no-pager | head -5; return; fi
  [ -e /dev/dri/touchbar ] && ok "T1Bridge display present" || bad "T1Bridge display not present"
  ok "program: $(systemctl --user is-active t1-touchbar)   hardware service: $(systemctl is-active t1-touchbar-hw)"
  pgrep -f "^$HOME/.config/t1bridge/renderer\$" >/dev/null && ok "fnstrip (custom bar) running" || bad "fnstrip not running (plain bar) - fix: systemctl --user restart t1-touchbar"
  systemctl --user --quiet is-active t1-renderer-watchdog.timer && ok "watchdog on (restarts fnstrip if it dies)" || bad "watchdog off - fix: systemctl --user enable --now t1-renderer-watchdog.timer"
  journalctl --user -u t1-renderer-watchdog -b --no-pager -o cat 2>/dev/null | grep -E 'restarting t1|times in' | tail -2 | sed 's/^/    watchdog: /'
  sudo t1bridge status 2>&1 | sed 's/^/    /'
  echo "  recent log:"; journalctl --user -u t1-touchbar -b -n 8 --no-pager -o cat 2>/dev/null | sed 's/^/    /'
  journalctl -b -t mbp-touchbar --no-pager -o cat | tail -2 | sed 's/^/    /'
}

camera_test(){
  log "Camera test (the camera light comes on for a few seconds; nothing is saved)"
  local v f inf fmts r fr found=0
  for v in /dev/video*; do
    fmts=$(v4l2-ctl -d "$v" --list-formats 2>/dev/null | grep -o "'[A-Z0-9]*'" | tr -d "'" | paste -sd' ')
    [ -n "$fmts" ] || continue; found=1
    echo "  $v ($(v4l2-ctl -d "$v" --info 2>/dev/null | awk -F': ' '/Card type/{print $2}')): formats $fmts"
    for f in $fmts; do
      case $f in MJPG) inf=mjpeg ;; H264) inf=h264 ;; YUYV) inf=yuyv422 ;; *) echo "    $f: skipped"; continue ;; esac
      r=$(timeout 30 ffmpeg -hide_banner -loglevel error -f v4l2 -input_format $inf -t 3 -i "$v" -f null - -progress pipe:1 2>/dev/null | grep -E '^(frame|fps)=' | tail -2 | paste -sd' ')
      fr=$(echo "$r" | grep -o 'frame=[0-9]*' | cut -d= -f2)
      if [ "${fr:-0}" -ge 60 ]; then ok "$f: smooth ($r, expected ~90 frames)"
      elif [ "${fr:-0}" -gt 0 ]; then bad "$f: streams but stutters ($r, expected ~90 frames)"
      else bad "$f: no picture"; fi
    done
  done
  [ $found = 1 ] || bad "no camera found"
  echo
  echo "  Browser test (video calls) - in Firefox AND in Brave open:"
  echo "    https://mozilla.github.io/webrtc-landing/gum_test.html   -> click 'Camera', allow it"
  echo "  You should see yourself moving smoothly. Tell Claude what each browser shows."
}

turbo_battery(){
  [ -f /etc/mbp-power.conf ] || { bad "battery tuning not installed (install/mbp13-3-power.sh)"; return 1; }
  . /etc/mbp-power.conf; local n=$((1-${BATTERY_TURBO:-0}))
  sudo sed -i "s/^BATTERY_TURBO=[01]/BATTERY_TURBO=$n/" /etc/mbp-power.conf && sudo /usr/local/sbin/mbp-power
  ok "turbo on battery: $([ $n = 1 ] && echo ON - faster, shorter battery || echo OFF - longer battery)"
}

speakers(){ log "Rebuilding speaker driver for $(uname -r)"; sudo /usr/local/sbin/mbp-speaker-build "$(uname -r)" && echo "Reboot to use it."; }

backup(){
  log "Refreshing backup"
  B=~/mbp13-3-config-backup.tar.gz
  sudo -v || { bad "sudo password needed - run this in a terminal (Konsole)"; return 1; }
  sudo tar -czf "$B" --ignore-failed-read /etc/kernel/cmdline /etc/kernel-install-for-dracut.conf \
    /etc/modprobe.d /etc/dracut.conf.d /etc/systemd/sleep.conf.d /etc/systemd/logind.conf.d /etc/udev/rules.d \
    /etc/pacman.d/hooks /etc/systemd/system/*.service /usr/lib/systemd/system-sleep /usr/local/sbin \
    /usr/local/lib/bcm43602-wifi-fix /usr/local/lib/mbp-speakers /usr/src/appleibridge-0.1 /etc/sysctl.d /etc/mbp-power.conf \
    /lib/firmware/brcm/brcmfmac43602-pcie.txt "$HOME/.config/powerdevilrc" 2>/dev/null
  sudo chown "$USER": "$B" && ok "backup written: $(ls -lh "$B" | awk '{print $5, $6, $7, $8}')"
}

c=${1:-}
if [ -z "$c" ]; then
  PS3="Choose: "
  select c in status touchbar camera-test update power battery-test turbo-battery gpu-amd gpu-intel wifi-reload speakers backup quit; do break; done
fi
case "$c" in
  status) status ;; touchbar) touchbar ;; camera-test) camera_test ;; update) update ;; gpu-amd) gpu_amd ;; gpu-intel) gpu_intel ;; wifi-reload) wifi_reload ;;
  speakers) speakers ;; backup) backup ;; power) power ;; battery-test) battery_test "${2:-start}" ;; _battlog) battery_test _log "$2" ;; turbo-battery) turbo_battery ;; quit|"") ;; *) sed -n '2,17p' "$0" ;;
esac

#!/bin/bash
# MacBookPro13,3 battery tuning (Intel-only graphics mode). Run in Konsole as your user:
#   bash mbp13-3-power.sh            install
#   bash mbp13-3-power.sh --revert   undo
# Touches NO Wi-Fi settings, NO initramfs, NO kernel cmdline.
#  1. Turbo boost off on battery, on with charger (automatic on plug/unplug, boot, resume)
#  2. Fewer background wakeups: NMI watchdog off, disk writeback every 15 s instead of 5 s
#  3. Touch Bar: dims after 30 s and turns off after 2 min without input (any key/trackpad wakes it)
#     -- tested live first; only kept if you confirm it wakes up again
set -uo pipefail
ok(){ printf '  \033[32m✔\033[0m %s\n' "$*"; }; bad(){ printf '  \033[31m✘\033[0m %s\n' "$*"; }
log(){ printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
[ "$EUID" -eq 0 ] && { echo "Run as your normal user (it calls sudo)."; exit 1; }
sudo -v || exit 1
TBS=/usr/local/sbin/touchbar-enable.sh
TB_DIM=30; TB_OFF=120
tbdir(){ readlink -f /sys/bus/hid/devices/0003:05AC:8600.0001 2>/dev/null; }

if [ "${1:-}" = --revert ]; then
  log "Reverting battery tuning"
  sudo rm -f /usr/local/sbin/mbp-power /etc/udev/rules.d/90-mbp-power.rules /usr/lib/systemd/system-sleep/mbp-power /etc/sysctl.d/90-mbp-power.conf /etc/mbp-power.conf
  sudo systemctl disable mbp-power.service 2>/dev/null; sudo rm -f /etc/systemd/system/mbp-power.service
  sudo systemctl daemon-reload; sudo udevadm control --reload-rules
  echo 0 | sudo tee /sys/devices/system/cpu/intel_pstate/no_turbo >/dev/null
  sudo sysctl -q kernel.nmi_watchdog=1 vm.dirty_writeback_centisecs=500
  [ -f "$TBS.before-power" ] && sudo cp "$TBS.before-power" "$TBS" && sudo systemctl restart touchbar
  [ -f ~/.config/powerdevilrc.before-power-tuning ] && cp ~/.config/powerdevilrc.before-power-tuning ~/.config/powerdevilrc
  ok "reverted (KDE settings take effect at next login)"; exit 0
fi

log "1/4 Turbo boost: off on battery, on with charger"
[ -f /etc/mbp-power.conf ] || echo 'BATTERY_TURBO=0   # 1 = keep turbo on battery too (mbp-tools.sh turbo-battery)' | sudo tee /etc/mbp-power.conf >/dev/null
sudo tee /usr/local/sbin/mbp-power >/dev/null <<'EOF'
#!/bin/sh
# Applies battery/charger CPU settings. Run by udev (plug/unplug), mbp-power.service (boot), sleep hook (resume).
BATTERY_TURBO=0; [ -r /etc/mbp-power.conf ] && . /etc/mbp-power.conf
ac=$(cat /sys/class/power_supply/ADP1/online 2>/dev/null || echo 1)
T=/sys/devices/system/cpu/intel_pstate/no_turbo
[ -w "$T" ] || exit 0
if [ "$ac" = 1 ] || [ "$BATTERY_TURBO" = 1 ]; then echo 0 > "$T"; else echo 1 > "$T"; fi
logger -t mbp-power "charger=$ac turbo=$([ "$(cat $T)" = 0 ] && echo on || echo off)"
EOF
sudo chmod 755 /usr/local/sbin/mbp-power
echo 'SUBSYSTEM=="power_supply", KERNEL=="ADP1", ACTION=="change", RUN+="/usr/local/sbin/mbp-power"' | sudo tee /etc/udev/rules.d/90-mbp-power.rules >/dev/null
sudo tee /etc/systemd/system/mbp-power.service >/dev/null <<'EOF'
[Unit]
Description=MacBook battery/charger CPU settings
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/mbp-power
[Install]
WantedBy=multi-user.target
EOF
printf '#!/bin/sh\n[ "$1" = post ] && /usr/local/sbin/mbp-power\nexit 0\n' | sudo tee /usr/lib/systemd/system-sleep/mbp-power >/dev/null
sudo chmod 755 /usr/lib/systemd/system-sleep/mbp-power
sudo systemctl daemon-reload; sudo systemctl enable mbp-power.service >/dev/null 2>&1; sudo udevadm control --reload-rules
sudo /usr/local/sbin/mbp-power
[ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)" = "$([ "$(cat /sys/class/power_supply/ADP1/online)" = 1 ] && echo 0 || echo 1)" ] && ok "turbo set for current power source" || bad "turbo not applied"

log "2/4 Fewer background wakeups"
printf 'kernel.nmi_watchdog = 0\nvm.dirty_writeback_centisecs = 1500\n' | sudo tee /etc/sysctl.d/90-mbp-power.conf >/dev/null
sudo sysctl -q -p /etc/sysctl.d/90-mbp-power.conf && ok "NMI watchdog off, writeback 15 s"

log "3/4 Touch Bar auto-dim / auto-off (live test)"
D=$(tbdir)
if [ -z "$D" ] || [ ! -e "$D/idle_timeout" ]; then
  bad "Touch Bar controls not found - skipped (nothing changed)"
else
  echo 5 | sudo tee "$D/dim_timeout" >/dev/null; echo 10 | sudo tee "$D/idle_timeout" >/dev/null
  echo "  Test: take your hands OFF the keyboard and trackpad now."
  echo "  In ~5 s the Touch Bar dims, at ~10 s it goes dark. Then press SHIFT or touch the trackpad."
  sleep 14
  read -r -p "  Did the Touch Bar go dark AND light up again after you pressed a key? [y/N] " a
  if [ "${a,,}" = y ] || [ "${a,,}" = s ]; then
    [ -f "$TBS.before-power" ] || sudo cp "$TBS" "$TBS.before-power"
    sudo sed -i "s/idle_timeout=-1 dim_timeout=-1/idle_timeout=$TB_OFF dim_timeout=$TB_DIM/g; s/printf '%s' '-1' > \"\$d\/idle_timeout\"/printf '%s' '$TB_OFF' > \"\$d\/idle_timeout\"/; s/printf '%s' '-1' > \"\$d\/dim_timeout\"/printf '%s' '$TB_DIM' > \"\$d\/dim_timeout\"/" "$TBS"
    echo $TB_DIM | sudo tee "$D/dim_timeout" >/dev/null; echo $TB_OFF | sudo tee "$D/idle_timeout" >/dev/null
    [ "$(grep -c "idle_timeout=$TB_OFF dim_timeout=$TB_DIM" "$TBS")" = 2 ] && grep -qF "'$TB_OFF' > \"\$d/idle_timeout\"" "$TBS" \
      && ok "Touch Bar: dims after ${TB_DIM} s, off after $((TB_OFF/60)) min (kept after reboot)" \
      || { bad "could not update $TBS - restoring"; sudo cp "$TBS.before-power" "$TBS"; }
  else
    echo -1 | sudo tee "$D/idle_timeout" >/dev/null; echo -1 | sudo tee "$D/dim_timeout" >/dev/null
    sleep 1; read -r -p "  Is the Touch Bar lit now? [y/N] " b
    [ "${b,,}" = y ] || [ "${b,,}" = s ] || sudo systemctl restart touchbar
    ok "kept Touch Bar always on (no change)"
  fi
fi

log "4/4 Safety check"
iw dev wlan0 link | grep -q Connected && ok "Wi-Fi still connected: $(iw dev wlan0 link | awk -F': ' '/SSID/{print $2}')" || bad "Wi-Fi not connected (this script did not touch it - try: bash mbp-tools.sh wifi-reload)"
systemctl is-active -q touchbar && ok "Touch Bar service running" || bad "Touch Bar service not running"
echo; echo "Done. No reboot needed. Check draw anytime: bash mbp-tools.sh power"

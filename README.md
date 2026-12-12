# mbp-2016-t1-arch-linux — MacBook Pro 15" 2016 (MacBookPro13,3, T1 Touch Bar) as an Arch Linux daily driver

Scripts and patches that turn a 2016 15" MacBook Pro (MacBookPro13,3: T1 Touch Bar, Intel HD 530 +
Radeon Pro 450/455, Broadcom BCM43602 Wi-Fi, Cirrus CS8409 audio) into a laptop that works and keeps
working through kernel updates. Tested on EndeavourOS (dracut, systemd-boot) with kernels 7.3 and
6.18 LTS, dual-booted with macOS.

![The real Touch Bar: stats row with CPU, memory, disk, network, temperature, fans, battery and the Claude usage button](docs/photo-stats-row.jpg)

![The real Touch Bar: controls row with brightness, keyboard light, media (spectrum while music plays) and volume](docs/photo-controls-row.jpg)

*On the laptop: the stats row (double-tap Fn), ending with the Claude usage button, and the
controls row, where the play button shows the music's spectrum.*

![The three Touch Bar rows: controls (default), F-keys (hold Fn), stats (double-tap Fn)](docs/touchbar-rows.png)

*The Touch Bar rows (fnstrip preview): controls by default, F-keys while Fn is held, the stats row
on a double tap of Fn: camera, mic, CPU, memory, disk, network, temperature, fans, battery, Claude.*

> **Use at your own risk.** These scripts change drivers, the boot image and firmware settings. Read
> each one before running it. They are written for MacBookPro13,3 and check the model first. Most
> have a `--revert`.

## What works

| Area | Result | Script |
|---|---|---|
| Wi-Fi | 5 GHz works (patched `brcmfmac`), survives kernel updates, never in the initramfs | `install/mbp13-3-wifi-*.sh` |
| Graphics / battery | Intel-only by default (dGPU off), hibernate on lid close | `install/mbp13-3-hibernate.sh` |
| Kernel updates | per-kernel driver checks, boot-image guard, safe `update` command | `install/mbp13-3-resilience.sh`, `mbp-tools.sh update` |
| Speakers | CS8409 driver ported to kernel 7.3 / 6.18 (`jacktbl` became a list) | `install/mbp13-3-speakers.sh`, `speakers/` |
| Battery | power profiles, no turbo on battery, measured battery test | `install/mbp13-3-power.sh`, `mbp-tools.sh battery-test` |
| Touch Bar | full custom bar via T1Bridge + fnstrip: controls, F-keys on Fn, stats row on double-tap Fn | `touchbar/` |
| Camera | works in browsers (H.264 → v4l2loopback via VA-API, toggled from the Touch Bar) | `touchbar/mbp13-3-fnstrip.sh` |
| Claude usage on the Touch Bar | model, 5-hour and weekly usage with reset times | `touchbar/fnstrip-claude/`, `touchbar/claude-touchbar-status` |

## Layout

```
mbp-tools.sh            day-to-day tool: status, update, touchbar, camera-test, power, battery-test, backup...
install/                one-time installers, in the order below
speakers/               speaker driver build (per kernel) and resume re-init
patches/                apple-ibridge port to kernel 7 (old Touch Bar driver, now only the fallback)
touchbar/               T1Bridge + fnstrip installers, the Claude button patch, watchdog, user units
```

## Order

1. **Wi-Fi** — clone [Bogdan7c/macbook-bcm43602-wifi-fix](https://github.com/Bogdan7c/macbook-bcm43602-wifi-fix)
   into `install/macbook-bcm43602-wifi-fix`, then:
   ```
   WIFI_5G_SSID="<your 5 GHz network>" bash install/mbp13-3-wifi-driver.sh
   WIFI_5G_SSID="<your 5 GHz network>" bash install/mbp13-3-wifi-persist.sh
   bash install/mbp13-3-wifi-boot-fix.sh
   ```
2. `bash install/mbp13-3-hibernate.sh` — Intel graphics + hibernate on lid.
3. `bash install/mbp13-3-resilience.sh` — boot entries, kernel-update checks.
4. `bash install/mbp13-3-speakers.sh` — needs the files in `speakers/` and
   [davidjo/snd_hda_macbookpro](https://github.com/davidjo/snd_hda_macbookpro).
5. `bash install/mbp13-3-power.sh` — optional battery tuning.
6. Touch Bar (below).

From then on, update **only** with `bash mbp-tools.sh update`: it stages the Wi-Fi driver source for
the new kernel before upgrading, holds the LTS kernel while the main one changes, and refuses to
let you reboot if a driver is missing for a kernel.

## Touch Bar (T1Bridge + fnstrip)

1. Download `t1bridge-0.1.12-1-x86_64.pkg.tar.zst` and `t1bridge-dkms-0.1.12-1-x86_64.pkg.tar.zst`
   from the [T1Bridge v0.1.12 release](https://github.com/standardagents/t1bridge/releases) into
   `touchbar/t1bridge/` and verify their signatures (key fingerprint in T1Bridge's README).
   The installer also checks pinned SHA-256 sums.
2. `bash touchbar/mbp13-3-t1bridge.sh`, then **shut down fully** (not reboot) and start again.
   Notes for dracut systems: `t1_cfgsel` must be in the initramfs (`force_drivers`), the old
   `apple-ibridge` service is disabled, and a fallback service brings the old driver back if the T1
   comes up in configuration 1.
3. Install [fnstrip](https://github.com/acmccubbin/fnstrip) 0.4.0 to `~/.local/bin/fnstrip`, copy
   `touchbar/fnstrip-config.example.toml` to `~/.config/fnstrip/config.toml`, link
   `~/.config/t1bridge/renderer` to it, then `bash touchbar/mbp13-3-fnstrip.sh` (brightnessctl,
   v4l2loopback for the browser camera).
4. Watchdog: the T1Bridge launcher falls back to its plain bar if the renderer dies and never
   retries. Copy `touchbar/t1-renderer-watchdog` to `~/.local/bin/` and `touchbar/systemd-user/*` to
   `~/.config/systemd/user/`, then `systemctl --user enable --now t1-renderer-watchdog.timer`
   (max 3 restarts per 30 min).

### Claude usage button

fnstrip has no custom-text button, so `touchbar/fnstrip-claude/` patches fnstrip 0.4.0 with an extras
icon `claude`: the model name and two bars (5-hour session, week) with percentages and reset times,
amber from 75 %, red from 95 %, grey when older than 15 min.

![Claude button states: normal, weekly high, session full, Sonnet at 100 %, stale data, no data yet](docs/claude-button.png)

*Top: normal, weekly use high (amber), session almost full (red). Bottom: another model at 100 %,
numbers older than 15 min (grey), no data yet.*

1. Copy `touchbar/claude-touchbar-status` to `~/.local/bin/` and add to `~/.claude/settings.json`:
   ```json
   "statusLine": { "type": "command", "command": "~/.local/bin/claude-touchbar-status", "refreshInterval": 60 }
   ```
   Claude Code passes the usage to it; it writes `$XDG_RUNTIME_DIR/claude-touchbar` (RAM only).
   Nothing leaves the machine.
2. Install [rustup](https://rustup.rs), then `bash touchbar/fnstrip-claude/rebuild.sh` (downloads the
   pinned fnstrip source, checks its SHA-256, patches, runs the tests, installs; keeps the original
   as `~/.local/bin/fnstrip-0.4.0-release`; `--release` switches back).
3. Add to the fnstrip config: `[[extras]]` / `icon = "claude"` (the extras row fits 10 buttons).

## Troubleshooting

- `bash mbp-tools.sh status` — one-screen health check; `touchbar` and `camera-test` for details.
- After an update, if `mbp-tools.sh update` reports a missing driver: **don't reboot**; rerun the
  update, or the matching installer for that part.
- Wi-Fi must never be in the boot image: `wifi_guard` in `mbp-tools.sh` checks every kernel's image.

## Credits

Built on the work of:
[Bogdan7c/macbook-bcm43602-wifi-fix](https://github.com/Bogdan7c/macbook-bcm43602-wifi-fix) (5 GHz Wi-Fi),
[newOnahtaN/macbookpro13-3-linux](https://github.com/newOnahtaN/macbookpro13-3-linux) (base setup, apple-ibridge driver),
[davidjo/snd_hda_macbookpro](https://github.com/davidjo/snd_hda_macbookpro) (speakers),
[standardagents/t1bridge](https://github.com/standardagents/t1bridge) (Touch Bar, camera),
[acmccubbin/fnstrip](https://github.com/acmccubbin/fnstrip) (Touch Bar renderer).
Their code is not included here; the patches modify it and follow their licenses
(`patches/` and `speakers/`: GPL-2.0 like the kernel drivers; `touchbar/fnstrip-claude/`: MIT like fnstrip).

## License

The scripts in this repository are MIT-licensed (see `LICENSE`), except the patches noted above.

# Display - DP-to-HDMI converter path (fallback) and TV re-detect

Superseded 2026-08-06: 4K120 runs over the native HDMI port (`HDMI-A-1`, HDMI 2.1 FRL on the mainline kernel in [../kernel/README.md](../kernel/README.md)). This directory is kept as the fallback if that kernel is ever rolled back. The Shift+Esc / resume re-detect and the Wayland session shim are live regardless of path.

```bash
sudo ./install.sh                     # install everything; reboot for the modprobe.d half
sudo ./install.sh --status
sudo ./install.sh --seam              # capture link state while the 4K120 seam is visible
sudo ./install.sh --uninstall

sudo ./bin/display-redetect --force   # TV shows "no signal" while the machine is plainly up
./bin/display-redetect --status       # no root, touches nothing
./inspect-link.sh                     # read-only link report and score, any connector
```

Root is needed for install: `SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh`.

## What it does

Three things:

- **Converter path (fallback).** Config, baselines and tooling for driving the LG C9 at 4K120 through an active DP 1.4 to HDMI 2.1 converter on `DP-1`, which is how 4K120 worked before native FRL and is how it would work again on a stock Valve kernel. Both converters tested (UGREEN 80397, ULT-W11Q) are the same Chrontel CH7218 silicon (`branch_dev_id 0x2B02F0`, read from DPCD 0x500). Comparison of all three paths in [4k120-paths.md](4k120-paths.md).
- **TV re-detect.** Forces the compositor to drop and re-probe the output when the TV shows "no signal" while the GPU is transmitting. Two live triggers: Shift+Esc and resume from suspend.
- **Wayland desktop session.** Steam's Power → Switch to Desktop hardcodes X11, which has no colour management on the OLED. A `PATH` shim makes it land on Wayland.

Why the stock kernel needs the converter: the HDMI Forum blocked AMD's open-source HDMI 2.1, so `amdgpu` without FRL is capped at HDMI 2.0's 600 MHz TMDS character rate, and 4:4:4 4K120 needs 1188 MHz. FRL merged in Linux 7.2 (shipped 17 Aug 2026), off by default because VRR-over-FRL did not land with it; the enabling parameter is `amdgpu.dcfeaturemask=0x402` (`0x400` OR'd into the existing `2`; the widely quoted `dc_feature_mask=0x400` is wrong on both spelling and value). Valve backported the ALLM / HDMI-VRR half but not FRL, and are still on 6.18. Until a Valve kernel ships FRL, a converter is the only 4K120 route without a hand-built kernel. This directory therefore stays.

What the converter path delivers, measured 2026-08-02 (UGREEN 80397, Valve 6.16):

| | |
| --- | --- |
| Mode | 3840x2160@120 RGB 4:4:4 10-bit, HDR, `underflow 0` |
| Link | `DP-1`, 4 lanes @ `0x1e` = 8.1 Gbps/lane HBR3, 32.4 Gbps total |
| DSC | active, `dsc_bits_per_pixel 256` = 16 bpp (1.875:1), slices 960x108 |
| Pipes | ODM 2:1 combine (two ~1920-wide pipes) |
| VRR | no (driver whitelist, see below) |
| CEC | yes, over the DP AUX tunnel (confirmed 2026-08-10) |

Against native FRL: FRL is 12 bpc uncompressed, single pipe (ODM 0), VRR 40-120 Hz, ALLM, and no CEC ever (the silicon has no CEC controller). ODM 2:1 is a property of the converter path only: 4K120 through DP needs two DCN pipes, native FRL runs one.

VRR through the converter is blocked only by amdgpu's five-OUI PCON whitelist. The other two conditions `dm_get_adaptive_sync_support_type()` checks are met and measured (`ADAPTIVE_SYNC_SDP_SUPPORT`, DPCD 0x2214 bit 0, and `allow_invalid_MSA_timing_param`, DPCD 0x007 bit 6). `freesync_pcon_allow_all` (the Valve-kernel bypass) does not exist on mainline and bought nothing when tried on Valve 6.16; a one-line source patch to the whitelist is the only route, untested. Details in [4k120-paths.md](4k120-paths.md).

## Usage

### Falling back to the converter

1. Plug the converter into a DP output and the TV's HDMI input. It works on hotplug with no configuration on either the Valve kernel or the FRL kernel.
2. Expect DSC on, 10-bit (UGREEN on Valve 6.16: HBR3 at 16 bpp; ULT-W11Q on 7.2: HBR2 at 12 bpp, a driver policy question not an adapter limit). No VRR.
3. `./test-dp-hdmi-4k120.sh` checks PCON/FRL negotiation, DSC state and the offered mode list, then sets 4K120 behind a 20-second dead-man timer that restores 4K60 unless you confirm you can still see the screen. Use it.
4. Do not re-add `freesync_pcon_allow_all` to `modprobe.d/amdgpu-display.conf`. It is not a mainline parameter and it delivered no VRR when it was one.

`modprobe.d/amdgpu-display.conf` currently sets nothing; its comments are the record of what was tried. It is still installed and keep-listed so the file and its history survive updates. `dcfeaturemask` deliberately lives on the FRL kernel's own GRUB entry (`../kernel/grub/custom.cfg.in`), never here, because the stock kernel has no bit 10.

### The 4K120 seam (converter path only)

A vertical glitching seam at x≈960 appeared at 4K120 through the UGREEN on 2026-08-02 and 2026-08-03. It was present in every converter mode above the 600 MHz TMDS ceiling (4K100, 4K120), all of which also need ODM 2:1, so mode choice cannot separate the two; it was independent of DSC (weaker but present with compression forced off), session type, VRR, overclock and bandwidth. amdgpu reported identical state with and without it (`diff baseline/seam-present.txt baseline/seam-absent.txt` is empty). Only a full mains power-off cleared it; warm reboot, EFI round-trip, TV power cycle and unplugging the cable at both ends for 10 s did not, because none of those cut power to the GPU or the DP-bus-powered converter. Final verdict: latched hardware state below the driver, GPU display PHY / link-training calibration or CH7218 internal state, unresolved, never recurred, never seen on native FRL.

If it comes back: `sudo ./install.sh --seam` first (read-only, no modeset), diff against `baseline/seam-absent.txt`, then shut down and power off at the wall. An empty diff means stop looking for a software cause. Full investigation in [history.md](history.md#2026-08-02-to-2026-08-03-the-vertical-seam-at-4k120).

### "No signal" with the machine running: re-detect

The converter is the DP sink, not the TV. It holds HPD asserted and answers EDID from cache whether the TV is on, off or in standby, so any modeset that lands while the TV is off strands it: the GPU transmits 4K120 into nothing and the TV never gets a handshake when it wakes. Nothing can be polled from this side: DPCD, DDC, DDC-CI and the audio ELD are bit-identical across a TV power cycle (measured, 35 samples over 128 s). The fix is redoing the modeset while the TV is awake.

`bin/display-redetect` writes `0` then `1` to the connector's debugfs `trigger_hotplug`, with a lock, per-trigger debounce and connector auto-detection. A bare `echo 1` does nothing; the connector never leaves the connected state, so userspace sees no change. The disconnect is what does the work. Under gamescope it is a brief black frame; under Plasma `plasmashell` restarts too.

Two triggers are live:

| Trigger | Unit | When | Why |
| --- | --- | --- | --- |
| Shift+Esc | `steam-machine-display-hotkey.service` | any time | works when the screen is already black |
| Resume | `steam-machine-display-redetect-resume.service` | +8 s after `suspend.target` | waking with the TV off leaves the native port unable to recover on HPD |

Controller-connect and boot triggers were retired on 2026-08-06 (the native port has real HPD, so they only blanked the screen) and `install.sh` deletes them on every `--boot` in case an update restores the unit files. The unit sources stay in `systemd/`; add their names back to `REDETECT_UNITS_TRIGGERED` in `install.sh` if a converter is ever back in the chain.

The hotkey daemon reads evdev directly rather than binding through xbindkeys or kglobalaccel, so it works in Game Mode, Desktop and a bare TTY and survives a session switch. It runs as root, inspects only `KEY_ESC` and the two Shift keys, logs nothing, and does not grab the devices.

Habit that avoids the whole problem: TV on first, then wake the machine.

### Desktop mode lands on X11 via Steam's button

Symptom: colours heavily over-saturated and HDR, WCG, ICC and brightness controls missing from KDE. That is an X11 session; those are KWin Wayland-only features and sRGB content goes to the wide-gamut OLED unmanaged.

Steam → Power → Switch to Desktop calls `steamos-session-select plasma`, and Valve's script hardcodes that case to `plasmax11.desktop`. Booting straight to desktop mode gives Wayland. Fix a running session with:

```bash
steamos-session-select plasma-wayland   # tears down the desktop and every open window
wayland                                 # shell function, confirms first; wayland -y skips it
wayland status                          # which session, and does it have colour management
```

Or the Switch to Wayland desktop shortcut (`bin/wayland-switch`, `kdialog` confirmation). The button itself is fixed by `/usr/local/bin/steamos-session-select` (from `bin/steamos-session-select-shim`), which `/etc/profile` puts ahead of `/usr/bin` on `PATH`. It rewrites only the bare `plasma` alias to `plasma-wayland`; `gamescope`, `plasma-wayland` and both `*-persistent` forms pass through, so `plasma-x11-persistent` and `/usr/bin/steamos-session-select plasma` still give X11 on purpose. `journalctl -t steam-machine-session` logs each rewrite; `./install.sh --status` reports what `PATH` resolves.

Quickest tell: `echo $XDG_SESSION_TYPE`, or connector names (Wayland/DRM `DP-1` / `HDMI-A-1`, X11 `DisplayPort-0` / `HDMI-A-0`).

Editing `bashrc.d/wayland.sh` or `bin/wayland-switch` takes effect immediately. The `.desktop` files are generated from `desktop/steam-machine-wayland.desktop.in`, so edit the template.

### The 4:2:0 fallback (native port, stock kernel, no converter)

Works, rejected. The C9's YCbCr 4:2:0 Capability Map lists only 4K60/50, so the driver has no legal way to fit 4K120 into HDMI 2.0. Setting bits 2 and 3 of that bitmap (extension block byte 93, `0x33` → `0x3f`, then fixing the checksum at byte 127) plus `force_yuv420_output=1` gives a stable 4K120 at 594 MHz TMDS, `underflow 0`. `generate-420-edid.py` reproduces the patched EDID; apply it through `debugfs/.../edid_override`, which does not persist across reboot.

Rejected because 594 MHz leaves no headroom for 10-bit (742 MHz): it is 4:2:0 8-bit only, so desktop text is soft and fringed and 8-bit HDR bands. KDE still reports "HDR enabled, 10 bit" in this state; that is what it requested, not what is on the wire.

### Useful commands

```bash
edid-decode /sys/class/drm/card0-HDMI-A-1/edid          # what the TV claims (DP-1 on the converter)
kscreen-doctor -o                                        # modes offered, active marked *
sudo cat /sys/kernel/debug/dri/0/HDMI-A-1/output_bpc
sudo grep -A2 '^OTG:' /sys/kernel/debug/dri/0/amdgpu_dm_dtn_log
journalctl -k | grep -iE 'pcon|frl|dsc'                  # PCON / FRL / DSC negotiation
sudo dd if=/dev/drm_dp_aux0 bs=1 skip=$((0x500)) count=16 status=none | xxd   # converter identity
```

## What is installed

| File | Purpose |
| --- | --- |
| `/etc/modprobe.d/amdgpu-display.conf` | amdgpu options for the converter path (currently none set) |
| `/etc/atomic-update.conf.d/steam-machine-display.conf` | keep-list entry for the above |
| `/etc/systemd/system/steam-machine-display.service` | runs `install.sh --boot` at every boot |
| `/etc/systemd/system/steam-machine-display-hotkey.service` | Shift+Esc daemon |
| `/etc/systemd/system/steam-machine-display-redetect-resume.service` | resume trigger |
| `/usr/local/bin/steamos-session-select` | the Wayland shim |
| `~/.bashrc` snippet, `~/Desktop` and `~/.local/share/applications` entries | `wayland` function and shortcut |

`install.sh --boot` restores the modprobe and keep files if missing or stale, reinstalls the shim, ensures the units, and retires the old triggers. Only the modprobe.d half needs a reboot (amdgpu parameters are read-only at runtime); everything else takes effect immediately.

## Persistence

Keep-list rules are in [../../README.md#steamos-persistence](../../README.md#steamos-persistence). Subsystem-specific facts:

- `/usr/local` is on the rootfs subvolume and is wiped by every A/B update, so the shim is reinstalled by `steam-machine-display.service` at each boot. The unit unlocks the rootfs only when it has work to do and restores `steamos-readonly` to the state it found.
- `/etc/modprobe.d` is not on the default keep list, hence the `atomic-update.conf.d` entry. Only the one file is listed, not the directory.
- The re-detect scripts and hotkey daemon run out of the repo on `/home`, so they survive updates without a rootfs unlock; each unit carries `RequiresMountsFor=/home/deck`.
- No initramfs regeneration: amdgpu is not in the initramfs on this machine, so it reads `/etc/modprobe.d` at real module load. `install.sh` warns if that changes.

## Traps

- **amdgpu's debugfs reports a dead link as healthy.** `underflow 0`, `dsc_clock_en 1` and a clean topology were all reported while the TV showed no signal (`dsc_slice_width 1920` test). No debugfs reading is evidence of a picture.
- **The TV is this machine's only console.** An unsyncable mode is a black screen with no way to type the fix. It happened here: clearing `force_yuv420_output` while still at 120 Hz asked for 4:4:4 4K120 at 1188 MHz and the TV dropped sync. Unwind in this order so the signal stays legal at every step: set a known-good mode (4K60) first, then clear `force_yuv420_output`, then reset `edid_override`. Always arm a revert timer before an experimental modeset: `(sleep 20; kscreen-doctor output.<out>.mode.<safe-idx>) &`.
- **DTN log, two traps.** `odm_combine_segments` in debugfs returns `-95` (an error, not a reading); the HPO block's own `ODM Segments` column is authoritative and `--status` reads it. Counting active HUBP rows does not give the ODM factor: a compositor scanning out several planes lights several HUBPs with no ODM, which is the native-FRL case (three HUBPs, `ODM Segments 0`, one pipe). And the OTG section labels rows `[0]:` while HUBP uses `[ 0]:`; that one space shifts every awk field and has produced three wrong readings in this repo.
- **DSC knobs cannot be tuned.** `dsc_bits_per_pixel` above 256 (16 bpp) makes amdgpu drop DSC entirely rather than compress less. `dsc_slice_width` 480 is clamped back to 960; 1920 is accepted but the TV cannot lock to it.
- **A warm reboot resets neither the GPU nor the converter.** The card is not re-POSTed and the converter is DP-bus powered. Latched link state needs mains power removed.
- **`trigger_hotplug` needs `0` then `1`.** `1` alone is a no-op.
- **`systemctl disable` does not retire a unit here.** `/etc/systemd/system/*.service` is on Valve's keep list, so an update restores it. `install.sh` deletes the retired unit files on every boot instead.
- **Avoid `plasma-wayland-persistent`.** It also sets `default-login-mode desktop`, so the machine stops booting into Game Mode.
- **Never edit Valve's `/usr/bin/steamos-session-select`.** Editing a Valve-shipped file shadows all their future versions; the `PATH` shim leaves theirs updating normally.

## History

Investigation narrative, measurements and retired designs: [history.md](history.md).

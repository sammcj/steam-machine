# Display - investigation history

Chronological archive of the converter-era work moved out of [README.md](README.md). Everything here was measured on-machine. The converter left the chain on 2026-08-06 when native HDMI 2.1 FRL came up on the hand-built kernel (see [../kernel/README.md](../kernel/README.md)); the README keeps only what is still operational.

## 2026-08-02: the problem, and why the stock kernel cannot do 4K120

SteamOS offered 3840x2160@60 as the maximum, over a known-good HDMI 2.1 cable to a TV that does 4K120 from a PS5.

It is not the cable and not the TV. The TV's EDID advertises 4K120 correctly (`VIC 118: 3840x2160 120.000000 Hz, 1188.000000 MHz`) and the HDMI Forum vendor block reports FRL up to 12 Gbps on 4 lanes.

The kernel is the constraint. `6.16.12-valve24.5-neptune-616` has no HDMI 2.1 FRL. Verified directly rather than from release notes:

```bash
zstd -d /lib/modules/$(uname -r)/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst -o amdgpu.ko
strings amdgpu.ko | grep -i frl
```

`DC_FRL_MASK` is absent. Every `FRL` string that is present belongs to the DP-to-HDMI PCON path (`DP-HDMI FRL PCON supported`, `dp_hdmi_frl_max_link_bw_in_kbps`, `dp_hdmi21_pcon_support`), which is adapter-side FRL, present since 2021, not native HDMI FRL.

Without FRL, amdgpu is capped at HDMI 2.0's 600 MHz TMDS character rate:

| Mode | Pixel clock | TMDS rate | Fits in 600 MHz? |
| --- | ---: | ---: | :--- |
| 3840x2160@60 4:4:4 8-bit | 594 MHz | 594 MHz | yes, the ceiling |
| 3840x2160@60 4:4:4 10-bit | 594 MHz | 742 MHz | no |
| 3840x2160@120 4:4:4 8-bit | 1188 MHz | 1188 MHz | no |
| 3840x2160@120 4:2:0 8-bit | 1188 MHz | 594 MHz | yes |
| 2560x1440@120 4:4:4 | 498 MHz | 498 MHz | yes |

The last row is why 1440p120 and 1080p120 were already in the mode list while 4K120 was not. The 4:2:0 row is the EDID-patch fallback, whose recipe stays in the README.

## 2026-08-02: the converter path works (UGREEN 80397 on DP-1)

4K120 worked over an active DP 1.4 to HDMI 2.1 converter on `DP-1`. The UGREEN 80397 worked immediately on hotplug, no reboot, no configuration. Hardware: active, unidirectional, DP 1.4 HBR3, DSC 1.2a, HDCP 2.3, 32.4 Gbps. A passive DP++ adapter would not work; those top out at HDMI 2.0 and land straight back at 4K60.

Measured state:

| | |
| --- | --- |
| Mode | 3840x2160@120, `underflow 0` |
| Link | 4 lanes @ `0x1e` = 30 x 0.27 GHz = 8.1 Gbps/lane HBR3, 32.4 Gbps total, the DP 1.4 maximum |
| DSC | active (`dsc_clock_en 1`), slices 960x108, `dsc_bits_per_pixel 256` = 16 bpp from 30 bpp (1.875:1) |
| Colour | HDR on, Wide Colour Gamut on, 10-bit, RGB 4:4:4 |
| Errors | none logged; clean hotplug, no link retraining |

DSC is doing real work. 4K120 RGB 10-bit is ~35.6 Gbps uncompressed against HBR3's ~25.9 Gbps effective (8b/10b), so it does not fit; at 16 bpp it lands around 19 Gbps. (The 16 bpp row was originally estimated at ~12 Gbps; the link actually negotiated 16 bpp, so the real figure is ~19 Gbps.)

This beat the 4:2:0 workaround: full 4:4:4 10-bit where 4:2:0 managed 8-bit with quarter-resolution chroma. It loses to native FRL on every axis: FRL is 12 bpc with no compression at all. The 2026-08-02 claim that the converter result was "better than native FRL would have given" was retracted on 2026-08-06 after measuring both.

## 2026-08-02: VRR through the converter (`freesync_pcon_allow_all`)

amdgpu only passes VRR through a protocol converter whose branch device ID is on an internal whitelist; anything else is downgraded to `ADAPTIVE_SYNC_TYPE_PCON_NOT_ALLOWED`, giving 120 Hz with no VRR. `freesync_pcon_allow_all=1` bypasses the ID check.

The bypass itself worked and identified the adapter:

```
[drm] DP-HDMI adapter Freesync PCON whitelist bypassed - Device branch_dev_id : 2818800
```

(2818800 = `0x2B02F0`.) But VRR stayed off regardless:

```
Vrr: incapable          vrr_range: Min 0 Max 0
```

So the whitelist was not the binding constraint on that kernel; nothing was gained, and the parameter was pinned back to `0` in `modprobe.d/amdgpu-display.conf` with the reasoning recorded there. It was pinned at `0` because it delivered no VRR, not because it caused the seam below (it does not).

The parameter is read-only at runtime (`/sys/module/amdgpu/parameters/*` is mode 0444), so it can only be set at module load, hence modprobe.d and a reboot for any change.

Removed from the modprobe file entirely on 2026-08-06: `freesync_pcon_allow_all` does not exist on mainline (absent from `drivers/gpu/drm/amd/`), and the FRL kernel logged `amdgpu: unknown parameter 'freesync_pcon_allow_all' ignored` on every boot while it was set. `deep_color` was dropped at the same time; the native port reports 12 bpc without it.

The 2026-08-10 measurement on the ULT-W11Q (same CH7218 silicon) established the real gate: `dm_get_adaptive_sync_support_type()` requires `ADAPTIVE_SYNC_SDP_SUPPORT` (DPCD 0x2214 bit 0) and `allow_invalid_MSA_timing_param` (DPCD 0x007 bit 6), both met, plus `branch_dev_id` in a five-OUI whitelist, not met. The converter passes the C9's HF-VSDB (`VRRmin 40` / `VRRmax 120`) through untouched and the driver discards it. Full analysis in [4k120-paths.md](4k120-paths.md). Nobody had measured DPCD 0x2214 during the 2026-08-02 test, so the "converter does not pass FreeSync through" conclusion above was drawn without that information.

## 2026-08-02 to 2026-08-03: the vertical seam at 4K120

A vertical glitching seam appeared at 4K120 during the 2026-08-02 session. The sections below are in the order they were written in the README, which is not the order the conclusions were reached. From the CHANGELOG for 2026-08-03: "it tracks FRL" was written first and retracted the same day (ODM 2:1 and the converter's FRL requirement engage at the same modes on this display, so no selectable mode separates them); the full power-off result came last. Final position: latched hardware state below the driver, GPU display PHY / link-training calibration or CH7218 internal state, cleared only by removing mains power. Never seen on the native FRL path.

### Not the parameter, not ODM combine

Two things were ruled out by measurement, in this order.

Not the parameter. Re-measured with `freesync_pcon_allow_all=0` confirmed live, ODM 2:1 is still on:

```
$ sudo ./install.sh --status
  freesync_pcon_allow_all    0
VRR:
  sink vrr_range           Min: 0 Max: 0
  engaged                  no (sink reports no VRR range)
pipe topology:
  pipe 0  1922x2160
  pipe 1  1922x2160
  =>                       ODM 2:1 combine
  underflow                0 (clean)
```

The arithmetic says the same thing: pixel clock is `htot 4399 x vtot 2249 x 120 Hz ≈ 1.19 GHz`, past what one DCN pipe clocks out on the converter path, so ODM 2:1 is the only way 4K120 runs through the converter, not a choice DML makes differently depending on adaptive-sync. (Measured on 2026-08-06: native FRL runs 4K120 as a single 3840-wide pipe, `ODM Segments 0`. ODM 2:1 is a property of the DP+converter path only.) Turning the FreeSync parameter off could never have removed it.

Also settled by that reading: FreeSync is not being forced on and cannot be (parameter `0` in `modprobe.d` and `0` live, sink reports `Min: 0 Max: 0`), and `underflow` is `0`, so it was never bandwidth.

Not ODM either. After the next reboot, with `freesync_pcon_allow_all=0`, ODM 2:1 is still active (`[ 0]: 1920 x 2160`, `[ 1]: 1920 x 2160`) and the seam is gone, confirmed by eye. ODM combine is necessary for 4K120 on this path but not sufficient to produce the artefact.

### Where the artefact is: x≈960, not the centre (2026-08-03, evening)

The artefact is not at the ODM stitch point, x=1920, which is where a pipe-split artefact would be and where everything above assumed it was. First-hand description:

- roughly a quarter of the way across, x≈960;
- not a continuous straight line; it appears in segments down that column;
- only obvious against high-contrast edges: white text on black, a bright icon on a dark background.

x=960 is a DSC slice boundary (`dsc_slice_width` 960, `dsc_pic_width` 1920 per ODM half, so slices land at 960/1920/2880). Segmented and contrast-dependent is characteristic of DSC rate control, not of a pipe stitch, which would be continuous and content-independent. That reframing came from the description, not from any measurement; none of the debugfs fields distinguish the good and bad states.

### DSC is an amplifier, not the cause

Tested by turning compression off entirely at 4K120: the artefact was weaker but still present, in the same column. DSC makes it more visible and does not create it.

Two hard limits found while testing:

- `dsc_bits_per_pixel` cannot be raised. Writing 288 (18 bpp) or 320 (20 bpp) does not lighten compression; amdgpu drops DSC altogether and carries 4K120 some other way. 256 (16 bpp) is the ceiling this link and sink negotiate, so "compress less" is not an available setting.
- `dsc_slice_width` cannot usefully be moved. 480 is rejected outright and clamped back to 960. 1920 is accepted but reconfigures into a single 3840-wide pipe with one full-width slice, and the TV cannot lock to it: no signal, despite debugfs reporting `underflow 0`, `clock_en 1` and a clean topology.

That last point is the methodological one: amdgpu's debugfs reports a dead link as healthy. Every "underflow 0, nothing wrong" reading in this file is consistent with there being no picture at all.

Still open after this: with DSC off, ODM 2:1 on, at 4K120, something at x≈960 remains. Nothing on the GPU side accounts for a boundary there once slicing is gone; the only structural edge left is the ODM stitch at 1920. Candidates not separated: the wire format amdgpu falls back to when it drops DSC (unverified; `output_bpc` on this kernel prints only `Maximum:`, never the current value), and internal segmentation inside the CH7218 at FRL rates.

### Properly measured within one boot (2026-08-03)

It came back on a boot and was measured with the artefact visible on screen:

| Test | Result | Rules out |
| --- | --- | --- |
| 4K60 (mode 87) | 1 pipe 3840x2160, DSC off, no seam | - |
| 4K100 (mode 100) | 2 pipes 1920x2160, DSC on, seam | "100 Hz might fit one pipe" |
| 4K120 (mode 99) | 2 pipes 1920x2160, DSC on, seam | - |
| 4K120, DSC forced off via `dsc_bits_per_pixel` | ODM still 2:1, DSC off, seam unchanged | DSC / compression ratio |
| Game Mode (gamescope, Wayland) vs Desktop (X11) | seam in both, identical | compositor, colour management, session type |
| `underflow` throughout | `0` | bandwidth starvation |
| link retrain / failure messages | none since boot | link instability (as far as the driver reports it) |

Within a single boot the seam tracks ODM 2:1 exactly: present in every mode that splits the frame, absent in the one that does not. But 4K120, and therefore ODM 2:1, ran seam-free for two days before the reboot that brought this back, same mode, same pipe split, same DSC settings. ODM is necessary and not sufficient.

What that leaves: an intermittent state latched at boot, below the mode-setting layer, that makes the ODM path glitch. It survives modesets, a full session switch and DSC being turned off. Two candidates: DCN pipe/OPP state programmed badly during this boot's first modeset, or the UGREEN converter's own state (an active device with firmware, powered from the DP link, and the only thing between the GPU's clean-looking output and the TV).

Caveat recorded at the time: every recorded sighting has been at 4K120, and the clean periods are recollection rather than measurement. The seven-hour clean boot was mostly Game Mode.

### A reboot does not clear it (2026-08-03, later)

One was done with the seam visible and it came back identically. (The seam did go away across a reboot on 2026-08-02, but that was coincidence.)

Captured either side of that reboot, every field amdgpu reports is the same:

| | before reboot | after reboot |
| --- | --- | --- |
| session | desktop, X11 | desktop, Wayland |
| timing | htot 4399 x vtot 2249 | identical |
| link | 4 lanes, `0x1e` (HBR3) | identical |
| DSC | on, 256/16 = 16 bpp, slice 960 | identical |
| ODM pipe width | 1920 | 1922 |
| underflow | 0 | 0 |
| link retrains | 0 | 0 |
| seam | present | present |

The pipe width moving between 1920 and 1922 is the only hardware-side difference and it is not the discriminator: the 2026-08-02 notes record 1922 with the seam and 1920 without it, and this day had 1920 with the seam. Both widths have been seen in both states.

So the driver sees nothing wrong in either state, which moves the cause downstream of amdgpu, to the converter or the TV. It also explains why a reboot is no help: a warm reboot never cuts power to the GPU, so the DP-bus-powered converter is never reset by one.

### "It tracks FRL, not the GPU" (2026-08-03, retracted the same day)

The mode that appeared to settle it was 2560x1440@120: 120 Hz, but only 497 MHz, which fits HDMI 2.0's 600 MHz TMDS ceiling, so the converter passes it through as plain TMDS with no FRL and no DSC. It is clean.

| Mode | Pixel clock | DSC | GPU pipes | Converter output | Seam |
| --- | ---: | --- | --- | --- | --- |
| 2560x1440@120 | 497 MHz | off | 1 | TMDS | no |
| 3840x2160@60 | 594 MHz | off | 1 | TMDS | no |
| 3840x2160@100 | 990 MHz | on | 2 (ODM) | FRL | yes |
| 3840x2160@120 | 1187 MHz | on | 2 (ODM) | FRL | yes |
| 3840x2160@120, DSC forced off | 1187 MHz | off | 2 (ODM) | FRL | yes |

The seam appears exactly when the converter has to drive its HDMI output with FRL (above the 600 MHz TMDS ceiling) and never when it can use plain TMDS. It is independent of refresh rate as such (120 Hz is fine at 1440p) and independent of DSC.

ODM 2:1 remains perfectly correlated too, because every mode over 600 MHz here also needs ODM: there is no mode on this display that gives one without the other. This is why the "FRL path" conclusion was retracted: the confound cannot be broken by mode choice. The test that would break it, recorded at the time and never run, is 4K120 over the GPU's native HDMI port with the 4:2:0 EDID hack (`generate-420-edid.py`), which keeps ODM 2:1 without FRL.

What separated the GPU from the chain regardless:

- the GPU's own reporting is clean and identical in the good and bad states: underflow 0, no link retrains, HBR3 4 lanes verified, same timing, same DSC parameters;
- VRR is off at the DRM level, not just per KDE: `VRR_ENABLED = 0` on every CRTC and `vrr_capable = 0` on every connector, with `freesync_pcon_allow_all=0` and `freesync_video=0`;
- no overclock or undervolt: the overdrive table is all zeros (`OD_SCLK_OFFSET: 0Mhz`, `OD_VDDGFX_OFFSET: 0mV`, MCLK at stock);
- the kernel command line and every amdgpu init line are byte-identical between the boot that ran 4K120 clean for seven hours and the boots that seam;
- this same GPU at this same ODM 2:1 configuration did run clean.

Ranked by cost, the suspects in the FRL chain were: the HDMI cable converter-to-TV (needs a certified Ultra High Speed 48 Gbps cable; "High Speed" or "Premium High Speed" is a 2.0 cable and will not do FRL reliably), the TV's HDMI port (try another input, confirm HDMI Deep Colour is enabled per port, the C9 gates 4K120 on it), and the converter itself (the only active component, and FRL encoding is the hardest thing it does). None was swapped before the converter left the chain.

Ruled out by direct test: reboot, unplugging the cable at both ends for 10 s (so the bus-powered converter was fully power-cycled), and power-cycling the TV.

IPS was considered and dropped: this GPU has no `amdgpu_dm_ips_status` in debugfs at all, so the RDNA idle-power-state corruption class does not apply.

Interim modes while it was present: 3840x2160@60 for the desktop (RGB 10-bit, HDR, no compression) and 2560x1440@120 for high-refresh games. Both avoid FRL through the converter.

### Only a full power-off clears it (2026-08-03, late)

A complete power-off, not a reboot, cleared the artefact. It stayed clear through a boot into Game Mode and a switch into Desktop Mode.

`baseline/seam-present.txt` and `baseline/seam-absent.txt` are `--seam` captures either side of that, at the same 4K120 mode. They are identical in every field, including the DPCD branch firmware revision:

```
$ diff baseline/seam-present.txt baseline/seam-absent.txt
(no output)
```

Same timing, same HBR3 4-lane link, same DSC (on, 16 bpp, 960 slices), same ODM 2:1 with 1922-wide pipes, `underflow 0`, zero link retrains, same `CH7218 hw 0x03 fw 48.0`. Nothing the driver can see distinguishes a working display from a visibly broken one, which is why days of measurement found nothing.

| Action | Cleared it? |
| --- | --- |
| Warm reboot | no |
| Reboot to EFI firmware and back | no |
| Power-cycling the TV at the wall | no |
| Unplugging the cable at both ends for 10 s | no |
| Switching session (gamescope / KWin X11 / KWin Wayland) | no |
| Dropping to 4K60 or 1440p120 | hides it (single pipe) |
| Full power-off of the machine | yes |

A warm reboot never cuts the GPU rail. The GPU is not re-POSTed and the DP-bus-powered converter never loses power, so whatever latched stays latched. Only removing mains power resets either of them.

Recovery: shut down fully and power off, then power on. If it returns, run `sudo ./install.sh --seam` before power-cycling and diff against `baseline/seam-absent.txt`. If that diff is empty again, do not hunt a software cause.

What it is: unresolved at the level of "which component", narrowed to hardware state below the driver, in one of two places: the GPU's display PHY / link-training calibration (survives a warm reboot because the card is not re-POSTed), or the CH7218's internal state. Ruled out by direct test: VRR (`VRR_ENABLED=0`, `vrr_capable=0`, KDE will not draw the Adaptive Sync control because the sink reports incapable), DSC as a cause, the compositor and session type, GPU overclock, bandwidth, link instability, and configuration drift.

### Afterwards

Never recurred, and never seen on the native FRL path (2026-08-06 onward). `install.sh --seam` was written during this work: one read-only command, no modeset, recording session type, timing, link state, DSC state, pipe topology, underflow and link-error count together, the set that took three sittings to work out was the relevant one. Run it before changing anything; every wrong theory in this investigation came from changing one thing and eyeballing the result.

## 2026-08-03: what the converter is (DPCD forensics)

The UGREEN 80397 identifies itself over DP AUX:

```bash
sudo dd if=/dev/drm_dp_aux0 bs=1 skip=$((0x500)) count=16 status=none | xxd
# 2b02 f043 4837 3231 3803 3000 0000 0000
```

| DPCD | Field | Value |
| --- | --- | --- |
| 0x500-0x502 | Branch IEEE OUI | `2B:02:F0` |
| 0x503-0x508 | Branch device ID | `CH7218` |
| 0x509 | Branch hardware rev | `0x03` |
| 0x50A-0x50B | Branch firmware rev | 48.0 |

The silicon is a Chrontel CH7218, and the OUI matches the `branch_dev_id : 2818800` (= `0x2B02F0`) amdgpu logs when `freesync_pcon_allow_all=1` bypasses the whitelist. The ULT-W11Q tested on 2026-08-10 reports the same OUI and device ID, so both converters are the same chip.

### Firmware is updatable, but only from Windows

Chrontel ship a "Chip FW Update Tool" (Windows executable) that flashes the CH7218 over IIC/USB/AUX/SPI, and UGREEN distribute it for their other CH7218-based adapters, the DP134 (85564) and DP135 (85596), bundled with an image named `CH7218A-IMG.G000.07.00.54`. There is no fwupd/LVFS support: Chrontel does not appear on LVFS, and `fwupdmgr` on this machine does not enumerate the converter (its DP plugins cover Parade, Synaptics and Kinetic only). No Linux update path.

Two caveats before treating this as a fix for the seam:

- The documented reason UGREEN ship that firmware is HDR/VRR unavailability, not image artefacts. No report ties a CH7218 firmware revision to banding or corruption.
- No UGREEN tool for the 80397 specifically was found, only for the DP134 and DP135. Flashing an image built for a different SKU is not obviously safe.

### Do not transfer CAC-1085 reports to this adapter

Searching for "DP to HDMI 2.1 adapter, vertical line at 120 Hz" turns up a good deal of material, and essentially all of it concerns the Club3D CAC-1085, including a "line of noise" thread and reports of 4K120 degrading after about an hour. That adapter uses a Realtek RTD2173, a different chip. Those reports do not apply to the CH7218.

The one documented CH7218 defect is a Linux amdgpu bug: the driver did not whitelist this PCON for VRR, so VRR silently reports `Min: 0 Max: 0`, which is what this machine sees. A patch adding CH7218 to the VRR whitelist has been posted upstream. Unrelated to the seam.

## 2026-08-02 to 2026-08-03: desktop mode lands on X11 or Wayland depending on how you get there

Not a display fault, but it presents as one: colours heavily over-saturated and half of KDE's display settings missing.

That is an X11 session. HDR, Wide Colour Gamut, ICC profile, colour profile source and brightness control are KWin Wayland-only features; on X11 they all report `incapable` and the controls are hidden. With no colour management, sRGB content goes unmanaged to a wide-gamut OLED.

| How desktop mode is entered | Session (stock) | Session (with the shim) |
| --- | --- | --- |
| Steam → Power → Switch to Desktop | X11 | Wayland |
| Machine boots into desktop mode | Wayland | Wayland |

The button calls `steamos-session-select plasma`, and that case in Valve's script hardcodes `plasmax11.desktop`:

```bash
  plasma)   steamosctl switch-to-desktop-mode plasmax11.desktop
```

That overrides `default-desktop-session` (which is `plasma.desktop`, i.e. Wayland); the default is only consulted on a desktop-mode boot, not by the one-shot switch. Confirmed in the journal: the session was started by `sddm-helper-start-x11user`, not as a fallback from a failed Wayland start.

On 2026-08-02 the recovery paths were added: the `wayland` shell function (`bashrc.d/wayland.sh`) and the Switch to Wayland desktop shortcut (`bin/wayland-switch`, `kdialog` confirmation). Both wrap `steamos-session-select plasma-wayland`. The confirmation exists because the switch tears down the desktop and every open window, and a desktop icon is easy to double-click by accident.

On 2026-08-03 the button was fixed at source. Steam invokes `steamos-session-select` by name through `PATH`, and `/etc/profile` builds a `PATH` that puts `/usr/local/bin` ahead of `/usr/bin`. So `/usr/local/bin/steamos-session-select` (from `bin/steamos-session-select-shim`) shadows Valve's copy without editing or replacing it; theirs keeps updating normally, which matters because editing a Valve-shipped file permanently shadows all their future versions of it. The shim rewrites exactly one thing, the bare `plasma` alias, to `plasma-wayland`. `gamescope`, `plasma-wayland` and both `*-persistent` forms pass straight through, so `plasma-x11-persistent` still works if X11 is wanted deliberately, as does `/usr/bin/steamos-session-select plasma` by full path. It logs one line per rewrite under `journalctl -t steam-machine-session`.

The shim was the first thing in this repo to live on the rootfs. `/usr/local` is on the rootfs subvolume, which a SteamOS A/B update replaces wholesale, so the shim is deleted by every OS update with no symptom until the colours go wrong again months later. `steam-machine-display.service` was added the same day to reinstall it at every boot; `/etc/systemd/system/*.service` is on the default keep list, so the unit survives to do the repair. It unlocks the rootfs only when it has work to do and restores `steamos-readonly` to the state it found. Tested by deleting the shim, re-locking the rootfs and starting the unit.

## 2026-08-04: "no signal" when the TV is switched on after the machine

Symptom: wake the machine by WoL with the TV off, walk in later, switch the TV on: no signal. SSH in and everything reports healthy (`DP-1 connected`, `crtc-0 active=1`, 4 lanes at `0x1e`, `dsc_clock_en 1`, `underflow 0`). The GPU has been transmitting 4K120 the whole time. The TV never gets a handshake it can latch onto.

Cause: the DP sink is the converter, not the TV. The CH7218 keeps HPD asserted and answers EDID from its own cache whether the TV is on, off or in standby. At boot with the TV off, gamescope logged `Connector DP-1 -> GSM - LG TV`, read its colorimetry and set 4K120 into a converter with nothing downstream. When the TV later wakes, the converter does not re-assert HPD, so nothing re-detects and nothing re-modesets. Confirmed: zero hotplug uevents across an entire boot containing three TV power cycles.

Not boot-specific. Any modeset or blank that lands while the TV is off strands it the same way: resume, a session switch, a screen blank.

### There is no way to detect it from this side

Every channel that could carry "the TV is awake" was sampled across a TV power cycle (35 samples over 128 s, TV switched off mid-window):

| Channel | Result |
| --- | --- |
| DPCD `SINK_COUNT` (0x200) | `0x41` in both states; reports a sink unconditionally |
| DPCD pages 0x0000/0100/0200/0300/2000/2100/2200/3000 (2048 B) | bit-identical |
| DP 1.4a protocol-converter status page (0x3000) | all zeroes; device reports DPCD 1.2, so these registers do not exist |
| Branch info (0x500) | identity only |
| EDID over DDC (`i2c-11`, addr 0x50) | answered from converter cache in both states |
| DDC/CI (addr 0x37) | absent in both states; `ddcutil` reads the EDID but reports "Invalid display"; `getvcp D6` returns `DDCRC_RETRIES`/`EREMOTEIO` |
| HDMI audio ELD | `monitor_present 1` in both states; derived from the connector, so cached too |

The converter terminates the link and answers everything itself. A polling daemon has nothing to poll, so the fix cannot be detection; it has to be redoing the modeset while the TV is awake. (The same behaviour is why `inspect-link.sh` refuses to score a sleeping TV: with the C9 in standby the converter still serves EDID, so DRM reports `connected`, `enabled` and 53 modes.)

### The fix: force a replug

Writing `0` then `1` to the connector's debugfs `trigger_hotplug` makes the compositor drop the output and re-detect it. Both gamescope and kwin handle it. A bare `echo 1` is not enough, measured: the connector never leaves the connected state, so userspace re-probes, sees no change and does nothing.

Under gamescope this is clean: a brief black frame, Steam stays up. Under Plasma it also restarts `plasmashell`, because kwin briefly sees zero outputs.

`bin/display-redetect` wraps this with a lock, a per-trigger debounce and connector auto-detection (it originally wrote to a hardcoded `/sys/kernel/debug/dri/0/DP-1/trigger_hotplug`; fixed the same day).

### Four triggers added (2026-08-04)

| Trigger | Unit | Fires |
| --- | --- | --- |
| Shift+Esc | `steam-machine-display-hotkey.service` | any time |
| Controller connect | udev rule → `steam-machine-display-redetect.service` | DualSense connects, USB or BT, +4 s |
| Boot | `steam-machine-display-redetect-boot.service` | +25 s after `graphical.target` |
| Resume | `steam-machine-display-redetect-resume.service` | +8 s after `suspend.target` |

Each trigger keeps its own debounce stamp (`/run/steam-machine-display-redetect.<tag>.stamp`). Sharing one would let the speculative fire at boot, which achieves nothing if the TV is off, suppress the controller trigger a few seconds later.

The controller rule matched the DualSense's HID_ID with the bus field globbed, since it reports the same ID over USB (bus 0003) and Bluetooth (bus 0005). One connection creates two hid devices a few milliseconds apart; the non-blocking lock and debounce make the second a no-op.

Not covered: pick up the controller before switching the TV on and the re-detect fired into a dark TV. The ordering that avoided the whole problem was TV on first, then wake the machine. Ruled out at the time: waking the TV over the network (it is deliberately off the LAN; LG's webOS phones home), and going back to the native HDMI port (real HPD, but 4K60 only until amdgpu had FRL). That second option is what fixed it two days later.

### Three triggers retired (2026-08-06), one restored (2026-08-08)

On the native HDMI port the TV asserts real HPD and amdgpu re-detects by itself, so the automatic triggers fired into a working link and did nothing except blank the screen for a second. The boot one blanked the TV about 25 s into Game Mode, every boot, which is what prompted the retirement. Controller-connect (and its udev rule) and boot were retired; the hotkey stayed.

`install.sh` actively retires them (`retire_redetect_triggers`): disables each unit, deletes its unit file, and deletes the udev rule, on `--install` and `--boot`. A plain `systemctl disable` would not have held: `/etc/systemd/system/*.service` is on Valve's keep list, so an A/B update restoring the unit file would have brought them back.

Resume was retired with the others and that was wrong. An ordinary hotplug on the native port recovers unaided (switching the TV off and on brings 4K120 straight back), but waking from suspend with the TV already off leaves the connector in a state where turning the TV on afterwards produces no picture at all, and HPD does not rescue it. Found 2026-08-08 after an overnight suspend; the resume unit was restored.

Restoring it exposed a latent bug in `install.sh`: only `REDETECT_UNITS_ENABLED` was passed to `systemctl enable`. Units in `REDETECT_UNITS_TRIGGERED` are pulled in by another target and do nothing without the `.wants` symlink that `systemctl enable` creates, so the restored unit would have been installed and silently inert. Both lists are enabled now.

The unit sources remain in `systemd/`; re-adding the names to `REDETECT_UNITS_TRIGGERED` puts them back if a future display chain swallows HPD again.

## 2026-08-06: superseded by native FRL

4K120 came up over the native HDMI port on `HDMI-A-1` via HDMI 2.1 FRL on a hand-built mainline 7.2-rc6 kernel (`amdgpu.dcfeaturemask=0x402`): 12 bpc uncompressed (DSC off), HDMI VRR at 40-120 Hz, ALLM. The converter came out of the chain. `install.sh --status` had been reading `vrr_range` from a hardcoded `DP-1` and reporting three other things wrongly for the native path; fixed the same day.

Upstream status as recorded in August 2026: FRL merged for Linux 7.2 (Harry Wentland's series, posted 1 May 2026), off by default because VRR-over-FRL did not land with it (DSC-over-FRL did). The out-of-tree work that preceded the merge was tested on DCN 4.0.1, Navi 48, this exact GPU. Valve backported the ALLM / HDMI-VRR half (`allm_mode` and `hdmi_vrr_desktop_mode` exist on the Valve kernel) but not FRL. 7.2 final shipped 17 Aug 2026; the machine now runs `7.2.3-frlprobe`.

## 2026-08-10: second converter (ULT-W11Q), CEC, and the VRR gate

Recorded in full in [4k120-paths.md](4k120-paths.md). The ULT-W11Q is the same CH7218 silicon; it negotiated HBR2 at DSC 12 bpp where the UGREEN did HBR3 at 16 bpp on Valve 6.16 (a driver policy or cable question, not the adapter). CEC works over the converter (`/dev/cec0` via the DP AUX tunnel, CEC 2.0, physical address 2.0.0.0, LG vendor ID `0x00e091`, SteamOS's `cecd` picks it up unaided) and can never work on the native port. The VRR refusal was traced to the five-OUI whitelist with both DPCD preconditions met.

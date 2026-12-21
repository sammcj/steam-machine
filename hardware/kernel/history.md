# Kernel - investigation history

Chronological archive of the investigations behind [README.md](README.md). The README holds the current state and the rules that came out of these; this file holds the reasoning and the evidence. Nothing here is needed to operate the kernel.

## 2026-08-06: 4K120 over native FRL achieved

Measured on `7.2.0-rc6-frlprobe` with `amdgpu.dcfeaturemask=0x402`, RX 9070 XT (Navi 48, `1002:7550`) to an LG C9 over the native HDMI port: 3840x2160 @ 120 Hz, RGB 4:4:4, 12 bpc, DSC off (`CLOCK_EN 0`), single pipe (`ODM Segments 0`), underflow `0h`, at a 1188.00 MHz pixel clock, 1.98x the 600 MHz HDMI 2.0 TMDS ceiling. Raw capture in [`frl-4k120-evidence.txt`](frl-4k120-evidence.txt).

The ODM result differs from the converter path. [hardware/display/](../display/README.md) records that ODM 2:1 combine is mandatory for 4K120 on this machine because ~1.19 GHz is more than one DCN pipe can clock out. That holds for the DP + converter path it was measured on. Over native FRL the HPO block reports `ODM Segments 0` and every HUBP pipe is the full 3840 wide, not the ~1922 that ODM 2:1 produces. The centre-screen seam investigated at length on the converter was suspected of being an ODM stitching artefact; this path does not stitch at all.

HDR: `Colorspace = 9` (`DRM_MODE_COLORIMETRY_BT2020_RGB`) is the exact test gamescope uses in `CDRMConnector::IsHDRActive()`. On the SDR desktop the property reads `0`; it flips to `9` when an HDR title starts, and the composited plane's HUBP surface format changes `8h` to `18h` (32-bit ARGB8888 to a 64-bit half-float surface).

## 2026-08-06: CEC investigation

One of the two reasons for leaving the converter, and the native port does not fix it. The `cec` module is loaded and `drm_display_helper` and `amdgpu` both reference it, but no CEC adapter is registered and there is no `/dev/cec*` node. The `hdmi_cec_state` debugfs entry reports `HDMI-CEC status: 1`, but that is the sink's advertised CEC capability read over DDC, not a Linux CEC adapter.

### Proof, from the module's own symbol table

Every CEC symbol `amdgpu.ko` imports falls into exactly two groups, and neither one creates an adapter:

```console
$ nm -u amdgpu.ko | rg -i cec
                 U cec_fill_conn_info_from_drm
                 U cec_notifier_conn_register
                 U cec_notifier_conn_unregister
                 U cec_notifier_set_phys_addr
                 U drm_dp_cec_attach
                 U drm_dp_cec_irq
                 U drm_dp_cec_register_connector
                 U drm_dp_cec_unregister_connector
                 U drm_dp_cec_unset_edid
```

- `cec_notifier_*` publishes the HDMI physical address parsed out of the EDID so that a separate CEC adapter driver (an SoC IP block, or a chip like `ch7322`) knows which address to claim. It allocates nothing. This is exactly what the [CEC core docs](https://docs.kernel.org/driver-api/media/cec-core.html) describe it for.
- `drm_dp_cec_*` is CEC-Tunnelling-over-AUX (added to amdgpu in 2018): CEC messages ride the DisplayPort AUX channel to a DP to HDMI branch device that implements CEC itself and advertises it in DPCD.

What is absent is the whole adapter-registration API: `cec_allocate_adapter`, `cec_register_adapter`, and Maxime Ripard's newer `drmm_connector_hdmi_cec_adapter_register`. That last one is merged upstream, but its only consumers are vc4 (Raspberry Pi) and the adv7511 bridge, SoC HDMI transmitters with a physically wired CEC line. No amdgpu, i915/xe or nouveau use of it.

`drm_display_helper.ko` does import `cec_allocate_adapter` and `cec_register_adapter`, so the adapter machinery is present and one DPCD capability bit away from running. It is `drm_dp_cec.c` that calls it, gated at `drm_dp_cec_cap()` on `DP_CEC_TUNNELING_CAPABLE` in the branch device's DPCD. There is no HDMI path into it.

### The silicon has no CEC controller either

Checked against AMD's own register headers in the 7.2-rc6 tree:

| Where | CEC content |
| --- | --- |
| `include/asic_reg/dcn/` (DCN 1.0 to 4.1.0) | none - zero macros containing `CEC`, any generation |
| `include/asic_reg/dce/` (DCE 6 to 11.2) | one bit: `DC_PINSTRAPS__DC_PINSTRAPS_BIF_CEC_DIS` |
| `display/dc/` (the layer that touches registers) | none |
| `display/dmub/inc/dmub_cmd.h` | none - no CEC command in the DMUB enum |
| `drivers/gpu/drm/radeon/` | none |

That single DCE bit is a read-only pinstrap reporting whether a board-level CEC function is strapped off, sitting next to `DC_PINSTRAPS_AUDIO` and `DC_PINSTRAPS_CONNECTIVITY`. It is not a controller: no TX or RX buffer, no logical-address register, no status or interrupt register, no clock divider. No `.c` file in the kernel reads it.

So there is no "DCE had CEC and DCN dropped it" story. It was never in the DCE headers either. There is no register block to program and no firmware command to send.

What amdgpu does have is `amdgpu_dm_initialize_hdmi_connector()` (`amdgpu_dm.c:9531` in rc6), called for `DRM_MODE_CONNECTOR_HDMIA`/`HDMIB` only, whose entire job is `cec_notifier_conn_register()` plus `cec_notifier_set_phys_addr()` on hotplug and `phys_addr_invalidate()` on unplug or suspend. It publishes an address for someone else's adapter and transmits nothing. `hdmi_cec_state` in debugfs (`amdgpu_dm_debugfs.c:2937`) prints only whether that notifier pointer is non-NULL, which is why it reads `1` on a machine with no CEC at all.

### What is not established

The physical CEC pin (HDMI pin 13) may or may not be routed to anything on this card or board. No AMD statement, schematic or teardown was found either way, and the SMBus scan found no CEC controller at the `ch7322` (`0x75`) or `tda9950` (`0x34`) addresses. Moot, because with no controller in the ASIC there is nothing to drive a wired pin.

This claim would be falsified by anyone producing `cec-ctl -d /dev/cec0 -S` output from a machine with a confirmed native-HDMI connection and no USB dongle or DP adapter in the chain. No such report exists in the amd-gfx archives, freedesktop GitLab, or the usual forums. Nvidia is on the record with the same answer for their own hardware: an Nvidia employee on their developer forum (Aug 2022) said HDMI-CEC "is not going to be implemented at this moment as it needs hardware changes on the board". The CEC pin is optional in the HDMI spec, and no AIB partner advertises it.

### "But CEC works on my 9070 XT"

Those reports are the DP-AUX tunnel, not the HDMI port. The clearest evidence is [Twsts/steamos-cec-toolkit](https://github.com/Twsts/steamos-cec-toolkit), a SteamOS CEC toolkit whose reference hardware is a Radeon 9070 XT with a UGREEN DisplayPort-to-HDMI CEC adapter, the same class of device this build removed to get FRL. It requires `/dev/cec0` to already exist via that adapter; it does not claim GPU-native CEC. No first-hand report of `/dev/cec0` appearing from a Radeon's own HDMI connector turned up anywhere.

[Phoronix's 2018 write-up](https://www.phoronix.com/news/AMDGPU-Nouveau-CEC-Tunnel) is routinely quoted as "AMD has CEC support now". Its actual sentence is "AMDGPU and Radeon can now handle passing CEC commands when using these DP/USB-C to HDMI adapters". That is the tunnel.

Rule out before believing any report: a USB CEC dongle elsewhere in the machine, an AVR doing the switching, the TV controlling other devices over its own bus, or ARC/eARC being mistaken for CEC. The one question that resolves nearly all of them is "is there anything in a DisplayPort output, or a USB port?".

A real counter-example, and why it does not apply: ChromeOS's `cros-ec-cec` driver exposes working CEC on machines with AMD graphics, but it is the mainboard's embedded controller driving the pin over its own GPIO, independent of the GPU. Same category as a USB dongle, soldered down. It proves the pin can be routed and driven when a vendor chooses to; it is not GPU-native CEC and there is no such EC on this board. The open [Framework Desktop feature request](https://github.com/FrameworkComputer/SoftwareFirmwareIssueTracker/issues/129) for CEC on an AMD Ryzen AI 300 board is the same story from the other side.

### What CEC would buy on this TV

"The display wakes up when the PC boots" is true of monitors and not of this TV. A DP or HDMI monitor follows the signal: hot-plug detect plus auto-source-select, no messages sent, no CEC anywhere (CEC is not in the DisplayPort spec at all). An LG C9 is a consumer-electronics device that expects a CEC `Image View On` to leave standby.

Checked against LG's documentation for the C9 (webOS 4.5), with SIMPLINK off:

| Behaviour | Needs CEC |
| --- | --- |
| Wake from standby when the PC starts driving HDMI | Yes - LG documents only the Power-On Timer and CEC |
| Auto-switch to an input that has become active | Yes - "Auto Device Detection", layered on SIMPLINK |
| Standby when the signal disappears | No - no-signal timeout, independent of SIMPLINK |
| Power the TV off when the PC shuts down | Yes |
| Volume to the TV or AVR, magic remote driving Game Mode | Yes |

Confirmed on this machine: with the PC up and driving HDMI at 4K120, the TV stays in standby until switched on by hand.

### Untested idea: CEC on a spare DP output, keeping HDMI for video

The TV has four HDMI inputs and the card has spare DisplayPort outputs. A DP to HDMI adapter with CEC tunnelling, plugged into an unused TV input, should register `/dev/cec0` and put the machine on the TV's CEC bus while 4K120 FRL keeps running over the native HDMI port on the input the TV is displaying. CEC is a bus, not a per-input channel, so control should work regardless of which input is selected.

The UGREEN 80397 is already in the parts bin: plug it into a spare TV input and check for `/dev/cec0`. Unknowns: whether that model implements CEC tunnelling at all (the toolkit's model is not identified), and whether the TV reacts badly to a second source it is not showing. The toolkit itself was removed on 2026-08-08 (see the root README), so this would mean reinstalling it once an adapter has produced a `/dev/cec0`. CEC over a DP to HDMI converter was later confirmed working on 2026-08-10 (root README).

## 2026-08-06: VRR diagnosis and fix

Stock 7.2-rc6 reads `vrr_range` `Min: 0  Max: 0` with `vrr_capable` `0`. Expected: 7.2 shipped FRL without HDMI VRR, which is why FRL is disabled by default there. Upstream commit `c3778921bf0d` says so in its own message. Not a regression: VRR did not work through the converter either, for a different reason (it did not pass FreeSync through at all; see [hardware/display/](../display/README.md)).

**The exact gate, traced in the 7.2-rc6 source.** `amdgpu_dm_update_freesync_caps()` (`amdgpu_dm.c:13884`) has three branches that can set `freesync_capable = true`: DP/eDP, `sink_signal == SIGNAL_TYPE_HDMI_TYPE_A`, and the PCON whitelist. FRL is a distinct signal type, `SIGNAL_TYPE_HDMI_FRL = (1 << 8)` against `SIGNAL_TYPE_HDMI_TYPE_A = (1 << 2)` in `signal_types.h:40,46`, and link detection sets it (`link_detection.c:855`). It matches none of the three, `drm_connector_set_vrr_capable_property(connector, false)` is called, and userspace is never offered `VRR_ENABLED`.

Everything downstream is already fine. `optc401_set_drr()` and `optc401_set_vtotal_min_max()` contain no signal check at all; `dc->caps.max_v_total` is `(1 << 15) - 1` on Navi 48; the FreeSync SPD packet already reaches HPO generic slot 3 on the FRL encoder; slot 12 is wired for VTEM but nothing populates it. Dynamic vtotal is available on this path; the driver refuses to advertise it.

**A reviewed patch series exists for exactly this.** Fangzhi Zuo (AMD, the FRL author) posted four patches on 30 July 2026, all Reviewed-by Harry Wentland the next day:

| Patch | What it does |
| --- | --- |
| 1/4 `Add 2.1 FreeSync support for AMD VSDB EDID Block` | accepts `SIGNAL_TYPE_HDMI_FRL` when parsing the AMD VSDB, emits the VTEM infopacket for FRL streams |
| 2/4 `drm/edid: parse HDMI 2.1 gaming (ALLM/VRR) capabilities from HF-VSDB` | DRM core - reads HF-VSDB bytes 8/9/10, which mainline drops |
| 3/4 `Add HDMI 2.1 VRR support from HF-VSDB` | falls back to the HDMI Forum VRR range when the AMD VSDB has none |
| 4/4 `Add HDMI ALLM support` | ALLM in the HF-VSIF |

Not merged, and not in `amd-staging-drm-next`. That branch's tip was `d8ab7636160e`, dated 29 July, one day before the series was posted. Its absence there is not evidence of anything.

Two traps when searching for this work: check the branch's tip date before reading an absence as a decision, and grep for AMD's identifiers rather than Valve's. `allm_mode`, `hdmi_vrr_desktop_mode` and `freesync_pcon_allow_all` belong to a different, TMDS/PCON-only implementation, and finding none of them says nothing about the FRL path.

At the time 7.2 was still at rc6 and 7.3 did not exist, so this was a hand-applied in-review series or nothing. Applied 2026-08-06 as patches `0002`-`0005`; [patches/README.md](patches/README.md) has the fetch command, provenance and what had to change to land it on mainline.

**Why patch 3/4 is the one that mattered here.** The C9's EDID has no AMD VSDB at all, no FreeSync block. Every pre-series kernel derived HDMI FreeSync capability solely from that block, so this TV could never report VRR, on FRL or through the converter. Its HDMI Forum VSDB does carry `VRRmin: 40 Hz`, `VRRmax: 120 Hz` and `Supports Auto Low-Latency Mode`, and 3/4 is the fallback that reads them. Patch 1/4 alone would have done nothing on this display. This generalises past this hardware: HDMI 2.1 TVs advertise VRR through the HF-VSDB, not through AMD's vendor block, so for a living-room device attached to a TV rather than a FreeSync monitor, 3/4 is the patch that matters.

**Result.** `vrr_range` reads `Min: 40  Max: 120` and `vrr_capable` on HDMI-A-1 is `1`, at 3840x2160 @ 120 Hz over native FRL. Section 6 of [`frl-4k120-evidence.txt`](frl-4k120-evidence.txt) has the capture.

Confirmation that the timing generator followed, and that it is variable rather than merely enabled. `vmax_sel`/`vmin_sel` read `0` on every earlier kernel; dynamic vtotal was reachable on the FRL path the whole time and never armed. They now read `1`, and the bounds move with what the compositor asks for:

```
OTG:  ... vmax  vmin  vmax_sel  vmin_sel  ...  htot  vtot ...
[0]:  ... 6749  2249         1         1  ...  4399  2249     <- VRR active
[0]:  ... 4499  4499         1         1  ...  4399  2249     <- fixed 60 Hz
```

The registers store total-1, so `vmax 6749` is a vtotal of 6750. At the fixed 1188.00 MHz pixel clock and `htotal` 4400 that is `1188000000 / (4400 x 6750)` = 40.00 Hz, and `vmin 2249` is 2250, 120.00 Hz. The hardware is armed over exactly the 40-120 Hz window the C9's HF-VSDB advertises. The second row is the same driver state clamped to one rate (`VRR_STATE_ACTIVE_FIXED`, both bounds at 4500 = 60.00 Hz), which is what a static desktop settles into. Reading only that row would understate what is going on.

What this does not prove is the sink side: nothing confirms the C9 is tracking the varying rate rather than ignoring it, and `content type 4` for ALLM is a source-side property, not proof the TV switched to game mode. The TV's own Instant Game Response indicator is the check that would close both, and it has not been done. Nothing has been measured with a capture device either; what exists is driver state and OTG registers, not a frame-time trace.

## 2026-08-06 to 2026-08-08: power-off hangs

**Symptom.** `poweroff` ran the full systemd sequence and then the machine sat there: fans and lights on, TV still carrying HDR, short power-button press ignored, only a 4-second hold clearing it. Reboots were unaffected. Eight occurrences over three days.

**Two independent blockers.** Removing the first only revealed the second, and both fixes are needed.

### 1. `mt7921e` binding the onboard MT7902 Wi-Fi

Mainline 7.2 added `14c3:7902` to `mt7921e`'s PCI table (commit `c26319afb5fb`). No Valve kernel carries that ID: 6.16 matched `7920` only, and 6.18.42 adds `7922` and `7961` but still not `7902`. That is why stock powers off cleanly and this kernel did not.

The driver then fails to probe, because MediaTek have never published MT7902 Wi-Fi firmware to linux-firmware; only the Bluetooth blob exists. `WIFI_RAM_CODE_MT7902_1.bin` loads with `-ENOENT` and the driver logs `hardware init failed`, but the device stays bound. And `mt7921_pci_shutdown()` is a bare call to `mt7921_pci_remove()`:

```
napi_disable_locked      <- waits for a NAPI SCHED bit that never clears
mt76_dma_cleanup [mt76]
mt7921_pci_remove [mt7921e]
```

Reproducible outside shutdown entirely: `modprobe -r mt7921e` goes into `D` state and never returns.

**Fix:** `modprobe.d/mt7902-wifi.conf` blacklists it. Nothing is lost. There has never been a `wlan` interface, and Bluetooth is a separate USB device (`0e8d:7902`, `hci0`, `btusb_mt7902`).

### 2. The Gamescope session holding the GPU

With `mt7921e` gone the machine still hung, from the Steam menu and from a plain `systemctl poweroff` alike. `chvt` to a text VT beforehand fixed it: 3/3 clean power-offs with, 2/2 hangs without. Not timing: the deciding run had `initcall_debug` off and printk at its stock `1 4 1 4`.

`gamescope` holds `/dev/dri/card0` as DRM master on `VTNr=1`. Switching away revokes that master and forces a modeset back to fbcon; shut down without doing so and something in the GPU teardown never completes.

**Fix:** `systemd/steam-machine-shutdown-vt.service` runs `chvt 4` at the start of shutdown, via `Conflicts=shutdown.target` plus `Before=shutdown.target`, so its `ExecStop` fires while the session is still up. VC4 rather than VC2 because `fbcon=vc:4-6` renders only VCs 4-6.

This one is a workaround. The underlying bug is presumably in amdgpu's shutdown path on 7.2 and has not been identified. Still present on 7.2 final, and 7.2.1 through 7.2.3 cannot have fixed it: none of them touches `drivers/gpu/drm/amd`. The text console visible during shutdown is this unit working.

### How it was found: `initcall_debug`

`device_shutdown()` prints each device's name before calling its handler, but only under `initcall_debug`, which is mode `0644`, so it needs no rebuild and no reboot:

```bash
echo Y > /sys/module/kernel/parameters/initcall_debug
```

The last name on screen is the culprit. Seven rounds of unloading one component at a time had established nothing, because elimination can only say what the cause is not.

Reading the console at all took two SteamOS-specific fixes:

- `steamenv_boot` force-appends `loglevel=3 splash quiet` and strips `plymouth.enable=0`, so editing the GRUB command line does nothing. It has to be undone at runtime.
- `fbcon=vc:4-6` means only VCs 4-6 render, so VC1 shows nothing even with plymouth gone. Hence `chvt 4`.

`bin/poweroff-test.sh` does all of that plus `initcall_debug`, and writes a marker to `/home/deck/.poweroff-test` before each attempt so a forced power-cycle does not lose which test it was. `--no-gpu` needs `--no-lact` first, because `lactd.service` holds both DRM render nodes for the whole uptime and `systemctl isolate multi-user.target` does not clear it.

### Still open: blank screen on the boot after a forced power-off

Three times, the boot following a 4-second power-button hold stopped at a blank screen after the firmware logo, before the GRUB menu, needing another power cycle. It always cleared on the next one. With power-off working there should be no more forced power-offs; if it recurs, it is independent of the S5 hang.

## 2026-08-08: config audit and hid-steam

The kernel config was audited against Valve's on 2026-08-08; the result is in [kernel-config.md](kernel-config.md).

The 2026 Steam Controller puck fell through to `hid-generic` because mainline carries none of Valve's `1302`/`1303`/`1304`/`1305` IDs. Valve's `hid-steam.c` from `6.18.42-valve2` compiles unmodified against 7.2 and is carried as patches `0007`-`0008` since 2026-08-08 (closed 2026-08-10). See [patches/README.md](patches/README.md) and [hardware/controller/](../controller/README.md).

## Upstream report (steamos issue 2698)

[ValveSoftware/SteamOS#2698](https://github.com/ValveSoftware/SteamOS/issues/2698), "SteamOS doesn't support 4k 120hz via HDMI (AMD Radeon RX 9070 XT)". A follow-up comment was drafted (2026-08-06) turning it from a feature request into a scoped backport request. The draft is no longer kept in this repo; its content is recorded here and in the README.

Setup reported for reproduction:

- SteamOS 3.8.24 (`BUILD_ID=20260716.2`), stock kernel `linux-neptune-616-drm-exec` 6.16.12
- Navi 48 `1002:7550` (RX 9070 XT), Ryzen 7 9800X3D, Gigabyte B850M
- LG C9 (HDMI 2.1, 4K120, 40-120 VRR, HDR10)
- Kernel: mainline `v7.2-rc6` plus `-DAMD_PRIVATE_COLOR` in `drivers/gpu/drm/amd/display/amdgpu_dm/Makefile`, the upstream equivalent of `CONFIG_DRM_AMD_COLOR_STEAMDECK`

The argument made:

- The `amdgpu.ko` symbol-table comparison (6.16.12, 6.18.33, 6.18.38 byte-identical FRL symbol sets, none with `dcn401_hpo_frl_stream_encoder`, `link_hdmi_frl` or `link_hwss_hpo_frl`) shows the code is absent, not disabled.
- The seven merged 7.2 SHAs to cherry-pick are listed in the README under Upstream. The 14-patch series plus the ~9 register-header commits split out of it before merge are also needed; a `git am` of the mailing-list v3 mbox will not compile without those.
- `c3778921bf0d` leaves FRL off by default behind `DC_FRL_MASK` (bit 10), so carrying the code changes nothing for existing users or Decks unless they set the mask. It costs Valve nothing to ship.
- Taken together, the FRL series and the four VRR/ALLM patches remove the reason for the default-off mask: on this hardware the pair gives 4K120, 40-120 VRR and ALLM. If a neptune backport included both, the reason to keep the mask off largely goes away.
- `GRUB_TIMEOUT` in `/etc/default/grub*` has no effect on SteamOS (the steamenv header hardcodes `timeout=0`); `/efi/EFI/steamos/custom.cfg` sourced by `41_custom` is the override that works. Relevant to anyone testing an alternate kernel.
- `dcfeaturemask` spelling and `0x402` (not `0x400`) as doc-note candidates.
- CEC is unrelated to FRL and does not work on any kernel.

Notes for whoever does the backport, beyond what [patches/README.md](patches/README.md) records:

- Patch 2/4 is a DRM core change (`drm_edid.c`, `drm_connector.h`). Harry Wentland noted it needs dri-devel as well as amd-gfx.
- Patch 4/4 has an outstanding review comment (read the ALLM bit from `aconn->base.display_info.hdmi.allm` instead of adding a field to `dc_edid_caps`). Applied as posted here; a v2 would be better.
- `drm/amd/display: restore FRL cap on non-destructive HDMI link verify` (patch `0006` here) should be taken at the same time, or an FRL link can drop back to TMDS across a hotplug.
- The series carries `drm_dbg_driver()` lines (`VRR: enter ...`, `VRR: HF-VSDB fallback ...`, `ALLM: set mode ...`) that show the whole decision path under `drm.debug=0x2`.

## 2026-08-21: rebase onto 7.2.0

7.2 final landed 17 August 2026 and this build was rebased onto it on 21 August (`7.2.0-frlprobe`). No measurement changed. `--cache` was not re-run afterwards, which set up the 2026-08-28 outage.

## 2026-08-28: the cache drift outage

`~/.cache/frl-kernel/kernel.tar.zst` is the only copy of this kernel that survives an A/B update, so whatever is in it is what the machine will be running after the next update, not what is running now. Two ways that drifted apart, both hit on 2026-08-28 when a SteamOS update landed.

**1. A newer build that was never cached.** The 21 August rebase onto 7.2 final was built and installed, but `--cache` was never re-run. The update wiped the slot, the self-heal restored the 8 August 7.2-rc6 tarball, and the machine came back on a kernel three weeks older than the one it went down with. `--status`'s freshness check could not see it: it compared mtimes inside `/usr/lib/modules/$cached_kver`, and a differently-versioned installed kernel lives in a different directory entirely.

**2. A cached pair that was never a pair.** `build_cache()` took the image from `$BUILD_TREE/arch/x86/boot/bzImage` while taking the modules from `/usr/lib/modules`. The 8 August pstore rebuild left the build tree ahead of what was installed, so the tarball held an 8 August bzImage next to 6 August modules. `CONFIG_LOCALVERSION` is unchanged across rebuilds, so both report `7.2.0-rc6-frlprobe`, `modprobe` raises nothing, and the mismatch only shows as a hang at the boot splash with no journal at all, the same failure `do_install()` already warns about for the vmlinuz/modules pair, arriving by a different route.

Fixed 2026-08-28: `--cache` reads the version out of the bzImage header with `file`, packs the installed image with the installed modules, and warns when the build tree has moved ahead of what is installed. The rule that follows: after any rebuild, install it, boot it, then cache it, in that order. A cache entry that has never booted is not a backup, it is an untested kernel scheduled to deploy itself unattended.

**3. The self-heal raced a sibling for the read-only state.** All thirteen `install.sh --boot` units are wanted by `multi-user.target`, so systemd starts them in the same second, and several of them unlock the rootfs, write to `/usr`, and relock on the way out. `steamos-readonly` is one piece of global state with no ownership:

```
17:51:28  kernel   `steamos-readonly status` -> disabled (a sibling had already unlocked),
                   so it unlocked nothing itself and began extracting.
17:51:28  sibling  finished, ran `steamos-readonly enable`.
17:51:28  kernel   tar: usr/lib/modules/...: Cannot mkdir: Read-only file system
```

The restore died mid-`tar` with a `vmlinuz` in place and no modules, no initramfs, and `custom.cfg` never reached. `unlock_rootfs`/`relock_rootfs` now come from [`lib/rootfs.sh`](../../lib/rootfs.sh), which holds one exclusive `flock` on `/run/steam-machine-rootfs.lock` from before the status check until after the relock, so whoever holds it owns the read-only state for the whole of its critical section. A failed extraction also cleans up after itself now, rather than leaving a half-install for GRUB to try.

**4. The stale-UUID boot entry.** The update landed the machine on the other A/B slot. `custom.cfg` survived with the previous slot's rootfs UUID, and the `set fallback` id is built from that same UUID. So `search` found no device, the entry could not load its kernel, the fallback entry did not exist either, and GRUB stopped at "Failed to boot both default and fallback entries. Press any key to continue", the exact outage `set fallback` existed to prevent. The `set default` line in `custom.cfg` is now guarded by a `search` plus `-s` probes of the kernel and initramfs (see the README's boot-safety design).

**Recovery.** After two failed boots SteamOS fell back to the other A/B slot, which still held the 6 August kernel and the pre-update image, and booted it. That is why the machine stayed usable. `findmnt -no SOURCE /` tells you which slot you are on; the GRUB menu label does not.

## 2026-08-29: rebase onto 7.2.2

Stable point releases are not in Linus's tree: `git fetch torvalds tag v7.2.2` fails with `couldn't find remote ref`. The stable remote was added (see the README's rebase procedure). The fetch is incremental on top of the mainline clone (7.2.2 is two commits past `v7.2`), seconds rather than another 3.7 GB.

Changelogs read first: 7.2.1 is 83 fixes (Bluetooth core, HID, NFC, io_uring, futex, filesystems); 7.2.2 is a single one, `inet: frags: strip GSO state from fragments before reassembly`, an unprivileged local panic in `skb_segment()`. Grepping both for `amdgpu`, `drm/amd`, `hid-steam` and `mt76` returned nothing, so none of the eight patches could have been upstreamed or conflicted, and none were. Nothing display-, GPU- or shutdown-related in either, so a stable bump was never going to fix the power-off hang.

All eight patches applied with no fuzz and no conflicts. `.pre-722` artefact backup taken. `--cache` was again not re-run afterwards.

## 2026-09-02: rebase onto 7.2.3

Done with `git rebase --onto v7.2.3 v7.2.2` off the `frl-722` branch onto `frl-723`. `git log --oneline v7.2.2..v7.2.3 -- drivers/gpu/drm/amd drivers/gpu/drm/drm_edid.c drivers/hid` was empty (72 commits in the range, none in those paths) and all eight patches rebased clean. About 40 minutes end to end, most of it the ~25 minute compile. Running build is `7.2.3-frlprobe #12`.

## 2026-09-06: SteamOS update restores 7.2.0; caching automated

The 7.2.2 build was installed and booted on 29 August and `--cache` was never run. Nothing was wrong for nine days. Then the 6 September SteamOS update wiped the slot, the self-heal restored the tarball it had, 7.2.0 from 21 August, and the machine came back two point releases behind, with the FRL boot entry gone for one boot on top. The failure has no symptom until an OS update, by which time the reason is a fortnight in the past.

The 2026-08-28 fix stopped the cache from holding an incoherent kernel, but did nothing about the more ordinary failure of never running `--cache`. So the rule is now enforced by the machine: `steam-machine-kernel-confirm.timer` fires 10 minutes after every boot and runs `install.sh --confirm`, which caches the installed kernel only if this boot is running that exact build (release string plus link counter, since `CONFIG_LOCALVERSION` is fixed), a graphical session is live, and the out-of-tree modules are built against it. The README's Persistence section has the checks.

Finding the `*.timer` gap: Valve's default `atomic-update-keep.conf` covers `/etc/systemd/system/*.service`, `*.socket` and `*.mount` but not `*.timer`, while `*.wants/**` is covered. An OS update would delete the timer while preserving the symlink that makes it look enabled, and the automatic caching would stop silently. Both the unit and the symlink are listed in `atomic-update.conf.d/steam-machine-kernel.conf`.

## 2026-10-17: rebase onto 7.2.11, ahead of a SteamOS update

Built before applying a SteamOS update that had been pending for a while, so the reinstall afterwards is one `--install-build`. Latest tags were `v7.2.11` and `v7.3-rc7`; 7.3-rc7 was only worth taking if it carried the patches, and it carried `0007`/`0008` (upstream's own 2026 Steam Controller driver, `0a80b4e8ec6a`) but none of `0001`-`0006`. The AMD HDMI 2.1 series (v3) and the FRL-cap fix are in `amd-staging-drm-next`, so 7.4 at the earliest. 7.2.11 it was.

`git rebase --onto v7.2.11 v7.2.3` off `frl-723` onto `frl-7211`: `0001`-`0007` clean, `0008` conflicted. 7.2.y had backported nine upstream `hid-steam` cleanups, so Valve's verbatim 6.18 file would have reverted all of them. Replaced with upstream's `v7.3-rc7` `hid-steam.c`, which needs only `0007`'s IDs (`kzalloc_obj()` is already in 7.2.11). The repo series was then `git am`'d into a fresh worktree and diffs clean against `frl-7211`.

Also noted: SteamOS 3.9 Preview (29 Aug) moves Valve's kernel to 7.2 with reported preliminary FRL. Stable remains 3.8.x on 6.16.

## 2026-12-22: stock SteamOS 3.10.3 matches it, custom kernel retired

Stock `7.3.9-valve1` (`fffd8382c37b`) lit 4K120 on its own. Checked against the August baseline: the same mode, depth, colour format and single uncompressed pipe. VRR was toggled through gamescope for five seconds at a time: the OTG vtotal range opened to 2250-6750 (120 to 40 Hz) with no underflow, and `ALLM_Mode=1` was logged as it engaged. All of that held after the TV was off for several minutes, which was the condition set on 2026-12-04 for retiring this kernel. It remains source-side evidence only.

The source for that exact tag was compared with v7.4. Valve has the hotplug fix (`482b6542a862`) and the VTEM slot fix (`123e9515f7e0`, folded into their squash). Of the upstream HDMI commits it lacks, the only one touching this setup is a link training timeout of 220 ms instead of 200 ms.

Two traps in retiring it. `--uninstall` used to delete the `mt7921e` blacklist on the grounds that Valve kernels never bind the MT7902, which stopped being true with 7.3. And `--boot` would have redeployed the kernel from the retained cache, hence the `retired` marker. Tested by deleting both fixes and running the unit: both came back, the kernel did not.

# DIY Steam Machine

Scripts, systemd units and notes for a desktop-hardware Steam Machine running SteamOS. Every subsystem installs itself, self-heals after a SteamOS A/B update, and records the traps it hit.

- [After a SteamOS update](#after-a-steamos-update)
- [Subsystems](#subsystems)
- [Status](#status)
  - [Working](#working)
  - [Not working](#not-working)
- [TODO](#todo)
- [Hardware](#hardware)
- [Platform notes](#platform-notes)
  - [SteamOS persistence](#steamos-persistence)
  - [Config drop-in ordering](#config-drop-in-ordering)
  - [systemd units must not hang boot](#systemd-units-must-not-hang-boot)
  - [SMT is off in the BIOS](#smt-is-off-in-the-bios)
- [Shared libraries](#shared-libraries)
- [Doc conventions](#doc-conventions)

## After a SteamOS update

```bash
sudo ./install.sh            # restore everything a SteamOS update removed
sudo ./install.sh --status   # report every subsystem, change nothing
./install.sh --list          # which subsystems support which modes
```

Most subsystems install a systemd unit that runs their own `install.sh --boot` at each boot, so an A/B update repairs itself. The ones that live entirely in `/home` have no `--boot` and need nothing. The top-level script does the same thing now, in one place, with the output in front of you.

It runs `hardware/kernel` first because that restores `/usr/lib/modules` for the FRL kernel, and the out-of-tree modules (`it87`, `btusb_mt7902`) need a module tree that already exists. A failing subsystem does not stop the others; the script exits non-zero if any failed.

The first boot after an update lands on the stock Valve kernel: the update replaces the EFI partition wholesale, taking `custom.cfg` with it. That is deliberate. Run the command above, reboot, and you are back on the FRL kernel.

## Subsystems

Each directory has a README with usage, what is installed, how it persists, and traps (controller is notes only, sleep is a post-mortem). Where the investigation was long, it sits beside the README in `history.md`.

| hardware/                                | Status                           | What                                                                    |
| ---------------------------------------- | -------------------------------- | ----------------------------------------------------------------------- |
| [audio](hardware/audio/)                 | working                          | USB headset dropouts: PipeWire suspend and USB link-speed rules         |
| [bluetooth](hardware/bluetooth/)         | working                          | Onboard MT7902 Bluetooth via out-of-tree `btusb_mt7902`                 |
| [controller](hardware/controller/)       | working                          | 2026 Steam Controller on mainline via `hid-steam` backport              |
| [coolercontrol](hardware/coolercontrol/) | working, off by default          | Temp, fan and power dashboard on port 11987                             |
| [display](hardware/display/)             | superseded, kept as fallback     | DP-to-HDMI converter 4K120 path, plus the "no signal" redetect fix      |
| [gpu](hardware/gpu/)                     | working                          | LACT overdrive kept alive across updates                                |
| [kernel](hardware/kernel/)               | working                          | Mainline 7.2.3 with HDMI 2.1 FRL: native 4K120, VRR, default boot entry |
| [network](hardware/network/)             | working                          | Wake-on-LAN on the onboard r8169                                        |
| [rgb](hardware/rgb/)                     | working, GPU strip pending cable | Motherboard and DIMM RGB blanked via OpenRGB                            |
| [sensors](hardware/sensors/)             | working                          | `it87`, `drivetemp`, SMBus unblocked, DIMM temps                        |
| [sleep](hardware/sleep/)                 | removed                          | Post-mortem of the SSH keepawake inhibitor                              |
| [storage](hardware/storage/)             | working                          | BTRFS RAID1 game library on the two MX500s                              |
| [usb](hardware/usb/)                     | working                          | USB topology and the runtime-PM outage fix                              |

| system/                                  | Status                         | What                                               |
| ---------------------------------------- | ------------------------------ | -------------------------------------------------- |
| [btop](system/btop/)                     | working                        | btop GPU box                                       |
| [firewall](system/firewall/)             | working                        | Inbound IPv6 firewall                              |
| [htop](system/htop/)                     | working                        | htop layout for `deck` and `root`                  |
| [input-remapper](system/input-remapper/) | working, untested in Game Mode | input-remapper 2.2.1 in `/opt`                     |
| [journal](system/journal/)               | working                        | A week of journald retention instead of two days   |
| [portproton](system/portproton/)         | working                        | PortProton default wine tracks newest GE-Proton    |
| [power](system/power/)                   | working                        | Idle power tunables and the powertop triage record |
| [rustdesk](system/rustdesk/)             | working                        | LAN-only unattended remote desktop                 |
| [shell](system/shell/)                   | working                        | Aliases and env sourced from the repo              |
| [ssh](system/ssh/)                       | working                        | sshd policy pinned, keepalives on                  |
| [sudo](system/sudo/)                     | working                        | sudo password caching without a tty                |
| [tmux](system/tmux/)                     | working                        | tmux server that survives SSH disconnect           |

## Status

### Working

- **Native 4K120 over HDMI** (2026-08-06): 3840x2160 @ 120 Hz, RGB 4:4:4, 12 bpc, HDR10, VRR 40-120 Hz, on mainline 7.2.3 with HDMI 2.1 FRL. Default boot entry, survives updates. [hardware/kernel](hardware/kernel/)
- **4K120 via DP converter**: superseded fallback, still works. VRR and CEC status in [4k120-paths.md](hardware/display/4k120-paths.md). [hardware/display](hardware/display/)
- **"No signal" when the TV is switched on after the machine**: a modeset or resume while the TV is off leaves the port unable to recover on its own. Fixed by a forced replug on Shift+Esc and on resume. [hardware/display](hardware/display/)
- **Onboard Bluetooth**: `hci0`, BlueZ default controller, survives updates. The USB dongle stays in as fallback. [hardware/bluetooth](hardware/bluetooth/)
- **Hardware sensors**: fan RPM, Vcore, VRM temp, SATA temps, DDR5 DIMM temps, all labels verified by correlation. [hardware/sensors](hardware/sensors/)
- **Secondary game library**: BTRFS RAID1 at `/home/deck/SATA`. One manual step left: register it as a Steam library with Steam closed. [hardware/storage](hardware/storage/)
- **CoolerControl**: LAN-reachable read/write daemon, so off by default; `coolercontrol on|off`. [hardware/coolercontrol](hardware/coolercontrol/)
- **GPU overdrive (LACT) persistent**: its modprobe conf was being deleted by every update. [hardware/gpu](hardware/gpu/)
- **RGB off and staying off**: board and DIMMs blanked via OpenRGB Static. [hardware/rgb](hardware/rgb/)
- **2026 Steam Controller** on mainline: `hid-steam` is not upstream; two patches carry it. [hardware/controller](hardware/controller/)
- **USB outage fixed**: one bad port was taking a whole controller down. Topology reworked, first boot logged zero USB errors. [hardware/usb](hardware/usb/)
- **Headset dropouts**: PipeWire suspend timer and USB link-speed rules. [hardware/audio](hardware/audio/)
- **Wake-on-LAN** from suspend and from power-off. [hardware/network](hardware/network/)
- **Power-off hangs fixed** (2026-08-08): `mt7921e` blacklist plus a shutdown-time VT switch. [hardware/kernel](hardware/kernel/)
- **sshd policy pinned, keepalives on**: the config was tracked nowhere and would have reverted to stock silently. [system/ssh](system/ssh/)
- **tmux survives SSH disconnect**: logind was killing the session cgroup. [system/tmux](system/tmux/)
- **Idle power**: the CPU is not pinned at 4 GHz, `scaling_cur_freq` only ticks in C0. Three tunables survived powertop triage. [system/power](system/power/)
- **Journal retention** a week instead of two days. [system/journal](system/journal/)
- **sudo password caching** without a tty. [system/sudo](system/sudo/)
- **input-remapper** in `/opt`, self-healed. Not tested in Game Mode. [system/input-remapper](system/input-remapper/)
- **Shell setup** sourced from the repo. [system/shell](system/shell/)
- TRIM and `noatime` enabled.

### Not working

- **Controller wake from sleep (H)**: a Bluetooth DualSense does not wake the machine. An upstream report says the 2026 Steam Controller puck also fails ([bazzite#4873](https://github.com/ublue-os/bazzite/issues/4873)), not tested here.
- **HDMI CEC on the native port (M)**: never. The silicon has no CEC controller, so there is no `/dev/cec*` to attach to. CEC does work through the DP converter. [hardware/kernel](hardware/kernel/)
- **RGB: XFX GPU shroud strip (L)**: the card has no RGB controller; the strip is a dumb ARGB slave. Fix is plugging the supplied sync cable into a board header. Cable not yet connected. [hardware/rgb](hardware/rgb/)
- **VRR through the DP converter (L)**: blocked only by a hardcoded OUI whitelist in `amdgpu`. Only matters if the converter comes back. [4k120-paths.md](hardware/display/4k120-paths.md)
- **Onboard WiFi (L)**: MediaTek have never published MT7902 Wi-Fi firmware; `mt7921e` is blacklisted because its remove path hangs power-off. 2.5G wired works. [hardware/bluetooth](hardware/bluetooth/)

## TODO

Priorities: (H)igh, (M)edium, (L)ow.

- DualSense adaptive triggers: not sure if they work or how to configure them (M)
  - https://github.com/egormanga/SAxense
  - https://hardwaretester.com/gamepad
  - https://github.com/awalol/DS5Dongle and https://ds5-dev.awalol.eu.org/
- Cloud saves for non-Steam games (L)
- Extract saves from a few PS5 games (Blue Prince for example) and copy them to SteamOS (L)
- Video streaming clients: Plex, Jellyfin, ABC iView, SBS On Demand, Netflix (L)

## Hardware

Initial purchase (2026-08-01)

| Product                                                    | SKU / Part          | Cost (AUD) (inc GST) |
| ---------------------------------------------------------- | ------------------- | -------------------: |
| AMD Ryzen 7 9800X3D Desktop Processor                      | 100-100001084WOF    |              $648.00 |
| Biwin Black Opal NV7400 2TB M.2 2280 NVMe 2.0 PCIe 4.0 SSD | BNV740002TB-RGX     |              $399.00 |
| Corsair SF Series SF850 850W Power Supply                  | CP-9020256-AU       |              $269.00 |
| Corsair NAUTILUS 360 RS Black 360mm Liquid CPU Cooler      | CW-9060089-WW       |              $129.00 |
| Gigabyte B850M FORCE WIFI6E V2 Motherboard                 | B850M FORCE WF6E V2 |              $179.00 |
| Kingston FURY RGB Black 32GB (2x16GB) 6000MHz DDR5         | KF560C36BBE2AK2-32  |              $699.00 |
| Lian Li DAN-A3 Beech Wood Edition Micro ATX Case           | PC-A3W-WD           |              $129.00 |
| Ugreen 3M 8K UHD HDMI 2.1 Male to Male Cable               | 80404               |               $24.00 |
| XFX Mercury Radeon RX 9070 XT OC Gaming Edition, 16GB      | RX-97TRGBBB9        |            $1,099.00 |
| Card Surcharge                                             |                     |               $35.75 |
| **Grand total**                                            |                     |        **$3,610.75** |

Other parts

| Product                                    | SKU / Part | Cost (AUD) (inc GST) |
| ------------------------------------------ | ---------- | -------------------: |
| Playstation 5 DualSense (already had)      |            |                $0.00 |
| Steam Controller (2026) + wireless puck    |            |              $270.00 |
| Turtle Beach Headset (already had)         |            |                $0.00 |
| TV - LG OLED C9 75" 4K 120Hz (already had) |            |                $0.00 |
| Crucial 2TB SATA SSDs x2                   |            |                $0.00 |
| DisplayPort 8K 240Hz to HDMI 2.1 Cable     | 80397      |               $24.00 |

Links:

- https://www.scorptec.com.au/product/graphics-cards/amd/116057-rx-97trgbbb9
- https://www.scorptec.com.au/product/cases/micro-atx/112747-pc-a3x-wd
- https://www.scorptec.com.au/product/memory/ddr5-desktop-memory/113814-kf560c36bbe2ak2-32
- https://www.scorptec.com.au/product/motherboards/amd-socket-am5/123608-b850m-force-wf6e-v2
- https://www.scorptec.com.au/product/cooling/cpu-coolers/114722-cw-9060089-ww
- https://www.scorptec.com.au/product/power-supplies/rackmount-slim/110637-cp-9020256-au
- https://www.scorptec.com.au/product/hard-drives-and-ssds/solid-state-drives--ssd/126628-bnv740002tb-rgx
- https://www.scorptec.com.au/product/cpu/amd-socket-am5/114321-100-100001084wof

## Platform notes

Measured on this machine unless a line says otherwise. Subsystem-specific platform facts live with their subsystem: SMBus and I2C in [hardware/sensors/smbus-reference.md](hardware/sensors/smbus-reference.md), HDMI 2.1 FRL and `dcfeaturemask` in [hardware/kernel](hardware/kernel/), the MT7902 wireless chip in [hardware/bluetooth](hardware/bluetooth/).

### SteamOS persistence

SteamOS 3.x boots a read-only btrfs root (`findmnt -no SOURCE,FSTYPE /`) from an A/B pair. An update writes a whole new image to the inactive slot and boots into it, so anything in `/usr` is gone after the next update, including anything `pacman -S` installed after `steamos-readonly disable`. The active slot changes with every update, so never hardcode the partition. `steamos-readonly status` reports enabled again after an update even if it was disabled beforehand, which is why every installer here unlocks and relocks around its own writes.

What survives:

- `/home` and `/opt` are separate mounts and always survive.
- `/etc` is an overlayfs with its upper layer in `/var/lib/overlays/etc/upper`. It survives reboots and is writable even when `steamos-readonly` is enabled. Since SteamOS 3.6 only an allowlisted subset carries into a new OS version.
- The default keep list is `/usr/lib/rauc/atomic-update-keep.conf`. Read it before assuming anything in `/etc` persists. It covers `/etc/systemd/system/*.service`, `*.socket`, `*.mount`, `*.wants/**`, `*.requires/**`, NetworkManager connections, sddm.conf.d, ssh host keys, passwd/group/shadow and `/etc/atomic-update.conf.d/*.conf` itself.
- Not on the keep list: `/etc/modprobe.d`, `/etc/modules-load.d`, `/etc/default/grub*`, `/etc/sudoers.d`, `/etc/ssh/sshd_config.d`, and `*.timer` units. Anything dropped there needs its own keep entry or it vanishes on the next update, silently.
- `/etc/atomic-update.conf.d/` is the supported way to add paths to the allowlist. It has to name the `systemctl enable` symlinks too, not just the unit files. Read `example-additional-keep-list.conf` on the machine for the syntax; it is not documented publicly.
- Allowlist the specific file, never the directory: an allowlisted path shadows all future upstream versions of it forever. The one exception is a directory nothing upstream ships into and no package owns (`/etc/coolercontrol/*`).
- Third-party tools that write to `/etc` are bitten too. LACT's "enable overclocking" writes `/etc/modprobe.d/99-amdgpu-overdrive.conf` and the 1 Aug 2026 update ate it with no symptom beyond LACT offering to enable it again. Assume any tool that offers to write a `/etc` file needs checking against the keep list.
- `/var/lib/steamos-atomupd/etc_backup/*.tar.xz` is how to prove it after the fact. SteamOS snapshots `/etc` immediately before discarding it, so `tar tf` on the newest tarball lists exactly what the last update took.

Rules that follow:

- Anything installed with pacman needs an idempotent install script re-run after every update. Prefer solutions with no package dependencies. Python 3 is in the base image; `i2c-tools` is not.
- Don't edit `/etc/default/grub-steamos` to add kernel parameters: it is a Valve-shipped file in the overlay's lower layer, so editing it shadows their future tuning. `grub-mkconfig` sources `/etc/default/grub.d/*.cfg` first (line 163 of the script), which is the clean place for additions. If the setting is a module parameter, use `/etc/modprobe.d` instead and skip `grub.cfg` regeneration.
- `/usr/lib/systemd/system-sleep/` is unusable (read-only rootfs). For resume hooks use a unit in `/etc/systemd/system` with `After=sleep.target` and `WantedBy=sleep.target`. `sleep.target` covers suspend, hibernate, hybrid-sleep and suspend-then-hibernate; `suspend.target` only plain suspend.
- Each `install.sh --boot` runs as its own oneshot unit and several unlock the rootfs. `steamos-readonly` is global state with no ownership, so all of them go through the flock in [lib/rootfs.sh](lib/rootfs.sh). See [Shared libraries](#shared-libraries).

### Config drop-in ordering

systemd and sudo both sort drop-ins lexically across every directory and the last one wins. A conventional `99-` prefix loses to Valve's `system-max-use.conf` because `9` sorts before `s`, so this repo's journald drop-in is `zz-`. For sudoers no numeric prefix can beat the stock `wheel` file at all; `zz-` is the only choice. Any `--status` for a drop-in reads the merged config back and names the winning file rather than checking that our own exists. See [system/journal](system/journal/) and [system/sudo](system/sudo/).

### systemd units must not hang boot

Learnt by making the machine unbootable on 2026-09-06 ([hardware/usb](hardware/usb/)). The symptom of either mistake is a black screen with nothing useful on the console, and the TV is this machine's only display.

- Never call blocking `systemctl start` or `restart` from inside a unit's own `ExecStart`. systemd will not dispatch the new job while the calling unit's job is still running, so the call waits forever. Use `--no-block`, keyed on `INVOCATION_ID` so interactive runs keep their exit status. A unit that is `WantedBy=` a target is started by systemd anyway.
- Do not order anything `Before=systemd-user-sessions.service` unless a login genuinely depends on it. `graphical.target` depends on it, so blocking it means no session.
- Set `TimeoutStartSec=` on every boot unit. Failing is fine, hanging is not.

### SMT is off in the BIOS

Measured 2026-08-08 during a kernel build. Trust no CPU benchmark from this machine until it is fixed: it is measuring 8 threads, not 16.

```
Model name:          AMD Ryzen 7 9800X3D 8-Core Processor
Thread(s) per core:  1                 <- 2 expected
CPU(s):              8                 <- 16 expected
smt/control          notsupported      <- firmware, not a kernel setting
thread_siblings_list 0                 <- core 0 has no sibling
```

`notsupported` means the kernel never enumerated a second thread per core, and `/proc/cmdline` carries no `nosmt` or `maxcpus`, so this is firmware. A kernel `make modules` is entirely `cc1`, branchy and cache-missy, so expect 25-40% back with SMT on. Games are near-neutral.

## Shared libraries

Every `install.sh` sources two files from [lib/](lib/). Both are sourced, never executed.

- [lib/elevate.sh](lib/elevate.sh) provides `elevate` and `need_root`. It picks the prompt method at runtime: plain `sudo` when there is a TTY (including SSH, where an askpass helper cannot draw), `sudo -A` with ksshaskpass when there is not (Game Mode, a systemd unit). Elevation is best effort; read-only reporting scripts carry on degraded, installers die.
- [lib/rootfs.sh](lib/rootfs.sh) provides `unlock_rootfs` and `relock_rootfs` behind a repo-wide flock. On the 2026-08-28 update a sibling unit relocked the rootfs mid-extraction of the kernel cache, leaving a vmlinuz with no modules and an unbootable GRUB prompt. The header comment carries the timeline.

## Doc conventions

- Each subsystem README: one-line status, a usage block, then What it does, Usage, What is installed, Persistence, Traps, History. hardware/rgb is the model.
- Investigation narrative goes in `history.md` beside the README, chronological, dated. The README keeps the conclusions and the traps.
- Platform facts live in one place and are linked from everywhere else. This file holds only what no single subsystem owns.
- CHANGELOG.md gets one terse bullet per change under the day's heading.
- All changes intended to be permanent must survive a reboot and a SteamOS update.

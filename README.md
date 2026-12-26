# DIY Steam Machine

Scripts, systemd units and notes for a desktop-hardware Steam Machine running SteamOS. Every subsystem installs itself, self-heals after a SteamOS A/B update, and records the traps it hit.

- [Custom kernel: no longer required](#custom-kernel-no-longer-required)
- [After a SteamOS update](#after-a-steamos-update)
- [Subsystems](#subsystems)
- [Status](#status)
  - [Working](#working)
  - [Not working](#not-working)
- [TODO](#todo)
- [Hardware](#hardware)
- [Platform notes](#platform-notes)
- [Shared libraries](#shared-libraries)
- [Doc conventions](#doc-conventions)

## Custom kernel: no longer required

**SteamOS 3.10 and later do 4K 120 Hz, HDR and VRR over the GPU's native HDMI port with the stock Valve kernel.** Tested on 3.10.3 with an RX 9070 XT and an LG C9 on 2026-12-22. This repo used to build its own kernel for that; it is retired and you do not need it.

Everything learnt from building it is kept, for older SteamOS releases or if stock ever regresses:

- [hardware/kernel/README.md](hardware/kernel/README.md): current state, how to build, install, roll back and safely boot a custom kernel on SteamOS, and the traps
- [patches/](hardware/kernel/patches/README.md): the patches and where each one came from
- [kernel-config.md](hardware/kernel/kernel-config.md): how the config differs from Valve's
- [history.md](hardware/kernel/history.md): HDMI 2.1, VRR, CEC and power-off hang investigations
- [frl-4k120-evidence.txt](hardware/kernel/frl-4k120-evidence.txt): raw link measurements

Still in use from that directory: the two power-off fixes.

## After a SteamOS update

```bash
sudo ./install.sh            # restore everything a SteamOS update removed
sudo ./install.sh --status   # report every subsystem, change nothing
./install.sh --list          # which subsystems support which modes
```

Most subsystems install a systemd unit that runs their own `install.sh --boot` at each boot, so an A/B update repairs itself. The ones that live entirely in `/home` have no `--boot` and need nothing. The top-level script does the same thing now, in one place, with the output in front of you.

It runs `hardware/kernel` first because, when the custom kernel is in use, that restores the module tree the out-of-tree modules (`it87`, `btusb_mt7902`) install into. A failing subsystem does not stop the others; the script exits non-zero if any failed.

The custom HDMI 2.1 kernel was retired on 2026-12-22, so updates leave you on the stock Valve kernel. `hardware/kernel` now only restores the two power-off fixes.

## Subsystems

Each directory has a README with usage, what is installed, how it persists, and traps (controller is notes only, sleep is a post-mortem). Where the investigation was long, it sits beside the README in `history.md`.

| hardware/                                | Status                           | What                                                                    |
| ---------------------------------------- | -------------------------------- | ----------------------------------------------------------------------- |
| [audio](hardware/audio/)                 | working                          | USB headset dropouts: PipeWire suspend and USB link-speed rules         |
| [bluetooth](hardware/bluetooth/)         | working                          | Onboard MT7902 Bluetooth via out-of-tree `btusb_mt7902`                 |
| [controller](hardware/controller/)       | working                          | 2026 Steam Controller on mainline via `hid-steam` backport              |
| [coolercontrol](hardware/coolercontrol/) | working, off by default          | Temp, fan and power dashboard on port 11987                             |
| [display](hardware/display/)             | working                          | "No signal" redetect fix and Wayland session shim; old converter path kept as fallback |
| [gpu](hardware/gpu/)                     | working                          | LACT overdrive kept alive across updates                                |
| [kernel](hardware/kernel/)               | retired, power-off fixes active  | Custom HDMI 2.1 kernel, replaced by stock SteamOS 3.10; still installs the power-off fixes |
| [network](hardware/network/)             | working                          | Wake-on-LAN on the onboard r8169                                        |
| [rgb](hardware/rgb/)                     | working                          | Motherboard, DIMM and GPU strip RGB blanked via OpenRGB                 |
| [sensors](hardware/sensors/)             | working                          | `it87`, `drivetemp`, SMBus unblocked, DIMM temps                        |
| [sleep](hardware/sleep/)                 | removed                          | Post-mortem of the SSH keepawake inhibitor                              |
| [storage](hardware/storage/)             | retired                          | MX500s moved to Windows Storage Spaces mirror (2026-12-04)              |
| [usb](hardware/usb/)                     | working                          | USB topology and the runtime-PM outage fix                              |

| system/                                  | Status                         | What                                               |
| ---------------------------------------- | ------------------------------ | -------------------------------------------------- |
| [firewall](system/firewall/)             | working                        | Inbound IPv6 firewall                              |
| [input-remapper](system/input-remapper/) | working, untested in Game Mode | input-remapper 2.2.1 in `/opt`                     |
| [journal](system/journal/)               | working                        | A week of journald retention instead of two days   |
| [portproton](system/portproton/)         | working                        | PortProton default wine tracks newest GE-Proton    |
| [power](system/power/)                   | working                        | Idle power tunables and the powertop triage record |
| [rustdesk](system/rustdesk/)             | working                        | LAN-only unattended remote desktop                 |
| [shell](system/shell/)                   | working                        | Aliases and env sourced from the repo              |
| [ssh](system/ssh/)                       | working                        | sshd policy pinned, keepalives on                  |
| [sudo](system/sudo/)                     | working                        | sudo password caching without a tty                |
| [tmux](system/tmux/)                     | working                        | tmux server that survives SSH disconnect           |
| [bazzite/](bazzite/)                     | runs inside Bazzite            | Bazzite-side config: RustDesk port, CoolerControl COPR, notes |
| [bazzite-vm](system/bazzite-vm/)         | working (text console)         | Boot the Bazzite NVMe in QEMU from SteamOS for updates and setup |
| [bazzite-reboot](system/bazzite-reboot/) | working (reboot untested)      | One-click reboot to Bazzite; how to share the SteamOS game library with it |
| [windows-reboot](system/windows-reboot/) | working                        | One-click reboot to Windows from Desktop and Steam |
| [steamos-reboot](system/steamos-reboot/) | working                        | One-click reboot back to SteamOS when another OS is the default |
| [bios-reboot](system/bios-reboot/)       | working                        | One-click reboot into the BIOS setup screen        |
| [default-boot](system/default-boot/)     | working                        | Shortcuts to make Windows or SteamOS the default boot |

## Status

### Working

- **Native 4K120 over HDMI** (2026-08-06): 3840x2160 @ 120 Hz, RGB 4:4:4, 12 bpc, HDR10, VRR 40-120 Hz, on the stock SteamOS 3.10 kernel since 2026-12-22 (custom kernel before that). [hardware/kernel](hardware/kernel/)
- **"No signal" when the TV is switched on after the machine**: a modeset or resume while the TV is off leaves the port unable to recover on its own. Fixed by a forced replug on Shift+Esc and on resume. [hardware/display](hardware/display/)
- **Onboard Bluetooth**: `hci0`, BlueZ default controller, survives updates. The USB dongle stays in as fallback. [hardware/bluetooth](hardware/bluetooth/)
- **Hardware sensors**: fan RPM, Vcore, VRM temp, SATA temps, DDR5 DIMM temps, all labels verified by correlation. [hardware/sensors](hardware/sensors/)
- **CoolerControl**: LAN-reachable read/write daemon, so off by default; `coolercontrol on|off`. [hardware/coolercontrol](hardware/coolercontrol/)
- **GPU overdrive (LACT) persistent**: its modprobe conf was being deleted by every update. [hardware/gpu](hardware/gpu/)
- **RGB off and staying off**: board, DIMMs and the GPU shroud strip (via the XFX sync cable on a board ARGB header) blanked via OpenRGB Static. [hardware/rgb](hardware/rgb/)
- **Onboard WiFi** (MediaTek MT7902) works. [hardware/bluetooth](hardware/bluetooth/)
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

- **HDMI CEC on the native port (M)**: never. The silicon has no CEC controller, so there is no `/dev/cec*` to attach to. [hardware/kernel](hardware/kernel/)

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

- [docs/steamos-persistence.md](docs/steamos-persistence.md): what survives a reboot and an A/B update, the keep list, and the rules every installer here follows. Read it before writing anything to `/etc` or `/usr`. Also covers config drop-in ordering (`zz-` prefixes).
- [hardware/sensors/smbus-reference.md](hardware/sensors/smbus-reference.md): SMBus and I2C on AM5, DDR5 SPD safety.
- [hardware/kernel](hardware/kernel/): HDMI 2.1 FRL, `dcfeaturemask`, why Valve kernels before 3.10 could not do 4K120.
- [hardware/bluetooth](hardware/bluetooth/): the MT7902 wireless chip.
- [hardware/usb](hardware/usb/#traps): the systemd boot-safety rule every unit follows.


## Shared libraries

Every `install.sh` sources two files from [lib/](lib/). Both are sourced, never executed.

- [lib/elevate.sh](lib/elevate.sh) provides `elevate` and `need_root`. It picks the prompt method at runtime: plain `sudo` when there is a TTY (including SSH, where an askpass helper cannot draw), `sudo -A` with ksshaskpass when there is not (Game Mode, a systemd unit). Elevation is best effort; read-only reporting scripts carry on degraded, installers die.
- [lib/rootfs.sh](lib/rootfs.sh) provides `unlock_rootfs` and `relock_rootfs` behind a repo-wide flock. On the 2026-08-28 update a sibling unit relocked the rootfs mid-extraction of the kernel cache, leaving a vmlinuz with no modules and an unbootable GRUB prompt. The header comment carries the timeline.

## Doc conventions

- Each subsystem README: one-line status, a usage block, then What it does, Usage, What is installed, Persistence, Traps, History. hardware/rgb is the model.
- Investigation narrative goes in `history.md` beside the README, chronological, dated. The README keeps the conclusions and the traps.
- Platform facts live in one place and are linked from everywhere else. Cross-cutting ones go in `docs/`; this file is the index.
- CHANGELOG.md gets one terse bullet per change under the day's heading.
- All changes intended to be permanent must survive a reboot and a SteamOS update.

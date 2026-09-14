# Idle power: investigation history

Narrative moved out of [README.md](README.md). The conclusions live there; this is how they were reached.

## 2026-08-03: the number that started this

`powertop` was run because the CPU appeared to sit at 4 GHz+ permanently. `scaling_cur_freq` and `/proc/cpuinfo` derive frequency from APERF/MPERF, which on AMD only tick in C0, so they report the clock during awake slices and are blind to halted time.

Measured residency, cpu0, over 1159 s of uptime:

| State  | Time    | Share |
| ------ | ------- | ----- |
| C3 (CC6) | 891.9 s | 77%   |
| C2     | 158.7 s | 13.7% |
| C1     | 31.6 s  | 2.7%  |
| POLL   | 1.2 s   | 0.1%  |

93.4% idle, corroborated two other ways: `/proc/uptime` (8680 s of idle / 8 cores / 1159 s) and powertop's own *Package: Idle 100.0%*.

## 2026-08-03: powertop clamped two cores at 603 MHz

Found while checking something unrelated:

```
cpu0=603379  cpu1=5271622  cpu2=5271622  cpu3=603379
cpu4=5271622 cpu5=5271622  cpu6=5271622  cpu7=5271622
```

`powertop`'s binary contains write paths for `scaling_max_freq`, `scaling_min_freq` and `scaling_setspeed`, and it has a calibration mode (`-c`) that steps every core through its frequency range. All eight cores' `scaling_max_freq` carried the same mtime, to the millisecond (one writer looping over every CPU), and it fell inside an interactive `sudo powertop` session (`15:16:22` to `15:17:37`, write at `15:17:36`). It restored six and left two at the floor. Nothing warned. This is why `--status` checks every core against `cpuinfo_max_freq` and why `--restore-freq` exists.

## 2026-08-03: runtime PM snapshot

Established before dismissing anything, because "powertop says Bad" and "this device cannot do runtime PM" are different claims. Snapshot of `/sys/bus/pci/devices/*/power/`:

| Device | Driver | `control` | `runtime_status` |
| --- | --- | --- | --- |
| `03:00.1`, `11:00.1`, `11:00.6` HD Audio | `snd_hda_intel` | `auto` | suspended |
| `11:00.3`, `11:00.4`, `12:00.0` xHCI | `xhci_hcd` | `auto` | suspended |
| `00:08.3`, `06:00.0`, `06:04.0`-`06:08.0` | `pcieport` | `auto` | suspended |

Eleven devices actively runtime-suspended. The mechanism is fine and the machine is not misconfigured wholesale, which is what a list of 41 "Bad" entries implies at a glance.

## 2026-08-03: grouping the 41 "Bad" entries

Powertop's check is `power/control != "auto"`, a string comparison. Grouped by why each reads `on`:

- ~20 with no driver bound: `00:00.0` Host bridge, `00:00.2` IOMMU, `00:01.0`/`02.0`/`03.0`/`04.0`/`08.0` Dummy Host Bridges, `00:14.3` LPC, and `00:18.0`-`00:18.7` Data Fabric (except `18.3`, which is `k10temp`). Every one sits at `active` while the driver-bound devices above reach `suspended`.
- Five entries that are one decision: `0f:00.0` xHCI hosts `usb1` (six devices) and `usb2`, with the Logitech receiver, DualSense, Turtle Beach headset and ITE controller hanging off it. The sibling controllers `11:00.3`/`11:00.4`/`12:00.0`, which have only root hubs, are already `auto` and suspended. That is the control group.
- Audio: powertop wants `power_save` = `1`, it is `10` with `power_save_controller` = `Y`, and all three `snd_hda_intel` functions are already suspended.
- SATA: `host0` = `sda`, `host1` = `sdb`, both at `keep_firmware_settings`; `host4`/`host5` empty and already at `med_power_with_dipm`. Guessing the mapping wrong once is what made `--status` print `/sys/class/scsi_host/host*/device/target*/*/block/*` on every run.

## 2026-08-03: SATA LPM exercise

Immediately after applying `med_power_with_dipm`: a 256 MB write to the array, then three cycles of 15 s idle followed by an `iflag=direct` read, so the links entered slumber and had to come back rather than staying warm. `iodone_cnt` rose on both drives (the RAID1 write reached each), `ioerr_cnt` did not move from its pre-existing `0x5d`/`0x5e`, and there were no ATA exceptions, failed commands or link resets, with `btrfs device stats` all zero.

Enough to say the drives negotiate LPM without immediately falling over. Not enough to call it proven; the ATA counter in `--status` is the ongoing check.

## 2026-08-03: keep-awake grace window

The journal showed only two suspends in three days, because `hardware/sleep/` held a two-hour tail after every SSH session and daily remote work kept the box awake essentially permanently. Its grace window was cut from 7200 s to 1800 s on 2026-08-03. The whole subsystem was later removed on 2026-08-18 because it cancelled suspends rather than delaying them and wedged the Steam client; see [hardware/sleep/](../../hardware/sleep/README.md).

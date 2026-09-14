# Idle power

Working. Three tunables for the machine sitting on the Deck UI doing nothing, plus the measurement tool for deciding whether any future one is worth having.

```sh
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh                 # install and apply
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --status        # package watts need root
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --restore-freq  # undo a powertop clamp, see Traps
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --uninstall     # restores max_performance live
```

## What it does

`powertop` was run on 2026-08-03 because the CPU appeared to sit at 4 GHz+ permanently. It does not: the machine is idle 93% of the time, and the frequency readout is misleading (below). Of powertop's ~45 suggestions, three survived triage and are applied here. The rest were rejected for the reasons recorded further down, so the next powertop run does not re-derive them. No reboot is needed: all three are runtime-writable, unlike the modprobe parameters in [hardware/gpu/](../../hardware/gpu/README.md) and [hardware/sensors/](../../hardware/sensors/README.md).

## The frequency readout is not what it looks like

`scaling_cur_freq` and `/proc/cpuinfo` both derive frequency from APERF/MPERF, and on AMD those counters only tick in C0. They report the clock during the awake slices and are blind to halted time entirely. At desktop idle they read ~4.1 GHz on a machine that is asleep 93% of the time.

Measured residency on cpu0 over 1159 s of uptime: 77% in C3 (CC6), 13.7% C2, 2.7% C1, 0.1% POLL. 93.4% idle, corroborated by `/proc/uptime` and powertop's own *Package: Idle 100.0%*. Full table in [history.md](history.md).

So `amd-pstate-epp` + governor `powersave` + EPP `balance_performance` is already doing the right thing: it races to 4.1 GHz, finishes the work, and drops back into CC6. On Zen that is usually more efficient than crawling at a low clock, because the fixed IOD and Infinity Fabric draw is paid for the whole time the core is awake either way.

`install.sh --status` deliberately does not print `scaling_cur_freq`. It prints the residency table instead, sampled as a delta over an interval rather than cumulatively since boot, which is the only honest answer to "is this thing downclocking".

## What is applied

See [`sysctl.d/60-steam-machine-power.conf`](sysctl.d/60-steam-machine-power.conf) for the per-setting reasoning.

| Setting | From | To | Why |
| --- | --- | --- | --- |
| `kernel.nmi_watchdog` | 1 | 0 | Per-CPU perf counter that exists to detect hard lockups and panic. Kernel-debugging feature; on a console it costs a periodic NMI on all 8 cores and buys nothing anybody will read. |
| `vm.dirty_writeback_centisecs` | 500 | 1500 | Batches writeback, removing `wb_workfn` wakeups. Marginal here: the classic reason for this knob is letting a disk spin down, and the backing store is NVMe and zram. Cost is up to 15 s of unflushed dirty data on an unclean shutdown instead of 5 s. |
| SATA `link_power_management_policy` on all ahci hosts | `keep_firmware_settings` | `med_power_with_dipm` | HIPM down to Slumber plus DIPM, so the link drops to low power when idle. Applies to `host0`/`host1`, which carry the two MX500s. Set from [`udev.rules.d/`](udev.rules.d/60-steam-machine-power.rules) rather than a boot script, because hosts appear when `ahci` binds and a script would race that. |

## What was rejected, and why

Powertop's check is `power/control != "auto"`. It is a string comparison; it does not test whether the device can do anything with `auto`. Runtime PM demonstrably works on this box (eleven driver-bound devices sit at `suspended`), so the 41 "Bad" entries are not a misconfiguration. They reduce to about four decisions:

- **~20 have no driver bound at all** (`00:00.0` Host bridge, `00:00.2` IOMMU, the Dummy Host Bridges, `00:14.3` LPC, the `00:18.x` Data Fabric block except `18.3`). PCI runtime suspend is driven by the bound driver's PM callbacks; with no driver there is nothing to invoke. Writing `auto` is harmless and does nothing.
- **Four are one fact listed five times.** `0f:00.0` xHCI hosts the Logitech receiver, DualSense, Turtle Beach headset and ITE controller, and a USB controller cannot runtime-suspend while a child device is pinned `on`. Those four devices are rejected on risk (below), so the controller entry is permanent.
- **The audio one is simply wrong.** Powertop asks for `snd_hda power_save` = `1`; it is `10`, with `power_save_controller` = `Y`. Its check compares against the literal string. All three `snd_hda_intel` functions are already runtime-suspended.
- **The SATA entries were the real ones**, and are applied. `host0` = `sda`, `host1` = `sdb`; `host4`/`host5` are the empty ports, already at `med_power_with_dipm`. Do not guess this mapping. It is the reverse of what the host numbering suggests.

Rejected on risk:

- **USB autosuspend on the Logitech Unifying receiver (`1-1`), the DualSense (`1-7`) and the Turtle Beach headset (`1-4`).** Dropped first keypress, input lag on wake, audio pop. Not on a machine whose entire job is games.
- **USB autosuspend on the GIGABYTE ITE device (`1-8`, `048d:5711`).** Looks safe and is not: it is the IT5711 RGB Fusion controller that [hardware/rgb/](../../hardware/rgb/README.md) writes to over hidraw to keep every LED off, and ITE controllers are known to revert to their hardcoded rainbow when the USB device suspends.
- **Runtime PM on the NVMe (`0000:04:00.0`).** Holds `/`, `/var` and `/home`, never idle long enough to matter, and d3cold on DRAM-less drives has a track record of hangs.
- **Runtime PM on the RTL8125 (`0000:09:00.0`).** Link is up, so it will not suspend, and Wake-on-LAN is armed on it ([hardware/network/](../../hardware/network/README.md)).
- **Runtime PM on the SMBus controller (`00:14.0`, `piix4_smbus`) and `00:18.3` (`k10temp`).** Both driver-bound and real candidates. [hardware/sensors/](../../hardware/sensors/README.md) reads DIMM temperatures over that SMBus and CPU temperature from `k10temp`; suspending either would undermine the thermal logging.
- **Runtime PM on the iGPU (`11:00.0`, `amdgpu`).** `amdgpu` only enables runtime PM where it can power-gate the whole device (`_PR3`/BOCO, hybrid-graphics laptops); on a desktop APU alongside a discrete card it has no such path, and gamescope, Steam and LACT all hold `renderD129` open regardless. A no-op with a small chance of being worse than one.
- **Runtime PM on the CCP (`11:00.2`).** Crypto co-processor, already idle, no measurable draw.
- **ASPM `powersupersave`** (currently `default`, firmware-controlled). Latency risk on the GPU and NVMe for a couple of watts.
- **Dynamic EPP switching** (`power` at idle, `balance_performance` on game launch). Deferred, not dismissed: the CPU already idles in C3 93% of the time and race-to-idle means a lower clock may not save energy at all. Wants a wall-meter baseline first. `--status` reports the live EPP so the experiment is easy to start.

## The lever that is not in here

The dGPU idles at 6-7 W, about as low as a 9070 XT goes. `mclk` is pinned to its top bin (1258 MHz) because 4K120 with DSC needs the bandwidth; inherent to the mode, not tunable.

Against that, a suspended machine draws close to nothing. Suspend-vs-idle is worth more than every setting on this page combined, which makes suspend behaviour the real idle-power subsystem (see [hardware/sleep/](../../hardware/sleep/README.md) for the removed keepawake inhibitor and why). `--status` prints any held `block` inhibitor for this reason: if the machine is not sleeping, that is the first thing to look at, not the sysctls.

## Usage

```sh
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --status
```

Reports the three settings, the sampled C-state residency, live EPP, held inhibitors, every core's `scaling_max_freq` against `cpuinfo_max_freq`, and the ATA exception/reset count for the current boot. After an A/B update, `journalctl -u steam-machine-power` shows whether the self-heal had to put anything back.

## What is installed

| Path | Survives A/B update? |
|---|---|
| `/etc/sysctl.d/60-steam-machine-power.conf` | only via the keep entry |
| `/etc/udev/rules.d/60-steam-machine-power.rules` | only via the keep entry |
| `/etc/atomic-update.conf.d/steam-machine-power.conf` | yes, preserves itself |
| `/etc/systemd/system/steam-machine-power.service` | yes, default keep list |

## Persistence

`/etc/sysctl.d` and `/etc/udev/rules.d` are both absent from the default keep list (verified 2026-08-03), hence the keep entry naming both files and the boot self-heal. The self-heal re-applies the settings as well as restoring the files: `systemd-sysctl.service` runs at `sysinit.target` and the ahci hosts appear during early boot, both far earlier than this unit can run, so restoring the files alone would leave the settings inactive until the next reboot. See [SteamOS persistence](../../README.md#steamos-persistence).

## Traps

- **powertop can leave cores clamped at 603 MHz, silently.** Found 2026-08-03: two of eight cores pinned at `scaling_max_freq=603379` after an interactive `sudo powertop` session. Its binary has write paths for `scaling_max_freq`, `scaling_min_freq` and `scaling_setspeed`, and its calibration mode (`-c`) steps every core through its range; it restored six and left two at the floor. No error, no log line, no kernel message, and the symptom (a game stuttering for no apparent reason) arrives detached from the cause. It clears on reboot, which makes it harder to catch. `--status` compares every core's `scaling_max_freq` against `cpuinfo_max_freq` and warns; `--restore-freq` fixes it without a reboot. Deliberately not wired into `--install` or `--boot`: at boot nothing has had a chance to clamp, so the only risk window is "someone just ran powertop". **Run `--status` after any powertop session.**
- **Watch the SATA change.** LPM interacts badly with a minority of SATA SSDs, producing `failed command: READ FPDMA QUEUED` and a link reset under load. Here that would land on the btrfs RAID1 holding the game library ([hardware/storage/](../../hardware/storage/README.md)), where it would look like filesystem trouble rather than a power setting. `--status` counts ATA exceptions and resets for the current boot for that reason. If the count is ever non-zero, `--uninstall` first (restores `max_performance` live) and diagnose after. Exercised once on 2026-08-03 without incident (details in history), which is not the same as proven: the failure mode is intermittent and load-dependent.

## History

See [history.md](history.md) for the 2026-08-03 powertop triage: the residency table, the runtime-PM snapshot, the clamp forensics and the SATA LPM exercise.

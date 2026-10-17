# USB - one bad port taking the whole controller down

Working: a udev rule stops the xHCI controllers from wedging, a watchdog rebuilds one if it does anyway, and the topology was flattened on 2026-09-07 so the headset dongle sits on a controller of its own. `usb-reset` is the manual front end.

```
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh   # install rule, units, usb-reset
./install.sh --status                                    # report state
usb-reset status                                         # controller state (no root)
```

## What it does

Symptom: the mouse, keyboard and headset all drop out together and take a long time to come back. It reads like a wireless reception problem and was diagnosed as one for a while. It is not, or not only. The full outage narrative from 2026-09-05 is in [history.md](history.md); the mechanism is:

- **A hub is a shared reset domain.** When a port reset fails the core escalates to resetting the parent hub, which disconnects every sibling. An empty card-reader slot throwing `cannot reset (err = -71)` took down the mouse, both keyboards, the USB NIC and the storage. `-71` is `EPROTO`: bit-stuffing/CRC errors on the wire, a physical-layer error, not a device-state one.
- **A wedged xHC command ring poisons runtime PM.** The next runtime-suspend attempt times out inside `xhci_suspend()`'s 20 ms `STS_SAVE` handshake (`Controller Save State failed -110`), which sets `dev->power.runtime_error`. From then on `rpm_resume()` and `rpm_check_suspend_allowed()` return `-EINVAL` unconditionally and `power/runtime_status` reads `error` ahead of the real state (`drivers/base/power/{runtime,sysfs}.c`).
- **That flag is sticky.** Verified on this machine: it cannot be cleared from sysfs (`runtime_status` is `DEVICE_ATTR_RO`; the flag is only cleared inside kernel-internal `__pm_runtime_set_status()`), a driver rebind of `xhci_hcd` returned the bus but left `runtime_status=error`, and it survives a full S3 suspend/resume. Only destroying and re-creating the `pci_dev` clears it: `echo 1 > .../remove` then `echo 1 > /sys/bus/pci/rescan`.
- There are no xHCI quirks in mainline for this silicon. `xhci-pci.c`'s AMD blocks cover Raven, Renoir, Promontory and the SNPS parts; the Raphael/Granite Ridge IDs (`1022:15b6/15b7/15b8`) appear nowhere. `XHCI_SNPS_BROKEN_SUSPEND` is the one escape hatch from that handshake and it does not apply here.

### The fix, in two halves

**Prevention.** `udev.rules.d/60-steam-machine-usb.rules` pins `power/control=on` on every xHCI controller at `add|bind`. A controller that never runtime-suspends never runs the save-state path, so it cannot reach the error state at all. Matched on PCI class `0x0c0330` rather than address: this board has already renumbered its USB controllers once (`11:00.4` to `12:00.4`).

**Recovery.** `steam-machine-usb-watchdog.service` polls every 5 s and runs `bin/usb-reset.sh --broken` when it finds a controller that is structurally broken. Prevention only helps from the moment the rule is in place, and nothing stops a hung command ring in the first place.

**What counts as broken is not `runtime_status=error`.** The first version of the watchdog made that mistake. On 2026-09-05 at 23:16 the controller read `error` with all ten of its devices present and working; the flag only means it can never runtime-suspend again, which is exactly what the udev rule wants anyway. Treating it as a fault triggered a remove/rescan on a healthy bus and briefly took every device down for no reason. The recovery path was proven by that run (rebind tier failed as predicted, remove/rescan tier recovered in 21 s, no reboot); the trigger was wrong and has been narrowed.

The test is structural instead, and lives in one place (`usb-reset.sh --list-broken`) so the code that decides to act and the code that decides it worked cannot disagree:

- the controller is not bound to `xhci_hcd`, or
- it is bound but has no USB buses registered, or
- a hub beneath it enumerated but failed to configure: `bDeviceClass=09` with `maxchild=0` and no driver on its interface.

The third is the signature of the real failure. A healthy hub reads `class=09, maxchild=4, driver=hub`; the 22:40 log line `hub 5-2:1.0: config failed, can't get hub status (err -5)` is a hub left at `maxchild=0` with every device behind it unreachable. `runtime_status` is still reported by `status`, as information.

The reset escalates: unbind/rebind first, then PCI remove + rescan only if the controller is still unhealthy. Both are bounded by polling for the buses to come back rather than a fixed sleep, and `remove` runs under `timeout` because `xhci_pci_remove` talks to a controller that may be hard-hung. It gives up after a few recoveries in a window and says so. A controller that re-wedges immediately after every reset is a cabling or hardware fault, and hammering it with remove/rescan makes it worse.

### Current topology (2026-09-07)

Reworked after the outage: hub replaced, cascade flattened from four levels to two, card readers and USB NIC removed, headset dongle given a controller to itself.

```
Bus 1  (0f:00.0)   Steam Puck 12M · GIGABYTE ITE 12M · MT7902 BT 480M
Bus 5  (12:00.4)
  ├─ 5-1   Genesys 05e3:0610 hub    480M  self-powered, single-TT
  │   └─ 5-1.3  Logitech Unifying         12M
  └─ 5-2   VIA VL812 2109:2812 hub  480M  self-powered, single-TT (Das Keyboard's built-in hub)
      ├─ 5-2.1  Razer Viper V3            12M
      └─ 5-2.4  Das Keyboard              12M
Bus 7  (13:00.0)   <- USB 2.0-only controller, one port, nothing else on it
  └─ 7-1   Turtle Beach Stealth 600P      12M   audio card S3
```

**The headset dongle is alone on `13:00.0`.** A wedged dongle can now only take down itself. That controller is the board's USB 2.0-only part (the kernel logs `USB0 root hub has no ports` for its SuperSpeed side), so 480M is its ceiling, which is irrelevant for a full-speed audio dongle.

First boot on this layout logged zero USB errors: no `-71`, no `-110`, no resets, no power cycles. Every 12M link here is a clean first-try negotiation rather than a failed-enumeration retry, the dongle included (`usb 7-1: new full-speed USB device number 2 using xhci_hcd`, device number 2, first attempt, no preceding high-speed try). `not running at top speed` names the outcome, not a fault; [hardware/audio/](../audio/README.md) covers why that message misleads. The Steam Puck's 12M is likewise the device: a full-speed HID/CDC composite in a genuine USB 3.x port.

## Usage

```
usb-reset              reset every xHCI controller
usb-reset status       report controller state (no root needed)
usb-reset broken       reset only controllers that are structurally broken
usb-reset watchdog     what the watchdog has been doing
```

`usb-reset --controller 0000:12:00.4 --dry-run` and `--force` are passed straight through.

Two guards refuse a reset, both overridable with `--force`: a mounted filesystem on the controller, and the default route living on it. The USB NIC that once shared the controller with everything else has been removed, so the second guard is currently moot (the default route is the onboard `enp9s0` on `09:00.0`), but it stays for the day one is plugged back in.

```
sudo ./install.sh              # install rule, units, usb-reset wrapper
./install.sh --boot            # what steam-machine-usb.service runs
./install.sh --status          # report state
sudo ./install.sh --uninstall  # remove all of it
```

## What is installed

| Path | Survives an A/B update? |
| --- | --- |
| `/etc/udev/rules.d/60-steam-machine-usb.rules` | No by default, keep-listed here plus `--boot` self-heal |
| `/etc/atomic-update.conf.d/steam-machine-usb.conf` | Yes, the keep list itself is allowlisted |
| `/etc/systemd/system/steam-machine-usb.service` | Yes, on the default keep list |
| `/etc/systemd/system/steam-machine-usb-watchdog.service` | Yes, on the default keep list |

`bin/usb-reset.sh` and `bin/usb-watchdog.sh` run from the repo. `bashrc.d/usb-reset.sh` is sourced from `~/.bashrc` (not copied) to provide the `usb-reset` function, so edits to it take effect in the next shell with no reinstall.

## Persistence

Keep-list mechanics are in the top-level README under [SteamOS persistence](../../docs/steamos-persistence.md). `install.sh --status` reports all of it. `install.sh --boot` restores anything missing and re-applies the pin to the live controllers, so a restored rule takes effect that boot rather than the next one. `TimeoutStartSec=60` is on the boot unit: failing is fine, hanging is not.

## Traps

**This subsystem made the machine unbootable on 2026-09-06**, and it had nothing to do with USB. `install.sh --boot`, the `ExecStart` of `steam-machine-usb.service`, called `systemctl start steam-machine-usb-watchdog.service` synchronously, and the unit was ordered `Before=systemd-user-sessions.service`. systemd will not dispatch the new job while the calling unit's job is still running, `graphical.target` depends on `systemd-user-sessions.service`, so the session never started: black screen. The log and detail are in [history.md](history.md). The rule for every unit in this repo:

- Never call blocking `systemctl start` or `restart` from inside a unit's own `ExecStart`. systemd will not dispatch the new job while the calling unit's job is still running, so the call waits forever. Use `--no-block`, keyed on `INVOCATION_ID` so interactive runs keep their exit status. A unit that is `WantedBy=` a target is started by systemd anyway.
- Do not order anything `Before=systemd-user-sessions.service` unless a login genuinely depends on it. `graphical.target` depends on it, so blocking it means no session.
- Set `TimeoutStartSec=` on every boot unit. Failing is fine, hanging is not. The symptom of getting any of this wrong is a black screen with nothing useful on the console, and the TV is this machine's only display.

**The "USB 3.0" extension cable is a USB 2.0 cable.** Isolated 2026-09-07: same drive, same rear port, `6-2` at 5000M direct and `5-2` at 480M through the cable. `bcdUSB 2.10` on a USB 3 device means nothing (a SuperSpeed-capable device reports 2.10 whenever it enumerates on the USB 2.0 bus); read `wSpeedsSupported` from the BOS descriptor instead: `lsusb -v -d VID:PID | rg 'wSpeedsSupported|SuperSpeed'`. Check the probe drive still identifies correctly between measurements, or you are measuring the probe. Nothing in use needs the bandwidth, but a cable that cannot carry SuperSpeed is a marginal cable, and marginal cabling is what produced the `-71` storms in the first place.

**`runtime_status=error` is not a fault.** See above. It cannot be cleared from sysfs, survives rebind and S3, and only means the controller will never runtime-suspend again. The udev rule wants that anyway.

## Rejected

- **`early_stop=1` on the storming ports.** Per-port, caps enumeration at two attempts instead of hundreds, which would bound the stall. Rejected because the latch is one-way: `hub.c:5836` skips all port events once `ignore_event` is set, so a replug does not clear it; the replug is the event being ignored. Clearing it needs `echo 0 > early_stop`, a re-enumeration, then `echo 1` to re-arm; writing `0` then `1` back to back leaves the port deaf. A port that needs a manual write to come back is worse than a slow one on a machine whose only console is a TV.
- **`xhci_hcd.quirks=0x80`** (`XHCI_RESET_ON_RESUME`). Since ~5.7 that quirk also blocks runtime suspend entirely, so it "fixes" this by the same mechanism as the udev rule, but it is `0444` (cmdline-only) and adds a full host-controller reset on every system resume. Redundant and more invasive.
- **`usbcore.autosuspend=-1`.** Governs USB devices, not the PCI host function. Wrong layer for this failure.

## Still outstanding

1. **The USB-C to USB-A hub's lead is untested** and shows the same symptom as the keyboard cable: `5-1` enumerates as a USB 2.0 hub only (`05e3:0610`, the Genesys USB 2.0 half) and its SuperSpeed peer `usb6-port1` never attaches. A genuine 10 Gbps hub would present a second device on bus 6 alongside the 2.0 companion; there is none. Test it the same way: healthy USB 3 drive direct into the port, then through the lead.
2. **Both hubs are single-TT** (`bDeviceProtocol=01`). This mattered when the headset shared a transaction translator with the Das Keyboard; it does not now the dongle has a controller to itself. Mouse and keyboard sharing the VL812's TT is fine, both are low-bandwidth HID.
3. **Replace the keyboard extension cable** if a real USB 3 one is to hand. Nothing on it needs the bandwidth, so this is about signal integrity, not speed.

## History

The 2026-09-05 outage (old topology, log excerpts, watchdog verification run), the 2026-09-06 boot hang and the 2026-09-07 cable investigation are in [history.md](history.md).

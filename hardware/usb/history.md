# USB - history

Investigation narrative moved out of [README.md](README.md). Facts here are preserved as recorded at the time; the README carries the current topology and rules.

## The topology that caused the outage (2026-09-05)

Kept because it explains why the subsystem exists.

Every 2.4 GHz receiver has to sit near the couch to get reception, so they all hung off one hub on a long cable. That hub was plugged into a rear USB 3.2 port, but only the USB 2.0 half of that connector was in use: `usb5-port2` was `configured` while its SuperSpeed peer `usb6-port2` read `not attached`, and no device had ever enumerated at SuperSpeed on this machine. So everything shared one 480 Mbit/s link:

```
usb5  (0000:12:00.4, 480M, 2 root ports - only port 2 used)
└── 5-2      VIA VL817  2109:2817   multi-TT, self-powered, per-port power + OC
    ├── 5-2.1    214b:7250          SINGLE-TT, bus-powered, 100 mA
    │   ├── 5-2.1.1  1908:0226      card reader (sdc, 0 B, no media)
    │   ├── 5-2.1.2  1532:00b8      Razer Viper V3 HyperSpeed      12M
    │   ├── 5-2.1.3  1908:0226      card reader (sdd, 0 B, no media)
    │   └── 5-2.1.4  VL812 2109:2812  SINGLE-TT
    │       ├── 5-2.1.4.1  10f5:2242  Turtle Beach Stealth 600P    12M, isochronous
    │       └── 5-2.1.4.4  24f0:0141  Das Keyboard                 12M
    ├── 5-2.3   046d:c52b            Logitech Unifying (K400 Plus) 12M
    └── 5-2.4   0bda:8153            Realtek r8152 USB gigabit LAN
```

Two things follow from that shape, and neither is a driver bug.

**A hub is a shared reset domain.** There is no per-port fault isolation for this failure class. When a port reset fails the core escalates to resetting the parent hub, which disconnects every sibling. From the log on 2026-09-05, one second apart:

```
22:40:33  usb 5-2.1-port3: cannot reset (err = -71)   x5
22:40:33  usb 5-2.1-port3: Cannot enable. Maybe the USB cable is bad?
22:40:33  usb 5-2: USB disconnect, device number 2
22:40:33  usb 5-2.1, 5-2.1.1, 5-2.1.3, 5-2.1.4, 5-2.2, 5-2.4 ... all gone
```

`5-2.1-port3` is an empty card reader slot. It took down the mouse, both keyboards, the network adapter and the storage. The 20:57 storm in the previous boot started on the mouse port instead. The headset dongle was not the trigger in either case; any device on that link can start it.

`-71` is `EPROTO`: bit-stuffing/CRC errors on the wire. It is a physical-layer error, not a device-state one. A link that throws EPROTO storms and cannot train SuperSpeed is one fact, not two: the run to the couch was marginal.

**The headset shared a transaction translator with a keyboard.** `5-2.1.4` is single-TT, so every full-speed device beneath it shared one TT budget, and beneath it were the Turtle Beach dongle doing isochronous audio and the Das Keyboard. That is a dropout cause on its own, independent of the WirePlumber idle-suspend issue fixed in [hardware/audio/](../audio/README.md).

## What locked the machine up

The storm is recoverable. What was not, before this subsystem, is the second-order failure.

A wedged xHC command ring makes the next runtime-suspend attempt time out inside `xhci_suspend()`'s 20 ms `STS_SAVE` handshake:

```
hub 5-2:1.0: config failed, can't get hub status (err -5)
xhci_hcd 0000:12:00.4: Controller Save State failed -110
xhci_hcd 0000:12:00.4: PM: suspend_common(): xhci_pci_suspend returns -110
xhci_hcd 0000:12:00.4: can't suspend (hcd_pci_runtime_suspend returned -110)
```

That sets `dev->power.runtime_error`. From then on `rpm_resume()` and `rpm_check_suspend_allowed()` return `-EINVAL` unconditionally and `power/runtime_status` reads `error` ahead of the real state (`drivers/base/power/{runtime,sysfs}.c`).

Three things about that flag, all verified on this machine rather than assumed:

- It cannot be cleared from sysfs. `runtime_status` is `DEVICE_ATTR_RO`. The flag is only cleared inside `__pm_runtime_set_status()`, which is kernel-internal.
- A driver rebind does not reliably clear it. Measured: unbind/rebind of `xhci_hcd` returned the bus but left `runtime_status=error`.
- It survives a full system suspend/resume. The machine slept and woke at 23:10-23:12 with the flag still set.

Only destroying and re-creating the `pci_dev` clears it: `echo 1 > .../remove` followed by `echo 1 > /sys/bus/pci/rescan`.

## Watchdog verified against a real wedge (2026-09-05)

Exercised against a genuinely broken controller, not a simulated one:

```
23:16:09  wedged: 0000:12:00.4 -- recovering (attempt 1/5 in window)
23:16:09  ==> 0000:12:00.4: unbind/rebind xhci_hcd
23:16:27  [warn] 0000:12:00.4: still unhealthy after rebind (status=error)
23:16:27  ==> 0000:12:00.4: PCI remove + rescan
23:16:30  ==> 0000:12:00.4: recovered by remove/rescan (status=active)
```

21 seconds, no reboot, all ten devices back. The rebind tier failing exactly as predicted is the useful part: it is why the remove/rescan tier exists.

The same run is where the `runtime_status=error` false positive was found: the bus it "recovered" had not been down. At 23:16 the controller read `error` with all ten of its devices present and working. The recovery path is proven; the trigger that fired it was wrong and was narrowed to the structural test described in the README.

## The boot hang (2026-09-06)

This subsystem made the machine unbootable once, and it had nothing to do with USB.

`install.sh --boot` is the `ExecStart` of `steam-machine-usb.service`, and it called `systemctl start steam-machine-usb-watchdog.service` synchronously. systemd will not dispatch that job while the calling unit's own job is still running, so the call waits on it forever. The unit was also ordered `Before=systemd-user-sessions.service`, which `graphical.target` depends on, so the session never started:

```
18:40:19  Starting Restore USB runtime-PM udev rule...
18:40:19  install.sh: ==> starting steam-machine-usb-watchdog.service
18:40:43  Job for steam-machine-usb-watchdog.service canceled.
          (graphical.target never reached -- black screen)
```

Two rules follow, and they apply to every unit in this repo (canonical in the top-level README):

- Never call blocking `systemctl start`/`restart` from inside a unit. Use `--no-block`, keyed on `INVOCATION_ID` so interactive runs keep their exit status. A unit that is `WantedBy=` a target is started by systemd anyway; starting it by hand from a sibling unit buys nothing.
- Do not order anything `Before=systemd-user-sessions.service` unless a login genuinely depends on it. The symptom of getting this wrong is a black screen with nothing useful on the console, which on a machine whose only display is a TV is indistinguishable from a display bug.

`TimeoutStartSec=60` was added to the boot unit as a backstop. Failing is fine; hanging is not.

## The "USB 3.0" extension cable is a USB 2.0 cable (2026-09-07)

Worth its own section because the intermediate results were all misleading and each one produced a confident wrong answer.

Nothing on this machine had ever enumerated at SuperSpeed, across every boot in the journal, through several different hubs, cables and ports. That looks systemic, and a BIOS setting is the obvious suspect. It was not.

Same drive, same physical connector, two results:

| Setup | Result |
| --- | --- |
| Drive direct into the rear port | `6-2`, 5000M, SuperSpeed |
| Drive through the "USB 3.0" extension cable into that same port | `5-2`, 480M |

The board is fine; the cable does not carry the SuperSpeed pairs. A USB 2.0 cable with a blue connector, common enough to check before suspecting anything else.

Two traps met on the way, both of which will mislead the next person:

- **`bcdUSB 2.10` on a USB 3 device means nothing.** A SuperSpeed-capable device reports 2.10 whenever it enumerates on the USB 2.0 bus. Read `wSpeedsSupported` from the BOS descriptor instead: `lsusb -v -d VID:PID | rg 'wSpeedsSupported|SuperSpeed'`. The probe drive reported `bcdUSB 2.10` and `Device can operate at SuperSpeed (5Gbps)` simultaneously.
- **The probe drive broke mid-test and kept answering.** It dropped into Phison boot-ROM mode (`13fe:1d00`, "2301 Boot Rom", 0 B) the moment it first negotiated SuperSpeed, and from then on came up at 480M in every port, which reads exactly like "no port does SuperSpeed" and nearly sent the diagnosis back to the motherboard. Unplugging it for 30 s restored it to `13fe:5000` "Patriot Memory", 58.9 GB. Check the probe still identifies correctly between measurements, or you are measuring the probe.

None of this costs anything today: every device in use is a HID receiver or a full-speed audio dongle needing 12 Mbit/s against 480 available. It matters as a signal: a cable that cannot carry SuperSpeed is a marginal cable, and marginal cabling is what produced the `-71` storms in the first place.

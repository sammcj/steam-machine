# Audio - USB headset dropouts

Working: one WirePlumber drop-in stops the Turtle Beach Stealth 600P Gen 3 dongle (`10f5:2242`) being idle-suspended, and the dongle sits on a USB controller of its own (`7-1` on `13:00.0`, see [hardware/usb/](../usb/README.md)).

```
./install.sh              # install the drop-in to ~/.config/wireplumber/wireplumber.conf.d/
./install.sh --status     # drop-in state, dongle link speed and controller
./install.sh --uninstall
```

## What it does

Symptom: audio drops out every so often during a game, for a second or two, then comes back on its own.

WirePlumber suspends any idle audio node. `/usr/share/wireplumber/scripts/node/suspend-node.lua`:

```lua
local timeout = tonumber(node.properties["session.suspend-timeout-seconds"]) or 5
```

Five seconds, hardcoded, as the fallback when the property is absent. Suspending sends the node a `Suspend` command, which closes the ALSA device, which tears down the USB isochronous stream. Re-opening it makes the dongle re-establish its 2.4 GHz link to the headset (visible in the kernel log as `cannot set freq 48000 to ep 0x81`) and that re-sync is what you hear. Any moment a game leaves the sink idle for five seconds (a menu, a loading screen, a quiet scene where the engine tears down its stream) costs a dropout when audio resumes.

Valve do override this, but only for the Deck's internal cards. Both `valve-jupiter` and `valve-fremont` hardware profiles set `session.suspend-timeout-seconds` (3600 on card0, 0 on card1), and both match on `alsa.card_name = "HD-Audio Generic"`. A USB headset is a different card with a different name, matches neither rule, and inherits the 5 s default. `pw-dump` confirmed the property was absent on both Turtle Beach nodes before the fix.

The drop-in `wireplumber/51-turtle-beach-no-suspend.conf` sets `session.suspend-timeout-seconds = 0` on the Turtle Beach nodes. `suspend-node.lua` returns early on zero, before it ever arms the timer.

**Measured.** A/B, playing two seconds of silence to open the device and then sampling `state` while it sat idle:

| | t+4 s | t+6 s | t+10 s | t+36 s |
| --- | --- | --- | --- | --- |
| Without the drop-in | `idle` | `suspended` | `suspended` | - |
| With the drop-in | `idle` | `idle` | `idle` | `idle` |

Suspend lands between t+4 and t+6, which is the 5 s default. With the drop-in the node stays `idle` indefinitely.

`node.pause-on-idle` is a different mechanism and was already `false` on these nodes. It is not sufficient: the suspend hook fires on the `node-state-changed` event regardless of it.

**What it was not.** Both look plausible and cost time:

- USB autosuspend. `power/control` was already `on` for the dongle, and [hardware/usb/](../usb/README.md) pins `power/control=on` on every xHCI controller. It cannot runtime-suspend.
- The dongle dropping off the bus. Zero kernel USB events across a 69-minute play session (16:41:30 to 17:50:45) that included a reported dropout. The device never left the bus, so nothing at the USB layer was responsible.

## Usage

```
./install.sh              # install the drop-in (user-level, no root)
./install.sh --status     # reports drop-in, link speed and controller
./install.sh --uninstall
```

After any re-seat of the dongle, check `wpctl status`: WirePlumber picks a new default sink when the headset disappears and does not switch back when it returns. After a re-seat the default was `HDA ATI HDMI`, so game audio went to the TV silently. `wpctl set-default <id>` puts it back.

## What is installed

| Path | Purpose |
| --- | --- |
| `~/.config/wireplumber/wireplumber.conf.d/51-turtle-beach-no-suspend.conf` | `session.suspend-timeout-seconds = 0` for the Turtle Beach nodes |

## Persistence

The drop-in lives under `/home`, which is its own partition and untouched by SteamOS A/B updates. Nothing to keep-list. See [SteamOS persistence](../../README.md#steamos-persistence).

## Traps

**Power the headset off before re-seating the dongle.** With the headset on, the dongle is negotiating its 2.4 GHz link while the kernel is trying to enumerate it, and the failures are `-110` (`ETIMEDOUT`) blocking control transfers with a five-second timeout each, running back to back for ~90 s per attempt and stalling whatever else shares the controller. With the headset off the failures are `-22`/`-71` and finish inside a second.

**After plugging in with the headset on, wait three minutes. Do not re-plug.** Each failed high-speed attempt costs ~90 s and the dongle typically needs two before the full-speed retry sticks (2 min 46 s from first plug to working audio, measured 2026-08-22). The LED stays dark between attempts as well as during them, so it reads as dead. Every re-plug discards the attempt in flight and restarts the clock: three re-plugs is nine minutes of a device that was going to fix itself in three. Watch instead: `journalctl -k -f | rg 'usb 7-'`.

**A one-step mixer range means mid-recovery, not a broken volume control.** During a failed attempt the driver cannot read the volume range and falls back to a single step (`Warning! Unlikely small volume range (=1)`, `FU [PCM Playback Volume] ch = 1, val = 0/1/1`). A healthy enumeration reports `Limits: Playback 0 - 74`. It resolves itself when the successful attempt lands.

**`0e8d:0003` appearing first is normal.** On arrival the dongle enumerates as `0e8d:0003` (a MediaTek loader), drops off within a second, and comes back as `10f5:2242`. That pair is not a failure.

**12 Mbps is a retry symptom, not a bad port.** On a hot-plug the device enumerates at high speed first; only after the control transfers time out and the HID probe fails does the USB core reset the port and retry, landing at full speed. `not running at top speed` names the outcome, not the cause. On the current controller (`13:00.0`, USB 2.0-only) a cold boot negotiates 12 Mbps cleanly on the first try with nothing in the log, so 12 Mbps there is the normal state. Read `--status`'s speed against the controller: `install.sh --status` still keys its hint on the pre-renumber addresses (`11:00.4` clean, `0f:00.0` retry) and has not been updated for `13:00.0`.

**Full speed does not starve this stream.** 48 kHz stereo 24-bit out is 288 bytes/ms and the mono 16-bit mic in is 96 bytes/ms, against roughly 1023 bytes/ms available to a full-speed endpoint. The reason to want 480 Mbps is that it indicates a clean enumeration, not bandwidth. Full speed's 1 ms frames rather than 125 us microframes mean slightly coarser isochronous scheduling, a latency argument rather than a dropout one.

**A wedged dongle stalls its whole controller.** Every `-110` is a blocking control transfer and they run back to back for ~90 s, so anything sharing the xHCI controller freezes with it. Observed directly on `0f:00.0`: Steam Controller Puck and headset froze together and recovered together. That is why the dongle is alone on `13:00.0`; do not move it to the front ports, which are on `0f:00.0` with the Puck and the ITE device.

**Re-seating resets the default sink.** See Usage.

## Untested: quirks that might shorten the recovery

Not applied, recorded so they are not re-derived from scratch. All of them target the `-110` control-transfer timeouts, which are what makes each failed attempt cost 90 s rather than a second. Both parameters are writable at runtime as root, so each can be tried without a reboot: write, then re-seat the dongle.

| Knob | Value | Effect |
| --- | --- | --- |
| `/sys/module/usbcore/parameters/quirks` | `10f5:2242:gn` | `g` = `USB_QUIRK_DELAY_INIT`, `n` = `USB_QUIRK_DELAY_CTRL_MSG` |
| `/sys/module/snd_usb_audio/parameters/quirk_flags` | `0x10f5:0x2242:0x4100` | bit 8 `CTL_MSG_DELAY` (20 ms between control messages) + bit 14 `IGNORE_CTL_ERROR` |

Letter and bit assignments verified against [`drivers/usb/core/quirks.c`](https://github.com/torvalds/linux/blob/master/drivers/usb/core/quirks.c) and [`sound/usb/usbaudio.h`](https://github.com/torvalds/linux/blob/master/sound/usb/usbaudio.h) rather than from memory. Several widely-copied blog values are wrong.

Caveats:

- `usbcore` is built in on this kernel, not a module, so `/etc/modprobe.d` will not work for it. A permanent setting needs `usbcore.quirks=` on the kernel cmdline via a new `/etc/default/grub.d/*.cfg`, never by editing Valve's `grub-steamos`.
- `snd_usb_audio` is a module, so it can use `/etc/modprobe.d`, which is not on the atomic-update allowlist and needs both a keep entry and a boot self-heal.
- The `-110` timeouts come from the dongle not answering while its 2.4 GHz link is down. Delays and ignored errors may only make the driver more patient about a wait that still has to happen. Measure the recovery time before and after; do not assume.
- The first rule under Traps already avoids the storms, at zero risk and zero config. Try these only if that is not good enough.

## History

The hot-plug observation table, the controller trade-off reasoning from before the 2026-09-07 rework, and the 2026-08-22 recovery timeline are in [history.md](history.md).

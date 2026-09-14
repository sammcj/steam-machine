# Audio - history

Investigation narrative moved out of [README.md](README.md). Controller addresses here are as recorded at the time: the board has since renumbered `11:00.4` to `12:00.4`, and the dongle now lives alone on `13:00.0` as `7-1` (see [hardware/usb/](../usb/README.md)).

## Do not chase the port

Re-seating the dongle produces a trail of alarming kernel messages that are all consequences of one thing, and it is easy to read them backwards:

```
17:55:57  usb 1-4: new high-speed USB device number 12      <- 480M, correct
17:56:02  usb 1-4: 2:1: cannot set freq 48000 to ep 0x81
17:56:12  usb 1-4: 2:0: failed to get current value for ch 0 (-110)
17:57:24  usbhid 1-4:1.3: can't add hid device: -110
17:57:24  usb 1-4: USB disconnect, device number 12
17:57:24  usb 1-4: new full-speed USB device number 13      <- 12M is the RETRY
17:57:24  usb 1-4: not running at top speed; connect to a high speed hub
```

The device enumerates at high speed first. Only after the control transfers time out and the HID probe fails does the USB core reset the port and retry, and the retry lands at full speed. A 12 Mbps link here is a symptom of failed enumeration, not a bad port or a bad front-panel cable. The `-110` (`ETIMEDOUT`) transfers are the dongle failing to answer while its 2.4 GHz link to the headset is still down, the same window in which its LED has not lit yet.

## It takes the controller with it

Every `-110` above is a blocking control transfer with a five-second timeout, and they run back to back: 17:56:02 through 17:57:24, about 90 seconds. The Steam Controller Puck (`1-1`), the Logitech receiver (`1-7`) and the ITE device (`1-8`) all sat on the same xHCI controller (`0f:00.0`) as the dongle, so a stalled command queue took the input devices down with it. Observed directly: controller and headset froze together and recovered together.

Three other xHCI controllers on the board at the time, `11:00.3` (buses 3/4), `11:00.4` (buses 5/6) and `12:00.0` (bus 7), had nothing on them but root hubs. The dongle was moved to a rear port that enumerated as `5-2` on `11:00.4`.

## Link speed follows the controller, not the hot-plug

Every observation, in order:

| When | Port | Controller | Result |
| --- | --- | --- | --- |
| Cold boot | `1-2` | `0f:00.0` | 480 Mbps, no errors |
| Hot-plug | `1-3` | `0f:00.0` | fail, retry, 12 Mbps |
| Hot-plug | `1-4` | `0f:00.0` | fail, retry, 12 Mbps |
| Hot-plug | `5-2` | `11:00.4` | fail, retry, 12 Mbps |
| Cold boot | `5-2` | `11:00.4` | 12 Mbps, zero errors, first try |

That last row was predicted to come up at 480 and did not. It settled the question the other way: a cold boot on `11:00.4` enumerates at full speed cleanly, with no `-110`, no failed HID probe, no retry, nothing in the log at all. There is no failure to blame, so the fallback is not a failure. That controller's ports negotiate full speed with this dongle; `0f:00.0` negotiates high speed.

Two separate things were being conflated, and the error storms hid it:

- The `-110`/`-71` storms are the hot-plug, and they are what produce a retry at full speed. Powering the headset off before re-seating avoids them: with it off the failures are `-22`/`-71` and finish inside a second, with it on they are `-110` timeouts that run back to back for ~90 s and freeze whatever else shares the controller.
- The steady-state 12 Mbps on `5-2` is the port, and is silent and error-free.

Since full speed does not starve this stream, the trade-off at the time was:

- `11:00.4` at 12 Mbps: a wedged dongle cannot freeze the input devices. Chosen.
- `0f:00.0` at 480 Mbps: back on the same controller as the Steam Controller, Logitech receiver and ITE device, where a 90 s stall takes them all down.

Isolation is worth more than a link speed that is not a bottleneck. Revisit only if full speed turns out to cost something measurable: its 1 ms frames rather than 125 us microframes mean slightly coarser isochronous scheduling, which is a latency argument, not a dropout one.

The front-panel ports enumerate as `1-3` and `1-4` on `0f:00.0`, the controller the dongle was moved off. Convenience is on the front, isolation is on the rear.

## Recovery takes about three minutes, and re-plugging restarts the clock (2026-08-22)

The dongle was moved to a front port and appeared dead: no LED, nothing in `lsusb`, no card in `/proc/asound/cards`. It was not dead. It was mid-recovery, and every re-plug restarted that recovery from zero.

```
16:13:30  usb 1-3: USB disconnect, device number 3           <- pulled from the rear port
16:16:18  usb 1-4: new full-speed USB device number 6        <- 0e8d:0003, the firmware loader
16:16:18  usb 1-4: USB disconnect, device number 6
16:16:19  usb 1-4: new high-speed USB device number 7        <- 10f5:2242, attempt 1
16:17:36  usbhid 1-4:1.3: can't add hid device: -71
16:17:36  usb 1-4: USB disconnect, device number 7
16:17:37  usb 1-4: new high-speed USB device number 8        <- attempt 2
16:19:04  usbhid 1-4:1.3: can't add hid device: -110
16:19:04  usb 1-4: USB disconnect, device number 8
16:19:05  usb 1-4: new full-speed USB device number 9        <- attempt 3, works
```

It enumerates twice on arrival: first as `0e8d:0003` (a MediaTek loader), which drops off within a second and comes back as `10f5:2242`. That pair is normal and is not a failure.

Two full high-speed attempts failed before the full-speed retry stuck: 2 min 46 s from first plug to working audio, at roughly 90 s per attempt, the `-110` storm described above.

Nothing in that window looks like progress. The LED stays dark between attempts, not just during them, so the natural reading is "the dongle is dead" and the natural response is to re-plug, which discards the attempt in flight and starts another 90 s. Three re-plugs is nine minutes of a device that was going to fix itself in three.

Powering the headset off before re-seating still avoids the storms entirely and remains the better move. Once it is already plugged in with the headset on, waiting is the fix.

### The mixer looks broken while it is recovering

During a failed attempt the driver cannot read the volume range, and falls back to a single step:

```
usb 1-4: 2:0: cannot get min/max values for control 2 (id 2)
usb 1-4: Warning! Unlikely small volume range (=1), linear volume or custom curve?
usb 1-4: [2] FU [PCM Playback Volume] ch = 1, val = 0/1/1
```

A healthy enumeration reports `Limits: Playback 0 - 74`. `amixer -c <n>` showing a one-step range means the device is still mid-recovery; it resolves itself when the successful attempt lands.

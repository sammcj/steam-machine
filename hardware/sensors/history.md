# Sensors and RGB: investigation history

Chronological archive of the evidence behind [README.md](README.md), [smbus-reference.md](smbus-reference.md) and [hardware/rgb/](../rgb/README.md). The READMEs hold the conclusions; this file holds how they were reached.

## 2026-08-02: the FCH SMBus was blocked by ACPI, not misaddressed

The top-level README originally hypothesised that OpenRGB was talking to the wrong `i2c-piix4` port and so missed the Kingston Fury RAM. That was wrong. `i2c-piix4` loaded and registered zero adapters because of the `\GSA1.SMBI` OperationRegion conflict, so there were no ports to choose between and nothing on the DIMMs was reachable, RGB controllers at `0x60-0x67` included. `acpi_enforce_resources=lax` fixed both the DIMM temps and the OpenRGB detection at once. Details in [smbus-reference.md](smbus-reference.md).

## 2026-08-02: sensor labels derived by correlation

Labels in `sensors.d/steam-machine.conf` were derived by correlation, not guessed from board conventions. Method: sample every chip at idle, run 16 busy loops for 70 s, sample again, stop and sample once more.

| Reading  | Idle    | Load        | Cooling | Conclusion                          |
| -------- | ------- | ----------- | ------- | ----------------------------------- |
| `in0`    | 0.948 V | **1.236 V** | 0.636 V | **Vcore**, tracks load 1:1          |
| `temp3`  | 30 C    | **65 C**    | 34 C    | **CPU**, matches `Tctl` to 0.2 C    |
| `temp5`  | 30 C    | **42 C**    | 35 C    | **VRM**, rises with load, lagging   |
| `temp2`  | 39 C    | 38 C        | 38 C    | board / chipset / M.2 area          |
| `fan1`   | 1102    | **1679**    | 1180    | **AIO radiator fans**, ramps        |
| `fan3`   | 2220    | **3139**    | 2213    | **AIO pump**, too fast for a 120mm  |
| `fan5`   | 1548    | 1510        | 1544    | **case fan**, see note below        |
| `fan2`   | 0       | 0           | 0       | empty header                        |
| `temp1`  | 19 C    | 19 C        | 19 C    | unconnected, `ignore`               |
| `temp4`  | 22 C    | 22 C        | 22 C    | unconnected, `ignore`               |
| `temp6`  | 0 C     | 0 C         | 0 C     | unconnected, `ignore`               |

Fan numbering is the driver's, not the board silkscreen's, so the labels describe verified function rather than header names.

All three fan labels were re-confirmed the same day by an independent method: injecting duty on one `pwmN` at a time and watching every tach, rather than inferring from thermal response. It also pinned the `pwm` to `fan` pairing (`pwm1` to `fan1`, `pwm3` to `fan3`) and showed `fan5` responding to nothing. That last part was a symptom, not a property: the CPU_OPT header was in PWM mode with a 3-pin DC fan on it, so the fan saw a permanent 12 V and ignored every channel. The header was set to Voltage/DC on 2026-08-03 and `pwm5` now drives `fan5`. The full tach sweep and the DC stall that followed are in [hardware/coolercontrol/history.md](../coolercontrol/history.md).

Two further findings:

- **`gigabyte_wmi` is redundant.** Its `temp1` to `temp5` were byte-identical to `it8696` `temp1` to `temp5` at all three samples. It is the same IT8696E read over ACPI-WMI. It is `ignore`d so logs don't double-count. If `it87` is ever unavailable, comment that block out to get board temps back.
- **`in1` to `in6` are unscaled ADC rails.** Gigabyte's resistor dividers are unknown, so the volts are meaningless and `in5`/`in6` alarm permanently. Ignored rather than labelled with a guess.

`temp5`'s limits read `low = +0.0 C, high = -125.0 C`. That is the firmware's, not ours, and it is nonsense. Harmless; the reading itself is good.

## 2026-08-02: "/etc survives via the merge" retracted

An earlier version of the sensors notes said `/etc` simply survives A/B updates via the merge. It does not. Since SteamOS 3.6 only an allowlisted subset carries into a new image, and none of the four config files this subsystem installs was on it. The keep entry and `ensure_etc_config()` were added in response. See [README.md#persistence](README.md#persistence).

Verified by deleting `/etc/modprobe.d/steam-machine-sensors.conf` and `/etc/sensors.d/steam-machine.conf` and running `--boot`: both restored byte-identically, and `modprobe -c` parsed the `spd5118` softdep again.

## 2026-08-03: "i2c-dev is deliberately not loaded" retracted

The sensors notes had listed "`i2c-dev` is deliberately left unloaded" as one of three SPD write mitigations, on the basis that without `/dev/i2c-*` no userspace tool could reach the bus. SteamOS loads it itself via its own `/usr/lib/modules-load.d/ddcutil.conf` and `fwupd-i2c.conf`, so all 21 `/dev/i2c-*` nodes exist including the SPD bus at `/dev/i2c-2`, and `hardware/rgb/`'s udev rule grants `deck` a uaccess ACL on it. That leaves the `spd5118` binding as the only thing between a stray write and the SPD EEPROMs, and it is bypassable with `I2C_SLAVE_FORCE`. The `dmidecode -t 17` baseline is the real safety net.

## 2026-08-02: RGB, the GPU has no controller

The card is an XFX Mercury RX 9070 XT OC Gaming Edition (`RX-97TRGBBB9`), PCI `1002:7550`, subsystem `1eae:8811`. Cards OpenRGB does support (Sapphire Nitro+, ASUS TUF, Gigabyte AORUS, PowerColor Red Devil, all with RDNA4 entries compiled into the 1.0rc3 build installed here) carry a real RGB microcontroller on one of the I2C buses the GPU exposes. This card carries nothing. Measured across all six buses belonging to `0000:03:00.0`:

| Bus              | Name                         | Devices |
| ---------------- | ---------------------------- | ------- |
| `i2c-5`, `i2c-6` | `AMDGPU SMU 0` / `SMU 1`     | none    |
| `i2c-7` to `i2c-10` | `AMDGPU DM i2c hw bus 0` to `3` | none |

Reproduce with `i2cdetect -y -r 5` and so on (`-r` forces read-byte probes; see [smbus-reference.md](smbus-reference.md)); `install.sh --status` prints the bus list. Nothing on USB or hidraw belongs to the card either.

XFX's own description is "a full-length 5-volt ARGB element across the shroud" driven by a supplied sync cable. The strip is a dumb WS2812-style slave with an ARGB input, not a host-addressable device. Unconnected, it runs a hardcoded rainbow from a small onboard driver, which is what makes it look like something software ought to reach.

Upstream request [#5154](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5154) is for this exact card (it quotes subsystem `1EAE:8811`) and has sat open with its "device captures" section blank. There is nothing to capture.

## 2026-08-02: RGB, the abandoned SMBus writer plan

Before `hardware/rgb/` existed, a bespoke Python SMBus writer for the Fury DIMMs was designed in detail (`git log -- hardware/ram/` for the plan; the file was removed on 2026-09-14). None of it was built. The plan reads convincingly and was wrong on two counts:

- Its premise was that OpenRGB was picking the wrong `i2c-piix4` port. There were no ports at all, because of the ACPI conflict above. Fixed in `hardware/sensors/` after the plan was written.
- Its central safety rule was "never install or run OpenRGB on this machine". The opposite shipped: OpenRGB reaches the DIMMs fine once the bus exists, and Static mode commits to the controller so it survives OpenRGB exiting.

The durable content from it (address and register maps, ioctl reference, the kfrgb `--simulation` and `assert` warnings) moved to [smbus-reference.md](smbus-reference.md).

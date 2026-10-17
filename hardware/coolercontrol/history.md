# CoolerControl: investigation history

Chronological archive behind [README.md](README.md). Label derivation for the IT8696E channels is in [hardware/sensors/history.md](../sensors/history.md#2026-08-02-sensor-labels-derived-by-correlation); this file holds the PWM sweep that confirmed it and the case fan work that followed.

## 2026-08-02: proving which tach is which fan

Nothing in sysfs says which `fanN` is on which physical header; the driver numbers registers, not connectors. The correlation labels from the sensors work were confirmed by driving one `pwmN` at a time and watching every tach, with `pwmN_enable` set to `1` (manual) and put back to `2` afterwards.

Measured at idle:

| tach   | 0% duty  | 24%  | 100% | driven by | reading                                    |
| ------ | -------- | ---- | ---- | --------- | ------------------------------------------ |
| `fan1` | 0        | 482  | 1196 | `pwm1`    | stops dead, so a fan                       |
| `fan3` | **1516** | 1912 | 2419 | `pwm3`    | responds but never stops, so a pump        |
| `fan5` | 1548     | 1544 | 1548 | nothing   | 3-pin fan on a PWM-mode header, see below  |
| `fan2` | 0        | 0    | 0    | none      | unpopulated header                         |

Two of the three fall out of this without touching the case. `fan1` is the only channel that reaches a true 0 rpm, so it is a fan. Holding `pwm3` at 0 for a minute leaves `fan3` parked at 1516 rpm indefinitely, and a fan on a PWM header cannot do that; only a pump has a floor it will not drop below while still tracking duty. Radiator-vs-case for `fan1` needed one physical check: pulse `pwm1` between 0 and 255 and feel the radiator and the rear grille. Confirmed radiator.

Airflow by hand turned out to be a poor signal for `pwm3`. The pump's spin-down takes longer than the ~5 s you can hold a hand there, and it moves no air. Trust the 0%-floor test instead.

The sweep also found the `pwm4` one-way trip recorded under [README.md#traps](README.md#traps). `pwm2` behaves and can be put back.

The recipe originally hardcoded `hwmon4`. hwmon numbering is probe-order and shifts between boots (`it8696` was `hwmon9` and came back as `hwmon5` after the next reboot; `hwmon4` became `drivetemp`), so the hardcoded path would have swept PWM on the wrong chip. Fixed 2026-08-03 to resolve by chip name.

## 2026-08-03: the case fan, fixed, then stalling

The table above was measured while the CPU_OPT header was in PWM mode with what turned out to be a 3-pin (DC) fan on it. A 3-pin fan ignores the PWM pin and sees a permanent 12 V, which is exactly the observed signature: ~1545 rpm regardless of duty, unresponsive to all five channels. The header was then set to Voltage/DC in BIOS.

That made it controllable and introduced a new failure. In DC mode the duty is the voltage, and the BIOS was driving that header at ~20%, roughly 2.4 V. That is below the fan's start-up voltage, so from a standstill it never spins:

```
fan5 = 0 rpm      while pwm5 = 20-26%     <- stalled, not idle
```

Measured directly: forcing `pwm5` to 255 started it at 1513 rpm, and handing control back to the BIOS (`pwm5_enable = 2`) left it running at 1537-1562 rpm. A DC fan needs far more voltage to break stiction than to keep turning, so once started it sustains at a duty it could never have started from.

Resolved by raising the minimum duty to 30% in Smart Fan 6. Verified across a cold boot: `fan5` comes up at 586 rpm on 30% duty, where it had been reading 0 rpm at 20-26%. So the start threshold sits between 26% and 30%, and the floor is set at the first value observed to work rather than comfortably above it.

Reverting to PWM mode was rejected: at PWM the fan is stuck at full and is a permanent contributor to the idle noise floor of a living-room machine.

## 2026-08-02: verified on-machine

Detected: `k10temp` (CPU package + `Tccd`), both `amdgpu` devices (edge/junction/mem, fan, load, power, clocks), `nvme`, both MX500s via `drivetemp`, `it8696` (6 temps, 5 fan channels), `gigabyte_wmi`, `acpitz` and the r8169 PHY. Values matched `sensors`: `fan1` 1081 RPM, `fan3` 2220 RPM, `fan5` 1548 RPM at idle.

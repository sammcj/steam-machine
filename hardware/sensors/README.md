# Hardware sensors

Status: working. Fan RPM, Vcore, VRM temp, SATA SSD temps and DDR5 DIMM temps all read; labels verified by correlation.

```bash
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh              # full install
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --no-smbus   # skip the boot param
./install.sh --status
./bin/sensors-report.sh          # what is covered, what is missing
./bin/sensors-report.sh --raw    # plus raw sysfs values
./bin/spd-check.sh               # DIMM identity vs baseline, safe to run any time
```

## What it does

Full temperature, fan and voltage coverage on SteamOS 3.8 (kernel 6.18.42), for thermal logging while gaming. Out of the box `sensors` reports CPU package temp, GPU temps, NVMe and the NIC PHY. Everything else on this board is invisible, for three unrelated reasons:

| Missing                          | Why                                                      | Fix                          |
| -------------------------------- | -------------------------------------------------------- | ---------------------------- |
| Fan RPM, Vcore, VRM temp         | ITE IT8696E Super I/O has no in-tree driver              | out-of-tree `it87`           |
| SATA SSD temps (2x MX500)        | `drivetemp` exists in the kernel but nothing autoloads it | `modules-load.d`             |
| DDR5 DIMM temps                  | FCH SMBus blocked by an ACPI resource conflict           | `acpi_enforce_resources=lax` |

### The it87 driver

Vendored from [frankcrawford/it87](https://github.com/frankcrawford/it87) (commit in `it87/upstream/UPSTREAM_COMMIT`), the maintained fork; the `hwmon`-tree `it87` does not know this chip generation. No source changes were needed. The chip is detected natively:

```
it87: Found IT8696E chip at 0xa40 [MMIO at 0x00000000fe100000], revision 0
```

The driver found the chip via MMIO, which is why it works under `acpi_enforce_resources=strict`: unlike the SMBus, it never hit a conflict.

The driver only reads here. Fan curves stay under BIOS control; nothing writes `pwmN_enable`.

### The FCH SMBus and DIMM temps

The firmware declares an ACPI OperationRegion (`\GSA1.SMBI`) over the SMBus I/O ports `0x0B00-0x0B0F`. Under the kernel default `acpi_enforce_resources=strict`, `i2c-piix4` loads and registers zero adapters, so the machine has no SMBus at all and nothing on the DIMMs is reachable. `acpi_enforce_resources=lax` downgrades the refusal to a warning and the adapters appear. It is a boot parameter only. Platform detail, address maps and safe probing rules are in [smbus-reference.md](smbus-reference.md).

AM5 has no hardware SPD write protection (see [smbus-reference.md](smbus-reference.md#no-hardware-spd-write-protection)), and on DDR5 the module temperature sensor lives inside the SPD hub at `0x50-0x57`. Reading DIMM temps means talking to the address range that can brick the RAM. Two things mitigate that here:

1. **`softdep i2c_piix4 post: spd5118`** (`modprobe.d/`). While `spd5118` holds `0x50-0x57`, userspace `ioctl(I2C_SLAVE)` on them returns `EBUSY` and `i2cdetect` prints `UU`. Listing `spd5118` in `modules-load.d` alone is not enough: `i2c-piix4` is autoloaded by PCI matching and could win the race, leaving a window where the hubs are exposed and unclaimed. `softdep post` loads `spd5118` inside `i2c_piix4`'s own modprobe, before control returns to userspace. Never unbind it. It is bypassable with `I2C_SLAVE_FORCE`, so treat mitigation 2 as the real safety net.
2. **An SPD baseline** captured with `dmidecode -t 17` before the bus was ever exposed, committed at `baseline/dmidecode-t17.txt`. `bin/spd-check.sh` diffs the live DMI against it. A change in size, speed, part number or serial is the early warning that SPD has been corrupted. `dmidecode` reads firmware tables and generates zero bus traffic.

`i2c-dev` is loaded by SteamOS itself, so all `/dev/i2c-*` nodes exist including the SPD bus at `/dev/i2c-2`. It is not a mitigation and cannot be made one.

### Sensor labels

Labels in `sensors.d/steam-machine.conf` were derived by correlation under load, then re-confirmed by driving each `pwmN` and watching every tach. Evidence tables are in [history.md](history.md#2026-08-02-sensor-labels-derived-by-correlation). Fan numbering is the driver's, not the board silkscreen's, so the labels describe verified function rather than header names.

| `it8696`  | Label                          | Notes                                                  |
| --------- | ------------------------------ | ------------------------------------------------------ |
| `in0`     | Vcore                          | tracks load 1:1                                        |
| `temp2`   | board / chipset / M.2 area     |                                                        |
| `temp3`   | CPU                            | matches `Tctl` to 0.2 C                                |
| `temp5`   | VRM                            | firmware limits read `low +0.0 C, high -125.0 C`, nonsense, harmless |
| `fan1`    | AIO radiator fans              | `pwm1`                                                 |
| `fan3`    | AIO pump                       | `pwm3`; never drops below 1516 rpm                     |
| `fan5`    | case fan                       | `pwm5`, CPU_OPT header in DC mode, 30% minimum duty    |
| `fan2`, `fan4` | empty headers             | ignored                                                |
| `temp1`, `temp4`, `temp6` | unconnected     | ignored                                                |
| `in1` to `in6` | unscaled ADC rails        | Gigabyte's dividers unknown, `in5`/`in6` alarm permanently, ignored |
| `gigabyte_wmi` (all) | duplicate of `it8696` | same IT8696E over ACPI-WMI, byte-identical; ignored. If `it87` is ever unavailable, comment that block out to get board temps back |

## Usage

`install.sh` is idempotent. It caches the built module under `~/.cache/steam-machine-sensors/`, keyed by kernel version and a hash of the vendored source, so re-running it is a file copy rather than a rebuild.

`--status` reports the keep entry, lists any missing `/etc` file, and flags the two update failure modes under [Traps](#traps).

## What is installed

```
install.sh                     build, install, configure, load
bin/sensors-report.sh          full inventory + coverage gaps
bin/spd-check.sh               DIMM identity vs baseline
baseline/dmidecode-t17.txt     pre-SMBus SPD record
it87/upstream/                 vendored driver source + UPSTREAM_COMMIT
modules-load.d/                drivetemp, spd5118, it87
modprobe.d/                    spd5118 load-order hardening
default-grub.d/                acpi_enforce_resources=lax
sensors.d/                     labels (see table above)
systemd/                       restores it87 after SteamOS A/B updates
atomic-update.conf.d/          allowlists the /etc config so an A/B update keeps it
```

| Piece                                   | Lives in                                             |
| --------------------------------------- | ---------------------------------------------------- |
| `drivetemp`, `spd5118`, `it87` autoload | `/etc/modules-load.d/`                               |
| `spd5118` load-order hardening          | `/etc/modprobe.d/`                                   |
| labels, `set` statements                | `/etc/sensors.d/` + `lm_sensors.service`             |
| `acpi_enforce_resources=lax`            | `/etc/default/grub.d/` then `/efi/EFI/steamos/grub.cfg` |
| `it87.ko`                               | `/usr/lib/modules/<kver>/updates/`                   |

`lm_sensors.service` runs `sensors -s` on boot, which is what applies the `set fanN_min 0` lines. Without it the IT8696E keeps its 10 RPM default minimums and alarms permanently. Labels and `ignore` need no such step.

## Persistence

Only an allowlisted subset of `/etc` survives a SteamOS A/B update; see [SteamOS persistence](../../README.md#steamos-persistence). The default list covers the unit and its enable symlink but none of the four config files this subsystem installs:

| Path                    | Carries what                          | Consequence if lost                                                        |
| ----------------------- | ------------------------------------- | -------------------------------------------------------------------------- |
| `/etc/modprobe.d/`      | `softdep i2c_piix4 post: spd5118`     | safety interlock gone on a bus `acpi_enforce_resources=lax` has opened     |
| `/etc/default/grub.d/`  | `acpi_enforce_resources=lax`          | `i2c-piix4` registers zero adapters; no SMBus at all                       |
| `/etc/modules-load.d/`  | `it87`, `drivetemp` autoload          | no fan RPM / SSD temps                                                     |
| `/etc/sensors.d/`       | verified labels + `set` thresholds    | raw `temp1` names, default 10 RPM fan alarms                               |

Two fixes, both in place:

1. `atomic-update.conf.d/steam-machine-sensors.conf` allowlists those four specific files. `/etc/default/grub.d` in particular is not ours to freeze as a directory.
2. `ensure_etc_config()` runs at the top of `do_boot()` and reinstalls any of them that is missing or modified. It runs before `load_modules()` so the softdep is in place before `i2c_piix4` comes up, and needs no `unlock_rootfs`: `/etc` is an overlayfs with its upper layer in `/var`, writable even when `steamos-readonly` is enabled.

The grub drop-in is deliberately not in `ensure_etc_config()`. Restoring the file is only half the job, since `grub.cfg` must be regenerated before it reaches the kernel; `do_boot()` handles it separately (see Traps).

A/B updates also replace the whole `/usr` tree, taking `it87.ko` with it. `steam-machine-sensors.service` runs `install.sh --boot` at boot, which restores the module from the cache under `/home` (a sub-second file copy) and only rebuilds when the kernel version has changed.

## Traps

- **A kernel bump forces an `it87` rebuild**, which needs `linux-neptune-*-headers` from pacman and therefore the network. `--boot` retries 5 x 30 s, but if the matching headers are not in the repo yet, or the new kernel breaks the driver's build, fan RPM / Vcore / VRM temp are gone until the vendored source is updated. Everything else keeps working since the other drivers are in-tree. Same exposure as the MT7902 Bluetooth driver.
- **An update may write a canned `grub.cfg`** for the slot it installs into rather than regenerating it from `grub-mkconfig`. If it regenerates, the drop-in in `/etc/default/grub.d/` is sourced and the parameter survives; if not, the parameter is silently dropped and DIMM temps disappear. `--boot` detects exactly this (drop-in present, parameter absent from `/proc/cmdline`) and regenerates `grub.cfg`. That fixes the next boot; the boot it detects on still has no SMBus.
- **No `force_id`** is set, and none should be. `force_id` makes the driver write Super I/O registers of a chip it has misidentified. The IT8696E is detected natively.
- **Never unbind `spd5118`.** It is the only thing making userspace writes to the SPD EEPROMs return `EBUSY`. See [smbus-reference.md](smbus-reference.md).
- **Never run `i2cdetect -y <bus>` bare.** Use `i2cdetect -y -r <bus> <first> <last>`. See [smbus-reference.md](smbus-reference.md).
- **SATA enumeration is not stable across reboots**, so `drivetemp-scsi-0-0` and `-1-0` can swap. Both are labelled `SATA SSD`; use `bin/sensors-report.sh` to map an instance to `/dev/sdX` and its model.
- **`pwm4` reads 0%** with no corresponding fan. Either an unused header or a header whose tach is not wired. Do not sweep it; see [hardware/coolercontrol/](../coolercontrol/README.md#traps).
- **`fan5` reading 0 rpm is a stall, not idle.** It is a 3-pin DC fan; below roughly 30% duty the voltage is under its start-up threshold. Detail in [hardware/coolercontrol/](../coolercontrol/README.md#traps).
- **PSU telemetry**: none. The Corsair SF850 is not a digital (`corsairpsu`) unit.

## History

Correlation evidence, the retracted `i2c-dev` and `/etc` merge claims, and the RGB bus scans are in [history.md](history.md).

## References

- [frankcrawford/it87](https://github.com/frankcrawford/it87), IT8696E support
- `Documentation/hwmon/it87.rst`, `drivetemp.rst`, `spd5118.rst` in the kernel tree
- `acpi_enforce_resources`: `Documentation/admin-guide/kernel-parameters.txt`

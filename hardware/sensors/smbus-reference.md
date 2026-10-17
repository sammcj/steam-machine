# SMBus and I2C on AM5

Platform facts for the FCH SMBus on the B850M FORCE WIFI6E V2. Referenced by [hardware/sensors/](README.md) (DIMM temps over `spd5118`) and [hardware/rgb/](../rgb/README.md) (Kingston Fury RGB controllers on the same bus).

## The bus is blocked by ACPI out of the box

This is the reason a tool "doesn't detect" RAM on this board. The firmware declares an OperationRegion (`\GSA1.SMBI`) over `0x0B00-0x0B0F`, and the kernel default `acpi_enforce_resources=strict` makes `i2c-piix4` back off rather than share it. The module loads and registers **zero** adapters:

```
ACPI Warning: SystemIO range 0x0B00-0x0B08 conflicts with OpRegion
              0x0B00-0x0B0F (\GSA1.SMBI) (20250404/utaddress-204)
ACPI: OSL: Resource conflict; ACPI support missing from driver?
```

Boot with `acpi_enforce_resources=lax` to get them. Installed by [hardware/sensors/](README.md). It is a boot parameter only and is not settable at runtime; the kernel does not expose it under `/sys/module/acpi/parameters/`.

Once it works, `i2c-piix4` registers **several** adapters (`SMBus PIIX4 adapter port N at 0bXX`). Only one carries the DIMMs.

## Finding the DIMM port without bus traffic

List what the SPD driver bound: `ls /sys/bus/i2c/drivers/spd5118/` returns entries like `0-0050`, `0-0051`, where the prefix is the bus number. Kernel patches from mid-2024 auto-instantiate `spd5118` on the correct piix4 port, so this is authoritative. Anything else on the DIMMs, including the Fury RGB controllers at `0x60-0x67`, is on that same bus. On this machine it is `/dev/i2c-2`.

`i2c-dev` is loaded by SteamOS itself, via `/usr/lib/modules-load.d/ddcutil.conf` and `fwupd-i2c.conf`, so every `/dev/i2c-*` node exists including the SPD bus. Nothing here has to opt in and nothing here can opt out.

## No hardware SPD write protection

Intel's `i2c-i801` honours an SPD write disable bit in the SMBus host config register (`SMBHSTCFG_SPD_WD`) that BIOS can set, blocking host writes to `0x50-0x57` in hardware. `i2c-piix4` has no equivalent and calls `i2c_register_spd_write_enable()` unconditionally. The DDR5 SPD EEPROMs here are always writable from the host, so any tool that scans or writes SMBus can kill the RAM.

What stands in the way:

- `spd5118` (hwmon) binds the DDR5 SPD hubs at `0x50-0x57`. While bound, `ioctl(I2C_SLAVE)` on those addresses returns `EBUSY`, and `i2cdetect` prints `UU` for them. That is the main protection. Never unbind it. It is bypassable with `I2C_SLAVE_FORCE`, which is what the tools warned about below use.
- On DDR5 the module temperature sensor lives **inside** the SPD hub, so anything reading DIMM temps is talking to `0x50-0x57`. Through the `spd5118` driver that is fine. Through a userspace tool on `/dev/i2c-*` it is not. On DDR4 the sensor was a separate device at `0x18-0x1F`.
- Never run `i2cdetect -y <bus>` bare. Its auto mode quick-writes to every address outside `0x30-0x37` and `0x50-0x5F`. Restrict it and force read-byte probes: `i2cdetect -y -r <bus> <first> <last>`.
- `dmidecode -t 17` enumerates the DIMMs with zero bus traffic. A baseline is committed at `baseline/dmidecode-t17.txt` and `bin/spd-check.sh` diffs the live output against it. A change in reported size, speed, part number or serial is the early warning that SPD has been corrupted.

## Address map (host SMBus)

| Address range | Device |
| --- | --- |
| `0x48-0x4F` | DDR5 PMIC |
| `0x50-0x57` | SPD5118 hub, including the module thermal sensor |
| `0x60-0x67` | Kingston Fury RGB MCU, one per slot |

Slot index is the same in both ranges: the module whose SPD is at `0x51` has its LED controller at `0x61`. On a typical two-DIMM install in the A2/B2 slots that is `0x61` and `0x63`.

## Kingston Fury RGB MCU register map

Sources: OpenRGB `KingstonFuryDRAMController.h` (merged via [MR !2435](https://gitlab.com/CalcProgrammer1/OpenRGB/-/merge_requests/2435)), [kfrgb](https://github.com/KeyofBlueS/kfrgb), the [topalovic gist](https://gist.github.com/topalovic/190ec9cd62b51270e7e273ecbcb134d9), and OpenRGB issue #2879.

| Register | Meaning | Value for off |
| --- | --- | --- |
| `0x08` | Transfer control | `0x53` to begin, `0x44` to commit |
| `0x09` | Mode | `0x00` (static) |
| `0x20` | Brightness, `0x00` to roughly `0x64` | `0x00` |
| `0x31` `0x32` `0x33` | Static mode R, G, B | `0x00` each |

The `0x53` / `0x44` bracket is ASCII `S` and `D`. Every write sequence must be wrapped in it or the module ignores the changes.

Identification, read only:

- The ASCII signature `F` `U` `R` `Y` (`46 55 52 59`) lives at byte offsets `0x02` to `0x05`, and the model code at offset `0x07`.
- OpenRGB reaches them with SMBus **read-word** at registers `0x01` to `0x04` and `0x06`, taking the **high byte** of each result (`res >> 8`). Its `FURY_REG_MODEL = 0x06` constant is therefore off by one from the actual byte offset. kfrgb reaches the same bytes with an I2C block read and indexes `0x02-0x05` and `0x07` directly. Both agree on the underlying layout.
- Copy one of those two access patterns. A plain read-byte at `0x02` is untested on this controller.
- OpenRGB writes `0x08 = 0x53` before probing and uses that write failing as its "no DIMM here" test, so it writes a data byte to a device it has not identified yet. kfrgb reads first and only falls back to the bracketed probe if the signature does not match.

Model codes: `0x10` Beast DDR5, `0x11` Renegade DDR5, `0x12` Beast RGB White DDR5, `0x15` Beast2 DDR5. Code `0x13` is seen in the wild and not classified upstream. The kit here is `KF560C36BBE2AK2-32`.

Inter-write delays differ between implementations (10 ms OpenRGB, 15 ms kfrgb, 20 ms gist) and none explains why. Maximum brightness is `0x63` in the gist and `0x64` in kfrgb.

Settings do not survive a power cycle: no implementation exposes a save-to-flash command, and the `0x53`/`0x44` pair only brackets a transfer. OpenRGB's Static mode on the IT5711 motherboard controller is a different case, see [hardware/rgb/](../rgb/README.md).

## Tools that write when they say they do not

- **kfrgb**: `--simulation` is not a dry run. `i2cset_retry()` skips the simulation branch whenever `detection` is set, so the detection pass writes for real regardless of the flag. Detection also runs a full-bus `i2cdetect -y` and **unbinds `spd5118`** to make the scan see everything. Read its source for the constants; do not run it on this machine.
- **Python guards**: an address range check must be an explicit `if not (0x60 <= addr <= 0x67): raise SystemExit(...)`, never `assert`. `assert` is stripped by `python -O` and `PYTHONOPTIMIZE=1`.

## SMBus ioctl reference

Everything needed to talk to `/dev/i2c-N` without `i2c-tools`. Constants from `linux/i2c-dev.h` and `linux/i2c.h`.

```
I2C_SLAVE                0x0703   /* set target address, fails EBUSY if a driver owns it */
I2C_SLAVE_FORCE          0x0706   /* do not use */
I2C_FUNCS                0x0705   /* query adapter capabilities */
I2C_SMBUS                0x0720   /* perform a transfer */

I2C_SMBUS_WRITE          0
I2C_SMBUS_READ           1

I2C_SMBUS_BYTE_DATA      2
I2C_SMBUS_WORD_DATA      3
I2C_SMBUS_I2C_BLOCK_DATA 8

union i2c_smbus_data { u8 byte; u16 word; u8 block[34]; };
struct i2c_smbus_ioctl_data { u8 read_write; u8 command; u32 size; union i2c_smbus_data *data; };
```

The struct has two padding bytes between `command` and `size`, and the pointer is 8-byte aligned on x86-64. `ctypes` handles both if you declare the fields in order.

```python
import ctypes, fcntl

I2C_SLAVE, I2C_SMBUS = 0x0703, 0x0720
SMBUS_WRITE, SMBUS_READ = 0, 1
BYTE_DATA, WORD_DATA = 2, 3

class SmbusData(ctypes.Union):
    _fields_ = [("byte", ctypes.c_uint8),
                ("word", ctypes.c_uint16),
                ("block", ctypes.c_uint8 * 34)]

class SmbusIoctl(ctypes.Structure):
    _fields_ = [("read_write", ctypes.c_uint8),
                ("command", ctypes.c_uint8),
                ("size", ctypes.c_uint32),
                ("data", ctypes.POINTER(SmbusData))]

def _xfer(fd, read_write, command, size, data):
    fcntl.ioctl(fd, I2C_SMBUS,
                SmbusIoctl(read_write, command, size, ctypes.pointer(data)))

def read_word(fd, reg):
    d = SmbusData()
    _xfer(fd, SMBUS_READ, reg, WORD_DATA, d)
    return d.word

def write_byte(fd, reg, val):
    d = SmbusData()
    d.byte = val
    _xfer(fd, SMBUS_WRITE, reg, BYTE_DATA, d)
```

Select the address with `fcntl.ioctl(fd, I2C_SLAVE, addr)` after the range check, and let `OSError` with `errno.EBUSY` propagate rather than retrying with `I2C_SLAVE_FORCE`.

The signature check, matching OpenRGB's access pattern:

```python
sig = bytes((read_word(fd, r) >> 8) & 0xFF for r in range(1, 5))   # -> b"FURY"
model = (read_word(fd, 0x06) >> 8) & 0xFF                          # -> 0x10/0x11/0x12/0x15
```

## References

- [OpenRGB issue #4934](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/4934), open DDR5 SPD corruption meta-issue
- [ArchWiki: I2C](https://wiki.archlinux.org/title/I2C)
- `acpi_enforce_resources`: `Documentation/admin-guide/kernel-parameters.txt`
- `Documentation/hwmon/spd5118.rst` in the kernel tree

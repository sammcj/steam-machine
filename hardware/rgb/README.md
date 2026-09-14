# RGB lighting (off)

Status: working. Motherboard (ITE IT5711) and Kingston FURY DDR5 LEDs are blanked via OpenRGB Static mode and stay off across reboots and A/B updates. The GPU shroud strip is on the board's ARGB header via the XFX sync cable (connected 2026-09-14) and blanks with the rest.

```sh
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh
./install.sh --status
ARGB_LEDS=128 ./bin/rgb-off.sh          # if the GPU strip turns out longer than 64 LEDs
./bin/rgb-off.sh --colour FF0000        # find the real LED count by eye
```

## What it does

RGB is tacky and distracting in a living room. This subsystem turns every LED in the build off and keeps it off.

### The GPU has no RGB controller

The XFX Mercury RX 9070 XT (`RX-97TRGBBB9`, PCI `1002:7550`, subsystem `1eae:8811`) carries no RGB microcontroller on any of its six I2C buses, and nothing on USB or hidraw belongs to it. OpenRGB will never detect it as a GPU. The shroud strip is a dumb WS2812-style slave with an ARGB input, driven by a supplied sync cable; unconnected, it runs a hardcoded rainbow from a small onboard driver. Bus scan evidence and the upstream issue are in [hardware/sensors/history.md](../sensors/history.md#2026-08-02-rgb-the-gpu-has-no-controller).

Fix (done 2026-09-14): the XFX sync cable is plugged into one of the three **ARGB_V2** headers on the B850M FORCE WIFI6E V2 (3-pin 5V/Data/GND, 4-pin body with position 3 keyed out, 3 A and 256 LEDs max per header). The strip then becomes a zone of the controller OpenRGB already detects:

```
1: B850M FORCE WIFI6E V2   IT5711-GIGABYTE V1.0.29.6
   Zones: ARGB_V2_1 ARGB_V2_2 ARGB_V2_3 LED_C
```

`bin/rgb-off.sh` sizes and blanks all three ARGB headers, so it does not matter which one the cable ends up in.

A dumb ARGB strip reports nothing back, so its length cannot be read, only declared. `ARGB_LEDS` defaults to 64. Overshooting is harmless (surplus bytes clock off the end of the chain and are dropped); undershooting leaves the tail of the strip lit. The ceiling is 256.

### Static, not Direct

The IT5711 supports both. Direct is host-driven: the controller holds the last frame it was sent and nothing else, so it depends on something still running. Static is committed to the controller and survives OpenRGB exiting, the session ending, and a power cycle.

Everything here uses Static. The systemd units are a safety net for the case where firmware reasserts its own defaults, not the mechanism, which is why a failure in either is cosmetic and must never block boot.

### Access control, and why the shipped rules are not used

OpenRGB needs non-root access to the ITE HID node and, for the RAM, to the FCH SMBus. Upstream ships a 158 KB `60-openrgb.rules` covering every device the project has ever supported. There is a copy on this machine at `/usr/lib/udev/rules.d/60-openrgb.rules`. It is not used here, for two reasons.

It is in `/usr` and owned by no package. `pacman -Qo` reports no owner and the file is `deck:deck`; it was dropped there by hand. `/usr` is the one tree a SteamOS A/B update replaces wholesale.

It grants uaccess to every I2C bus on the system:

```
KERNEL=="i2c-[0-99]*", TAG+="uaccess"
```

On this board that includes the FCH SMBus, where the DDR5 SPD EEPROMs sit at `0x50-0x57` and are permanently host-writable (AM5 has no hardware SPD write protection; see [smbus-reference.md](../sensors/smbus-reference.md#no-hardware-spd-write-protection)). Handing that to every process in the seat session, forever, to light up a graphics card is a bad trade.

`udev.rules.d/60-steam-machine-rgb.rules` replaces it with two explicit stanzas and installs to `/etc`. Each stanza carries a distinguishing tag (`Gigabyte_RGB_Fusion_2_USB`, `Steam_Machine_SMBus`) so the narrowing can be proven rather than assumed. Otherwise upstream's blanket rule would mask a failure here:

```sh
udevadm test /sys/class/hidraw/hidraw5 | grep Gigabyte_RGB_Fusion_2_USB
udevadm test /sys/class/i2c-dev/i2c-2  | grep Steam_Machine_SMBus
```

### `--no-i2c`, and why it needs `--drop-upstream-rules`

`./install.sh --no-i2c` omits the SMBus stanza entirely. The RAM's RGB then becomes unreachable, but since Static persists in the controller, RAM that has already been blanked once stays blanked. That is the safer end state: run the default install, confirm the LEDs are out, then drop the standing SPD exposure.

`--no-i2c` alone does nothing while `/usr/lib/udev/rules.d/60-openrgb.rules` exists. Its blanket rule re-grants every bus regardless of what this repo installs. Verified: with the stanza correctly stripped from the installed rule, `/dev/i2c-2` still carried the ACL and OpenRGB still detected the RAM. `--no-i2c` therefore warns when it is being overridden, and `--status` reports the upstream file as `PRESENT ... overrides --no-i2c`. The full sequence:

```sh
sudo -A ./install.sh                        # blank everything, RAM included
sudo -A ./install.sh --drop-upstream-rules  # remove the catch-all (backed up)
sudo -A ./install.sh --no-i2c               # now actually effective
```

`--drop-upstream-rules` is never part of a normal install: it deletes a file this repo did not create. It refuses if pacman turns out to own it, copies it to `~/.cache/steam-machine-rgb/` first, and unlocks the rootfs only for that one operation. OpenRGB then reaches only the two devices named in our own rule, which would silently drop any RGB peripheral added later.

### No group changes, and no `hid` group

There is no `hid` group on this system. `/dev/hidraw*` is `root:root 0660` with access granted by a POSIX ACL, not group membership. An `i2c` group does exist (gid 964) and `deck` is not in it. Adding it would be strictly worse than the udev rule: group membership is unconditional and machine-wide, whereas `uaccess` grants the ACL only to whoever owns the active seat and revokes it on logout. `/etc/group` is on the SteamOS keep list, so a group change would persist; it is just the wrong tool. Verify with `getfacl /dev/hidraw5`.

## Usage

Every OpenRGB invocation prints an HTML block saying the udev rules are not installed. False positive: the Flatpak sandbox has its own `/usr` and cannot see the host's rules files. `rgb-off.sh` filters it. Detection working at all is the proof the rules are in place.

```sh
systemctl status steam-machine-rgb.service
systemctl --user status steam-machine-rgb-off.service
```

## What is installed

| Unit                             | Scope  | Job                                        |
| -------------------------------- | ------ | ------------------------------------------ |
| `steam-machine-rgb.service`      | system | `install.sh --boot`, put `/etc` back       |
| `steam-machine-rgb-off.service`  | user   | `rgb-off.sh --boot`, blank the LEDs        |

Split because OpenRGB is a per-user Flatpak reached through the seat's uaccess ACL: root cannot `flatpak run` it, and the `/etc` repair cannot be done without root. The user unit polls for up to 60 s because the ACL is applied as the seat session activates, which races it.

## Persistence

Only an allowlisted subset of `/etc` survives a SteamOS A/B update; see [SteamOS persistence](../../docs/steamos-persistence.md).

| Path                                                | Reboot | SteamOS A/B update      |
| --------------------------------------------------- | ------ | ----------------------- |
| `/etc/udev/rules.d/60-steam-machine-rgb.rules`      | yes    | only via the keep entry |
| `/etc/udev/rules.d/.steam-machine-rgb-i2c`          | yes    | only via the keep entry |
| `/etc/atomic-update.conf.d/steam-machine-rgb.conf`  | yes    | yes (default keep list) |
| `/etc/systemd/system/steam-machine-rgb.service`     | yes    | yes (default keep list) |
| `~/.config/systemd/user/...`, this repo             | yes    | yes (`/home` untouched) |
| `/usr/lib/udev/rules.d/60-openrgb.rules`            | yes    | no, wiped               |

The keep entry names specific files since SteamOS ships its own rules into `/etc/udev/rules.d`.

`install.sh --boot` reinstalls the `/etc` files if they are missing or modified, so the subsystem self-heals even if the keep entry itself was absent when an update ran. It also reloads udev and re-triggers the affected subsystems: a rules reload alone only affects the next uevent, so without the trigger a restored rule would do nothing until the following reboot.

## Traps

- **The `.steam-machine-rgb-i2c` marker is the only record that SMBus access was granted.** `--boot` reads it to choose between the full rule and the `--no-i2c` one. Lose it and the heal succeeds in the wrong form: the rule comes back minus its SMBus stanza, OpenRGB stops seeing the DDR5 DIMMs, and every unit still reports success. The only symptom is RAM LEDs that come back on. Happened on the 2026-08-08 update to SteamOS 3.8.25, before the marker was on the keep list. `--status` shows the truth: `SMBus access: granted` and `/dev/i2c-2 (deck access: yes)`.
- **Open item: the ITE device reports USB `048d:5711`, which upstream's rules file does not list** (it has `048d:8297` and `048d:5702`). Access to it currently happens to be granted by a stale `uaccess` tag in the udev database that no live rule reproduces; `udevadm test` on the hidraw node matched nothing that set it. That is luck, not configuration, and it would not survive a database rebuild.
- **Open item: consider removing `/usr/lib/udev/rules.d/60-openrgb.rules`.** Nothing in this repo depends on it, and it defeats `--no-i2c` while present. `--drop-upstream-rules` does this with a backup.
- **udev reload needs a re-trigger** to affect existing devices. `--boot` does both.
- **Any tool that writes SMBus deserves suspicion.** The SPD EEPROMs have no write protection. `kfrgb` in particular still writes during detection under `--simulation` and unbinds `spd5118`. See [smbus-reference.md](../sensors/smbus-reference.md#tools-that-write-when-they-say-they-do-not).
- **Runtime PM on the ITE USB device (`1-8`) turns the lights back on.** ITE controllers revert to their hardcoded rainbow when the USB device suspends; [system/power/](../../system/power/README.md) leaves it alone for this reason.

## History

Bus scan evidence for the GPU and the abandoned bespoke SMBus writer plan (`git log -- hardware/ram/`) are in [hardware/sensors/history.md](../sensors/history.md#2026-08-02-rgb-the-gpu-has-no-controller).

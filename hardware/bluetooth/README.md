# Bluetooth - onboard MediaTek MT7902

Working: `hci0` is the onboard MT7902 with a real BD_ADDR (`hciconfig hci0` prints it) and is BlueZ's default controller. Scanning works. Survives reboots and SteamOS A/B updates.

```
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh   # full install (idempotent)
./install.sh --status                                    # what is loaded, bound and up (no root)
sudo ./install.sh --uninstall                            # remove module, firmware and boot service
```

## What it does

The Gigabyte B850M FORCE WIFI6E V2 carries a MediaTek MT7902 (Filogic 310, Wi-Fi 6E + BT 5.3), not the MT7922/MT7925 most Gigabyte AM5 boards ship. It presents as two independent devices, both confirmed on-machine:

| Function | Device | Status |
| --- | --- | --- |
| Bluetooth | USB `0e8d:7902` (`lsusb`: `MediaTek Inc. Wireless_Device`) | fixed here |
| Wi-Fi | PCIe `14c3:7902` (`lspci -nn`: `08:00.0 Network controller`) | working as of 2026-09-14 (how is not yet recorded; the notes below predate it) |

Mainline support for MT7902 Bluetooth landed in kernel 7.1; mainline 7.2 binds the Wi-Fi function. SteamOS 3.8's stock kernel is 6.18.42 and has neither. Because Bluetooth is a USB endpoint rather than part of the PCIe function, the two fail independently.

**Stock behaviour.** The in-tree `btusb` matches the USB device via its generic Bluetooth-class entry (all three interfaces of `1-10` bind and `hci1` is created), hands it to `btmtk`, and `btmtk` hits its default case on the chip ID:

```
Bluetooth: hci1: Unsupported hardware variant (00007902)
```

`hci1` is left permanently `DOWN` with BD address `00:00:00:00:00:00`. Strings in `btmtk.ko` (6.18.42) show the only variants it knows are MT7922 / MT7961 / MT7925, and `/usr/lib/firmware/mediatek/` matches exactly that: there is no `BT_RAM_CODE_MT7902_*` blob. Supplying one would not help, because the variant check rejects the device before firmware load is attempted. Symlinking MT7922/MT7925 firmware fails with `Failed to get patch semaphore`.

**The fix.** An out-of-tree `btusb_mt7902.ko`, built from [hmtheboy154/mt7902](https://github.com/hmtheboy154/mt7902) branch `bluetooth_backport` (MediaTek's kernel 7.1 patches backported), plus the `BT_RAM_CODE_MT7902_1_1_hdr.bin` firmware that branch ships. Onboard Bluetooth comes up as `hci0` (MediaTek, HCI 5.2, real BD_ADDR). The in-tree `btusb`/`btmtk` stay loaded and keep serving every other adapter.

Upstream needed three local changes (`patches/`, already applied to `upstream/`). The first is a functional gap, the other two let the module coexist with the in-tree driver:

1. **`0001` - add `0e8d:7902` to `quirks_table`, narrow `btusb_table`.** Upstream's quirks table only lists `13d3:3579/3580/3594/3596` and `0e8d:1ede`, and unlike mainline has no vendor-wide `0x0e8d` match. Our device was never assigned `BTUSB_MEDIATEK`, so `btusb_mtk_setup()` never ran and the backport's new `case 0x7902:` in `btmtk.c` was dead code. The same patch cuts `btusb_table` down to `0e8d:7902` only, removing the generic Bluetooth-class match, so this module can never claim the Realtek USB dongle or any other adapter. It has no Realtek/Intel/Broadcom support compiled in.
2. **`0002` - un-export `btmtk`'s symbols.** `btmtk.o` and `btusb.o` are linked into one module here, so the exports are redundant and collide with the in-tree `btmtk`, which stays loaded to serve the dongle: `btusb_mt7902: exports duplicate symbol alloc_mtk_intr_urb (owned by btmtk)`.
3. **Rename the `usb_driver` to `btusb_mt7902`** (in `0001`). usbcore refuses a second driver registering the name `btusb`: `Error: Driver 'btusb' is already registered, aborting...`.

**Keep the USB dongle.** The Realtek `0bda:a725` dongle (`hci2`) still works and costs nothing to leave in. If anything here fails, the worst case is the pre-existing behaviour plus a working dongle.

**Delete all of this when SteamOS rebases onto a 7.1+ kernel** and use the in-tree driver. The hand-built FRL kernel here (`7.2.3-frlprobe`) still carries this module, rebuilt per kernel and staged into `updates/`; see [hardware/kernel/](../kernel/README.md).

## Usage

```
sudo ./install.sh              # full install (idempotent)
./install.sh --status          # what is loaded, bound and up (no root)
./install.sh --boot            # what mt7902-bt.service runs
sudo ./install.sh --uninstall  # remove module, firmware and boot service
```

`sudo` cannot prompt from a non-TTY shell here, so use the graphical askpass (pops a dialog on the TV): `SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh`.

`install.sh` works from a clean machine with no manual prerequisites. In order it: initialises the pacman keyring, unlocks the read-only rootfs, installs the matching kernel headers plus `gcc`/`make`, builds the module, installs it with the firmware, installs the modprobe and systemd config, and binds the device.

The kernel headers must match the running kernel exactly. The script derives the package name from `/usr/lib/modules/$(uname -r)/pkgbase` rather than hardcoding it. Currently, on the stock 6.18.42 kernel, that is `linux-neptune-616-drm-exec-headers`.

## What is installed

Repo layout:

```
install.sh                     build / install / boot-restore / status / uninstall
upstream/                      vendored driver source (patches ALREADY applied) + firmware
upstream/UPSTREAM_COMMIT       exact upstream commit this was taken from
upstream/README.md             upstream's own readme, kept as-is apart from a banner
patches/                       our diffs vs pristine upstream, for provenance
systemd/mt7902-bt.service      restores the driver after a SteamOS update
modprobe.d/mt7902-bt.conf      softdep so our module loads before btusb
atomic-update.conf.d/          allowlists the modprobe file so an A/B update keeps it
```

`upstream/` is vendored with our patches already applied, so the build has no patch step that could fail at boot. `patches/` is the record of what we changed, not something the build applies.

On the machine:

| Path | Survives an A/B update? |
| --- | --- |
| `/usr/lib/modules/$KVER/updates/btusb_mt7902.ko` | No, restored from cache by `--boot` |
| `/usr/lib/firmware/mediatek/BT_RAM_CODE_MT7902_1_1_hdr.bin` | No, restored from cache by `--boot` |
| `/etc/modprobe.d/mt7902-bt.conf` | No by default, keep-listed here plus `--boot` self-heal |
| `/etc/atomic-update.conf.d/steam-machine-bluetooth.conf` | Yes, the keep list itself is allowlisted |
| `/etc/systemd/system/mt7902-bt.service` | Yes, on the default keep list |

## Persistence

Keep-list mechanics are in the top-level README under [SteamOS persistence](../../docs/steamos-persistence.md). Subsystem-specific facts:

- SteamOS replaces the entire `/usr` tree on every A/B update. DKMS-style modules land in `/usr/lib/modules/$KVER/updates/` and are wiped along with the firmware, so nothing authoritative lives there. Source and firmware live in this repo on `/home` (its own partition). The built module is cached at `~/.cache/mt7902-bt/modules/<kernel-version>/`, keyed by kernel version and by a hash of the source, so editing `upstream/` invalidates a stale build.
- `mt7902-bt.service` runs `install.sh --boot` at each boot:
  - `/usr` intact: binds the device and exits (~20 ms).
  - `/usr` wiped, same kernel: reinstalls from cache. Offline. Measured at 0.66 s with no network after deleting the module and firmware from `/usr` and unloading the module.
  - Kernel version changed: reinstalls headers/toolchain via pacman and rebuilds. Needs the network; retries 5 x 30 s. This is the one path that is not fast or offline, and the only one that depends on pacman (and therefore the keyring) still being usable.
- `/etc/modprobe.d` is not on the default keep list, so `mt7902-bt.conf` (the `softdep btusb pre: btusb_mt7902` that stops the in-tree `btusb` claiming the device first) needs its own entry. `atomic-update.conf.d/steam-machine-bluetooth.conf` allowlists that specific file, not the directory: an allowlisted path shadows all future upstream versions of it forever. `/etc/systemd/system/*.service` and `*.wants/**` are on the default list, so the unit and its enable symlink survive by themselves.
- `ensure_system_config()` runs before the fast-path exit in `do_boot()` and reinstalls either `/etc` file if missing or modified. It needs no `unlock_rootfs`: `/etc` is an overlayfs with its upper layer in `/var`, writable even with `steamos-readonly` enabled. `--status` reports both files.
- Losing the softdep is degradation, not a hard break. `bind_device()` unbinds the device from whatever claimed it and rebinds it to `btusb_mt7902`, so Bluetooth would usually still come up. Losing it widens the window in which `btusb` owns the device and logs `Unsupported hardware variant (00007902)`.

## Traps

- **The pacman keyring is uninitialised out of the box.** SteamOS is not meant to install packages this way. Without `pacman-key --init && pacman-key --populate archlinux holo`, `pacman -Sy` fails with `required key missing from keyring`. The script does this itself and detects an already-populated keyring by counting keys: `pubring.gpg` is a 0-byte legacy stub, the real keyring is `pubring.kbx`, so testing for that file is misleading.
- **The rootfs must be writable** (`steamos-readonly disable`) for the headers, module and firmware. The script unlocks it and restores whatever state it found.
- The kernel is tainted (unsigned out-of-tree module). Harmless here.
- First-ever setup after a cold boot takes ~20 s (`Device setup in 20161425 usecs`) while the 509 KB firmware uploads. Subsequent binds are ~1 s.
- SteamOS has no `patch(1)`. Use `git apply` when working with `patches/`.

## Wi-Fi

Working as of 2026-09-14. The notes in this section record the state before that and how the driver was found to be unusable; the change that made it work has not been written up yet. Earlier: unsupported and not attempted, 2.5 GbE is wired. No Valve kernel binds it: 6.18.42's `mt7921e` advertises `7920`/`7922`/`7961` and no `7902`, so the device sits unpowered with its BARs `[disabled]`. Mainline 7.2 does bind it (`c26319afb5fb`), which is worse. MediaTek have never published MT7902 Wi-Fi firmware, so probe fails, the device stays bound anyway, and `mt7921_pci_remove()` (also the `.shutdown` hook) hangs every power-off in `napi_disable_locked`. `mt7921e` is blacklisted here; see [hardware/kernel/](../kernel/README.md). The [`backport` branch](https://github.com/hmtheboy154/mt7902/tree/backport) of the same repo builds `mt7902e.ko` for the PCIe side if it ever matters.

## Re-deriving the patches

Applying `patches/` to the pristine upstream at `UPSTREAM_COMMIT` reproduces `upstream/src/` byte-for-byte (verified). To check against a fresh checkout:

```bash
BT=$(pwd)                      # this directory (hardware/bluetooth)
git clone -b bluetooth_backport https://github.com/hmtheboy154/mt7902 /tmp/mt7902
cd /tmp/mt7902
git checkout "$(head -1 "$BT/upstream/UPSTREAM_COMMIT")"
git apply -p1 "$BT"/patches/000*.patch
diff -r src "$BT/upstream/src"   # should report no differences
```

See [upstream/](upstream/README.md) for the vendored driver's own notes.

## History

How the `/etc/modprobe.d` keep-list gap was found and fixed (2026-08-02) is in [history.md](history.md).

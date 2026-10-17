# Bluetooth - history

Investigation narrative moved out of [README.md](README.md). Facts here are preserved as recorded at the time; the README carries the current rules.

## `/etc` and the atomic-update keep list (2026-08-02)

An earlier version of the README said `/etc` "normally persists" across updates. That was too optimistic, and the gap was real.

Since SteamOS 3.6 only an allowlisted subset of `/etc` carries into a new OS image. The default list is `/usr/lib/rauc/atomic-update-keep.conf`:

- `/etc/systemd/system/*.service` and `/etc/systemd/system/*.wants/**` are on it, so `mt7902-bt.service` and its enable symlink survive by themselves.
- `/etc/modprobe.d` is not. So `mt7902-bt.conf`, carrying the `softdep btusb pre: btusb_mt7902` that stops the in-tree `btusb` claiming the device first, was being dropped on every A/B update. Worse, neither path through `do_boot()` restored it: the fast path exits early once the module and firmware check out, and the post-update path only reinstalls the module and firmware.

Two fixes, both in place:

1. `atomic-update.conf.d/steam-machine-bluetooth.conf` allowlists the specific file (not the directory: an allowlisted path shadows all future upstream versions of it forever). `/etc/atomic-update.conf.d/*.conf` is itself on the default keep list, so the entry preserves itself.
2. `ensure_system_config()` runs before the fast-path exit in `do_boot()` and reinstalls either file if it is missing or modified. Cheap, idempotent, and needs no `unlock_rootfs`: `/etc` is an overlayfs with its upper layer in `/var`, writable even when `steamos-readonly` is enabled.

Verified by deleting `/etc/modprobe.d/mt7902-bt.conf` and running `install.sh --boot`: restored byte-identically, and `modprobe -c` parses the softdep again. `./install.sh --status` now reports both.

The failure mode was degradation, not a hard break: `bind_device()` explicitly unbinds the device from whatever claimed it and rebinds it to `btusb_mt7902`, so Bluetooth would usually still come up. The softdep is the first line of defence, and losing it widens the window in which `btusb` owns the device and logs `Unsupported hardware variant (00007902)`.

## Boot-path recovery measurement

Verified by deleting the module and firmware from `/usr`, unloading the module, and running the boot path: full recovery in 0.66 s with no network.

## Patch provenance check

Applying both patches to the pristine upstream at `UPSTREAM_COMMIT` reproduces `upstream/src/` byte-for-byte. The recipe is in the README under "Re-deriving the patches".

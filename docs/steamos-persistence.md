# SteamOS persistence

What survives a reboot and a SteamOS A/B update, and the rules every subsystem in this repo follows because of it. Measured on this machine.

SteamOS 3.x boots a read-only btrfs root (`findmnt -no SOURCE,FSTYPE /`) from an A/B pair. An update writes a whole new image to the inactive slot and boots into it, so anything in `/usr` is gone after the next update, including anything `pacman -S` installed after `steamos-readonly disable`. The active slot changes with every update, so never hardcode the partition. `steamos-readonly status` reports enabled again after an update even if it was disabled beforehand, which is why every installer here unlocks and relocks around its own writes.

## What survives

- `/home` and `/opt` are separate mounts and always survive.
- `/etc` is an overlayfs with its upper layer in `/var/lib/overlays/etc/upper`. It survives reboots and is writable even when `steamos-readonly` is enabled. Since SteamOS 3.6 only an allowlisted subset carries into a new OS version.
- The default keep list is `/usr/lib/rauc/atomic-update-keep.conf`. Read it before assuming anything in `/etc` persists. It covers `/etc/systemd/system/*.service`, `*.socket`, `*.mount`, `*.wants/**`, `*.requires/**`, NetworkManager connections, sddm.conf.d, ssh host keys, passwd/group/shadow and `/etc/atomic-update.conf.d/*.conf` itself.
- Not on the keep list: `/etc/modprobe.d`, `/etc/modules-load.d`, `/etc/default/grub*`, `/etc/sudoers.d`, `/etc/ssh/sshd_config.d`, and `*.timer` units. Anything dropped there needs its own keep entry or it vanishes on the next update, silently.
- `/etc/atomic-update.conf.d/` is the supported way to add paths to the allowlist. It has to name the `systemctl enable` symlinks too, not just the unit files. Read `example-additional-keep-list.conf` on the machine for the syntax; it is not documented publicly.
- Allowlist the specific file, never the directory: an allowlisted path shadows all future upstream versions of it forever. The one exception is a directory nothing upstream ships into and no package owns (`/etc/coolercontrol/*`).
- Third-party tools that write to `/etc` are bitten too. LACT's "enable overclocking" writes `/etc/modprobe.d/99-amdgpu-overdrive.conf` and the 1 Aug 2026 update ate it with no symptom beyond LACT offering to enable it again. Assume any tool that offers to write a `/etc` file needs checking against the keep list.
- `/var/lib/steamos-atomupd/etc_backup/*.tar.xz` is how to prove it after the fact. SteamOS snapshots `/etc` immediately before discarding it, so `tar tf` on the newest tarball lists exactly what the last update took.

## Rules that follow

- Anything installed with pacman needs an idempotent install script re-run after every update. Prefer solutions with no package dependencies. Python 3 is in the base image; `i2c-tools` is not.
- Don't edit `/etc/default/grub-steamos` to add kernel parameters: it is a Valve-shipped file in the overlay's lower layer, so editing it shadows their future tuning. `grub-mkconfig` sources `/etc/default/grub.d/*.cfg` first (line 163 of the script), which is the clean place for additions. If the setting is a module parameter, use `/etc/modprobe.d` instead and skip `grub.cfg` regeneration.
- `/usr/lib/systemd/system-sleep/` is unusable (read-only rootfs). For resume hooks use a unit in `/etc/systemd/system` with `After=sleep.target` and `WantedBy=sleep.target`. `sleep.target` covers suspend, hibernate, hybrid-sleep and suspend-then-hibernate; `suspend.target` only plain suspend.
- Each `install.sh --boot` runs as its own oneshot unit and several unlock the rootfs. `steamos-readonly` is global state with no ownership, so all of them go through the flock in [lib/rootfs.sh](../lib/rootfs.sh). See [Shared libraries](../README.md#shared-libraries).
- Boot units must not be able to hang boot. The rule and the incident are in [hardware/usb](../hardware/usb/README.md#traps).

## Config drop-in ordering

systemd and sudo both sort drop-ins lexically across every directory and the last one wins. A conventional `99-` prefix loses to Valve's `system-max-use.conf` because `9` sorts before `s`, so this repo's journald drop-in is `zz-`. For sudoers no numeric prefix can beat the stock `wheel` file at all; `zz-` is the only choice. Any `--status` for a drop-in reads the merged config back and names the winning file rather than checking that our own exists. See [system/journal](../system/journal/) and [system/sudo](../system/sudo/).

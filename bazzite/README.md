# Bazzite (second SSD)

Notes and scripts for the Bazzite install on the 1 TB MiWhole NVMe. Unlike the rest of this repo, these run inside Bazzite, not SteamOS. SteamOS-side tools for Bazzite are [system/bazzite-reboot](../system/bazzite-reboot/) (one-shot reboot, and sharing the SteamOS game library) and [system/bazzite-vm](../system/bazzite-vm/) (boot it in a VM for maintenance).

| | |
|---|---|
| Image | `ghcr.io/ublue-os/bazzite-deck:testing` (Fedora 45, `testing-45.20261203.2` on 2026-12-04) |
| User | `samm` (UID 1000, wheel) |
| Default session | Game Mode (`gamescope-session-ogui-steam`), autologin |
| Layered packages | `coolercontrol`, `liquidctl`, local `rustdesk-1.5.3-0.x86_64.rpm` |
| sshd | enabled (2026-12-04), password auth, port 22. Has SteamOS `deck`'s key in `authorized_keys` |

## Subsystems

| Directory | Status | What |
|---|---|---|
| [rustdesk](rustdesk/) | installed, real boot untested | LAN-only RustDesk, Desktop Mode only |

## CoolerControl comes from its COPR, not Terra

The Fedora 45 Bazzite image turns Terra off (`/etc/dnf/repos.override.d/99-config_manager.repo`, `[terra] enabled=0`). Terra was where the layered `coolercontrol` came from. With it off, rpm-ostree can't resolve the package, so every `rpm-ostree install` failed with `Packages not found: coolercontrol`, and the next update would have failed the same way.

Fixed 2026-12-04 by adding upstream's COPR, `/etc/yum.repos.d/_copr_codifryed-CoolerControl.repo`, from `https://copr.fedorainfracloud.org/coprs/codifryed/CoolerControl/repo/fedora-45/codifryed-CoolerControl-fedora-45.repo`. The file uses `$releasever`, so it carries over to Fedora 46.
- `coolercontrol` 5.1.2-2 (Terra) became 5.1.2-1 (COPR), plus a separate `coolercontrold` package.
- CoolerControl's docs suggest re-enabling Terra on Bazzite instead. That was rejected because Bazzite disables Terra on purpose, and its priority 1 would let it replace base packages.
- `coolercontrold.service` is disabled, and it was before the switch too (journal checked). Enable it with `sudo systemctl enable --now coolercontrold` if Bazzite should do fan control.

## Notes

- **rpm-ostree on F45 reads repos from both `/usr/share/dnf5/repos.d` and `/etc/yum.repos.d`,** but `/etc/dnf/repos.override.d/99-config_manager.repo`, shipped by the image, can switch any of them off. Check it before assuming a repo file is in use: `journalctl -u rpm-ostreed | grep "enabled repos"`.
- **`/usr/libexec/bazzite-autologin` rewrites `/etc/sddm.conf.d/zz-bazzite-autologin.conf` at every boot** (user only). The session comes from `zz-holo-autologin.conf`.
- **Large updates make shutdown slow.** The F44 → F45 update took about 10 minutes in `ostree-finalize-staged` on shutdown.

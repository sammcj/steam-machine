# RustDesk on Bazzite

Bazzite port of [system/rustdesk](../../system/rustdesk/README.md). It's the same setup: LAN-only unattended access that runs only in Desktop Mode (never in Game Mode), firewalld rules on 21118/tcp, and RustDesk's own `whitelist`. Read the SteamOS README for why each piece exists. This file covers only what differs.

Status: installed and checked in the Bazzite VM (2026-12-04). The password, a real connection and the Game Mode behaviour are still to be tested on a real boot.

```bash
sudo ./install.sh              # 1st run: layers the RPM (reboot, then run again); 2nd run: units, rules, helpers, config, firewall
sudo ./install.sh --password   # in Desktop Mode: set the permanent password
     ./install.sh --status     # sudo for the whitelist and firewall lines
sudo ./install.sh --uninstall  # then reboot to drop the layered RPM
```

There's a copy of this directory, plus the SteamOS config template, at `~/steam-machine/` in Bazzite's home. It was copied in from the VM; it isn't a git checkout.

## Differences from SteamOS

| | SteamOS | Bazzite |
|---|---|---|
| Package | Arch `.pkg.tar.zst` extracted into `/usr` on every start | Official `rustdesk-1.5.3-0.x86_64.rpm` layered with `rpm-ostree install` (SHA256 pinned, cached in `~/.cache/steam-machine-rustdesk`). Kept across Bazzite updates. To upgrade, use `rpm-ostree uninstall rustdesk --install <new.rpm>`, then reboot |
| Boot-time start | Never created | The RPM's `%post` runs `systemctl enable rustdesk`; the installer removes any `*.wants/rustdesk.service`. Under rpm-ostree the enable didn't take effect anyway (checked 2026-12-04), but the check stays |
| Game Mode check | Lets anything that isn't `gamescope` through | Fails closed: only `Desktop=KDE` on seat0 passes. A boot-time start, before any session exists, is therefore refused |
| Helper scripts | Run from the git checkout | Copied to `/usr/local/libexec/steam-machine-rustdesk/` (i.e. `/var/usrlocal`), because SELinux stops systemd from running files in home directories. No AVC denials were logged in the VM |
| `ExecStartPre` | `--boot`: restore `/usr` and config | `--prestart`: config and firewall only. `/etc` and the layered package survive updates, so there's nothing to restore |
| Persistence | Keep-list entry and self-heal | None needed: Bazzite keeps `/etc` changes, and local edits win the merge on updates |
| Interface | Hardcoded `enp9s0` | Taken from the default route (the VM uses `enp0s1`) |
| Firewall zone | Default zone | The interface's zone, else the default. `FedoraWorkstation` opens 1025–65535 tcp and udp, so the rules matter just as much here |
| User | `deck` | The UID 1000 user (`samm`), looked up at run time. The polkit rule is generated for it |
| Timeout | none | `TimeoutStartSec=120` |

## Verified in the VM (2026-12-04)

- **Install:** the RPM layered and `/usr/bin/rustdesk` exists. No boot-time start, and `rustdesk` reports disabled.
- **Desktop Mode:** in a Plasma session (the VM falls back to Plasma when Game Mode fails), the user unit started the service, `--prestart` wrote the whitelist and 4 firewall rules, and `--server` listened on `*:21118`.
- **Text console:** after a reboot to the text console, the service stays stopped, as it should with no Desktop session.
- **SELinux:** no AVC denials. The helpers are labelled `usr_t` and still run.

## To test on the first real boot into Bazzite

1. Go to Desktop Mode, then run `sudo ~/steam-machine/bazzite/rustdesk/install.sh --status`. Check that `service` is active, the whitelist shows the real LAN (`192.168.0.0/24`, the GUA /64, `fe80::/10`, `fc00::/7`), and `listening on 21118` is yes.
2. Run `sudo ~/steam-machine/bazzite/rustdesk/install.sh --password`. The password is tied to Bazzite's machine ID, so it can't be copied from SteamOS.
3. Connect from a LAN machine to the Bazzite IP. Accept the screen-share prompt on the TV the first time.
4. Return to Game Mode, then check that `systemctl is-active rustdesk` is inactive and nothing named `rustdesk` is using CPU.
5. Run `sudo ausearch -m avc -ts boot` and look for denials during capture or input.

## Not done

- **IPv6 firewall:** `system/firewall` (the inbound IPv6 drop) has no Bazzite port yet. Every port above 1024 on Bazzite is reachable over its global IPv6 address.
- **RustDesk ID:** Bazzite has its own ID, separate from SteamOS. Direct-IP connections don't use it.

# RustDesk - LAN-only unattended remote desktop

Working in Desktop Mode. Graphical remote access reachable by IP from this LAN only; the service is gated to the Plasma session and never runs in Game Mode.

```bash
sudo ./install.sh              # download, verify, install into /usr, configure, start
sudo ./install.sh --password   # then this, with a desktop session on the TV
sudo ./install.sh --boot       # restore /usr files, polkit rule and firewall rules (run on Desktop Mode entry)
     ./install.sh --status     # unit state, gate, polkit rule, current mode, config, firewall, listener
sudo ./install.sh --uninstall
```

## What it does

Installs the RustDesk binary into `/usr` (the only prefix its `is_installed()` check accepts), restores it from a cached package after every SteamOS update, restricts inbound connections to this LAN's subnets at two layers (RustDesk's `whitelist` and firewalld rich rules on `21118/tcp`), and starts the service only while a Plasma session is running. The client still registers with RustDesk's public rendezvous server because that cannot be turned off; direct-IP connections never touch it.

## "LAN only" is not a RustDesk setting

RustDesk has no supported way to keep direct-IP access while stopping the client contacting its public rendezvous server. This is how the client is built:

- `Config::get_rendezvous_servers()` falls back to a hardcoded `["rs-ny.rustdesk.com"]`. Setting `custom-rendezvous-server` redirects the registration loop, it does not disable it.
- The only kill switch is `stop-service = "Y"`, and `direct_server()` checks the same flag, so it takes the direct listener down with it. It also runs `systemctl disable rustdesk` on the next start.
- `is_outgoing_only()` would work but reads `HARD_SETTINGS`, which is only populated from a `custom.txt` that is ed25519-signed against RustDesk's own public key. Not forgeable outside a Pro custom client.

So this machine still registers with RustDesk and holds an ID. What makes it LAN-only in practice is two layers of inbound control:

1. `whitelist` in `RustDesk2.toml`, enforced in `check_whitelist()` from `on_open()`, which is the common entry point for every inbound connection including direct-IP ones, before authentication. Set to this LAN's subnets.
2. firewalld rich rules restricting `21118/tcp` to those same subnets.

Layer 2 matters more than it looks. The `public` zone on this machine allows `1024-65535/tcp` and `/udp` wholesale (SteamOS ships it that way for Steam) and the box holds a globally routable IPv6 address. Without the rich rules, the direct-access port is reachable from anywhere the router will forward, with only layer 1 in the way.

Leaving `custom-rendezvous-server` unset is quieter than half-configuring it. `heartbeat_url()` falls back to `admin.rustdesk.com`, which `is_public()` recognises and skips, whereas pointing it at a LAN address switches the HTTP heartbeat on, aimed at `http://<that-ip>:21114`.

If you want the phone-home genuinely gone, block outbound to `rs-ny.rustdesk.com` at the router. Cost of not doing so: one `rendezvous mediator error` line every 18 s in the journal, and no effect on direct IP.

## Desktop Mode only

The service does not start at boot and does not run in Game Mode. It is started by a systemd user unit in the Plasma session and stopped when that session ends.

Two reasons. Game Mode has no `RemoteDesktop` portal: gamescope's portal implements `ScreenCast` only, and the gamescope session redirects portal lookup to `/usr/share/xdg-desktop-portal/gamescope-portals/`, where `kde.portal` is not a candidate at all. Desktop Mode sets `XDG_CURRENT_DESKTOP=KDE`, which brings `xdg-desktop-portal-kde` in with both `ScreenCast` and `RemoteDesktop`. And when RustDesk cannot find a session it does not back off: it re-runs an eight-process session probe (`ps -u 1000 -f | grep Xwayland | ... cat /proc/__/environ`) roughly 65 times a second, forever. Measured 2026-08-14 with a game running: 520 forks/s and 80% of a core, permanently, scaling with how much else is running because `ps -u 1000 -f` walks all of `/proc` under the task-list lock. Invisible in `top`, because no child lives long enough to accumulate. Details in [history.md](history.md).

### How the gate works

| piece | where | role |
|---|---|---|
| `rustdesk-desktop-mode.service` | `~/.config/systemd/user/` | `WantedBy=plasma-workspace.target`, starts and stops the system unit |
| `60-steam-machine-rustdesk.rules` | `/etc/polkit-1/rules.d/` | lets `deck` do that without an auth prompt |
| `bin/rustdesk-in-desktop-mode` | this repo | the unit's `ExecCondition=`, a backstop against a manual start |

`plasma-workspace.target` is the discriminator. It is `static` and only a Plasma session pulls it in; Game Mode reaches `graphical-session.target` and `gamescope-session.target` and never touches it. So the gate is event-driven: no timer, no poll, nothing that has to notice a mode switch. `PartOf=` is what makes the stop happen on the way out.

`loginctl show-session ... -p Type` answers `wayland` in both modes and is useless here. The `Desktop` property does discriminate (`gamescope` vs `KDE`) and is what the `ExecCondition` script reads, but it is the backstop, not the trigger.

`rustdesk.service` has no `[Install]` section on purpose. Leaving the unit merely disabled would let a stray `systemctl enable rustdesk` quietly restore the boot-time start; with no `[Install]`, that command fails loudly instead.

`install.sh --boot` is the unit's `ExecStartPre`, so it runs on entry to Desktop Mode, not at boot. Everything it restores (`/usr/bin/rustdesk`, `/usr/share/rustdesk`, the polkit rule, the runtime firewall rules) is needed only when the service is about to run, and a boot into Game Mode costs nothing. The first Desktop Mode entry after a SteamOS update is slower, since the package extract happens then; the user unit uses `systemctl --no-block` so it does not time out waiting.

## The password cannot be written by hand

Stored in `RustDesk.toml` (not `RustDesk2.toml`) as:

```
"01" + base64( secretbox( "00" + base64( SHA256(password || salt) ) ) )
```

sealed with a key derived from `get_uuid()`, this machine's UID. Not portable, not computable offline. `rustdesk --password` is the only route, and it needs all of: `is_installed()` true, running as root, and the `--server` child alive, because it works over the IPC socket. Hence a desktop session must be active when you set it.

When run as root the command is wrapped in a `UserMainIpcScope` guard that routes it to the active desktop user's IPC socket, and a 0.3 s sync loop then pushes that up to root's config.

## Usage

Connect from another machine on this LAN by IP, not by ID:

```
192.168.0.9:21118
```

The client takes the direct path with no rendezvous server involved whenever the peer string parses as an IP: `Client::_start()` returns a plain `connect_tcp_local()` immediately and never calls `get_rendezvous_server()`.

Switch to Desktop Mode before connecting. Normally that is the whole interface: entering Desktop Mode starts the service, leaving it stops it. To override by hand:

```bash
sudo systemctl start rustdesk            # skipped with a "condition failed" note if in Game Mode
sudo systemctl stop rustdesk             # stops it inside a Desktop session
./install.sh --status
```

To turn the whole thing off for good, remove the gate rather than the service (the service has no `[Install]` section, so `systemctl disable rustdesk` has nothing to disable):

```bash
systemctl --user disable rustdesk-desktop-mode.service   # as deck, no sudo
sudo systemctl stop rustdesk
```

Nothing is uninstalled either way. The binary, the config, the units and the cached package all stay put, so re-enabling is instant and `--password` does not need doing again. Both states survive an A/B update: the user unit and its `.wants` symlink live under `/home`, and "off" is simply the absence of that symlink.

### Upgrading

Bump `VERSION` and `SHA256` in `install.sh`, then cache the package without touching the running service. Either run `./install.sh` (restarts RustDesk, so not from a RustDesk session), or download the release asset into `~/.cache/steam-machine-rustdesk/` by hand. `--boot` compares a version stamp in `/usr/share/rustdesk` with `VERSION` and extracts the new package on the next service start (next Desktop Mode entry, or `sudo systemctl restart rustdesk`).

## What is installed

| Path | Survives A/B update? |
|---|---|
| `/home/deck/.cache/steam-machine-rustdesk/*.pkg.tar.zst` | yes |
| `/usr/bin/rustdesk`, `/usr/share/rustdesk` | no, restored by `--boot` |
| `/usr/lib/libayatana-appindicator3.so*` (tray library, from the cached Arch package) | no, restored by `--boot` |
| `/etc/systemd/system/rustdesk.service` | yes, default keep list |
| `/etc/polkit-1/rules.d/60-steam-machine-rustdesk.rules` | only via the keep entry |
| `/etc/atomic-update.conf.d/steam-machine-rustdesk.conf` | yes, preserves itself |
| `~/.config/systemd/user/rustdesk-desktop-mode.service` and its `.wants` symlink | yes, `/home` |
| `/root/.config/rustdesk/` (`RustDesk.toml`, `RustDesk2.toml`) | yes, `/root` is an offload bind mount |
| firewalld rich rules for `21118/tcp` | runtime-only, re-applied by `--boot` |

Installation is a plain tarball extract, not `pacman -U`. pacman would record rustdesk in a database living outside the A/B image, so after an update it would insist the package was installed while `/usr` had been wiped.

## Persistence

`is_installed()` in `src/platform/linux.rs` is a prefix check, `starts_with("/usr") || starts_with("/nix/store")`, and `--password`, `--option`, `--config`, `--set-id` and `--deploy` all refuse to run when it is false (verified here: the binary run from a scratch directory answers *"Installation and administrative privileges required!"*). That rules out `/opt` and `/home`, and disqualifies the Flathub build outright (installs to `/app`, and its sandbox has no `--socket=wayland`, no `/dev/uinput` and no systemd unit). `/nix` is an offload mount and would pass, but that is an inference, not a tested path. So the package is cached under `/home` and restored into `/usr` from `--boot`, the pattern proven in `hardware/sensors/` for `it87`.

The polkit rule is in `/etc/polkit-1/rules.d`, which is not on the default keep list, hence the keep entry naming it. The firewall rules are runtime-only by design: `/etc/firewalld` is not keep-listed, and allowlisting the zone file would shadow every future upstream version of it. They are absent between a reboot and the first Desktop Mode entry, which is correct because nothing is listening on 21118 in the meantime. See [SteamOS persistence](../../docs/steamos-persistence.md).

## Traps

- **The tray needs `libayatana-appindicator3.so.1`, which SteamOS does not ship.** The package declares the dependency but the tarball extract never installs it, so every `rustdesk --tray` panicked in `libappindicator-sys` (*"Failed to load ayatana-appindicator3 or appindicator3 dynamic library"*): a DrKonqi crash dialog on each entry to Desktop Mode and no tray icon. The server was unaffected. `install.sh` now restores the library from Arch's `libayatana-appindicator` 0.6.1, whose only dependencies SteamOS already has. A failure there is logged and skipped, never fatal to the service.
- **Do not use `stop-service = "Y"` as the off switch.** It is not a "pause the rendezvous registration" flag. `direct_server()` reads the same value, so it takes the direct-IP listener down with it, and it runs `systemctl disable rustdesk` on the next start. Use `systemctl` and leave the config alone.
- **Stop the service before editing `RustDesk2.toml`.** Root's copy wins at `--server` startup and propagates downward via the sync loop, so editing it live is racing that loop.
- **Losing the polkit rule is hard to read.** The service just never starts in Desktop Mode, and `systemctl status rustdesk` reports a healthy inactive unit with nothing wrong in its journal, because the refusal happens in the user manager.
- **`stop` does not remove the firewall rules**; only `--uninstall` does. Harmless, but `firewall-cmd --list-rich-rules` still showing 21118 is not evidence the service is running. Check the unit, not the firewall. Any `start` re-applies the rules via `ExecStartPre`.
- **The CPU cost of a session-less server is invisible in `top`.** The check is `systemctl show rustdesk -p CPUUsageNSec`, or `cminflt` deltas from `/proc/<pid>/stat`, which count faults charged back by reaped children. If the gate ever fails open in Game Mode, that is how it shows.
- **`is_x11()` is a `lazy_static`**, evaluated once per `--server` process, so switching session type needs a service restart, not just a reconnect.
- **"Unattended" is not fully unattended on the first connection.** The KDE portal gates `ScreenCast`/`RemoteDesktop` behind an on-screen consent dialog. RustDesk requests a `persist_mode` restore token so later sessions should be silent, but the first one needs someone to click Allow on the TV. Until that has been granted once, a purely remote connect can hang with no picture and no obvious error. Untested here; do it deliberately while someone is in the room.
- `direct-server` must be exactly `"Y"`. `option2bool()` special-cases it, so `"true"`, `"1"` and `"yes"` all evaluate false.
- Never put `0.0.0.0` in `whitelist`. It is an explicit "disable the whitelist" bypass, not an address.
- LAN discovery (`start_lan_listening()`) also requires `is_installed()`, so a wrongly-placed install silently drops out of the "Discovered" peer list even when direct IP works.
- The whitelist and firewall subnets are derived from the live interface at install time and written only to `/root`. They are deliberately not in this repo, which is public; the IPv6 prefix is a real routable address.

## History

See [history.md](history.md) for the capture-path investigation (why Game Mode has no `RemoteDesktop` portal) and the 2026-08-14 measurement of the session-probe loop.

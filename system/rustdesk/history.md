# RustDesk: investigation history

Narrative moved out of [README.md](README.md). The conclusions live there; this is how they were reached.

## Capture path: why it is the PipeWire/portal path, and why Game Mode has no RemoteDesktop

`get_display_server()` asks `loginctl show-session <seat0 active> -p Type` first; `XDG_SESSION_TYPE` is only consulted if that returns empty, `tty` or `unspecified`. On this machine seat0's active session reports `wayland` in both Game Mode and Desktop Mode, so RustDesk takes the PipeWire/portal path rather than X11. The common advice ("RustDesk shows black under gamescope because it grabs Xwayland") does not obviously apply here.

`kde.portal` implements both `ScreenCast` and `RemoteDesktop`, whereas the gamescope portal implements `ScreenCast` but not `RemoteDesktop`, so Game Mode input would have to go via `/dev/uinput`. `deck` does hold a `uaccess` ACL on `/dev/uinput`, so it is plausible, but untested and not what this is set up for.

Confirmed on the live session bus while in Game Mode:

```
$ busctl --user introspect org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop
  org.freedesktop.portal.ScreenCast       present (version 5)
  org.freedesktop.portal.RemoteDesktop    ABSENT
```

The gamescope session also redirects portal lookup to its own directory (`/usr/share/xdg-desktop-portal/gamescope-portals/`), which holds only `gamescope.portal` and `holo.portal`; `kde.portal` is not a candidate there at all. So this is structural, not a misconfiguration: in Game Mode there is no `RemoteDesktop` implementation to bind to, and the journal shows `--server` falling through to an X11 path it cannot use (`DISPLAY environment variable is empty`). Desktop Mode sets `XDG_CURRENT_DESKTOP=KDE`, which selects `kde-portals.conf` (`default=kde`) and brings `xdg-desktop-portal-kde` in with both interfaces.

`is_x11()` is a `lazy_static`, evaluated once per `--server` process, so switching session type needs a service restart, not just a reconnect.

## 2026-08-14: what the server does when it cannot find a session

With no `RemoteDesktop` portal, `--server` falls through to an X11 path with no `DISPLAY`. RustDesk does not treat that as fatal and does not back off. It re-runs its session probe forever:

```sh
sh -c "ps -u 1000 -f | grep -E 'Xwayland' | grep -v 'grep' | tail -1 \
       | awk '{print \$2}' | xargs -I__ cat /proc/__/environ 2>/dev/null \
       | tr '\0' '\n' | grep '^WAYLAND_DISPLAY=' | tail -1 | sed 's/WAYLAND_DISPLAY=//g'"
```

Eight processes per iteration, roughly 65 iterations a second. Measured with a game running:

| | |
|---|---|
| fork rate | 520/s (275,384 forks in 529 s of uptime, from `/proc/stat`) |
| CPU | 621 s in 778 s of uptime, 80% of a core, permanently |
| per-iteration cost | a full `/proc` walk, under the task-list lock, while the game holds thousands of threads |

Two details make this worse than the raw numbers suggest. `ps -u 1000 -f` reads every process in `/proc`, so the cost scales with what else is running; it is most expensive exactly when a game is loaded. And the work is invisible in the obvious places: `top` shows `rustdesk` at ~0% because no single child lives long enough to accumulate, and `ps` sampling never catches the children at all. The way to see it is `cminflt` deltas from `/proc/<pid>/stat`, which count faults charged back by reaped children:

```
$ # 6-second delta, per process
3416  rustdesk   cminflt+827302  cutime+345  cstime+192
```

`systemctl show rustdesk -p CPUUsageNSec` tells the same story in one line.

This is why the service is gated to `plasma-workspace.target` and why a boot into Game Mode no longer runs it at all. Before the gate, a boot into Game Mode also cost a package extract after every OS update, because `--boot` ran at boot rather than on Desktop Mode entry.

## Why /usr

`is_installed()` in `src/platform/linux.rs`:

```rust
p.to_str().unwrap_or_default().starts_with("/usr")
    || p.to_str().unwrap_or_default().starts_with("/nix/store")
```

Verified directly on this machine: running the binary from a scratch directory and asking for `--option` returns *"Installation and administrative privileges required!"*. `/opt` and `/home` both fail the check. The Flathub build installs to `/app` and fails it too, on top of its sandbox having no `--socket=wayland`, no `/dev/uinput`, and no systemd unit. `/nix/store` would pass and `/nix` is an offload bind mount here that survives updates, but that is an inference, not a tested path. The `hardware/sensors/` pattern for `it87` (cache the artefact under `/home`, restore into `/usr` from `--boot`) was already proven, so it was reused.

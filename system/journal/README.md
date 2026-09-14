# Journal retention

Working. Keeps a week of system logs instead of the roughly two days SteamOS allows. Verified 2026-08-17.

```
sudo ./install.sh              install drop-in, keep entry and boot unit
sudo ./install.sh --boot       restore anything an update dropped, then apply
     ./install.sh --status     state and measured retention, changes nothing
sudo ./install.sh --uninstall  back to Valve's defaults
```

## What it does

An overnight fault is noticed the following evening. On 2026-08-17 the machine had not suspended once in two days (`journalctl -b -k | rg -c "PM: suspend"` returned 0 against an uptime of 2 days) and the Steam library had gone blank from a `SteamUI thread frame stalled for: 43646463 ms` (12 hours). `journalctl --list-boots` returned one boot, and everything older than about two days was already gone.

Storage is already persistent (`/var/log/journal` exists, on the offload mount) and the only problem is Valve's 50 MB cap. Measured growth here is ~23 MB/day, so 50 MB buys about two days. One drop-in raises retention to a week.

## Why the 50 MB cap, not RAM storage

This is not the usual "logs are in RAM" case, and diagnosing it that way wastes the fix:

```
$ systemd-analyze cat-config systemd/journald.conf | rg "^# /|Storage|SystemMaxUse"
# /usr/lib/systemd/journald.conf.d/persistent-store.conf
Storage=persistent
# /usr/lib/systemd/journald.conf.d/system-max-use.conf
SystemMaxUse=50M
```

`/var/log` is a bind onto `nvme0n1p8` at `/.steamos/offload/var/log`, the same 1.9 TB filesystem as `/home`, with 753 GB free, and not something an A/B update touches. At 50 MB the files rotate every ~2.3 hours:

```
system@...-000659258590dec1.journal   Aug 16 20:24
system@...-0006592774ffed7e.journal   Aug 16 22:44
system@...-0006592968b99c6e.journal   Aug 17 00:58
```

## What this sets

One drop-in, `zz-steam-machine-journal.conf`:

| Setting | Value | Why |
|---|---|---|
| `Storage` | `persistent` | explicit, so the file states the whole policy |
| `MaxRetentionSec` | `1week` | the actual ask |
| `SystemMaxUse` | `512M` | backstop only; a week is ~160 MB at current rates |
| `SystemMaxFileSize` | `32M` | retention granularity, see below |

`MaxRetentionSec` can only delete whole files. A file is dropped when its newest entry is older than the limit. Left unset, `SystemMaxFileSize` defaults to 1/8 of `SystemMaxUse`, which would be 64 MB, or ~3 days per file, so a 1-week policy would in practice keep up to ~10 days. At 32 MB a file spans ~1.4 days and the week is honoured to within about that.

## Why the boot unit restarts journald

`systemd-journald` is one of the first processes on the system, running long before any unit of ours can be, and it reads its configuration exactly once, at start. It has no reload verb.

So on the boot after an update that ate the drop-in, restoring the file alone would leave journald running with the 50 MB cap until the next reboot, vacuuming the very window someone would later go looking for. `--boot` restores the file and restarts journald, but only when `ensure_etc_config` actually changed something. A restart is cheap and supported (the `/run/systemd/journal` sockets are socket-activated and outlive the daemon, so clients reconnect and nothing loses its stdout), but it can drop a handful of in-flight messages, and paying that on every boot to fix something that happens a few times a year is a bad trade.

## Usage

`--status` reports the measured span (`oldest entry`, `actual span`, `boots retained`) rather than the configured one. The two differ whenever the size cap binds before the time cap, and the measured figure is the one that answers "will last night's logs still be here tomorrow evening".

`--status` also reads the merged config back with `systemd-analyze cat-config` and names the file each value came from, warning if `MaxRetentionSec` is winning from anywhere other than ours. Checking our own file would confirm nothing.

`--install` and `--uninstall` need Desktop Mode: elevation on this box goes through `SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A`, which has nothing to draw in under Game Mode and fails with a bare `a password is required`.

## What is installed

| Path | Survives A/B update? |
|---|---|
| `/etc/systemd/journald.conf.d/zz-steam-machine-journal.conf` | only via the keep entry below |
| `/etc/atomic-update.conf.d/steam-machine-journal.conf` | yes, preserves itself |
| `/etc/systemd/system/steam-machine-journal.service` | yes, default keep list |

## Persistence

`/etc/systemd/journald.conf.d` is not on the default keep list (verified 2026-08-17: no such entry and no `/etc/systemd/**` wildcard; the systemd entries are specific to `/etc/systemd/system/*.{service,socket,mount}` and their drop-in and `.wants`/`.requires` directories). The keep entry names the specific file, never the directory, and `--boot` restores it from a unit at every boot. See [SteamOS persistence](../../docs/steamos-persistence.md).

Without the keep entry the drop-in is dropped on the next update, journald falls back to 50 MB, and the failure conceals itself: the next person looking for evidence of an overnight fault finds none, which reads as "nothing was logged" rather than "the log was truncated".

## Traps

- **The filename is the whole trick.** systemd sorts drop-ins by filename across all directories and the file sorted last wins. Valve's are `persistent-store.conf` and `system-max-use.conf`, so a `99-` prefix loses (`9` sorts before `s`) and the drop-in is silently overridden by the exact setting it exists to replace, with no error and no log line. `zz-` sorts after both. See [config drop-in ordering](../../docs/steamos-persistence.md#config-drop-in-ordering).
- journald has no reload. A restored drop-in does nothing until journald restarts, which is why `--boot` restarts it when the file changed.

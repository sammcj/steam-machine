# Reboot to Windows

One click from the Desktop, the app menu or the Steam library (Game Mode included) to boot Windows 11 once. The next boot after Windows is SteamOS again, with nothing to undo.

```bash
./install.sh              # socket + service in /etc, Desktop and app-menu shortcuts
./install.sh --status     # what is installed, the Windows entry, any pending BootNext
./install.sh --uninstall
bin/add-steam-shortcut    # add the Steam library entry (Steam must be closed)
```

## How it works

It sets UEFI `BootNext` to the firmware's `Windows Boot Manager` entry (currently `Boot0000`, the ESP on the 1 TB MiWhole NVMe), then reboots. The firmware consumes `BootNext` on that boot, so it is one-shot by construction, and it does not involve GRUB at all. GRUB's `next_entry` was the obvious alternative and did not take on this ESP (see [hardware/kernel/grub/custom.cfg.in](../../hardware/kernel/grub/custom.cfg.in)).

Setting `BootNext` needs root, and Game Mode cannot show a sudo askpass dialog. So the privileged half is a socket-activated unit:

- `steam-machine-windows.socket` listens on `/run/steam-machine-windows.sock`, mode `0600`, owner `deck`.
- Each connection starts one `steam-machine-windows@.service` as root. It finds the entry by exact label, sets `BootNext`, reads it back, replies `OK Boot0000` (or `ERROR ...`), then runs `systemctl --no-block reboot`.
- [bin/reboot-to-windows](bin/reboot-to-windows) is the client: it connects, prints and `notify-send`s the reply.

The service's logic is inline in the root-owned unit file in `/etc`. It never executes anything from this deck-owned repo, so editing the repo cannot escalate to root. `$$` and no backslashes in `ExecStart`, because systemd expands `$` and C escapes before `sh` sees them.

**Trade-off, taken deliberately:** any process running as `deck` can reboot the machine into Windows without a password. It is a reboot, not code execution as root, on a single-user console.

## Persistence

`/etc/systemd/system/*.socket`, `*.service` and `*.wants/**` are all on Valve's default keep list, so no `atomic-update.conf.d` entry is needed. `--boot` still restores the units by content. The shortcuts and `shortcuts.vdf` are in `/home`.

## The Steam shortcut

`bin/add-steam-shortcut` writes a non-Steam entry into every `userdata/*/config/shortcuts.vdf`. It refuses to run while Steam is running (Steam rewrites the file from memory on exit), takes a timestamped `.bak` first, updates an existing entry rather than duplicating it, and checks that its binary VDF writer round-trips before writing. Verified 2026-10-17 to reproduce the existing 12-entry file byte-for-byte.

## Verified

2026-10-17: the socket and service pass `systemd-analyze verify`. The privileged logic set `BootNext: 0000`, read it back, and `efibootmgr -N` cleared it, all without rebooting. A real reboot into Windows via the shortcut is the remaining test.

# sshd policy

Working. Access policy and keepalives for the SSH server, plus the keep entry that stops an A/B update discarding them.

```
sudo ./install.sh              install the drop-in, keep entry and boot unit
sudo ./install.sh --boot       restore what a SteamOS update dropped (run by a unit at every boot)
     ./install.sh --status     installed state plus effective settings via sshd -T
sudo ./install.sh --uninstall
```

## What it does

`/etc/ssh/sshd_config.d/10-steam-machine.conf` was already on the machine but tracked nowhere and pinned by nothing. The SteamOS keep list covers exactly two things under `/etc/ssh`, `/etc/ssh/*_key` and `/etc/ssh/*_key.pub`. Host keys and nothing else. The next A/B update would have deleted the drop-in and reverted sshd to stock Arch defaults:

| Setting | After an update, without the keep entry |
|---|---|
| `AllowUsers deck` | gone, every account on the box may log in |
| `PermitRootLogin no` | gone, falls back to `prohibit-password` |
| `ClientAliveInterval 60` | gone, back to `0`, dead sessions never reaped |

The first two are a silent loosening of access policy. Nothing breaks, nothing is logged; the machine simply becomes less locked down than you think it is. This subsystem tracks the drop-in in the repo, keep-lists it and restores it at boot.

## ClientAliveInterval

`ClientAliveInterval 60` / `ClientAliveCountMax 5`: five minutes of unanswered keepalives before a session is torn down. Both default to off.

The original reason for it is gone. `hardware/sleep/` used to hold a logind sleep inhibitor for as long as any sshd session existed, so a session whose client vanished (lid closed, Wi-Fi dropped, VPN flapped) would keep the machine awake indefinitely, and the fault would present as "the keepawake daemon is broken" rather than "there is a zombie session". That keepawake daemon was removed on 2026-08-18 because it wedged the Steam client (see [hardware/sleep/](../../hardware/sleep/README.md)), so a zombie session no longer pins the machine awake.

The keepalives stand on their own. A session registered with logind but backed by no live client is counted by `loginctl`, shows up in `who`, and can sit there for up to ~2 h 11 m of TCP retransmission timeout before the kernel gives up. Five minutes is deliberately tolerant: it rides out a brief Wi-Fi drop or a router reboot without killing a live session, while still reaping a genuinely dead one promptly. It also keeps NAT and stateful-firewall mappings warm, which stops idle sessions being blackholed.

The trade-off: a client that suspends for longer than five minutes loses its session. The right fix for long-lived work is `tmux` on this end (see [system/tmux/](../tmux/README.md)), not a longer timeout.

## Usage

```bash
./install.sh --status
sudo sshd -T | grep -iE 'clientalive|allowusers|permitrootlogin'
```

`PasswordAuthentication` is still `yes`. See the TODO in `sshd_config.d/10-steam-machine.conf`; do not flip it to `no` until a key login has been confirmed working from every client that needs to reach the box.

## What is installed

| Path | Survives A/B update? |
|---|---|
| `/etc/ssh/sshd_config.d/10-steam-machine.conf` | only via the keep entry |
| `/etc/atomic-update.conf.d/steam-machine-ssh.conf` | yes, preserves itself |
| `/etc/systemd/system/steam-machine-ssh.service` | yes, default keep list |

## Persistence

The default keep list covers only `/etc/ssh/*_key` and `*_key.pub`, so the drop-in needs its own entry, and `--boot` restores it from a unit at every boot. The entry names the one file, never `/etc/ssh/*` or the `sshd_config.d` directory: `/etc/ssh` is a directory openssh and SteamOS both ship into, and `99-archlinux.conf` and the symlinked `20-systemd-userdb.conf` are package-owned and restored by the update itself. See [SteamOS persistence](../../README.md#steamos-persistence).

## Traps

- **Lockout.** sshd is the only remote way into this machine, so every path that touches its config validates with `sshd -t` before anything is reloaded, and restores the previous file if validation fails.
- **Reload, never restart.** Reloads are `systemctl reload sshd`. A reload applies the new config to new connections only and leaves existing sessions, including the one running the install, untouched. A restart would drop them.

# sudo password caching and command allowlist

Working. One sudo authentication covers every `deck` shell for six hours, and `dmesg`/`journalctl` need no password at all.

```
./install.sh              install the drop-in, keep entry and boot unit
./install.sh --boot       restore what a SteamOS update dropped (run by a unit at every boot)
./install.sh --status     report state, change nothing
./install.sh --uninstall
```

## What it does

Every `sudo` re-prompted, no matter how recently the password was entered. Most shells on this machine have no terminal, so each re-prompt is a ksshaskpass dialog on the TV, and a three-command sequence meant three trips to the TV.

sudo's default `timestamp_type` is `tty`: the credential record in `/run/sudo/ts` is keyed on the controlling terminal. Sensible on a shared machine, but when there is no terminal at all (Game Mode, an agent shell, a script, a systemd unit) sudo falls back to keying the record on the parent process ID. Every new shell is a new ppid, so the record never matches anything and the timeout was never the limiting factor.

`timestamp_type=global` keys the record on the user instead. One record, shared by every shell `deck` owns, for 360 minutes (six hours):

```
Defaults:deck timestamp_type=global
Defaults:deck timestamp_timeout=360
```

## What this costs

For the length of the timeout, any process running as `deck` can run `sudo` without a password, not just the shell that authenticated. That is a real widening, and on a multi-user machine it would be the wrong call.

Taken deliberately here because:

- single-user living-room console; `deck` is the only real account,
- the only remote access is sshd restricted to `deck` (see [system/ssh/](../ssh/README.md)),
- `deck` is already in `wheel` with `(ALL) ALL`, so a password prompt on a TV nobody is watching was never much of a barrier,
- the alternative is a password dialog on the TV per command, which pushes towards worse habits than the setting does.

Scoped with `Defaults:deck` rather than a bare `Defaults`, so it is not a machine-wide change. `/run` is tmpfs, so the cache is still gone at every reboot.

Six hours because 5 minutes (the compiled-in default) did not cover a single `install.sh` run and 15 did not cover a working session over ssh, with the dialog landing on the TV where nobody is sitting when working remotely.

## The passwordless allowlist

Two things are exempt from the password, for `deck` only:

```
Cmnd_Alias SM_LOGS = /usr/bin/dmesg, /usr/bin/journalctl

deck ALL=(root) NOPASSWD: SM_LOGS
```

Chosen from what recurs. A survey of every Claude Code session transcript on this machine found 2,324 sudo invocations across 142 sessions, with `journalctl` and `dmesg` together at 139. Reading the kernel ring buffer and the previous boot's journal is most of what a shell without a terminal wants root for, and both are read-only.

The same survey is why the list stops there. `bash -c`/`sh -c` account for 186 invocations and `rg`/`cat`/`ls`/`grep` for another 538; allowlisting either group is blanket `NOPASSWD` written out longhand, so the six-hour credential cache is the mechanism for everything else.

Absolute paths, never bare names. A bare name would leave it to `PATH` to decide which binary runs as root.

Caveat recorded rather than hidden: run interactively on a terminal, both commands page through `less`, and `less` has a `!sh` shell escape. That is a root shell for anyone already sitting at a `deck` session. It is not a new capability (`deck` is in `wheel` with `(ALL) ALL`), so it is accepted, not defended against.

Host-local rules, if any, belong in a separate drop-in sorting after this one, and are deliberately not tracked here. Nothing in this subsystem depends on them.

## Usage

`--status` reports the Defaults resolved for `deck` via `sudo -U deck -l` and whether the whole sudoers set parses. Verified state:

```
timestamp_type (deck):    global
timestamp_timeout (deck): 360
parses:                   yes (whole set)
```

Behavioural check: `sudo -n true` succeeds from two separate shells with different ppids after a single authentication, which is the thing that was broken.

Check ordering after any edit with `sudo -U deck -l`. The rules print in parse order, so the `NOPASSWD` line must appear below the `(ALL) ALL` line:

```
User deck may run the following commands on steammachine:
    (ALL) ALL
    (root) NOPASSWD: /usr/bin/steamos-prepare-oobe-test
    (root) NOPASSWD: /usr/bin/steamos-chroot ...
    (root) NOPASSWD: /usr/bin/dmesg, /usr/bin/journalctl
```

The allowlist was verified as `deck` with the credential cache bypassed, not merely read back out of the config:

```
sudo -u deck sudo -n -k <cmd>      # -k ignores the cache, -n refuses to prompt

PASSWORDLESS-OK  : /usr/bin/dmesg --version
PASSWORDLESS-OK  : /usr/bin/journalctl --version
DENIED           : /usr/bin/true
DENIED           : /usr/bin/cat /etc/shadow
```

## What is installed

| Path | Survives A/B update? |
|---|---|
| `/etc/sudoers.d/zz-steam-machine` | only via the keep entry |
| `/etc/atomic-update.conf.d/steam-machine-sudo.conf` | yes, preserves itself |
| `/etc/systemd/system/steam-machine-sudo.service` | yes, default keep list |

The installed file has no extension: sudo skips any file in that directory whose name contains a dot. The repo copy carries `.conf` for the editor's benefit and `install.sh` strips it. This is also what makes the install safe: the candidate is written as `.zz-steam-machine.new`, which sudo ignores outright, then renamed into place atomically.

## Persistence

`/etc/sudoers.d` is not on the default keep list (`/etc/passwd`, `/etc/group` and `/etc/shadow` are), so the drop-in would be deleted by the next A/B update and the only symptom would be the prompts coming back. Hence the keep entry naming the specific file, plus `--boot` reinstalling it from a unit at every boot. See [SteamOS persistence](../../docs/steamos-persistence.md).

## Traps

- **The file is called `zz-` because `99-` loses.** sudo reads `/etc/sudoers.d` in lexical order, last match wins, and SteamOS ships `/etc/sudoers.d/wheel` with `%wheel ALL=(ALL) ALL`. Digits sort before letters, so no numeric prefix can beat `wheel`; a `NOPASSWD` rule in `10-` or `99-` parses cleanly, passes `visudo -c`, and is silently overridden. `zz-` sorts after both `wheel` and `wheel-prepare-oobe-test`. See [config drop-in ordering](../../docs/steamos-persistence.md#config-drop-in-ordering).
- **`install.sh` deletes the old `10-steam-machine` and `99-steam-machine` names on sight**, and that is not tidiness: a leftover copy defines the same `Cmnd_Alias` names a second time, which makes the whole sudoers set fail to parse. That happened during this change, and the rollback in `install_dropin` backed the new file straight out again.
- **Validate and roll back.** A malformed file in `/etc/sudoers.d` breaks sudo for every user, on a machine whose only other route to root is that same sudo. So `install.sh` runs `visudo -cqf` on the repo copy and refuses to install it if it does not parse, writes it under the dotted temp name sudo ignores, then renames, and re-runs `visudo -cq` over the whole set, restoring the previous file (or removing it) if that fails.
- **`sudo -V` gives a false negative.** It reports the settings for whoever runs it, and these are `Defaults:deck` entries, so `sudo -V` under root prints the unchanged compiled-in `tty` / 5 minutes and looks exactly like the drop-in having no effect. `--status` uses `sudo -U deck -l` for that reason.
- **Test as `deck` explicitly.** An agent shell on this machine may be running as root, and root's sudo succeeds unconditionally, so running the allowlist checks directly returns `PASSWORDLESS-OK` for everything including `cat /etc/shadow`. That looks like a catastrophically broken allowlist and is in fact the wrong user. Check `id -u` first.

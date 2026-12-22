# Shell setup

Working. Interactive-shell aliases and environment for this machine, sourced from the repo checkout.

```
./install.sh              wire bashrc.d/*.sh into ~/.bashrc
./install.sh --status     report current state
./install.sh --uninstall  remove the hook lines again
```

## What it does

The rest of the repo restores the machine. This restores the way it is driven: `g`, `p`, `P`, `gitwip` and the `cc*` family are the commands nearly every session on this box starts with, and a rebuild that brings back the subsystems but not those is only half a restore. They also document the setup: Claude Code is used here permissively, Homebrew and the .NET SDK are installed under `/home` rather than through pacman, and `~/.local/bin` is where hand-installed tools land.

Nothing in here is secret. No hostnames, no credentials, no private paths, no addresses. Re-check before adding anything, since the repo is public.

## What is where

| File | Contents |
| --- | --- |
| `bashrc.d/env.sh` | `PATH`, Homebrew `shellenv`, `DOTNET_ROOT` |
| `bashrc.d/aliases.sh` | `vi`, the `cc`/`ccc`/`ccr`/`ccd`/`cccd`/`ccrd` Claude Code aliases, `g`/`p`/`P`/`gitwip`, `trigger_detect_tv` |

The subsystem-specific shell functions are not here. They live with the hardware they belong to, and each subsystem's own installer wires them up:

| Function | Snippet |
| --- | --- |
| `wayland` | [`hardware/display/bashrc.d/wayland.sh`](../../hardware/display/bashrc.d/wayland.sh) |
| `coolercontrol` | [`hardware/coolercontrol/bashrc.d/coolercontrol.sh`](../../hardware/coolercontrol/bashrc.d/coolercontrol.sh) |

## PATH ordering

Preserved exactly as it was before this was factored out, since it is easy to break by reordering:

1. `~/.local/bin` prepended,
2. Homebrew prepends itself in front of that,
3. `~/.dotnet` appended at the tail.

So brew's tools shadow `~/.local/bin`, and both shadow anything from dotnet. Each block is guarded on the thing existing, so the file is safe to source on a machine where brew or the .NET SDK was never installed.

## `trigger_detect_tv`

Forces the TV to be re-detected after it was switched on later than the machine, the converter-is-the-sink problem written up in [hardware/display/](../../hardware/display/README.md).

It used to be an inline `sudo sh -c 'echo 0 > ... ; sleep 2; echo 1 > ...'` against a hardcoded `/sys/kernel/debug/dri/0/DP-1/trigger_hotplug`. It now calls [`display-redetect`](../../hardware/display/bin/display-redetect), which finds the connected connector instead of assuming card 0 / `DP-1`, takes a lock, and is the identical script the four automatic triggers (Shift+Esc, controller connect, boot, resume) run. Typing it by hand and the hotkey firing do the same thing.

`--force` skips the 60 s debounce, which is what you want when you have deliberately typed it. `--tag manual` gives it its own debounce stamp so a manual run does not suppress the controller-connect trigger seconds later.

## Konsole start directory

Konsole opens in this repo. That is one line under `[General]` in the default profile, `~/.local/share/konsole/Sam.profile`, set by hand and not by `install.sh`:

```ini
Directory=/home/deck/git/steam-machine
```

It is on `/home`, so it survives updates. To change it: Settings > Edit Current Profile > General > Initial directory.

## Usage

No root needed. `./install.sh --status` reports whether each snippet is wired into `~/.bashrc` and whether the file it points at exists.

## What is installed

`install.sh` appends one guarded block per snippet to `~/.bashrc` (a marker comment and a source line, for `env.sh` then `aliases.sh`) and nothing else:

```bash
# steam-machine: shell environment
[[ -f /home/deck/git/steam-machine/system/shell/bashrc.d/env.sh ]] && . /home/deck/git/steam-machine/system/shell/bashrc.d/env.sh
```

The snippets are sourced from the repo, not copied. Editing `bashrc.d/aliases.sh` takes effect in the next shell with nothing to reinstall, and the file under version control is the one in use, so there is no copy to drift. Same pattern as the two hardware subsystems above.

`--uninstall` removes only the exact lines the installer wrote, after taking a backup. If a block has been hand-edited it is reported and left alone, because running `sed` blind over someone's `~/.bashrc` is a bad trade.

## Persistence

`~/.bashrc` and the repo checkout are both on `/home`, which an A/B update does not touch, so there is no keep entry and no `--boot` self-heal. This is the exception in this repo rather than the rule. See [SteamOS persistence](../../docs/steamos-persistence.md).

## Traps

Two aliases have teeth:

- `ccd` is `claude --dangerously-skip-permissions`. Defensible on this machine specifically: a living-room console whose whole state is this repo, a Steam library and an image that can be reflashed. Not a defensible default on anything holding credentials or someone else's data.
- `gitwip` is `git add .; git commit -n -m "automated commit"; git push`. Deliberately blunt; the realistic alternative was not committing at all. But this repo is public, and it has two teeth: `git add .` stages whatever happens to be untracked, and `-n` skips the pre-commit hooks, so a gitleaks hook does not run. `.gitignore` already covers `gitleaks-report.json` and `.claude/`; keep it honest, and do not fire this in a tree you have not looked at.

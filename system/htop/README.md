# htop configuration

Working. One tracked htoprc for both `deck` and `root`, kept across reboots and SteamOS A/B updates.

```
./install.sh              install for root and deck (idempotent)
./install.sh --save       copy deck's live htoprc back into the repo
sudo ./install.sh --apply force repo -> both destinations
./install.sh --status     report current state
```

## What it does

htop reads its config from the first of these that exists:

```
$HTOPRC
$XDG_CONFIG_HOME/htop/htoprc
~/.config/htop/htoprc
~/.htoprc
/etc/htoprc                 <- read-only fallback
```

`/etc/htoprc` carries the config, allowlisted so it survives updates. root picks it up via the fallback, which gives both accounts one config to maintain instead of two. deck gets a copy in `~/.config/htop/htoprc` owned by deck.

Neither home directory loses its config to a SteamOS update. Both are on the home partition (`nvme0n1p8`), which updates never touch:

```
$ findmnt -no TARGET,SOURCE /root /home
/root  /dev/nvme0n1p8[/.steamos/offload/root]
/home  /dev/nvme0n1p8
```

`/root` is a SteamOS offload mount, bind-mounted from the home partition and writable regardless of `steamos-readonly`. So if settings revert for either account, an OS update is not the cause. See Traps for the two real causes.

## CPU frequency and temperature in htop

`show_cpu_frequency=1` and `show_cpu_temperature=1` are both set. Measured behaviour on this machine:

```
0[||||||||||||||||          25.3% 1299MHz N/A]   4[||||||||||    17.1% 5199MHz N/A]
1[|||||||||||             17.8% 5209MHz 34°C]   5[|||||         8.7% 5199MHz N/A]
```

Frequency works. Per-core temperature does not, and cannot. `k10temp` on this CPU exposes exactly two sensors:

```
temp1_label: Tctl     # package
temp3_label: Tccd1    # CCD die
```

There are no per-core thermal sensors on AMD. The die reports one package temperature, not eight. htop's per-core temperature display is effectively an Intel `coretemp` feature; here it maps the one reading it finds onto a single arbitrary core and prints `N/A` for the other seven.

`btop` (already installed at `/usr/bin/btop`) looks better, showing a temperature against every core with no `N/A`, but it is printing the same package number eight times. Tidier presentation of the same single sensor.

For temperature, in increasing order of usefulness:

- Turn `show_cpu_temperature` off in htop; it only adds `N/A` noise across most of the row.
- `watch -n1 sensors` for the actual `Tctl` / `Tccd1` values.
- CoolerControl, the only one of these that plots temperature over time: see [hardware/coolercontrol/](../../hardware/coolercontrol/README.md).

For frequency, htop's Text meter mode (`column_meter_modes` entry `2` instead of `1`) is far more legible than the bar:

```
0: 13.2% sys: 7.9% low: 0.0% vir: 0.0% freq:  964MHz temp:N/A
```

It costs the bar graph and a lot of horizontal width, a fair trade on a TV but not in a small terminal. CPU frequency readings on AMD derive from APERF/MPERF and only tick in C0, so an apparently pinned 5.2 GHz at idle is not what it looks like: see [system/power/](../power/README.md).

htop shows 8 CPU meters, not 16, because [SMT is off in the BIOS](../../README.md#smt-is-off-in-the-bios).

## Usage

The repo is the source of truth, but htop is the editor. After tweaking settings in htop and quitting with `q`:

```
./install.sh --save        # live config -> repo
sudo ./install.sh --apply  # repo -> /etc/htoprc and deck
git add -A system/htop && git commit
```

`--apply` also removes `/root/.config/htop/htoprc` if present, see Traps.

## What is installed

| File | Purpose |
| --- | --- |
| `/etc/htoprc` | system-wide config: root, and any account without its own |
| `/etc/atomic-update.conf.d/steam-machine-htop.conf` | keeps the above across A/B updates |
| `/etc/systemd/system/steam-machine-htop.service` | restores both at boot, in case the allowlist entry itself was lost |
| `~deck/.config/htop/htoprc` | deck's copy, owned by deck |

The boot unit restores `/etc/htoprc` whenever it differs from the repo (nothing on the system writes that file, so any difference means an update removed it), but restores deck's copy only when missing. `/home` survives updates, so a difference there is a deliberate in-htop tweak, and overwriting it every boot would undo exactly the settings this is meant to keep.

## Persistence

`/etc/htoprc` needs the keep entry and the self-heal; `/root` and `/home` do not, because both are on the home partition. All three `/etc` paths are on the overlay, so none of this needs the rootfs unlocked. See [SteamOS persistence](../../README.md#steamos-persistence).

## Traps

- **htop only saves on a clean exit.** Quit with `q`. Ctrl-C, closing the terminal, or a dropped SSH session sends a signal, and htop logs `A signal N (...) was received, exiting without persisting settings to htoprc`. Every change made that session is discarded.
- **A root-owned htoprc in deck's home.** `sudo htop` inheriting `HOME=/home/deck` rewrites the file as root. After that htop still displays the right layout and still accepts changes, but silently fails to save them, with no error. `./install.sh --status` checks for this.
- **`/root/.config/htop/htoprc` shadows `/etc/htoprc`.** As soon as root runs htop and exits cleanly it writes that file, permanently, since `/root` is offloaded and nothing ever clears it. `--apply` removes it so an updated `/etc/htoprc` reaches root again. Without that, root would silently keep whatever layout it last captured.

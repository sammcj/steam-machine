# CoolerControl

Status: working, off by default. Monitoring only; it never touches the fan curves. The API is read/write behind a single password.

```bash
coolercontrol on       # start now, and on every boot until turned off
coolercontrol off      # stop now, don't start on boot
coolercontrol          # status (default); also `ui`, `logs [N]`
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh        # install, verify, leave OFF
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --lan  # as above, also listen on the LAN
./install.sh --status
```

## What it does

Web-based temperature, fan and power monitoring on port **11987**: [http://localhost:11987](http://localhost:11987) from this machine, `http://<this machine>:11987` from the home network when `--lan` is applied.

Builds on [hardware/sensors/](../sensors/README.md). CoolerControl reads hwmon, so everything that setup exposed (IT8696E fan RPM and VRM temps, SATA SSD temps) shows up here without further work.

### Off by default

The daemon is a root process polling hwmon and the Super I/O every couple of seconds, with a read/write API reachable from the whole LAN, and it is only wanted while measuring something. So the install leaves it disabled and it is turned on per session with the `coolercontrol` shell function.

"On" deliberately persists across reboots: enable it from a shell, reboot into gaming mode, and it is still there collecting. The enable symlink lives under `/etc/systemd/system/multi-user.target.wants/`, on the default SteamOS keep list, so that survives an A/B update too. "Off" is the absence of that symlink, so a disabled daemon never quietly comes back.

Nothing is removed either way: binary, config, password and keep entry all stay put, so `on` brings it back exactly as it was. Because `on` is `systemctl enable --now`, the unit's `ExecStartPre` runs and re-asserts `apply_on_boot = false` before the daemon can touch anything, so an OS update in the meantime cannot resurrect fan control.

### Deliberately read-only

`apply_on_boot = false` is set in `/etc/coolercontrol/config.toml`. The board's fan curves stay under BIOS control, matching the rule in [hardware/sensors/](../sensors/README.md#the-it87-driver): nothing here writes `pwmN_enable`. CoolerControl is fully capable of taking over the fans; this setting stops it reapplying saved profiles on every start, so a stray click in the UI can't quietly become permanent.

`install.sh` checks this after starting the daemon, and `--status` re-checks it any time: all five `it8696` `pwmN_enable` must read `2` (automatic). A `1` means something has taken manual control.

It is re-asserted on every daemon start by `--boot`, because the setting only holds as long as `/etc/coolercontrol/config.toml` does.

`liquidctl_integration = false` as well. There is no liquidctl-supported hardware in this build (the AIO is a plain PWM unit on an ITE header), and disabling it avoids the Python dependency and the USB probing that come with it.

### Sensor labels are not the lm_sensors ones

CoolerControl reads `/sys/class/hwmon` directly and does not use libsensors, so `/etc/sensors.d/steam-machine.conf` has no effect here. Out of the box you get raw `temp1` to `temp6` and `fan1` to `fan5`, including the unconnected channels and the duplicate `gigabyte_wmi` chip.

Rename and hide them once in the UI (click a channel, then the pencil icon); it is stored in `/etc/coolercontrol/config-ui.json` and persists. The mapping is the correlated label table in [hardware/sensors/](../sensors/README.md#sensor-labels). Hide the whole `gigabyte_wmi` device so nothing double-counts.

### History is in memory only

The daemon keeps a rolling status history in RAM and starts empty on every restart. There is no on-disk time-series database. For retention beyond that window, scrape the Prometheus endpoint at `http://<this machine>:11987/metrics`. It emits `coolercontrol_temperature_celsius`, `_fan_rpm`, `_duty_percent`, `_frequency_hertz` and `_power_watts`, labelled by `device`, `device_uid` and `sensor`/`channel`. It requires authentication like the rest of the API, so a scraper needs an access token (Settings, then Access Tokens in the UI).

### Network exposure

`./install.sh --lan` binds `0.0.0.0:11987`. Revert with a plain `./install.sh`, which puts it back to `127.0.0.1` and `[::1]`. `--lan` sets two keys in `[settings]`:

| Key                          | Why                                                        |
| ---------------------------- | ---------------------------------------------------------- |
| `ipv4_address = "0.0.0.0"`   | listen on every interface, not just loopback               |
| `allow_unencrypted = true`   | the daemon otherwise refuses plain HTTP from non-localhost |

This is full read and write access, protected only by the single UI password. **CoolerControl has no read-only mode.** There is one credential and it grants everything; even a plain `GET /devices` is `401` without it. Access tokens exist but are for external service authentication and carry no reduced scope. Read-only over the LAN would mean a reverse proxy in front that rejects everything but `GET`/`HEAD` and `POST /login`, a second daemon to install and maintain, not worth it on a home network behind NAT.

Consequences:

- Anyone on the LAN who guesses the password can take over the fan curves. Use a real password.
- It is plain HTTP, so that password crosses the network in the clear on each login. The daemon also serves HTTPS on the same port with a self-signed cert (`https://<host>:11987`); use it despite the browser warning.
- Do not port-forward this. `allow_unencrypted` exists because upstream expects TLS for anything beyond a trusted network.

## Usage

```bash
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --disable   # what `coolercontrol off` calls
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --enable    # what `coolercontrol on` calls
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --uninstall
```

`coolercontrol` is a shell function from `bashrc.d/coolercontrol.sh`, sourced by `~/.bashrc` (the installer adds the one `source` line; editing the snippet takes effect in the next shell, no reinstall). It handles sudo itself: its own prompt on a real terminal, the graphical askpass on the TV when there is no TTY. `--disable` / `--enable` are thin wrappers over `systemctl disable --now` / `enable --now`; prefer the function. `--status` shows which state it is in and whether the `~/.bashrc` hook is in place.

A fresh `./install.sh` starts the daemon once and checks the API answers before disabling it, so a bad binary or a broken config surfaces at install time rather than in front of a benchmark.

`--boot` exists for the service's `ExecStartPre`, not for typing.

`install.sh` is idempotent. The 37 MB binary is pinned by version and sha256 and cached under `~/.cache/` rather than committed. To upgrade, bump `VERSION` and `SHA256` at the top of the script and re-run.

### Login and password reset

Login is `CCAdmin` plus a password, set in the UI under Settings, then Password. The factory default is `coolAdmin`; it is not the default here, since the UI is on the LAN.

The password hash lives in `/etc/coolercontrol/.passwd`. Deleting `/etc/coolercontrol` (which is what an OS update does without the keep entry) takes it with it, and what comes back is not the factory default either. If locked out, stop the daemon and reset:

```bash
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A systemctl stop coolercontrold
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A \
    /home/deck/.local/lib/coolercontrol/coolercontrold --reset-password
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A systemctl start coolercontrold
```

That restores `coolAdmin`. Set a real one again straight after.

## What is installed

Only `coolercontrold`. Since v4 the daemon embeds the entire web UI and serves it itself, so the separate desktop app buys nothing on a machine whose only display is a TV running Gamescope, and the web UI is reachable from a laptop anyway.

There is no packaged build for SteamOS. Upstream publishes a standalone x86_64 binary per release, which is what this uses: it links only `libc`, `libm` and `libgcc_s`, so nothing else has to be installed. Nothing lands in `/usr`, so unlike `it87` there is no module to rebuild. The binary is root-owned despite living under `/home`: systemd runs it as root, and a root-executed binary should not be user-writable.

| Path                                                          | Survives A/B updates?                 |
| ------------------------------------------------------------- | ------------------------------------- |
| `/home/deck/.local/lib/coolercontrol/coolercontrold`          | yes, `/home` is its own partition     |
| `/var/lib/coolercontrol/`                                     | yes, `/var` is its own partition      |
| `/etc/systemd/system/coolercontrold.service`                  | yes, on the default `/etc` keep list  |
| `/etc/coolercontrol/*`                                        | only via the keep entry below         |
| `/etc/atomic-update.conf.d/steam-machine-coolercontrol.conf`  | yes, keeps itself                     |
| `~/.cache/steam-machine-coolercontrol/`                       | yes, download cache                   |
| `~/.bashrc` hook to `bashrc.d/coolercontrol.sh`               | yes, `/home` is its own partition     |

## Persistence

Only an allowlisted subset of `/etc` survives a SteamOS A/B update; see [SteamOS persistence](../../README.md#steamos-persistence). The default list covers the unit and its enable symlink. It does not cover `/etc/coolercontrol`, and losing that directory is the one failure here that is more than cosmetic: the daemon would come back with the upstream default `apply_on_boot = true` and start reapplying saved profiles to the fans.

Both halves of the repo-wide pattern are used:

1. `atomic-update.conf.d/steam-machine-coolercontrol.conf`, installed to `/etc/atomic-update.conf.d/`.
2. `install.sh --boot`, wired in as the daemon's `ExecStartPre`. It reinstalls the keep entry if missing, regenerates the config if the whole directory went, and re-asserts the monitoring-only settings before the daemon can act on them. There is no `-` prefix on the `ExecStartPre`: if monitoring-only can't be guaranteed, not starting is the right outcome. That costs temperature graphs, not boot.

This is the one place in this repo that allowlists a wildcard (`/etc/coolercontrol/*`) rather than named files. Nothing ships `/etc/coolercontrol`: no pacman package owns it and the daemon comes from a standalone binary, so there is no upstream version to shadow. Naming files individually would instead mean silently losing any new state file a future CoolerControl release adds.

`./install.sh --status` reports whether the keep entry is present and current.

## Traps

- **Do not sweep `pwm4`.** It is an unpopulated header and the BIOS never configures its automatic trip points. Writing `pwm4_enable = 1` is a one-way trip: `it87`'s `check_trip_points()` rejects the write back to `2` with `EINVAL` ("Inconsistent trip points" in `dmesg`), and this survives a `modprobe -r it87` because the inconsistency is in the chip registers, not the driver's cache. Only a reboot, where the BIOS reinitialises the chip, restores it. Harmless to cooling (nothing is plugged in) but `install.sh --status` flags the channel until then.
- **Resolve hwmon by name, never by index.** hwmon numbering is probe-order and shifts between boots. To re-derive tach to fan pairing, drive one `pwmN` at a time and watch every tach, setting `pwmN_enable` to `1` first and back to `2` afterwards or the board firmware never resumes its curve:

  ```bash
  H=$(dirname "$(grep -lx it8696 /sys/class/hwmon/*/name)")
  for p in 1 2 3 5; do echo 1 > $H/pwm${p}_enable; echo 60 > $H/pwm$p; done
  echo 255 > $H/pwm1; sleep 8; grep . $H/fan*_input   # repeat per channel
  for p in 1 2 3 5; do echo 2 > $H/pwm${p}_enable; done
  ```

- **`fan3` never drops below 1516 rpm at 0% duty.** That floor is what identifies it as the pump: a fan on a PWM header reaches 0, a pump tracks duty above a floor it will not cross. Airflow by hand is a poor signal for it.
- **`fan5` (case fan, 3-pin DC on CPU_OPT) stalls below its start-up voltage.** The header is in Voltage/DC mode with a 30% minimum duty in Smart Fan 6; the start threshold sits between 26% and 30%. A stalled DC fan reads 0 rpm exactly as an idle fan would, so if `fan5` ever reads 0 again, that margin is the first thing to check. Do not revert to PWM mode: a 3-pin fan on a PWM header sees a permanent 12 V and runs at full, a permanent contributor to the idle noise floor.

## History

The tach sweep, the case fan work and the initial on-machine verification are in [history.md](history.md).

## References

- [CoolerControl docs](https://docs.coolercontrol.org/)
- [GitLab releases](https://gitlab.com/coolercontrol/coolercontrol/-/releases), where `VERSION`/`SHA256` come from

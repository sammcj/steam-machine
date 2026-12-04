# Secondary game library - BTRFS RAID1

Status: **retired 2026-12-04.** Both MX500s were repartitioned in Windows as a Storage Spaces mirror. `install.sh --uninstall` was run and the stale BTRFS primary superblock magic (8 bytes at `0x10040`, inside the Microsoft reserved partition) was wiped on both disks with `wipefs -o 0x10040`. Without that wipe, `99-holo-automount.rules` mounts the dead BTRFS at `/run/media/deck/SATA` on boot and can write into the Windows array. Note `umount` on the host does not release mounts held in Steam's pressure-vessel or distrobox namespaces; quit those first.

```bash
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh              # full setup
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --no-dedupe  # skip dedupe timer
SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A ./install.sh --boot       # what the boot unit runs
./install.sh --status
./bin/storage-report.sh
./bin/dedupe.sh --dry-run
```

## What it does

The two Crucial MX500 2 TB SATA SSDs, mirrored, mounted at `/home/deck/SATA` and usable as a second Steam library.

| | |
| --- | --- |
| Devices | `/dev/sda`, `/dev/sdb` (whole-disk, no partition table) |
| UUID | `ae6c1cf6-9aa0-42d6-8745-28e5d05a12dd`, label `SATA` |
| Profile | `RAID1` for data, metadata and system |
| Usable | 1.82 TiB |
| Subvolume | `@SATA` |
| Mount | `/home/deck/SATA` |

The mount point moved from `/home/deck/Games` to `/home/deck/SATA` on 2026-08-02, with the subvolume (`@games` to `@SATA`) and filesystem label (`games` to `SATA`) renamed to match. **`/home/deck/Games` is not a leftover mount point - do not delete it.** It is an ordinary directory on the boot NVMe holding games moved off this array.

### SteamOS will not automount this, by design

`/usr/lib/hwsupport/steamos-automount.sh` is hard-wired to ext4:

```bash
# We need symlinks for Steam for now, so only automount ext4 as that'll Steam will format right now
if [[ ${ID_FS_TYPE} != "ext4" ]]; then
    echo "Error mounting ${DEVICE}: wrong fstype: ${ID_FS_TYPE}"
    exit 2
```

It is also per-device (`sdb1`-style), the wrong shape for a two-device array. So this uses a normal fstab entry, and Steam is pointed at the result as a library folder. Functionally identical from the Deck UI's side: Settings, then Storage lists library folders, not block devices.

### One filesystem, one mount point

The array is hidden from udisks by `/etc/udev/rules.d/60-steam-machine-storage.rules`, so it does not appear in Dolphin's device list. fstab mounts it; there is nothing to click. See [Traps](#traps) for what clicking it did.

To get at the top-level subvolume deliberately (which is how the `@SATA` rename was done), mount it somewhere temporary and unmount it again:

```bash
sudo -A mount -o subvolid=5 UUID=ae6c1cf6-... /run/sata-top
```

### Mount options

```
UUID=ae6c1cf6-... /home/deck/SATA btrfs \
  noatime,compress=zstd:1,discard=async,space_cache=v2,subvol=@SATA,commit=120,nofail,x-systemd.device-timeout=15s 0 0
```

- `noatime`: games do enormous numbers of reads; atime updates are pure write wear for nothing.
- `compress=zstd:1`: cheapest useful level. Btrfs detects incompressible extents and stores them raw, so precompressed game assets cost almost nothing while text, configs, shaders and Proton prefixes compress well. Higher levels burn CPU that a game wants.
- `discard=async`: queued TRIM. Synchronous `discard` stalls on large deletes, and uninstalling a 150 GB game is exactly that case.
- `space_cache=v2`: free-space tree. The v1 cache has known scaling problems on large filesystems.
- `commit=120`: 4x the default 30 s between commits, fewer metadata writes on a volume that is overwhelmingly reads. Widens the power-cut loss window to 2 min, the right trade for re-downloadable game installs and the wrong one for save data. Saves live in `/home`, which keeps the default.
- `nofail`: this machine's only display is a TV. Dropping to an emergency shell it cannot render is worse than booting without the library.
- `ssd`: not specified; the kernel sets it automatically from `rotational=0`.

Deliberately not used:

- `autodefrag`: write amplification on exactly the large files it would be defragmenting, and it fights `compress`. Wrong for a game library.
- `nodatacow`: would disable checksums, and checksums are the entire reason a RAID1 can repair itself rather than just detect a difference. It also silently disables compression.
- `degraded`: never as a permanent mount option. If a disk drops out, the array should fail to mount and say so, not quietly run unmirrored for months. Mounting degraded is a deliberate manual act; the command is in `bin/storage-report.sh`'s output.

### Dedupe, scoped on purpose

Dedupe is enabled, with an expected return of single-digit GB on a 1.82 TiB volume. Run naively it would cost read performance. Btrfs has no in-kernel dedupe; this is an out-of-band `duperemove` pass. The return breaks down unevenly:

- Game assets: near zero, and actively harmful. Titles ship precompressed, unique data. There is nothing to match, and deduping splits the large sequential extents that determine level load times.
- Proton prefixes (`steamapps/compatdata`): worthwhile. One per game, ~0.5-1 GB each, and every one is a near-identical tree of Windows DLLs.
- Shader caches (`steamapps/shadercache`): worthwhile, same reason, and fragmentation there is harmless because they are read in small random chunks anyway.

So `bin/dedupe.sh` runs over `compatdata` and `shadercache` only, at `ionice -c3 nice -n19`, monthly. `--all` widens it to the whole volume to measure it; `--dry-run` reports without changing anything.

`compress=zstd:1` is doing far more than dedupe is, and it costs nothing ongoing. If only one is kept, keep the compression.

`duperemove` comes from pacman, so an A/B update deletes it. Rather than carry a boot unit for that, `dedupe.sh` reinstalls it on demand; the timer is monthly, so one pacman call a month is cheap.

## Usage

`install.sh --uninstall` unmounts and removes the fstab entry and timers. It never touches the filesystem or anything on it.

Check health with `bin/storage-report.sh`: capacity, per-device error counters (read/write/flush/corruption/generation, persistent across reboots), last scrub result, and timer state.

### Registering with Steam

The mount is automatic; telling Steam about it is a one-time action, and it cannot be done while Steam is running. Steam holds `libraryfolders.vdf` in memory and rewrites it on exit, discarding outside edits.

Either:

- Desktop mode: Steam, Settings, Storage, `+`, `/home/deck/SATA`. This is what Steam itself does.
- Scripted, with Steam fully closed:
  ```bash
  ./bin/steam-add-library.sh          # backs up the vdf, validates the edit
  ./bin/steam-add-library.sh --check  # status only
  ```

Afterwards it appears in Settings, then Storage as a second drive, and the install dialog offers a drive picker.

### If a disk fails

1. `bin/storage-report.sh`: a non-zero `corruption_errs` or `read_io_errs` on one device, with the array still readable, means the mirror is doing its job.
2. Do not add `degraded` to fstab. Mount it manually, read-only, to get data off:
   ```bash
   sudo -A mount -o degraded,ro UUID=ae6c1cf6-9aa0-42d6-8745-28e5d05a12dd /home/deck/SATA
   ```
3. Replace, then `btrfs replace start <devid> /dev/sdX /home/deck/SATA`, followed by a scrub.

Everything on here is re-downloadable, so the mirror is about avoiding a 150 GB re-download and catching a dying drive early, not about backup. Nothing irreplaceable should live on it.

## What is installed

| Unit | Schedule | Why |
| --- | --- | --- |
| `btrfs-scrub@home-deck-SATA.timer` | monthly | verifies every block against checksums and repairs from the good mirror |
| `fstrim.timer` | weekly | belt and braces alongside `discard=async` |
| `steam-machine-dedupe.timer` | monthly | `bin/dedupe.sh` over `compatdata` and `shadercache` |
| `steam-machine-storage.service` | every boot | restores fstab entry, udev rule and timer if an update dropped them |

Scrub is the important one. Btrfs only notices a bad copy when something reads it, and game files sit untouched for months. A RAID1 that is never scrubbed is a RAID1 that rots quietly. `discard=async` can fall behind under sustained deletes, hence the weekly trim as well.

## Persistence

Everything here is in `/etc`, which survives reboots unconditionally. Only an allowlisted subset of `/etc` survives a SteamOS A/B update; see [SteamOS persistence](../../docs/steamos-persistence.md).

| File | On the keep list? | Covered by |
| --- | --- | --- |
| `/etc/systemd/system/*.service`, `*.wants/**` | yes | - |
| `/etc/systemd/system/steam-machine-dedupe.timer` | no | `atomic-update.conf.d/steam-machine-storage.conf` and `--boot` |
| `/etc/udev/rules.d/60-steam-machine-storage.rules` | no | `atomic-update.conf.d/steam-machine-storage.conf` and `--boot` |
| `/etc/fstab` | no | `--boot` only |

`*.timer` is not on the default keep list although `*.service` and `*.wants/**` are, so without the keep entry an update would delete the dedupe timer and leave its wants symlink dangling: no error anywhere, monthly dedupe silently stops.

`/etc/fstab` deliberately gets no keep-list entry. Allowlisting a path shadows every future upstream version of it, and fstab is a file SteamOS owns and reshapes across releases (partsets, `/efi`, `/esp`). Pinning this machine's copy would quietly block all of that. So `steam-machine-storage.service` runs `install.sh --boot` at every boot, which re-adds the entry if it is missing and does nothing if it is not.

Losing the fstab entry means the library does not mount. With `nofail` there is no error, just an empty `/home/deck/SATA` that Steam cannot write to (see [Traps](#traps)).

The other update casualty is the `duperemove` binary, which `dedupe.sh` reinstalls itself.

Verified by unmounting and remounting through the fstab entry rather than by reboot, and by simulating an update: stock fstab, rule and keep entry deleted, then `--boot`, which restored all three and remounted clean. A second `--boot` was a no-op.

## Traps

- **`nofail` leaves an ordinary empty directory when the mount fails**, which Steam will install into, silently filling the 2 TB boot NVMe while appearing to work. So the directory underneath the mount is `root:root 0555`. If the mirror does not come up, Steam gets `EACCES` and reports an error instead. The subvolume root mounted on top is `deck:deck 0755`. Verified both ways.
- **Never mount this array through udisks (Dolphin).** udisks mounts per device, so a two-device array offers it the same filesystem twice, and it mounts the top-level subvolume (`subvolid=5`) at `/run/media/deck/<label>` next to the fstab mount of `@SATA`, making every file reachable by two paths nothing knows are the same storage. On 2026-08-02 this produced three simultaneous mounts (`games`, `games1`, `games2`) that udisks could not clean up: it attributes the mount to `/dev/sdb` while `/proc/mounts` names `/dev/sda`, because multi-device btrfs is outside its model (`udisksd: Error cleaning up mount point /run/media/deck/games: Device or resource busy`). The udev rule hides the array for this reason; `install.sh --status` reports `extra mounts:` if it recurs.
- **A restored fstab entry does not mount anything that boot.** It applies at the next one. Remounting underneath a running session is the worse failure on a machine whose only display is a TV.
- **`commit=120` widens the power-cut loss window to 2 min.** Keep save data on `/home`.
- **Recovery is by UUID and a manual degraded mount**, never a permanent `degraded` option. See [If a disk fails](#if-a-disk-fails).

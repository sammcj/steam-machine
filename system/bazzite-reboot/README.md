# Reboot to Bazzite

Clicking the shortcut on the Desktop, in the app menu or in the Steam library (Game Mode included) boots Bazzite once. The boot after that goes back to SteamOS.

```bash
./install.sh              # socket + service in /etc, Desktop and app-menu shortcuts
./install.sh --status     # what is installed, the Bazzite entry, any pending BootNext
./install.sh --uninstall
bin/add-steam-shortcut    # add the Steam library entry (Steam must be closed)
```

Bazzite was cloned on 2026-12-26 from the MiWhole to a 1 TB BIWIN NV7400, which is in a USB enclosure until it is fitted internally; the shortcut fails or boots over USB until then. Layout: 600M ESP, 2G `bazzite_xboot` (ext4), 951G `bazzite` (btrfs).

## How it works

This is the same design as [windows-reboot](../windows-reboot/README.md): a deck-only socket starts a root-owned oneshot, which sets UEFI `BootNext` and runs `systemctl --no-block reboot`. Its logic is written directly in the unit file in `/etc` and never runs anything from this repo. The client is [bin/reboot-to-bazzite](bin/reboot-to-bazzite).

**Finding the entry.** The firmware labels Bazzite's entry `Fedora`, a name that any Fedora-family install would also use. So the service doesn't match on the label:

1. It finds the disk that holds the filesystem labelled `bazzite`.
2. It finds that disk's ESP by partition type.
3. It picks the `shimx64.efi` boot entry on that ESP's PARTUUID.

This keeps working if Bazzite is reinstalled and the GUIDs change. It's currently `Boot0003`.

[bin/add-steam-shortcut](bin/add-steam-shortcut) loads the windows-reboot tool and only swaps the name and target.

## Persistence

`*.socket`, `*.service` and `*.wants/**` are all on Valve's default keep list, and the shortcuts are in `/home`. `--boot` restores the units by content.

## Verified

2026-12-04:
- `systemd-analyze verify` passes on both units.
- A dry run of the service logic resolved `Boot0003`, and printed `ERROR` when no `bazzite` filesystem was found.
- `efibootmgr -n 0003` was accepted, then cleared with `-N`.

`bin/add-steam-shortcut` added the Steam library entry (run as `deck`, with Steam closed via `steam -shutdown`).

Not yet tested: a real reboot via the shortcut.

## Not done yet: Bazzite → SteamOS

The reverse shortcut has to be set up from inside Bazzite. Unlike SteamOS, Bazzite keeps `/etc` changes across updates, so a socket unit like this one works there without any keep-list entry. The target is the firmware's `SteamOS` entry (`steamcl.efi` on `nvme0n1p1`). Simplest version: run `sudo efibootmgr -n <SteamOS entry>` and reboot.

---

# Playing SteamOS-installed games from Bazzite

Bazzite can use the games installed on SteamOS without downloading them again. Only one OS runs at a time, so the two Steam clients never touch the files at once.

**Share the game library only.** Bazzite keeps its own Steam client, login, config and shortcuts.

## Facts

| | |
|---|---|
| SteamOS home partition | `/dev/nvme0n1p8`, ext4, label `home`, UUID `472080eb-d38a-49a5-a01c-9b4fe6f61b68` |
| Main library on it | `deck/.local/share/Steam/steamapps` (relative to the partition root) |
| Owner | `deck`, UID/GID 1000. Bazzite's first user is normally 1000 too: check with `id` |
| Second SteamOS library | `/home/deck/SATA/SteamLibrary`: currently unmounted and empty, ignore it |

## Setup (run in Bazzite)

1. Check the user's UID is 1000:

   ```bash
   id
   ```

   If it isn't, stop: the files will belong to the wrong user. Don't `chown` the SteamOS partition to fix it.

2. Add the mount. On Fedora Atomic `/etc` keeps its changes, and mounts go under `/var/mnt`:

   ```bash
   sudo mkdir -p /var/mnt/steamos-home
   echo 'UUID=472080eb-d38a-49a5-a01c-9b4fe6f61b68 /var/mnt/steamos-home ext4 nofail,noatime,x-systemd.device-timeout=10s 0 2' | sudo tee -a /etc/fstab
   sudo systemctl daemon-reload && sudo mount /var/mnt/steamos-home
   ```

   `nofail` plus the timeout means Bazzite still boots if the drive is missing.

3. Give Bazzite a library folder of its own that contains only SteamOS's `steamapps`. Use a bind mount, not the SteamOS Steam root:

   ```bash
   sudo mkdir -p /var/mnt/steamos-lib/steamapps
   sudo chown -R "$USER:$USER" /var/mnt/steamos-lib
   echo '/var/mnt/steamos-home/deck/.local/share/Steam/steamapps /var/mnt/steamos-lib/steamapps none bind,nofail,x-systemd.requires-mounts-for=/var/mnt/steamos-home 0 0' | sudo tee -a /etc/fstab
   sudo systemctl daemon-reload && sudo mount /var/mnt/steamos-lib/steamapps
   ```

   Bazzite's Steam writes its own `libraryfolder.vdf` into `/var/mnt/steamos-lib`, which is on Bazzite's disk. Nothing of Bazzite's ends up in SteamOS's Steam root.

4. In Bazzite's Steam (Desktop Mode is easiest): Settings → Storage → Add Drive → `/var/mnt/steamos-lib`. Installed games should appear without downloading.

5. Install the same Proton-GE versions in Bazzite (e.g. with ProtonUp-Qt). `compatibilitytools.d` sits in the Steam root, so it isn't shared.

6. Test one game. If Steam can't see or launch it, check SELinux first:

   ```bash
   sudo ausearch -m avc -ts recent
   ```

   Fedora enforces SELinux and SteamOS files have no SELinux labels. If that's the cause, mount with a `context=` option rather than relabelling, so the SteamOS disk isn't changed.

## Don't

- **Don't uninstall, move or "Delete local content" from Bazzite.** It deletes the game for SteamOS too. Do it from SteamOS.
- **Don't point Bazzite's Steam at the SteamOS Steam root.** That means no symlinking `~/.local/share/Steam` and no adding `.../.local/share/Steam` itself as a library. Its `userdata`, `config` and client files would be rewritten by a different client build.
- **Don't `chown -R`, `restorecon` or relabel `/var/mnt/steamos-home`**, and don't let Fedora's autorelabel run over it. SteamOS expects the ownership and xattrs it has now.
- **Don't mount any other SteamOS partition** (`rootfs-*`, `var-*`, `efi-*`, `esp`). They're A/B slots managed by Valve's updater.
- **Don't fsck or repair `nvme0n1p8` from Bazzite** unless SteamOS can't boot. Let SteamOS check its own disk.
- **Don't leave fstab entries without `nofail`**, or Bazzite won't boot when the drive is missing.
- **Don't run the same game on both sides with different Proton versions.** `compatdata` (the Proton prefix, which holds some saves) is shared, and a newer Proton upgrades the prefix in a way an older one may not like. Set the same version per game on both sides.

## Expect

- **Shader caches** (`steamapps/shadercache`) are shared but keyed by driver. Mesa versions differ, so expect recompiles when switching.
- **Game updates** download on whichever side runs first. The other side sees the new build because the files are shared.
- **Cloud saves** sync normally on both. Local saves inside `compatdata` are shared directly.
- **Not shared:** non-Steam shortcuts, Heroic, PortProton and Proton-GE.

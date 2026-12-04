# Bazzite VM

Boots the real Bazzite NVMe in QEMU/KVM from SteamOS Desktop Mode, so you can update it, install software such as RustDesk and change settings without rebooting into it. It's not for gaming: the VM has a virtual GPU, not the 9070 XT.

```bash
./run.sh                       # GTK window, boots to a text console (default)
GUI=1 ./run.sh                 # normal boot into Game Mode: blank on the virtual GPU, see below
DISPLAY_MODE=vnc ./run.sh      # VNC on 127.0.0.1:5901 (ssh -L 5901:127.0.0.1:5901 from a laptop)
./run.sh -snapshot             # throwaway: every write is discarded when QEMU exits
ssh -p 2222 <user>@127.0.0.1   # SSH into the VM, once sshd is enabled in Bazzite
```

**Shut down from inside the VM: `sudo poweroff`.** The Deck image ignores the ACPI power button, so closing the window or QEMU's "power down" does nothing. Killing QEMU is a hard power-off.

The `bazzite-vm.desktop` shortcut (Desktop and app menu) runs `./run.sh` in a terminal, so any refusal message stays visible. Install it with `install -m755 bazzite-vm.desktop ~/Desktop/`.

A sudo dialog appears on the TV the first time, to give `deck` the drive for this run. Ownership goes back to `root:disk` on exit.

## Safety

Two kernels writing the same btrfs filesystem corrupt it. The script refuses to start if any Bazzite partition is mounted on SteamOS, or if another VM instance is running (`flock`). It doesn't stop you doing either of these:

- **Rebooting into Bazzite with the VM open.** Shut the VM down first. If SteamOS reboots under it, the VM just loses power, which btrfs handles, but don't make a habit of it.
- **Mounting Bazzite partitions in Dolphin while the VM runs.** SteamOS can automount them.

The drive is pinned by its serial (`/dev/disk/by-id/nvme-MiWhole_CT300_1TGB_...`), and the script checks for a `bazzite` filesystem on it. The VM sees only that drive.

The VM's UEFI boot entries are kept in `~/.local/share/bazzite-vm/OVMF_VARS.fd`, not in the real firmware, so nothing in the VM changes the machine's boot order. The VM boots through Fedora's fallback `\EFI\BOOT\BOOTX64.EFI`. Bazzite's GRUB also lists SteamOS entries, but the VM can't see that disk, so ignore them.

## Game Mode in the VM

The installed image is `bazzite-deck`, which auto-logs into Game Mode (gamescope). On the virtual GPU, Game Mode starts but the screen goes dead ("Display output is not active"), and Ctrl+Alt+F3 doesn't bring up a console. Tested 2026-12-04.

So by default [grub-text-mode.py](grub-text-mode.py) watches the screen for Bazzite's boot menu (GRUB) via QEMU's control socket. Each time the menu appears, including reboots inside the VM (e.g. after `ujust update`), it adds a one-off `systemd.unit=multi-user.target` to the default entry, which gives a text login on tty1. It stops when QEMU exits. GRUB discards the edit, so the real boot is unaffected. Don't change the default session inside Bazzite to work around this, or the real boot changes too.

- **Run it as `deck`.** QEMU runs as `deck` and writes the screenshots the watcher reads, so a watcher started as root sees nothing and silently misses the menu. `run.sh` already runs it as the right user.
- **If Game Mode fails in the VM, Bazzite falls back to a Plasma session.** The screen still shows "Display output is not active", but Plasma is running, so the RustDesk Desktop Mode check passes. Useful for testing over SSH.
- **Ctrl+Alt+Del:** ignored at the text console. From Game Mode it powers the VM off instead of rebooting. Use `sudo systemctl reboot` or `sudo poweroff` inside.

Doing it by hand (e.g. with `GUI=1`):

1. At the GRUB menu, press `e`.
2. Go to the end of the `linux` line and add ` systemd.unit=multi-user.target`.
3. Press Ctrl+X.

## Graphical desktop (`GL=1`)

`GL=1 ./run.sh`, or the **Bazzite VM (desktop)** shortcut (`bazzite-vm-gl.desktop`), boots normally with a 3D virtual GPU (`virtio-vga-gl`), and Bazzite falls back from Game Mode to the Plasma desktop. Verified working 2026-12-04.

- Homebrew's QEMU has no virgl, so this mode uses the QEMU in the Virt-Manager Flatpak's extension: `flatpak install flathub org.virt_manager.virt_manager.Extension.Qemu`.
- It has its own OVMF vars file (`OVMF_VARS-flatpak.fd`).
- The GPU advertises 1920x1080 as its preferred mode (QEMU's default is 1280x800). If Plasma kept the old mode, pick 1920x1080 in System Settings → Display.
- The SteamOS game library isn't visible in the VM: only the Bazzite disk is attached. Add it in Steam on a real boot (see [bazzite-reboot](../bazzite-reboot/README.md)).

## First-time setup in the VM

1. Log in on the console as the Bazzite user.
2. Enable SSH, so later sessions can work from a SteamOS terminal (`ssh -p 2222 <user>@127.0.0.1`):

   ```bash
   sudo systemctl enable --now sshd
   ```

3. Update with `ujust update` (or `rpm-ostree upgrade`).
4. Run `sudo systemctl reboot` to finish the update. The watcher boots it back to the text console. A large update makes the shutdown slow, about 10 minutes for F44 → F45.

## What carries over to the real boot

- **Carries over:** `rpm-ostree`/`bootc` updates (they apply on the next boot, so reboot the VM once to finish them), installed Flatpaks, RustDesk and its config, files, and settings in `/etc` and the home folder.
- **May not carry over:** anything tied to hardware. Display layouts, audio devices and network interface names are all different in the VM (virtio). RustDesk's ID may change because the hardware does; check it after the first real boot.
- **Doesn't apply:** GPU, shader or game settings.

## Persistence

QEMU comes from Homebrew (`/home/linuxbrew`), and the script and VM state (`~/.local/share/bazzite-vm`) are in `/home`. Nothing is installed in `/etc` or the rootfs, so a SteamOS update can't remove any of it. The drive ownership change only lasts until reboot.

## Verified

2026-12-04, with `DISPLAY_MODE=vnc`:
- `./run.sh -snapshot`: the helper typed the GRUB edit, and Bazzite reached the `bazzite login:` prompt.
- A non-snapshot boot also reached the prompt. That VM was shut down via Ctrl+Alt+Del to the GRUB menu, and QEMU was quit there.
- Not tested: the GTK window, a login, SSH, and an update inside the VM.

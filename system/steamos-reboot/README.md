# Reboot to SteamOS

One click from the Desktop or the app menu to restart back into SteamOS, even when another OS (such as Windows) is first in the firmware's boot order.

```bash
./install.sh              # socket + service in /etc, Desktop and app-menu shortcuts
./install.sh --status     # what is installed, the SteamOS entry, any pending BootNext
./install.sh --uninstall
```

Same design, trade-off and persistence as [windows-reboot](../windows-reboot/): a deck-only socket starts a root oneshot that sets UEFI `BootNext` and reboots. The entry is found on SteamOS's own ESP: `steamcl.efi` (Valve's A/B chainloader) if listed, else `bootx64.efi`, which is the same binary. The fallback is needed because a BIOS update (F7, 2026-12-22) wiped the `SteamOS` entry and left only the generic `UEFI OS` one.

`BootNext` applies to one boot only and `BootOrder` is not changed, so an ordinary restart still goes to whatever the default is.

## Verified

2026-12-22: units pass `systemd-analyze verify`; the privileged logic set `BootNext: 0002`, read it back and cleared it, without rebooting. A real reboot via the Desktop shortcut then booted `Boot0002` with Windows first in `BootOrder`.

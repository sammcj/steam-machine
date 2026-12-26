# Reboot to BIOS

One click from the Desktop or the app menu to restart into the BIOS (UEFI) setup screen.

```bash
./install.sh              # socket + service in /etc, Desktop and app-menu shortcuts
./install.sh --status     # what is installed, and whether setup is pending
./install.sh --uninstall
```

Same design, trade-off and persistence as [windows-reboot](../windows-reboot/): a deck-only socket starts a root oneshot. Instead of `BootNext`, it asks logind for the firmware setup screen (the UEFI `OsIndications` variable) and reboots. It applies to one boot only; after leaving setup the machine boots whatever is first in `BootOrder`.

## Verified

2026-12-22: units pass `systemd-analyze verify`; logind reports the firmware supports it, and the request was set, read back and cleared without rebooting. A real reboot via the shortcut then opened setup, used to flash BIOS F7.

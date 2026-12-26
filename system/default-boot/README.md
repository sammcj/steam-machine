# Default boot

Two shortcuts, on the Desktop and in the app menu, that choose which OS starts by default. Neither reboots.

- **Set Default Boot: Windows**
- **Set Default Boot: Linux (SteamOS)**

```bash
./install.sh              # sockets + services in /etc, Desktop and app-menu shortcuts
./install.sh --status     # what is installed, and the current default
./install.sh --uninstall
bin/set-default-boot windows|steamos
```

Same design, trade-off and persistence as [windows-reboot](../windows-reboot/): a deck-only socket per OS starts a root oneshot. It moves that OS's entry to the front of UEFI `BootOrder` and keeps the rest in order. Entries are looked up each time, not by number, because a BIOS update renumbers them. SteamOS is found as described in [steamos-reboot](../steamos-reboot/).

For a one-off boot, use the "Reboot to ..." shortcuts instead. A BIOS update or Windows itself can change the boot order; run the shortcut again if so.

## Verified

2026-12-22, on BIOS F7: units pass `systemd-analyze verify`; switched to Windows and back to SteamOS through the sockets, reading `BootOrder` back each time. Not yet confirmed with a restart while Windows is the default.

# Network - Wake-on-LAN

Working: WoL is armed on every boot by a `.link` drop-in and mirrored in the NetworkManager profile. Wake from S3 works; wake from S5 also needs `ErP = Disabled` in the BIOS.

```
sudo ./install.sh            # install; arms at next boot
sudo ./install.sh --arm-now  # also re-trigger udev to arm immediately
./install.sh --status        # prints the MAC and whether power/wakeup is enabled
```

## What it does

Wakes the machine from suspend or from full power-off with a magic packet.

**Nothing arms WoL at boot by itself.** `r8169` only ever writes `saved_wolopts` from the ethtool `SWOL` ioctl; at probe it does the opposite, calling `rtl_set_d3_pll_down(tp, true)` so the PLL drops in D3. Userspace has to arm it on every boot. Starting state, three independent confirmations:

| Check | Value |
| --- | --- |
| `/sys/class/net/enp9s0/device/power/wakeup` | `disabled` |
| `.../power/wakeup_count` | empty |
| `/proc/acpi/wakeup` | `LN00  S4  *disabled  pci:0000:09:00.0` |
| `nmcli ... 802-3-ethernet.wake-on-lan` | `default` (NM leaves it alone) |

The empty `wakeup_count` is the crisp signal: those counters are backed by a wakeup-source object that only exists once wakeup has been enabled. Empty means never enabled, as distinct from `0` meaning enabled, never fired.

**The hardware.** `RTL8125D` (XID 688) on in-tree `r8169`, kernel 6.18.42. In-tree support is genuine: `rtl_is_8125()` is true for this chip, so it takes the 8125-specific magic-packet path (`r8168_mac_ocp_modify(tp, 0xc0b6, 0, BIT(0))`) and the `PME_SIGNAL` path. Realtek's out-of-tree `r8125-dkms` is not needed, and on an immutable rootfs it would be worse: it needs rebuilding on every kernel bump. Unrelated: the link negotiates 1 Gb/s, not 2.5. That is the cable or the switch port, not the driver.

**Two mechanisms.** Both issue the same `ETHTOOL_SWOL` ioctl that `ethtool -s wol g` would, which matters because `ethtool` is not installed.

- `.link` drop-in: applied by udev's `net_setup_link` builtin at the `add` event, which is why it works even though this machine runs NetworkManager and not `systemd-networkd`. It arms WoL on every boot unconditionally, before NM exists, whether or not any profile ever activates. That closes NM's known hole where WoL is armed only after an activation (`Wake-on: d` after a plain reboot but `g` after a suspend/resume cycle is a widely reported symptom).
- NetworkManager property: survives A/B updates for free because the profile is on the default keep list. It also earns its place at suspend time: NM's `nm-manager.c` skips the pre-suspend interface takedown for devices with WoL armed, and its `device_is_wake_on_lan()` check reads `wolopts != 0`.

They cannot fight: NM at `default` issues no ioctl at all, and NM at `magic` issues exactly what udev already did.

## Usage

```
sudo ./install.sh            # install; arms at next boot
sudo ./install.sh --arm-now  # also re-trigger udev to arm immediately
./install.sh --boot          # what steam-machine-network.service runs
./install.sh --status
sudo ./install.sh --uninstall
```

The default deliberately does not arm immediately. `--arm-now` fires an `add` uevent on the only interface this machine is reachable over; it should be harmless, but a reboot is needed for the BIOS change anyway, so there is usually nothing to gain by taking the risk.

The single check that matters is `power/wakeup`. Configuration files can all be in place while the ioctl never landed:

```bash
cat /sys/class/net/enp9s0/device/power/wakeup   # want: enabled
```

`r8169` logs nothing on WoL configuration. Verified by grepping the driver, whose only `netdev_info` calls are the XID banner, jumbo features and DASH state. Do not wait for a dmesg line that will never come.

### Sending the packet

From another machine on this subnet, to the broadcast address:

```bash
wakeonlan -i 192.168.0.255 <mac>      # ./install.sh --status prints the MAC
```

Unicast does not work once the machine is off or asleep: its ARP entry ages out, so the sender cannot resolve a destination MAC and never builds the frame. This is the single most common reason a working setup looks broken. Sending from the router is the most reliable option, since it is on the target's L2 segment by definition. Worth pairing with a static DHCP lease for the NIC so the broadcast address stays predictable.

### BIOS: the part this cannot do

Wake from S5 (full power off) additionally needs firmware cooperation: **`Settings > Platform Power > ErP = Disabled`**.

ErP exists to get S5 draw under 1 W, and it achieves that by cutting the +5 V standby rail that keeps the NIC alive. Gigabyte's own FAQ is explicit that enabling it disables PME wake, wake-on-mouse, wake-on-keyboard and Wake on LAN.

Fastest field test, no BIOS trip needed: after `systemctl poweroff`, the rear LAN LED must stay lit. Dark LED means ErP is still on. Expect the link to drop to a lower speed (`rtl_prepare_power_down()` calls `phy_speed_down()` deliberately) but it must not go out entirely.

Wake from S3 (suspend) does not depend on the standby rail the same way and should work once `power/wakeup` reads `enabled`.

### Testing it remotely, without a one-way door

This machine's only console is a TV in the living room, so a failed wake test from a remote session means waiting until someone can reach the power button. Test S3 first, with an RTC alarm as a second, independent way back:

```bash
# 1. arm a 10-minute RTC backstop and confirm it took
sudo sh -c 'echo 0 > /sys/class/rtc/rtc0/wakealarm &&
            echo +600 > /sys/class/rtc/rtc0/wakealarm &&
            cat /sys/class/rtc/rtc0/wakealarm'

# 2. suspend
sudo systemctl suspend
```

`-i` used to be required here because [hardware/sleep/](../sleep/README.md)'s keepawake daemon held a `block` inhibitor on sleep for as long as an SSH session existed. That daemon was removed on 2026-08-18 and nothing in this repo holds a sleep inhibitor now, so plain `systemctl suspend` is enough. If logind still refuses with `active block inhibitor`, `systemd-inhibit --list` names the holder (a hand-taken lock from the sleep README recipe, typically); `-i` overrides it.

Then send the magic packet from another machine as above. **Which mechanism actually woke it** is worth knowing, and the NIC keeps score:

```bash
cat /sys/class/net/enp9s0/device/power/wakeup_count
```

It increments only on a wake sourced from that device. `1` means the magic packet did it; still `0` means the RTC backstop fired and WoL did not work. Without this check a successful-looking test proves nothing.

**The backstop does not cover the S5 test.** `systemctl poweroff` has no remote safety net. RTC wake from S5 and WoL from S5 depend on the same +5 V standby rail that ErP cuts, so if ErP is still enabled both fail together and the machine stays off. There is also no `RTC` entry in `/proc/acpi/wakeup` on this board, so the alarm relies on the ACPI fixed event rather than an enumerated wakeup device; usually fine, not guaranteed. Do the poweroff test when someone can physically reach the machine, or accept that it may stay off until they can.

## What is installed

| Path | Survives an A/B update? |
| --- | --- |
| `/etc/systemd/network/99-default.link.d/10-wol.conf` | No by default, keep-listed here plus `--boot` self-heal |
| `/etc/atomic-update.conf.d/steam-machine-network.conf` | Yes, the keep list itself is allowlisted |
| `/etc/systemd/system/steam-machine-network.service` | Yes, on the default keep list |
| `802-3-ethernet.wake-on-lan = magic` on the NM profile (`Wired connection 1`) | Yes, `/etc/NetworkManager/system-connections/*` is on the default keep list |

## Persistence

Keep-list mechanics are in the top-level README under [SteamOS persistence](../../README.md#steamos-persistence). `/etc/systemd/network` is not on the default list and `/etc/NetworkManager/system-connections/*` is, which is the persistence reason for carrying both mechanisms.

## Traps

**The drop-in is a drop-in, not a new `.link` file.** udev's `link_get_config()` returns on the first matching file. A `10-wol.link` would displace `99-default.link` entirely, taking `NamePolicy`, `AlternativeNamesPolicy` and `MACAddressPolicy` with it, renaming `enp9s0` to `eth0` and breaking every NM profile bound to the name, on the only interface this machine is reachable over.

**No WoL password, anywhere.** `rtl8169_set_wol()` does `if (wol->wolopts & ~WAKE_ANY) return -EINVAL;`, and `WAKE_ANY` excludes `WAKE_MAGICSECURE`. Setting a SecureOn password does not make WoL more selective. It makes the whole ioctl fail so that nothing is armed.

**Do not touch `/proc/acpi/wakeup`.** It is a readout, not a switch: the `enabled`/`disabled` word is the logical OR of the ACPI device's and the physical PCI device's `device_may_wakeup()`. `r8169`'s `__rtl8169_set_wol()` ends in `device_set_wakeup_enable()`, so arming WoL flips the `LN00` line to `*enabled` on its own (the `*` only means the node has a valid `_PRW`). The write handler is a toggle, not a set: `echo LN00 > /proc/acpi/wakeup` after WoL is configured turns it back off. It also does not persist across reboot; there is no backing store.

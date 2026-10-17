# Kernel config - what came from Valve and what did not

Audited 2026-08-08 on the 7.2-rc6 tree against Valve's 6.16.12 config. `make olddefconfig` gives every option added since 6.16 its Kconfig default rather than a deliberate choice, so anything new for RDNA4 or AM5 would be off unless upstream turned it on. Nothing in the 7.2.x stable rebases has changed the answer.

## How the config is derived

The config is seeded from Valve's, not from `defconfig`: their `.config` at `/usr/lib/modules/<stock-kver>/build/.config` (or `config.x86_64` plus the `config-neptune` fragment from the source package) run through `make olddefconfig` against the 7.2 tree. Verified by diffing the two configs rather than by trusting this file. To re-check after any rebase:

```bash
diff <(sort /usr/lib/modules/6.16.12-*/build/.config) <(sort /home/deck/kernel-frl/build72/.config)
```

**Nothing is baked into the kernel image.** `CONFIG_CMDLINE` is unset in both, so every parameter comes from the GRUB entry, which is Valve's stock command line, minus `ttm.pages_min` (a Valve-only `ttm` parameter mainline ignores) and plus `amdgpu.dcfeaturemask=0x402`.

**Everything that matters carried over**: the full cgroup/BPF/io_uring set, `NTSYNC=m`, `SCHED_CLASS_EXT=y`, `DEBUG_INFO_BTF=y`, `HZ=1000`, `PREEMPT_DYNAMIC`, all the filesystems, `X86_AMD_PSTATE=y`, and every core PM/ACPI option (`SUSPEND`, `PM_SLEEP`, `ACPI_SLEEP`, `CPU_IDLE` all `y`). No power-management option was lost, which is why the config was ruled out as an explanation for the power-off hang (see [history.md](history.md)).

## Hardware-specific options

Nothing is missing. Across every `CONFIG_` option mentioning AMD, RADEON, DRM, HSA, IOMMU, ACPI, PCI, EDAC or SENSORS that exists in both configs, exactly one value differs: `ACPI_PLATFORM_PROFILE` `m` to `y`, which is 7.2 making it built-in.

| Area | State |
| --- | --- |
| 9800X3D / B850 | `AMD_3D_VCACHE=m`, `X86_AMD_PSTATE=y` (default mode 3, guided), `AMD_NODE=y`, `AMD_ATL=m`, `EDAC_AMD64=m`, `GIGABYTE_WMI=m`, `PINCTRL_AMD=y`, `I2C_PIIX4=m` |
| Navi 48 | `DRM_AMDGPU=m`, `DRM_AMD_DC=y`, `DRM_AMD_DC_FP=y`, `HSA_AMD=y`, `HSA_AMD_SVM=y` |
| Off, and correctly so | `DRM_AMDGPU_SI`/`_CIK` (GCN 1/2 legacy), `HSA_AMD_P2P` (multi-GPU DMA), `DRM_RAS` (new in 7.2, aimed at datacentre parts) |

## Runtime module parameters

The differences that matter are runtime module parameters, not Kconfig.

New in 7.2, absent from Valve's kernel:

| Parameter | Notes |
| --- | --- |
| `hdmi_hpd_debounce_delay_ms` | Writable at runtime (`0644`). Default `0` (off); the help text calls 1500 common. Distinguishes a real unplug (longer than the delay) from a spontaneous RX HPD toggle (shorter), so brief drops no longer tear the mode down. Relevant to this TV, see [display](../display/README.md) for the wake-with-the-TV-off case |
| `ptl` | Boot-time only (`0444`), `-1` auto / `0` disable (default) / `1` enable / `2` permanently disable |

Valve-only, and gone on mainline (their patches, not upstream):

| Parameter | What it did |
| --- | --- |
| `allm_mode` | ALLM trigger mode: 0 disable, 1 enable (default), 2 force |
| `hdmi_vrr_desktop_mode` | HDMI VRR in desktop mode, on by default |
| `freesync_pcon_allow_all` | Let any DP to HDMI adapter past the FreeSync whitelist. Moot here, the adapter is out of the chain |

Mainline has no knob for ALLM, so there is nothing to set. It rides the HF-VSIF path the VRR patches add.

## The 230 options that differ

| Category | Count | Notes |
|---|---|---|
| 6.16 to 7.2 churn | ~200 | Renamed or reorganised symbols: the `CRYPTO_*` library reshuffle, `ARCH_HAS_*`, `GENERIC_VDSO_*`, `X86_64_SMP`, `FTRACE_MCOUNT_RECORD`, `ZPOOL` folding into zswap. Not losses |
| Hardware nobody has | ~25 | ATM, ISDN/mISDN, PCMCIA, HAMRADIO/AX25, WIZNET, InfiniBand |
| Steam Deck handheld drivers | 5 | `MFD_STEAMDECK`, `LEDS_STEAMDECK`, `EXTCON_STEAMDECK`, `SENSORS_STEAMDECK`: Valve out-of-tree, absent from mainline, meaningless on a desktop. These are the modules `mkinitcpio` complains about on every run |
| Deliberate | 1 | `DRM_AMD_COLOR_STEAMDECK`, replaced by the `-DAMD_PRIVATE_COLOR` Makefile line in patch `0001` |

Genuine losses, small but real:

- `JOYSTICK_XBOX_GIP` (plus `_FF`, `_LEDS`): Xbox wireless controllers via the GIP dongle. Moot here (this machine uses a DualSense) but a real gaming regression if that ever changes.
- `LEDS_VALVE`, `HID_ASUS_ALLY`, `HID_MSI`, `ZOTAC_ZONE_*`: other vendors' handheld hardware.
- `ANDROID_BINDER_IPC` / `ANDROID_BINDERFS`: waydroid would not work.
- `BCACHEFS_FS`, `PCI_PWRCTRL`, `PCI_PWRCTRL_SLOT`.

Any of these can be turned back on with `make menuconfig` before a rebuild; none was a deliberate choice, they are not in mainline's `olddefconfig` answer.

Everything else in `config-neptune` is either Steam Deck / handheld hardware that does not exist on an AM5 desktop (Vangogh audio, `MFD_STEAMDECK`, `LTRF216A`, the Lenovo/Asus/Zotac/OneXPlayer/MSI HID drivers) or plain config flags that were carried across by seeding from Valve's config.

# Kernel - custom HDMI 2.1 FRL kernel (retired) and power-off fixes

**Retired 2026-12-22: the stock SteamOS 3.10.3 kernel (`7.3.9-valve1`) now does everything this one did.** What stays active is the two power-off fixes. The rest of this file describes the custom kernel as it was, and how to bring it back.

## Current state

Measured on stock, including after the TV was off for several minutes: 3840x2160 @ 120 Hz, RGB 4:4:4, 12 bpc, no DSC, HDR10, VRR 40-120 Hz, zero underflow, ALLM sent while VRR is active. gamescope's hardware colour offload works too. Valve's tree carries the hotplug fix and sends VRR metadata in the correct packet slot. Upstream 7.4 has nothing significant for this setup beyond it.

- **Power-off fixes are kept on stock.** Valve's 7.3 kernel matches the MT7902 Wi-Fi chip, which 6.16 did not, so the `mt7921e` blacklist is needed there as well. SteamOS 3.10 ships firmware for the chip, so the hang may be gone; untested.
- **`steam-machine-kernel.service` still runs `install.sh --boot`**, which now only restores those fixes. The marker `~/.cache/frl-kernel/retired` stops it, and the repo-wide `install.sh`, from redeploying the kernel.
- **To bring the kernel back:** `sudo ./install.sh --install` deploys the cached `7.4.0-rc5-frlprobe`, clears the marker and makes it the default again. It is an rc; rebase onto 7.4 final first if it is needed for long.
- **GRUB no longer shows a menu**, and the `Windows 11` entry went with it. Use [windows-reboot](../../system/windows-reboot/).
- `allm_capable 0` in `drm_info` is a vestigial Valve property, not a fault. `echo 0x2 > /sys/module/drm/parameters/debug` and look for `ALLM_Mode=1` when VRR starts.

## The custom kernel

`7.4.0-rc5-frlprobe` was installed 2026-12-04 (one patch, `0001`); previously `7.2.3-frlprobe`. 4K120 RGB 4:4:4 12 bpc HDR10 with 40-120 Hz VRR over the GPU's native HDMI port since 2026-08-06.

```bash
sudo ./install.sh --install-build  # install a freshly built kernel from the build tree
sudo ./install.sh --confirm        # cache the installed kernel, only if this boot proved it works (a timer runs this)
sudo ./install.sh --cache          # snapshot the INSTALLED kernel + modules into /home, unconditionally
sudo ./install.sh                  # deploy from the cache and make it the default boot entry
sudo ./install.sh --boot           # self-heal after an OS update (what the unit runs)
sudo ./install.sh --status         # what is installed, the live FRL link state, cache freshness
sudo ./install.sh --uninstall      # retire the kernel, back to stock; keeps the power-off fixes
```

## What it does

Replaces the Valve kernel with a hand-built mainline kernel that has native HDMI 2.1 FRL, plus eight patches from [patches/](patches/README.md) (gamescope HDR offload, AMD's unmerged HDMI VRR/ALLM series, an FRL hotplug fix, and Valve's 2026 Steam Controller driver). The UGREEN DP to HDMI converter documented in [hardware/display/](../display/README.md) is out of the chain entirely. The converter managed 10 bpc with DSC plus intermittent glitching; this path is uncompressed 12 bpc with zero underflow.

**You need this if** you have an RDNA4 Radeon (RX 9000 series) on SteamOS, a HDMI 2.1 display, and the HDMI port refuses anything above 4K60. No Valve kernel before SteamOS 3.10 (7.3) has it enabled, so no setting fixes it there.

### Why SteamOS kernels before 3.10 cannot do this

The HDMI Forum rejected AMD's open-source HDMI 2.1 implementation in 2023-24, leaving `amdgpu` capped at HDMI 2.0's 600 MHz TMDS character rate. 4K120 4:4:4 needs 1188 MHz, so the port cannot light the mode. The cable and the TV are not the limit: the C9 advertises `VIC 118` and FRL up to 12 Gbps/lane.

Verified rather than assumed. `amdgpu.ko` was extracted from three Valve packages and its symbol table compared:

- `linux-neptune-616-drm-exec` 6.16.12 (what SteamOS 3.8 ships)
- `linux-neptune-618-drm-exec` 6.18.33
- `linux-neptune-618` 6.18.38

All three have a byte-identical FRL symbol set. The `*frl*` symbols they contain (`dc_link_bw_kbps_from_raw_frl_link_rate_data`, `DC_LINK_ENCODING_HDMI_FRL`, the `dml*_hdmifrl` naming) belong to the DP-to-HDMI PCON path, configuring an external converter's FRL rather than driving FRL from the GPU's own encoder. None contain `dcn401_hpo_frl_stream_encoder`, `link_hdmi_frl` or `link_hwss_hpo_frl`. Valve backported the ALLM/HDMI-VRR half but not FRL.

Upstream, FRL landed in Linux 7.2 ([Phoronix](https://www.phoronix.com/news/Linux-7.2-DRM)), from Harry Wentland's `[PATCH RESEND v3 00/14] HDMI FRL and DSC Support for amdgpu`: 14 patches, 179 files, +15,176/-120. DCN 4.0.1 (this GPU) is explicitly in scope; the series adds `dcn401_hpo_frl_stream_encoder.c` and +220 lines to `dcn401_dio_link_encoder.c`. It ships disabled by default, gated behind `DC_FRL_MASK = (1 << 10)` in `drivers/gpu/drm/amd/include/amd_shared.h`, because HDMI VRR was not ready and AMD consider FRL-without-VRR a regression for existing users. The enabling parameter is `amdgpu.dcfeaturemask=0x402`; see [Traps](#traps) for why not the widely quoted `dc_feature_mask=0x400`.

4:2:0 was tried and rejected as a way around the ceiling: it needs a one-byte EDID patch (ext block byte 93, `0x33` to `0x3f`) plus `force_yuv420_output=1`, and is 8-bit only (soft text, banded HDR).

### What was measured

Full capture with the raw debugfs output: [`frl-4k120-evidence.txt`](frl-4k120-evidence.txt). Taken on rc6; no rebase since has changed any value.

|                       |                                                                             |
| --------------------- | --------------------------------------------------------------------------- |
| Mode                  | 3840x2160 @ 120 Hz                                                          |
| Pixel clock           | 1188.00 MHz (htotal 4400 x vtotal 2250 x 120)                               |
| HDMI 2.0 TMDS ceiling | 600 MHz - the link runs at 1.98x it                                         |
| Lanes                 | 4                                                                           |
| Pixel format          | RGB 4:4:4                                                                   |
| Bit depth             | 12 bpc                                                                      |
| DSC                   | `CLOCK_EN 0` - uncompressed                                                 |
| ODM segments          | 0 - single pipe, no combine                                                 |
| Underflow             | `0h` on every active pipe                                                   |
| HDR                   | `Colorspace = 9` (`DRM_MODE_COLORIMETRY_BT2020_RGB`) while an HDR game runs |
| Content type          | `4` (Game) - drives HDMI ALLM                                               |
| VRR                   | 40-120 Hz, `vrr_capable 1` via AMD's 4-patch series                         |

The pixel clock is the proof on its own: 600 MHz is a hard ceiling for TMDS signalling and 1188 MHz is only reachable over FRL. (The DTN log prints raw OTG registers, which hold total-1; `dcn10_optc.c` programs `OTG_H_TOTAL = h_total - 1`, so the `4399 x 2249` it shows is the standard CTA-861 4400 x 2250 timing.)

Two confirmations that the native FRL path carries it, rather than the DP-to-HDMI PCON code that has been in amdgpu for years: dmesg contains `hdmi_frl_status_polling_workque`, a workqueue created only by the 7.2 FRL code, and `amdgpu_dm_dtn_log` populates the HPO block (`Lanes 4`, `Borrow ACTIVE`), the FRL stream encoder path. On the converter that block was empty and the DP link block was populated instead. Unlike the converter path, no ODM 2:1 combine is needed here; [history.md](history.md) has the detail.

VRR and ALLM (since 2026-08-06): `vrr_capable 1`, the timing generator armed across the full 40-120 Hz range, via AMD's unmerged 4-patch series ported onto this build as patches `0002`-`0005`. Patch `0006` keeps the FRL cap across a hotplug. Everything measured is source-side; the TV has not been asked to confirm it. The diagnosis is in [history.md](history.md#2026-08-06-vrr-diagnosis-and-fix).

## Versions

| Date | Release string | Notes |
| --- | --- | --- |
| 2026-08-06 | `7.2.0-rc6-frlprobe` | everything measured up to 2026-08-08 |
| 2026-08-21 | `7.2.0-frlprobe` | 7.2 final was released 17 Aug |
| 2026-08-29 | `7.2.2-frlprobe` | branch `frl-722` |
| 2026-09-06 | `7.2.3-frlprobe` | 7.2.3 released 2 Sep; branch `frl-723`, build `#12`, current |
| 2026-10-17 | `7.2.11-frlprobe` | branch `frl-7211`, staged in `stage7211/`; never installed |
| 2026-12-22 | stock `7.3.9-valve1` | custom kernel retired |
| 2026-12-04 | `7.4.0-rc5-frlprobe` | branch `frl-74rc5` in worktree `build74`; `0001` only, since 7.4 merged `0002`-`0008` and enables FRL by default. Rebase to 7.4 final when released |

Built from `/home/deck/kernel-frl/build74` (a worktree of `build72`; `install.sh` defaults `FRL_BUILD_TREE` to it). Where an rc6 detail matters (a source line number, a measurement, a thing checked at the time) it is still named as rc6 on purpose. Valve kernel status, checked 2026-12-04 against the source packages:

- **SteamOS 3.9.7 beta, `7.2.15-valve1nofrl`: not a replacement.** Valve shipped a squashed full HDMI 2.1 series in `7.2.15-valve1` and reverted it hours later (`99c0a7a3cda1`, no reason given). FRL code is mainline's, default-off; VRR only on TMDS, no `0006`, ALLM only via the `allm_mode` property (default disabled). HDR colour props and the 2026 Steam Controller are present.
- **SteamOS 3.10 preview / main, `7.3.1-valve2`+ and `7.3.5-valve1`: everything on paper.** Same series re-squashed (`b22de1539712`), FRL on by default (mask 0x402), `0006` present. ALLM only while VRR is active. Confirmed on 3.10.3 (`7.3.9-valve1`) on 2026-12-22, including a TV off/on, and this kernel was retired.

## Warning

**Not a supported configuration and no warranty of any kind.** It replaces the kernel and adds a bootloader config on a device Valve ship as an appliance. It has worked here since 2026-08-06, on one machine, with one GPU and one TV. If it breaks yours, you keep both pieces.

- The VRR patches `0002`-`0005` are a public mailing-list posting, reviewed but not accepted, hand-ported to a tree they were not written against. They may change or be rejected upstream.
- Rebuilding is on you. A hand-built kernel gets no stable or CVE fixes until you rebuild it, and nothing tells you a point release has shipped. See [Rebasing onto a new stable release](#rebasing-onto-a-new-stable-release).
- You lose Valve's kernel patches while running it. See [Gaps](#gaps).
- A SteamOS update leaves you on the stock kernel for one boot. Expected, not a fault.
- Power-off hangs were fixed 2026-08-08 by two changes, an `mt7921e` blacklist and a shutdown-time VT switch. Both are installed and kept by `install.sh`; if either goes missing the hang returns. See [Traps](#traps).

## Usage

**Before you start:** clone this repo somewhere permanent under `/home` and leave it there. `install.sh` registers a systemd unit pointing at an absolute path into it, and that unit is what puts the kernel back after a SteamOS update. Moving the repo later means re-running `--install`. All commands are run from `hardware/kernel/` in this repo.

1. **Get the sources.** Valve's kernel source package (for its config), plus the stable tag fetched into the same git repo from the stable remote, not `torvalds`. See [Building](#building).
2. **Apply the patch** from [patches/](patches/README.md) (on 7.4 only `0001` is needed; the 7.2 series is in `patches/archive-7.2/`):
   ```bash
   cd /home/deck/kernel-frl/build72
   git worktree add -b frl-74rc5 ../build74 v7.4-rc5
   cd ../build74 && git am /home/deck/git/steam-machine/hardware/kernel/patches/*.patch
   ```
   `0001` keeps gamescope's HDR offload working on a non-Valve kernel.
3. **Build it** in a container. The rootfs is read-only and has no `bc`/`flex`/`bison`. Seed the config from Valve's so you keep what SteamOS depends on. About 25 minutes on a 9800X3D.
   ```bash
   cd /home/deck/kernel-frl
   podman build -t kbuild:arch -f Containerfile .
   podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch make olddefconfig
   podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch make -j$(nproc) all
   podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch \
     make -j$(nproc) modules_install INSTALL_MOD_PATH=/work/stage INSTALL_MOD_STRIP=1
   ```
   `INSTALL_MOD_STRIP=1` is not optional in practice: without it the module tree is 2.2 GB instead of 178 MB, and `/` has under 800 MB free.
4. **Rebuild the out-of-tree modules** (`it87` for fan and temp sensors, `btusb_mt7902` for Bluetooth) against the new tree before you reboot into it. Lose them silently and you will blame the kernel.
5. **Install what you built** (modules, kernel, initramfs, boot entry and self-heal service), straight from the build tree:
   ```bash
   sudo ./install.sh --install-build   # finds stage*/lib/modules/<kver> next to the build tree
   ```
   This does not touch the cache. Boot it first, then cache it.
6. **Reboot.** A 10-second menu appears with the FRL entry preselected. The stock Valve kernel is one arrow-key up, and GRUB falls back to it if the FRL entry cannot load, so a bad build costs a reboot, not a lockout. A `Windows 11` entry (chainloaded from the Kingbank's own ESP) is listed below the SteamOS entries whenever that disk is present; it is never the default. Before rebooting into any newly built kernel, confirm `--status` reports `grub.cfg is stock : yes`.
7. **Check it.** Every component line in `sudo ./install.sh --status` should read `yes`, and `grub.cfg is stock : yes`. The link-state block only appears when running the FRL kernel: `HPO` populated with `ACTIVE` and your horizontal resolution means the native FRL path carries the link, and `vrr_range` should show your display's own VRR range rather than `Min: 0 Max: 0` (this TV reports `40`-`120`).

   Ten minutes after the boot, `steam-machine-kernel-confirm.timer` caches the kernel, but only if this boot is running it and reached a graphical session with the out-of-tree modules loaded. `cached build` and `running build` in `--status` then agree. To do it immediately and unconditionally instead, `sudo ./install.sh --cache`.

**To undo it all:** boot the stock kernel from the menu, then `sudo ./install.sh --uninstall`.

### After a SteamOS update

While retired, the boot unit restores the power-off fixes and nothing else applies. The rest of this section is for when the custom kernel is installed.

Required steps: none. The repair is automatic.

1. The first boot after the update is on the stock Valve kernel, at 4K60. The update destroyed the FRL kernel and the repair runs during that boot.
2. Reboot once more. The FRL entry is back and is the default again. The next normal reboot picks it up if you are not in a hurry.
3. Confirm with `sudo ~/git/steam-machine/hardware/kernel/install.sh --status`: every line `yes`, `grub.cfg is stock : yes`, and the link state block present with `vrr_range : Min: 40 Max: 120`.

If step 2 does not bring it back, the self-heal did not run or did not finish. Check, then run it by hand; it is idempotent:

```bash
systemctl status steam-machine-kernel.service
journalctl -b -u steam-machine-kernel.service
sudo ~/git/steam-machine/hardware/kernel/install.sh --boot
```

Three things break the self-heal, all of them things you would have had to do:

- **Moving or deleting `~/git/steam-machine`.** The unit's `ExecStart` is an absolute path into it, guarded by `ConditionPathExists`, so the unit silently does nothing. Re-run `sudo ./install.sh --install` from the new location.
- **Deleting `~/.cache/frl-kernel/`.** That tarball is the kernel; nothing else on the machine has a copy. Without it you are rebuilding from [patches/](patches/README.md).
- **A full rootfs.** The restore needs ~200 MB on `/`, which has under 800 MB free. `--boot` fails cleanly and leaves you on the stock kernel rather than half-installed.

After a major SteamOS release (3.9, say), check whether Valve have shipped a kernel with native FRL themselves. If they have, `sudo ./install.sh --uninstall` and go back to stock:

```bash
# does the stock Valve kernel have the native FRL encoder yet?
k=$(ls /usr/lib/modules | rg neptune | head -1)
zstd -dc "/usr/lib/modules/$k/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst" \
  | strings | rg -c dcn401_hpo_frl_stream_encoder || echo 0
```

Non-zero means Valve now ship it.

### Useful commands

```bash
# which kernel, and is FRL enabled
uname -r; cat /sys/module/amdgpu/parameters/dcfeaturemask   # 1026 == 0x402

# is the native FRL path actually running (empty on any Valve kernel)
sudo dmesg | grep hdmi_frl_status_polling

# link state: lanes, pixel format, bit depth, ODM segments
sudo grep -A2 '^HPO:' /sys/kernel/debug/dri/0/amdgpu_dm_dtn_log

# underflow and per-pipe surface format (8h = ARGB8888, 18h = FP16/HDR)
sudo grep -A4 '^HUBP:  format' /sys/kernel/debug/dri/0/amdgpu_dm_dtn_log

# is DSC in use (CLOCK_EN 0 means no)
sudo grep -A3 '^DSC:' /sys/kernel/debug/dri/0/amdgpu_dm_dtn_log

# HDR: 0 = SDR desktop, 9 = BT2020_RGB
sudo drm_info | grep -A1 Colorspace

# VRR range the sink advertises, and whether the driver accepted it
sudo cat /sys/kernel/debug/dri/0/HDMI-A-1/vrr_range      # Min: 40  Max: 120
sudo drm_info | grep -A2 vrr_capable                     # value: 1

# is the timing generator's dynamic vtotal armed (both *_sel must be 1)
sudo grep -A2 '^OTG:' /sys/kernel/debug/dri/0/amdgpu_dm_dtn_log

# the one remaining gap
ls /dev/cec*                                             # none

# any parameter the kernel silently threw away
sudo dmesg | grep 'unknown parameter'

# the evidence capture (a file, not a generator; see its header for how it was produced)
less hardware/kernel/frl-4k120-evidence.txt
```

## Building

Reproducible from scratch in about two hours, most of it unattended compile time. Applying [patches/](patches/README.md) in order onto a clean `v7.2.11` reproduces the current build.

### 1. Get Valve's source tree

Valve's kernel git is at `gitlab.steamos.cloud/jupiter/linux-integration`, but anonymous HTTPS git returns 403 and the web UI is behind Anubis. The PKGBUILD's `source=` is `git+ssh://`, which needs credentials. The way in is the source package, which embeds a full bare git repo at the exact build tag:

```bash
curl -fLO https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/jupiter-3.8/linux-neptune-618-drm-exec-6.18.33.drmexec.valve2-1.1.src.tar.gz
tar -xzf linux-neptune-618-drm-exec-*.src.tar.gz
# -> linux-neptune-618-drm-exec/archlinux-linux-neptune/  (bare repo, 3.4 GB pack)
# -> linux-neptune-618-drm-exec/config.x86_64             (the full kernel config)
# -> linux-neptune-618-drm-exec/config-neptune            (Valve's config fragment)
```

3.7 GB, and the mirror throttles a single connection to ~60 Mbit/s regardless of local bandwidth (`Accept-Ranges: bytes` is supported, so parallel range requests are faster; `aria2c` is not installed and the rootfs is read-only, but plain `curl -r` in parallel works).

That repo is a fork of mainline and shares its history, so pulling upstream into it is incremental. Stable point releases (7.2.1, 7.2.2, ...) are not in Linus's tree: `git fetch torvalds tag v7.2.2` fails with `couldn't find remote ref`. They need the stable remote, which shares the same history so the fetch costs seconds rather than another 3.7 GB (7.2.2 is two commits past `v7.2`):

```bash
cd linux-neptune-618-drm-exec/archlinux-linux-neptune
git remote add torvalds https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git
git remote add stable https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
git fetch --no-tags torvalds tag v7.2
git fetch --no-tags stable tag v7.2.3
git worktree add ../../build72 v7.2.3
```

### 2. Restore the Valve colour properties

Gamescope offloads HDR colour management onto DCN hardware via AMD's driver-private per-plane properties (`AMD_PLANE_CTM`, `BLEND_TF`, `SHAPER_LUT`, `LUT3D`, `HDR_MULT`, ...). SteamOS enables them with `CONFIG_DRM_AMD_COLOR_STEAMDECK=y`, which does not exist upstream.

No backport is needed. All of the code is already in mainline, in `amdgpu_dm_color.c`, `amdgpu_dm_crtc.c` and `amdgpu_dm_plane.c`, guarded by `#ifdef AMD_PRIVATE_COLOR`, a bare define mainline never sets. Upstream's own documentation in `amdgpu_dm_color.c` says the properties are exposed "when the kernel is built explicitly with `-DAMD_PRIVATE_COLOR`".

Valve's commit (`0f3a9b934bc3`, authored by Melissa Wen at Igalia, tagged `[NOT-FOR-UPSTREAM]`) is a 7-line Kconfig entry plus six one-line `#ifdef` renames. Cherry-picking it onto 7.2 conflicts in three files because it dates from 2023. One line in `drivers/gpu/drm/amd/display/amdgpu_dm/Makefile` achieves the same thing with no conflicts, and is patch `0001`:

```make
subdir-ccflags-y += -DAMD_PRIVATE_COLOR
```

Verified afterwards: all five properties gamescope checks for are present in the built `amdgpu.ko`, and HDR offload works.

### 3. Config and build

Seed from Valve's config so the machine keeps everything it depends on (`SCHED_CLASS_EXT=y` for the installed `scx-scheds`, `DEBUG_INFO_BTF=y`, the lot). What carried over and what did not is audited in [kernel-config.md](kernel-config.md).

```bash
cd build72
cat ../linux-neptune-618-drm-exec/config.x86_64 > .config
cat ../linux-neptune-618-drm-exec/config-neptune >> .config
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-frlprobe"/; \
        s/^CONFIG_LOCALVERSION_AUTO=y/# CONFIG_LOCALVERSION_AUTO is not set/' .config
```

The `override: reassigning to symbol ...` warnings from `olddefconfig` are the neptune fragment overriding the base config, as intended.

Build in a container (`Containerfile` is `archlinux:base-devel` plus kernel deps); the host is missing `bc`, `flex` and `bison`, and the rootfs is read-only. The commands are in [Usage](#usage) step 3.

### 4. Out-of-tree modules

`it87` (sensors) and `btusb_mt7902` (Bluetooth) must be rebuilt per-kernel or the boot loses fan/temp readings and Bluetooth. Both build cleanly against 7.2:

```bash
# in the container, against /work/build72
KVER=7.2.3-frlprobe
make -C /work/build72 M=$PWD modules                       # it87
make KVER=$KVER KSRC=/work/build72                         # btusb_mt7902
```

Install into `/usr/lib/modules/$KVER/updates/` and `depmod`, matching where [hardware/sensors/](../sensors/README.md) and [hardware/bluetooth/](../bluetooth/README.md) put them.

### Rebasing onto a new stable release

About 40 minutes end to end, most of it the compile. Done for 7.2.2 on 2026-08-29, 7.2.3 on 2026-09-02 and 7.2.11 on 2026-10-17. 7.2.11 was the first bump where step 2 was not empty: 7.2.y took nine upstream `hid-steam` fixes, so `0008` conflicted and was replaced with upstream's 7.3 driver (see [patches/](patches/README.md)).

```bash
cd /home/deck/kernel-frl/build72

# 1. Fetch the tag from the stable remote (see step 1 above).
git fetch --no-tags stable tag v7.2.4

# 2. Ask git whether the bump can conflict. If the range touches none of the
#    files the patches touch, it cannot. (Empty for 7.2.3: 72 commits, none here.)
git log --oneline v7.2.3..v7.2.4 -- drivers/gpu/drm/amd drivers/gpu/drm/drm_edid.c drivers/hid

# 3. New branch off the previous one, rebased onto the tag. Keep the old branch:
#    it is the only record of exactly what the previous kernel was.
git checkout -b frl-724 frl-723
git rebase --onto v7.2.4 v7.2.3
#    Or from scratch: git checkout -B frl-724 v7.2.4 && git am .../patches/*.patch

# 4. Reuse the existing .config. It is untracked, so the checkout leaves it
#    alone, and re-seeding from Valve's would discard any answer given since.
cd /home/deck/kernel-frl
podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch make olddefconfig
podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch make -j$(nproc) all
podman run --rm -v $PWD:/work -w /work/build72 localhost/kbuild:arch \
  make -j$(nproc) modules_install INSTALL_MOD_PATH=/work/stage724 INSTALL_MOD_STRIP=1

# 5. Out-of-tree modules against the new KVER, then install, boot, and only
#    then cache (the confirm timer does it).
```

Read the changelogs as well as asking git; grep them for `amdgpu`, `drm/amd`, `hid-steam` and `mt76`. For 7.2.1 through 7.2.3 that returned nothing, so none of the eight patches could have been upstreamed or conflicted, and none were. Also check the next mainline rc (`git log --oneline -i --grep=<subject> <prev>..v7.N-rcM`): when it carries all of `0001`-`0006`, moving to it beats another stable bump.

A stable bump changes the release string (`7.2.2-frlprobe` to `7.2.3-frlprobe`), which is the one way it differs from an ordinary rebuild: the new modules land in a new `/usr/lib/modules` directory and the old tree is left intact, so a rollback has something to roll back to. `/boot/frl/vmlinuz-linux-frlprobe` is still overwritten in place, since the boot filenames carry no version, so take the artefact backup described in [patches/](patches/README.md#rebuilding-from-these) anyway.

Nothing in `install.sh` needs editing for a version bump: `kver_of_image()` reads the version out of the bzImage header and `--install-build` discovers `stage*/lib/modules/<kver>` next to the build tree. Re-check [patches/](patches/README.md) for whether `0002`-`0006` have merged upstream and `modinfo -F alias hid-steam | grep 130` for the controller IDs after every rebase.

## What is installed

| Path                                                       | What                                            | Survives an update?                        |
| ---------------------------------------------------------- | ----------------------------------------------- | ------------------------------------------ |
| `/boot/frl/vmlinuz-linux-frlprobe`                         | the kernel                                      | no - restored from cache                   |
| `/boot/frl/initramfs-linux-frlprobe{,-fallback}.img`       | generated by mkinitcpio                         | no - regenerated                           |
| `/usr/lib/modules/<kver>/`                                 | modules, incl. `updates/{it87,btusb_mt7902}.ko` | no - restored from cache                   |
| `/etc/mkinitcpio.d/linux-frlprobe.preset`                  | so mkinitcpio knows about it                    | no - rewritten                             |
| `/efi/EFI/steamos/custom.cfg`                              | menu timeout, the FRL entry, and `set default`  | no - regenerated                           |
| `/etc/modprobe.d/mt7902-wifi.conf`                         | blacklists `mt7921e` (power-off fix 1)          | yes - keep-listed                          |
| `/etc/systemd/system/steam-machine-shutdown-vt.service`    | `chvt 4` at shutdown start (power-off fix 2)    | yes - keep-listed                          |
| `/etc/systemd/system/steam-machine-kernel.service`         | runs `--boot` at every boot                     | yes - keep-listed                          |
| `/etc/systemd/system/steam-machine-kernel-confirm.timer`   | caches the kernel after a boot that worked      | yes - keep-listed; `*.timer` needs its own entry |
| `/etc/systemd/system/steam-machine-kernel-confirm.service` | what the timer runs                             | yes - keep-listed                          |
| `/etc/atomic-update.conf.d/steam-machine-kernel.conf`      | the allowlist entry itself                      | yes                                        |

Everything authoritative is under `/home`: this repo, plus the cache tarball at `/home/deck/.cache/frl-kernel/kernel.tar.zst` (172 MB). The 40 GB source and build tree in `/home/deck/kernel-frl/` is only needed to build a new kernel; deleting it costs a re-download.

Nothing existing is edited. No Valve-shipped file is touched, and `grub.cfg` is byte-for-byte stock.

### The boot-safety design

The TV is this machine's only console, so a kernel that fails to modeset is a lockout. Five things make that survivable, and `install.sh` sets all of them up.

**1. The kernel lives in `/boot/frl/`, not `/boot/`.** GRUB's `10_linux` globs `/boot/vmlinuz-*` and is not recursive, so a subdirectory is invisible to it. The generated `grub.cfg` never mentions this kernel, `GRUB_DEFAULT` stays at its stock `0`, and `update-grub` does not need to run. The entire FRL boot path is one file: `custom.cfg`. If it is missing or malformed, which is exactly what an A/B update does to the EFI partition, GRUB falls straight through to stock behaviour and boots the Valve kernel. An earlier version installed into `/boot/` and pinned `GRUB_DEFAULT` to the stock entry's id; that made correct booting depend on a correct setting rather than on the absence of any setting.

**2. `GRUB_TIMEOUT` does nothing on SteamOS.** Valve's "steamenv header sub block" hardcodes `timeout=0` at line ~79 of the generated `grub.cfg` and ignores `/etc/default/grub*` entirely, so no menu appears and an alternate kernel is unreachable. `/etc/grub.d/41_custom` sources `${config_directory}/custom.cfg` at line ~211, after it. That is why the timeout, the menu entry and `set default` all live in the same file.

**3. `dcfeaturemask` is on the FRL entry only.** Setting it via `GRUB_CMDLINE_LINUX` injects it into every entry, including the stock one. The first attempt did that, caught by diffing the generated 6.16 command line against the live `/proc/cmdline`. It would have been harmless (6.16's highest defined bit is `DC_REPLAY_MASK = (1 << 9)`, so bit 10 is undefined there) but the fallback kernel should be unchanged.

`set default` in `custom.cfg` is guarded by `[ -z "${boot_once}" ]`, so `grub-reboot` still works for a one-shot boot into a different entry.

**4. `set fallback` covers `custom.cfg` being present and pointing at a kernel that is not.** A partial install, an interrupted uninstall, a manual deletion. In that state GRUB prints an error and waits for a keypress with no timeout, which on a TV-only machine is an outage. So `custom.cfg` also sets:

```
set fallback="gnulinux-simple-<rootfs-uuid> 0"
```

By id first, since `10_linux` names the top-level SteamOS entry after the rootfs UUID; by index `0` as a backstop if a future `grub.cfg` drops the id.

**5. `set default` is guarded by a probe, because `set fallback` was not enough.** Point 4 was tested by deleting the kernel and it worked. It does not cover a SteamOS update landing the machine on the other A/B slot with `custom.cfg` still holding the previous slot's rootfs UUID: the `fallback` id is built from that same stale UUID, so `search` finds no device, neither entry loads, and GRUB stops at "Failed to boot both default and fallback entries. Press any key to continue". That happened on 2026-08-28 ([history.md](history.md#2026-08-28-the-cache-drift-outage)). The fix is to not claim the default unless the entry can work:

```
set frlroot=
search --no-floppy --fs-uuid --set=frlroot <rootfs-uuid>
if [ -n "${frlroot}" ]; then
  if [ -s ($frlroot)/boot/frl/vmlinuz-linux-frlprobe ]; then
    if [ -s ($frlroot)/boot/frl/initramfs-linux-frlprobe.img ]; then
      if [ -z "${boot_once}" ]; then
        set default="frl-probe"
      fi
    fi
  fi
fi
```

`-s` rather than `-e`: an interrupted install (a rootfs that went read-only mid-extraction, a full `/boot`) leaves a truncated or zero-length image, which `-e` accepts. A stale or half-installed FRL install now boots stock SteamOS silently, with the menu still there to pick the FRL entry by hand, and the next boot's self-heal repairs it. `fallback` stays as a second line of defence.

The uninstall path is ordered to match: the menu entry is removed before the kernel it points at, and the "is the stock kernel still in `grub.cfg`?" check runs before anything is deleted.

### Recovery

In order: let `set fallback` boot the stock kernel by itself; wait out the 10-second menu having selected the stock entry; power-cycle and pick it; ssh in; `sudo ./install.sh --uninstall`. `steamcl.efi` and the A/B slots are untouched throughout.

`--uninstall` refuses to run while the FRL kernel is the running kernel, and refuses to start if the stock kernel is missing from `grub.cfg`.

There is also a fallback-initramfs entry (`frl-probe-fallback`), which boots the same kernel from the second image the preset builds. On SteamOS that image is a byte-identical copy of the default one, not the usual all-modules superset: `fallback_options="-S autodetect"` skips a hook that is not in HOOKS to begin with, because `/etc/mkinitcpio.conf.d/20-steamdeck.conf` replaces the list and omits `autodetect`. So it is insurance against a corrupted or truncated image, not against a missing module.

## Persistence

A SteamOS A/B update replaces the rootfs slot and the per-slot EFI partition, and only an allowlisted `/etc` subset carries over; see [SteamOS persistence](../../docs/steamos-persistence.md). So the kernel, its modules, the mkinitcpio preset and `custom.cfg` are all destroyed. The keep-listed `steam-machine-kernel.service` survives, and that is enough:

1. Update lands. Machine boots the stock Valve kernel: the FRL entry no longer exists and `grub.cfg` was never modified, so this needs nothing to go right.
2. `steam-machine-kernel.service` starts and runs `install.sh --boot`.
3. That restores the kernel and modules from the tarball in `/home/deck/.cache/frl-kernel/`, regenerates the initramfs, and rewrites `custom.cfg` with the new slot's rootfs UUID. An update can land you on the other A/B slot with a different UUID, so a preserved copy of `custom.cfg` would have the wrong one; that is why it is regenerated rather than allowlisted.
4. Next boot, the FRL entry is back and is the default again.

You lose the FRL kernel for exactly one boot after an update. Making that zero would mean writing to the inactive slot before the swap, far more machinery than the problem deserves.

`install.sh --boot` checks every component independently and exits in about 20 ms when they are all present. The unit is `Type=oneshot` and nothing it does can block boot; the machine is on the stock kernel at that point and usable without this. A failure is left visible in `systemctl status` on purpose, with no `SuccessExitStatus` override. `--boot` also reinstalls the two power-off fixes ahead of its early exit, and `--status` reports them.

Subsystem-specific facts:

- **`*.timer` is not on Valve's default keep list.** `atomic-update-keep.conf` covers `/etc/systemd/system/*.service`, `*.socket`, `*.mount` and `*.wants/**`, so an update would delete the confirm timer while preserving the symlink that makes it look enabled, and automatic caching would stop silently. Both the unit and the symlink are listed in [`atomic-update.conf.d/steam-machine-kernel.conf`](atomic-update.conf.d/steam-machine-kernel.conf), and `--boot` restores the pair by content before its fast path.
- **`unlock_rootfs`/`relock_rootfs` come from [`lib/rootfs.sh`](../../lib/rootfs.sh)**, which holds one exclusive `flock` on `/run/steam-machine-rootfs.lock` from before the `steamos-readonly status` check until after the relock. All thirteen `--boot` units start in the same second and several toggle the rootfs read-only state; without the lock a sibling relocked mid-`tar` on 2026-08-28. A failed extraction cleans up after itself rather than leaving a half-install for GRUB to try.

### The cache is the kernel

`~/.cache/frl-kernel/kernel.tar.zst` is the only copy of this kernel that survives an A/B update, so whatever is in it is what the machine will be running after the next update, not what is running now. Anything added to the installed module tree (`hid-steam`, `it87`, `btusb_mt7902`) is lost at the next OS update unless it is re-cached. `--status` compares the two and prints `cache freshness: STALE` with the offending files when they have drifted.

`--cache` snapshots the installed kernel image at `/boot/frl/vmlinuz-linux-frlprobe` together with the installed module tree at `/usr/lib/modules/<kver>` and writes the tarball. It reads the version out of the bzImage header rather than trusting a path, and warns when the build tree at `/home/deck/kernel-frl/build72` (override with `FRL_BUILD_TREE`) holds a different kernel from the installed one. Until 2026-08-28 it took the image from the build tree and the modules from `/usr/lib/modules`, which let a rebuild that was never installed get packed next to the previous build's modules; same release string, so nothing could tell, until the restore after an OS update hung at the boot splash.

### Caching only what has booted

`steam-machine-kernel-confirm.timer` fires 10 minutes after every boot and runs `install.sh --confirm`, which caches the installed kernel only if this boot is running it and has reached a graphical session. Added 2026-09-06 after "remember to run `--cache`" failed twice ([history.md](history.md#2026-09-06-steamos-update-restores-720-caching-automated)).

What `--confirm` checks, in order, and refuses to cache on any of:

1. **An FRL kernel is installed at all.**
2. **This boot is running that exact build.** Not the release string, the build. `CONFIG_LOCALVERSION` is fixed at `-frlprobe`, so every build out of the same tree reports the same release, which is how the mismatched pair of 2026-08-28 got cached. `--confirm` compares release plus the link counter (`7.2.3-frlprobe #12`), taken from `/proc/version` for the running kernel and from `file(1)` for the installed image; the counter increments on every relink, so a rebuild is visible.
3. **The cache does not already hold it.** Every fire after the first is a sub-second no-op.
4. **A graphical session is live**, asked of logind (`Class=user`, `State=active`, `Seat=seat0`, `Type=wayland` or `x11`), true in both Game Mode and Desktop Mode with no list of compositor process names.
5. **The out-of-tree modules are built against this kernel** (`it87` and `btusb_mt7902`). These fail silently, and caching a kernel without them redeploys a machine with no sensors and no Bluetooth at every future OS update. Built is the gate, because that decides the tarball's contents; loaded only warns, because it is a runtime condition with unrelated causes (`it87` needs the sensors subsystem's `modprobe.d`, `btusb_mt7902` needs the radio unblocked) and blocking on it would wedge caching permanently and invisibly.

`--status` prints both sides; divergence means the next SteamOS update will replace what you are running with what is on the left:

```
cached build       : 7.2.3-frlprobe #12
running build      : 7.2.3-frlprobe #12
```

Everything short of caching exits 0 and the timer re-fires every 30 minutes, because a boot that has not earned a cache entry (the TV was off, you booted the stock kernel deliberately) is a normal state. A failed unit here would be indistinguishable from one that means something. `--cache` remains the manual override: it caches whatever is installed, no questions asked.

### Tested by wiping each piece

Each of these was deleted and `--boot` run, then `--status` checked:

| Deleted               | Restored                                    |
| --------------------- | ------------------------------------------- |
| `custom.cfg`          | yes, with the correct rootfs UUID           |
| the mkinitcpio preset | yes                                         |
| both together         | yes                                         |
| nothing               | correctly a no-op - "intact, nothing to do" |

That found a real bug. `install_preset` was originally gated behind the initramfs check, so a run where only the preset had been deleted restored nothing while still reporting success. It is now split into `install_preset_file` and `regen_initramfs`.

A stale `custom.cfg` (right file, wrong rootfs UUID) is detected and rewritten. Tested by substituting an all-zero UUID: `--status` reports `STALE`, and `--boot` repairs it.

The full-wipe case (deleting `/usr/lib/modules/<kver>` and `/boot/frl`) was not run live, because pulling the running kernel's modules out from under it is a bad idea. Instead the cache tarball was extracted to a temp directory and verified to contain the right payload: `vmlinuz` byte-identical to the installed one, all modules, both out-of-tree modules (`it87.ko`, `btusb_mt7902.ko`), and no dangling `build` symlink. The real test came with the 2026-08-28 and 2026-09-06 updates; both restores worked once the bugs recorded in [history.md](history.md) were fixed.

Not persisted, deliberately: the 40 GB source and build tree in `/home/deck/kernel-frl/`. The cache tarball is self-sufficient; the tree is reproducible from the source package plus a `git fetch`.

## Gaps

### CEC does not work on the native port (M)

One of the two reasons for leaving the converter, and the native port does not fix it. The `cec` module is loaded and `drm_display_helper` and `amdgpu` both reference it, but no CEC adapter is registered and there is no `/dev/cec*` node. `hdmi_cec_state` in debugfs reporting `HDMI-CEC status: 1` is the sink's DDC-advertised capability, not a Linux adapter.

**Verdict: not closable in software.** The silicon has no CEC controller: AMD's register headers contain zero `CEC` macros across every DCN generation (1.0 to 4.1.0), and the DCE-era headers have one read-only pinstrap bit that no kernel code reads. `amdgpu.ko` imports only `cec_notifier_*` (publishes the physical address for someone else's adapter) and `drm_dp_cec_*` (the DisplayPort AUX tunnel); the adapter-registration API is absent. "CEC works on my 9070 XT" reports are the DP tunnel through a converter, which was confirmed here on 2026-08-10 (root README). The full investigation, including what CEC would buy on this TV (it will not wake from standby without it), is in [history.md](history.md#2026-08-06-cec-investigation). The options:

- **A DP to HDMI adapter that does CEC tunnelling** on a spare DisplayPort output into an unused TV input, keeping FRL on the native port. Untested; the UGREEN 80397 is in the parts bin.
- **A USB CEC adapter** (Pulse-Eight or similar) registers a real adapter and `libcec` works. Costs a USB port and about $60 AUD.
- **Wait for amdgpu to implement it.** No sign of it upstream.
- **The TV's own eARC/SIMPLINK** for the subset of things the TV can do itself; does not give the machine control.

### Valve's patches are gone (M)

Running mainline rather than Valve's tree means the machine has lost:

- `allm_mode`, `hdmi_vrr_desktop_mode`, `freesync_pcon_allow_all`: Valve's out-of-tree amdgpu parameters, all confirmed absent from mainline `amdgpu_drv.c`. See [kernel-config.md](kernel-config.md).
- Whatever the `drm-exec` branch itself carries (unexamined; the tree is local, so this is answerable).

The `hid-steam` IDs for the 2026 Steam Controller were on this list until 2026-08-10, and are now carried as patches `0007`-`0008`.

## Upstream

[ValveSoftware/SteamOS#2698](https://github.com/ValveSoftware/SteamOS/issues/2698), "SteamOS doesn't support 4k 120hz via HDMI (AMD Radeon RX 9070 XT)". The follow-up argues for a scoped backport: the measurements, the symbol-extraction proof, and the point that upstream keeps FRL disabled by default, so carrying the code changes nothing for any existing user or Deck. What was reported is recorded in [history.md](history.md#upstream-report-steamos-issue-2698).

The merged commits a Valve backport would take, all in `v7.2-rc6` (`075b74841bd0`) and therefore in every later 7.2:

| SHA            | Subject                                                  |
| -------------- | -------------------------------------------------------- |
| `c3778921bf0d` | Disable FRL and add module param to enable it            |
| `443290d70b01` | Add AV mute wait frames to `dce110_set_avmute`           |
| `c216b39fbbc4` | Increase HDMI AV mute wait from 2 to 3 frames            |
| `fed376e1f2e3` | Fix kdoc parameter names for DSC padding helper          |
| `ee911514a9f8` | Rename `hdmi_frl_borrow_mode`                            |
| `5726af470517` | Widen FRL debug knobs to unsigned int                    |
| `1e13b7eb67f9` | Widen `dc_hdmi_frl_flags.force_frl_rate` to unsigned int |

Plus the 14-patch series itself and the ~9 register-header commits split out of it before merge (they landed separately on 2026-05-11; a `git am` of the mailing-list v3 mbox will not compile without them, which is why cherry-picking merged SHAs is the right route). The two AV-mute commits are `Cc: stable` and fix "garbled display after link re-establishment".

## Next steps

1. **Rebase onto Valve's kernel rather than running mainline (H).** The end state is Valve's 6.18-drm-exec plus the FRL commits above, so the machine keeps Valve's patches and gains FRL. The pieces are local: the Valve bare repo at tag `6.18.33-drmexec-valve2`, and `v7.2` fetched into the same repo, so the commits are directly cherry-pickable. Expect real work: `dc/dml2` was renamed to `dc/dml2_0` in 6.19, and there are roughly 740 commits of DC churn between 6.18 and 7.2. Budget a day.
2. **Answer the open question about `drm-exec` (L).** `git log v6.18..6.18.33-drmexec-valve2` against a fetched upstream tag lists exactly what Valve add.
3. **Confirm VRR and ALLM on the TV side (L).** The C9's Instant Game Response indicator would close both; everything so far is source-side.
4. **Try CEC over a spare DP output (M).** See [Gaps](#gaps).

## Traps

- **The parameter is `amdgpu.dcfeaturemask=0x402`, not the `dc_feature_mask=0x400` every guide quotes.** Wrong twice: `dc_feature_mask` is the C variable, not the module parameter (confirmed with `modinfo`), and the value replaces the mask rather than OR-ing into it. The default on this machine is `2` (`DC_MULTI_MON_PP_MCLK_SWITCH_MASK`), so `0x400` would silently turn that bit off. `install.sh` puts `0x402` on the FRL boot entry only.
- **The TV is the only console.** An unsyncable mode is a black screen with no way to type the fix, which happened during this work. Arm a revert timer before any experimental modeset: `(sleep 20; kscreen-doctor output.<out>.mode.<safe-idx>) &`.
- **Order is build, `--install-build`, boot, then cache.** Caching a kernel that has not booted stores an untested one and schedules it to deploy itself at the next OS update. Getting this wrong cost the kernel on 2026-08-28 and again on 2026-09-06; the confirm timer now enforces it, and `--cache` bypasses the gate.
- **A rebuild at the same upstream version overwrites in place.** `CONFIG_LOCALVERSION="-frlprobe"` is fixed, so the release string does not change and `/usr/lib/modules/<kver>` and `/boot/frl/` are replaced with no second menu entry to fall back to. Take the `.pre-*` artefact backup described in [patches/](patches/README.md#rebuilding-from-these).
- **`mkinitcpio` always exits 1 on this machine**, and that is expected: the SteamOS hooks ask for `steamdeck`, `steamdeck_hwmon`, `leds_steamdeck`, `extcon_steamdeck` and `blake2b_generic`, none of which exist in a mainline build. The running kernel booted from an image with exactly those errors. `regen_initramfs` filters those five known-benign lines, fails on any `ERROR` left over, and requires both images to be newer than the run. An earlier version piped through `grep ... || true`, which discarded the exit status and would have accepted a stale image from a previous kernel.
- **Power-off hangs need both fixes installed.** (1) `modprobe.d/mt7902-wifi.conf` blacklists `mt7921e`: mainline 7.2 added `14c3:7902` to its PCI table (commit `c26319afb5fb`), MediaTek have never published MT7902 Wi-Fi firmware, and `mt7921_pci_shutdown()` then hangs in `napi_disable_locked`. Nothing is lost; Bluetooth is a separate USB device handled by `btusb_mt7902`. Re-check `modinfo -F alias mt7921e | grep 7902` after every SteamOS kernel bump: the day Valve ship that ID, stock inherits the same hang. (2) `systemd/steam-machine-shutdown-vt.service` runs `chvt 4` at the start of shutdown (`Conflicts=shutdown.target`, `Before=shutdown.target`, `ExecStop`) because gamescope holding `/dev/dri/card0` as DRM master on VT1 stops the GPU teardown completing. VC4 because `fbcon=vc:4-6`. The text console visible during shutdown is this unit working. Narrative in [history.md](history.md#2026-08-06-to-2026-08-08-power-off-hangs).
- **`initcall_debug` finds which device hangs shutdown.** `device_shutdown()` prints each device's name before calling its handler, but only under `initcall_debug`, which is mode `0644`: `echo Y > /sys/module/kernel/parameters/initcall_debug`, no rebuild, no reboot. The last name on screen is the culprit. Reach for this before elimination by unloading components, which can only say what the cause is not. On SteamOS also undo `steamenv_boot`'s forced `loglevel=3 splash quiet` at runtime and `chvt 4`, since `fbcon=vc:4-6` renders nothing on VC1; `bin/poweroff-test.sh` does all of it.
- **A TV power cycle is a hotplug, and without patch `0006` an FRL link collapses to TMDS across it**, taking VRR with it. The symptom is a silent drop to 4K60 with `--status` still reporting everything installed. See [patches/](patches/README.md).
- **Desktop mode is X11 or Wayland depending on how you enter it**, and X11 has no colour management. See [hardware/display/](../display/README.md).
- **`hid-steam.ko` built on its own may fail BTF validation** (`-22`); strip with `objcopy --remove-section=.BTF`. See [patches/](patches/README.md) and [hardware/controller/](../controller/README.md).

## History

Investigation narrative, evidence and post-mortems, in date order: [history.md](history.md). Config audit: [kernel-config.md](kernel-config.md).

# Kernel patches

Everything this machine's kernel carries on top of stock mainline, as `git format-patch` output.

**Since 2026-12-04 (7.4 base) only `0001` is carried.** 7.4 merged everything else: `0002` as `6675c4642b9a`, `0003` `1f47aaf3ff0d`, `0004` `fa3389c71379`, `0005` `8b607d6f54b0`, `0006` `482b6542a862`, `0007`/`0008` since 7.3 (`0a80b4e8ec6a`). 7.4 also enables FRL by default (`5fd3b60d9b80`). The 7.2 series is kept in [archive-7.2/](archive-7.2/) for reproducing older builds.

```bash
cd /home/deck/kernel-frl/build72
git worktree add -b frl-74rc5 ../build74 v7.4-rc5
cd ../build74 && git am /home/deck/git/steam-machine/hardware/kernel/patches/0001-*.patch
```

**Known bug in the archived `0003`** (v1 of the series): it builds the FRL VTEM into `vrr_infopacket`, which DC sends in the SPD slot, so no real VTEM went out on 7.2.x builds. Upstream fixed it in `123e9515f7e0`; possible symptom was a brief blank as VRR toggles.

**7.3.7 alternative** (not used): `0001` plus upstream cherry-picks of the series and its fixes applies to v7.3.7; exported in `/home/deck/kernel-frl/newseries-737/`, worktree `build737`. The old v1 `0003` does not apply to 7.3 (freesync code moved to `amdgpu_dm_freesync.c`).

## History (7.2 series)

Applied in numeric order onto a clean `v7.2.11` tree the archived series reproduces branch `frl-7211` (verified 2026-10-17).

| Patch | Origin | Why it is here |
|---|---|---|
| `0001` `-DAMD_PRIVATE_COLOR` | local, 1 line | Exposes AMD's driver-private per-plane colour properties so gamescope keeps offloading HDR. Upstream guards that code with a define it never sets; SteamOS sets it via `CONFIG_DRM_AMD_COLOR_STEAMDECK`, which does not exist upstream. Valve's own commit conflicts on 7.2; this does the same job in the `amdgpu_dm` Makefile |
| `0002` HF-VSDB gaming caps | upstream, unmerged | DRM core: parses HDMI 2.1 ALLM/VRR capabilities out of HF-VSDB bytes 8/9/10, which mainline drops on the floor |
| `0003` FreeSync over AMD VSDB | upstream, unmerged | Accepts `SIGNAL_TYPE_HDMI_FRL` when parsing the AMD VSDB, and emits the VTEM infopacket on FRL streams |
| `0004` HDMI 2.1 VRR from HF-VSDB | upstream, unmerged | Falls back to the HDMI Forum VRR range when the AMD VSDB provides none |
| `0005` HDMI ALLM | upstream, unmerged | Sends the HF-VSIF with `ALLM_Mode=1` when the sink supports it and content type is Game or VRR is active |
| `0006` restore FRL cap on non-destructive verify | upstream, unmerged | One line; keeps an established FRL link from collapsing to TMDS across a hotplug. See [below](#why-0006-matters-here-more-than-its-size-suggests) |
| `0007` 2026 Steam Controller device IDs | Valve; identical in upstream 7.3 | Four `#define`s: `IBEX` `0x1302` wired, `IBEX_BLE` `0x1303` Bluetooth, `PROTEUS` `0x1304` the puck, `NEREID` `0x1305` |
| `0008` `hid-steam` 2026 controller support | upstream, 7.3 | `drivers/hid/hid-steam.c` verbatim from `v7.3-rc7` (Vicki Pfau, `0a80b4e8ec6a`). Without it the puck falls through to `hid-generic` and `hid_steam` never loads. Was Valve's 6.18.42 copy until 2026-10-17 |

## 0007-0008 are upstream in 7.3: drop both when moving to 7.3

**Changed 2026-10-17.** Upstream merged its own 2026 Steam Controller support for 7.3 (`0a80b4e8ec6a` "HID: steam: Initial 2026 Steam Controller support", via `hid-for-linus-2026081901`), with the same four device IDs as `0007`. 7.2.y stable meanwhile backported nine of upstream's `hid-steam` cleanups (locking, registration, teardown, short reads, 2015-controller sensors), so Valve's verbatim 6.18 file conflicted on the 7.2.11 rebase and taking it would have reverted every one of those fixes.

`0008` is now upstream's 7.3-rc7 `hid-steam.c` dropped onto 7.2.11 unchanged. It needs nothing from 7.3 beyond `0007`'s IDs (`kzalloc_obj()` already exists in 7.2.11). **On a 7.3 base, drop `0007` and `0008`.**

The section below is the history of the Valve copy, kept because it records how to reach Valve's source if it is ever needed again.

## Provenance of the old 0007-0008: Valve's, and (then) nowhere else

These two come from Valve's own kernel rather than a mailing list, which makes them different in kind from 0002-0006; re-verify them at each rebase.

**They were not upstream** (superseded, see above). Checked 2026-08-08 against both `torvalds/linux.git` and the HID maintainer tree `hid/hid.git`: the newest `drivers/hid/hid-steam.c` commits in either are from the 6.15 era ("Use new BTN_GRIP* buttons", "Remove the unused variable connected"). Nothing referencing IBEX, PROTEUS or NEREID exists in public kernel git. Valve have not posted the series to linux-input.

**Getting them requires the full source package.** Valve's git is `git+ssh://` and needs credentials; anonymous HTTPS returns 403. The only public route is the 3.5 GB source package, which embeds a bare repo:

```bash
curl -fLO https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/jupiter-3.8/linux-neptune-618-6.18.42.valve2-1.src.tar.gz
tar -xzf linux-neptune-618-6.18.42.valve2-1.src.tar.gz
git -C linux-neptune-618/archlinux-linux-neptune show refs/tags/6.18.42-valve2:drivers/hid/hid-steam.c
```

Pin the tag matching the stock kernel you are comparing against; `6.18.42-valve2` is `af6356cf2488`.

**`hid-steam.c` is taken verbatim; `hid-ids.h` must not be.** Valve's 6.18 header predates the Harmonix and PDP RiffMaster IDs that 7.2 added, so copying it wholesale removes definitions other in-tree HID drivers need and the build fails on a dozen unrelated errors. Only four defines are missing, confirmed by extracting every `USB_*_ID_*` symbol the driver references (8) and diffing against the mainline header.

**No Kconfig or Makefile change is needed.** Valve's diffs for both files are entirely their other drivers; neither contains a `hid-steam` hunk.

Valve's 6.18 driver compiles against 7.2 (rc6 through 7.2.3) with no source changes. Re-test that rather than assume it after any rebase, and confirm the IDs with `modinfo -F alias hid-steam | grep 130`.

**A freshly built `hid-steam.ko` may refuse to load with `failed to validate module [hid_steam] BTF: -22`.** The config carries `DEBUG_INFO_BTF=y`, and the `.BTF` section `pahole` generates for a module built on its own is one the running kernel's validator rejects. BTF only feeds BPF tooling, nothing this driver needs, so strip it:

```bash
objcopy --remove-section=.BTF hid-steam.ko hid-steam.ko.nobtf
```

Install the stripped copy. Two related things bite at the same moment: `/usr/lib/modules` is on the read-only rootfs (unlock first), and any module installed by hand is not in the cache tarball until `--confirm` or `sudo ./install.sh --cache` runs; `--status` reports `cache freshness: STALE` and names the files that would be lost at the next OS update.

## Why 0006 matters here more than its size suggests

`verify_link_capability_non_destructive()` in `link_detection.c` assigned the DP `verified_link_cap` on the HDMI branch and left `frl_verified_link_cap` stale, so `frl_link_rate` read back as `HDMI_FRL_LINK_RATE_DISABLE` and the stream fell back to TMDS:

```c
	} else if (dc_is_hdmi_signal(link->local_sink->sink_signal)) {
-		link->verified_link_cap = link->reported_link_cap;
+		link->frl_verified_link_cap = link->frl_reported_link_cap;
```

A TV that gets switched off and on is a routine HPD event on a living-room machine, so this path is exercised daily here. And because `amdgpu_dm_update_freesync_caps()` keys on `SIGNAL_TYPE_HDMI_FRL`, a collapse to `SIGNAL_TYPE_HDMI_TYPE_A` silently takes VRR with it. The symptom is a drop to 4K60 with no error logged anywhere and `--status` still reporting everything installed.

Provenance: Fangzhi Zuo (AMD), Reviewed-by Harry Wentland. Posted standalone on 30 July 2026 (`20260730205047.1016922-1-jerry.zuo@amd.com`) and picked up into Tom Chung's "DC Patches Aug 10 2026" as patch 31/34 (`20260805063937.2145774-32-chiahsuan.chung@amd.com`), which is the merge path. It should land upstream on its own and can be dropped once a stable release carries it.

**Status 2026-10-17:** in `amd-staging-drm-next` as `c95daa3aa15f`, but in neither `v7.3-rc7` nor `v7.2.11` and not tagged for stable. Still needed; expect it in 7.4.

## Provenance of 0002-0005

All four are Fangzhi Zuo's (AMD) series, posted to `amd-gfx` on 30 July 2026 and reviewed by Harry Wentland on 31 July. Message-ID `20260730171754.704049-1-jerry.zuo@amd.com`. To re-fetch the thread:

```bash
curl -A 'git/2.5' -o series.mbox.gz \
  'https://lore.kernel.org/amd-gfx/20260730171754.704049-1-jerry.zuo@amd.com/t.mbox.gz'
```

`lore.kernel.org` is behind Anubis proof-of-work, so a default `curl` user-agent gets a challenge page instead of the mbox. A git user-agent passes.

**They are unmerged.** Not in any 7.2.x, and not in `amd-staging-drm-next`, but note why: that branch's tip was `d8ab7636160e`, dated 29 July, one day before the series was posted. Re-check before rebuilding, and read the tip date before reading an absence as a decision:

```bash
cd /home/deck/kernel-frl/build72
git fetch agd5f amd-staging-drm-next
git log --oneline FETCH_HEAD -i --grep='HF-VSDB' --grep='ALLM' -- drivers/gpu/drm
```

If they have landed, drop `0002`-`0005` and take the merged versions instead. Grep for AMD's identifiers, not Valve's: `allm_mode`, `hdmi_vrr_desktop_mode` and `freesync_pcon_allow_all` belong to a different, TMDS/PCON-only implementation.

Patch 4/4 has an unaddressed review comment (see below), so expect to hand-fix if re-porting from the posting.

**Status 2026-10-17:** v3 (11 Aug) has landed in `amd-staging-drm-next` - `0505751e5019` (EDID), `f13a8b4a7e86` (AMD VSDB FreeSync), `9ec95eed935c` (HF-VSDB VRR), `2151ff7f88f3` (ALLM, reworked as "Enable HDMI ALLM for Gaming-VRR") - plus follow-up fixes (`fabf2169cb45` VTEM on TMDS, `aa173a504e3b`, `a69d7c8a99b4` NULL deref, `f5c50b37a842`). None are in `v7.3-rc7`, so this is 7.4 material. The v1 posted versions are still what is carried here; swapping to the merged v3 means re-porting onto 7.2's un-split `amdgpu_dm.c`, which was not done.

## What "hand-ported" means here

The upstream patches are against `amd-staging-drm-next`, which has split `amdgpu_dm_connector.c` out of `amdgpu_dm.c`. Mainline has not, so those hunks were moved into `amdgpu_dm.c`. The surrounding code is identical in both trees; this is relocation, not a rewrite. Three other differences:

- `amdgpu_dm_get_highest_refresh_rate_mode()` is plain `get_highest_refresh_rate_mode()` in mainline.
- The `STATIC_IFN_KUNIT` / `EXPORT_IF_KUNIT` wrappers around `get_freesync_config_for_crtc()` are staging-only; the debug line went into the plain static function.
- `0005` is applied as posted, including the `dc_edid_caps.allm` field. Harry's review asked for the ALLM bit to be read from `aconn->base.display_info.hdmi.allm` instead, which would drop the `dc_types.h` and `amdgpu_dm_helpers.c` hunks. If a v2 appears upstream, take that rather than this.

Each patch's commit message records its own deviations.

## Rebuilding from these

Build and rebase steps are in [../README.md](../README.md#building). After a successful build:

```bash
sudo ../install.sh --install-build   # deploy straight from the build tree
# reboot; steam-machine-kernel-confirm.timer caches it 10 minutes into a boot that works
sudo ../install.sh --cache           # or do it by hand, once you have proven it boots
```

**That order is not interchangeable.** An earlier version of this file had `--cache` first; caching a kernel that has never booted stores an untested one and schedules it to deploy itself unattended at the next OS update, which is what cost this machine its kernel on 2026-08-28. See [../README.md](../README.md#the-cache-is-the-kernel).

**Watch the version string.** `CONFIG_LOCALVERSION="-frlprobe"` is unchanged by any patch here, so a rebuild at the same upstream version produces the same release string and overwrites `/usr/lib/modules/<kver>` and `/boot/frl/` in place, with no second menu entry to fall back to.

A stable bump is the exception and is safer for it: 7.2.2 to 7.2.3 changes the release string to `7.2.3-frlprobe`, so the new modules land in a new directory and the previous tree is left intact. `/boot/frl/vmlinuz-linux-frlprobe` is still overwritten in place, because the boot filenames carry no version, so the backup below still applies.

Before deploying a rebuild, keep the working artefact under a name that says what it predates:

```bash
cp -n ~/.cache/frl-kernel/kernel.tar.zst ~/.cache/frl-kernel/kernel.tar.zst.pre-<change>
```

Kept so far: `.pre-vrr` (before `0002`-`0005`), `.pre-frlrestore` (before `0006`) and `.pre-722` (before the 7.2 to 7.2.2 bump).

To roll back: boot the stock Valve kernel from the GRUB menu, then

```bash
cp ~/.cache/frl-kernel/kernel.tar.zst.pre-vrr ~/.cache/frl-kernel/kernel.tar.zst
sudo rm -rf /boot/frl /usr/lib/modules/7.2.3-frlprobe
sudo ../install.sh --install
```

`--install` redeploys the tarball unconditionally, so restoring the backup and re-running it is sufficient; it used to skip the extract when the old files were still present, which made this rollback a no-op.

Bumping `CONFIG_LOCALVERSION` for a rebuild would let both kernels coexist with their own menu entries, at the cost of a full module rebuild and a second copy of the modules. Reasonable for a risky change; not done here.

The stock Valve kernel is untouched throughout, and `set fallback` in `custom.cfg` boots it automatically if the FRL entry cannot load.

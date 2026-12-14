# Branch 7.4_Rc_Releases: Linux 7.4-rc7 experiment

**Release candidate kernel. Not for the production router.** Test only from a spare drive; the 7.3.7 build on `main` is
the one to run. Logs go to `ci-logs-74rc-dry` / `ci-logs-74rc-build`, the image artifact is `z240-openwrt-linux74rc-x86-64`.

**Base (2026-12-14):** OpenWrt main `c3911edfb70a827f6bd136573628031ef2217b5d` (2026-12-13, "openssl: update to 3.5.10").
`patches/openwrt-c3911ed-linux-7.4-rc7.patch` holds everything on top of it: the 7.3.7 support (Julius
`kernel-7.3-generic-next` 7ba7e13f + 7.3.7 refresh) and the 7.4 port below. Feeds follow their heads at build time.

**rc7 rebuild (2026-12-14), why:** security fixes on main since `de933ff`: busybox 1.38.0-r7 (udhcpc CVE-2026-88833,
tar CVE-2026-108119, nslookup, awk), dropbear 2026.95 (CVE-2026-146431) plus the root `authorized_keys` permission check,
openssl 3.5.10 (3 CVEs), libcap 2.78 (CVE-2026-4878); from the packages feed unbound 1.26.3 (11 CVEs) and expat 2.8.5
(2 CVEs). `check.sh post` fails the build if any of these is older in the manifest. Also on main: GRUB boots the disk the
firmware booted (`8dda3e5`), netifd/procd/ubox/odhcp6c/uci/ucode/util-linux updates.
- **Moving the patch from `de933ff` to `c3911ed`:** replayed with two conflicts, both outside 7.4, both resolved to main:
  `package/kernel/mac80211/ath.mk` (main dropped the kmod-ath dependency of ath11k) and `hack-6.18/204-module_strip`
  (main dropped its dead modpost hunks). The new patch applies cleanly to `c3911ed`.
- **Mirrored from main's 6.18 configs into 7.4:** x86/64 `CONFIG_ACPI_EC=y` (`92fb906`), generic
  `CONFIG_MTD_SPLIT_EROFS_ROOT=y`, `# CONFIG_MEDIATEK_GE_SOC_PHY is not set`, `# CONFIG_VIDEO_SUN6I_MIPI_CSI2 is not set`.
  Main's 6.18 dma-buf hack changes (`34a0e8e`, `86802f0`, `0affa4b`: selftests, lockdep, SW_SYNC) are not carried to 7.4.
- **Kernel:** `kernel-7.4` at `-rc7`; the full 7.4 patch stack applies to `v7.4-rc7` (0 failures, 15 with fuzz <= 2, the
  same 15 as on rc6), so no patch was dropped or refreshed.

**rc6 build changes (2026-12-07):** kernel `HZ_1000` (was 100: 2 ms NAPI time slice instead of 20 ms); no guest support in
the kernel (Xen, KVM guest, paravirt ops, Hyper-V, VMware, virtio) and no Fusion MPT / Realtek card readers (bare metal);
`PKG_ASLR_PIE_ALL` (every package PIE, was REGULAR); the x86/64 profile's unused drivers are not built into the image
(`kmod-drm-i915`, `r8169`, `igc`, `ixgbe`, `e1000`, `e1000e`, `tg3`, `bnx2`, `amazon-ena`, `forcedeth`, `amd-xgbe`,
`dwmac-intel`).

Main's 6.18-only DRM/HDMI/dma-buf module split is not carried to 7.4 except `834` (no KCMP), `906` (sync_file inside the dma-buf module) and `907`; its new kmod dependencies (`kmod-hdmi`,
`kmod-drm-mipi-dsi`, `kmod-drm-videomode`) are skipped on 7.4 (`+!LINUX_7_4:`), where those helpers stay built in.

**Performance profile (user's choice):** GRUB `quiet cpufreq.default_governor=performance intel_idle.max_cstate=1 nosmt
mitigations=off tsc=reliable`, GRUB timeout 2 s, preinit failsafe wait 1 s, userspace `-O2 -march=x86-64-v3 -mtune=skylake`,
kernel KCFLAGS the same. Hardening stays at OpenWrt defaults because camera/NVR ports are forwarded from WAN: PIE for
all packages, stack protector, FORTIFY_SOURCE and full RELRO; kernel stack protector, HARDENED_USERCOPY, FORTIFY_SOURCE and
SLAB_FREELIST_HARDENED/RANDOM (check.sh fails the build if any of them is off). With `nosmt` the router has 4 CPUs and igb
4 queues per port: `/etc/z240-net-tune.sh` must use 4 CPUs.

**QoSmate (v1.10.0 and newer only):** every backend file that QoSmate's own updater registers is built into the image,
with the `backend_reg.md5`/`frontend_reg.md5` registries and `luci.qosmate_stats`, so QoSmate starts at first boot without
downloading anything. The file list and paths are read from the tagged sources (`QOSMATE_GEN_FILES_BACKEND` in the init
script, `file_fixups.txt`), not hard-coded. v1.10.0 (2026-12-13) moved `qosmate.sh`, the autorate scripts and the TC
libraries to `/usr/lib/qosmate/` and the defaults to `/usr/share/qosmate/qosmate-defaults`; the package Makefile's
`/etc/qosmate.sh` install is dropped. The workflow stops on an older tag (pre-v1.10.0 layout). `check.sh post` checks the
new paths and that no legacy `/etc/qosmate*.sh` or `/etc/qosmate.d/qosmate-defaults` is in the image.

**After a "keep settings" flash: `/etc/uci-defaults/95-qosmate-registry`** (ported from E8450_Kernel7 `6e7af05`). A backup
can hold QoSmate program files (v1.9.0's `preserve_config_files` listed `/etc/qosmate.sh`, `/etc/init.d/qosmate`, the
hotplug script and `/etc/qosmate.d` in `/etc/sysupgrade.conf`; the autorate scripts, `luci.qosmate_stats` and `/usr/lib/tc/`
were added by hand). On first boot, before rpcd and QoSmate start, the script: puts back the image's version of every
QoSmate program file that a restored copy changed or that is missing; deletes the old `/etc` layout files; removes every
QoSmate program path from `sysupgrade.conf` and lists `/etc/qosmate.d/custom_rules.nft` and `inline_dscptag.nft` instead;
sets `qosmate.advanced.PRESERVE_CONFIG_FILES=0` so QoSmate's start does not add them back; and rewrites both `*_reg.md5`
registries for the files now in place. The x86 image is ext4 (no `/rom`, no overlay: a restore overwrites files in place),
so the build ships a pristine copy of every QoSmate program file under `/usr/share/qosmate/image/` and the script reads the
file lists from, and restores from, that copy. Tested in a chroot of the packaged files with the Z240's real
`sysupgrade.conf` and a v1.9.0 backup restored over it (old init and autorate files put back, `/etc` layout removed, custom
rules kept, both registries OK with 15 + 14 files, a second run changes nothing, a missing library is put back).

Changes against the 7.3 patch set, first checked by applying the full stack to `v7.4-rc5` (all apply, none over fuzz 2):
- **dropped, already in 7.4-rc5 (12):** backport `735` `786-02` `791` `802-01..03` `894-01..03` `946` `967-35b`, pending `796`
- **dropped, do not apply and not used on x86:** Motorcomm YT922x DSA series, MaxLinear MxL862xx DSA `760-10..15` /
  `795-08`, jffs2 `140` `141`, SPI-NOR `485`, MediaTek `738-01`, mhi `935`, Realtek `742` `743` `800-06` `721-01/02`,
  phylink `736` + whole `737` PCS series, PSE `895-07` `895-12` `895-15` `896-*` `897-*`, LED netdev trigger `835-*`,
  phy `802-04`, `967-35a`
- **dropped, not needed:** `203-kallsyms_uncompressed` (kallsyms stays compressed: slightly larger kernel),
  `hack/201-gen_init_cpio_portability` (macOS build hosts only)
- **refreshed:** `151` and `710` (bridge), hack `710` (CAKE sync_time debugfs), hack `721` (packet mangling), hack `904`
  (dma-buf as a module; 7.4 adds `dma-buf-io.o`)

CI specifics:
- The -rc tarball (git.kernel.org snapshot, GitHub tag archive as fallback) is downloaded in CI, its sha256 written into
  `kernel-7.4` and logged in `sources.txt`.
- Full build only: the toolchain is built first, then `make kernel_oldconfig CONFIG_TARGET=subtarget` answers every symbol new
  in 7.4 with its upstream default (into `x86/64/config-7.4`), and the kernel is compiled once with defaults also accepted for
  symbols that only appear under kmod-enabled options (OpenWrt's `FAIL_ON_UNCONFIGURED` abort removed on this branch). The
  list is published as `kernel-newsyms.txt`, kernel compile errors (make -k, so all of them) as `kernel-compile-errors.log`.

---

# HP Z240: OpenWrt with Linux 7.3 (x86/64, EFI + ext4) - experimental

Image for the HP Z240 router: **OpenWrt main at a pinned commit** plus **Linux 7.3.7** as the x86 testing kernel. Output is
`*-generic-ext4-combined-efi.img.gz` (squashfs images are switched off).

**Linux 7.3 is not supported by OpenWrt.** Nothing here is an official build, and a green CI run does not show that the image
boots. Test it from a spare drive and keep the working install and a config backup.

## Source
| Part | Pin |
|---|---|
| OpenWrt | `openwrt/openwrt` main `899e928421cf1f6c729db32fc10816720cc98f16` (2026-11-29) |
| 7.3 support | `patches/openwrt-899e928-linux-7.3.7.patch` |
| Kernel | 7.3.7, source hash in `target/linux/generic/kernel-7.3` (added by the patch, verified on download) |

The patch is the tree difference between that OpenWrt commit and
[`JuliusBairaktaris/openwrt-ppe-nss`](https://github.com/JuliusBairaktaris/openwrt-ppe-nss), branch
`kernel-7.3-generic-next` at `7ba7e13f602f3b73fdd60cb4e4622dfc7f4a4526` (Linux 7.3.6), moved to 7.3.7:
- removed, because 7.3.7 already contains them: `backport-7.3/786-01-*phy_detach_internal*` and `pending-7.3/793-01` to `793-04`
- replaced with the refreshed versions from `OpenWRT-fanboy/OpenW1700k`, branch `kernel73` (`0dfbeb5f`): `pending-7.3/452`,
  `736-03`, `736-04`
- kernel version and source hash updated

It is stored here because the source branch is a personal fork that gets force-pushed. It covers more than x86 (the whole
difference, including a few 6.18 changes); only the x86 / 7.3 parts matter for this image. OpenWrt main moves on and is not
followed automatically: a newer base or kernel needs a new patch.

## Kernel modules
Official OpenWrt feeds have **no kmods for this kernel**. `apk add kmod-...` will not work on the flashed router. Add the
module to `z240.diffconfig` and rebuild. Do not bulk-upgrade packages (`apk upgrade`) on this image.

## Packages
Requested (dependencies are pulled in by `make defconfig`; the full resolved list is published as `selected-packages.txt`):

`luci block-mount e2fsprogs kmod-fs-ext4 nvme-cli kmod-nvme libnvme vsftpd luci-app-aria2 chrony-nts ethtool luci-app-adblock
unbound-anchor unbound-checkconf luci-app-unbound unbound-control luci-app-ksmbd luci-app-temp-status qosmate luci-app-qosmate
odhcpd jq coreutils-sleep`

DHCP/DNS is **Unbound + odhcpd (full)**: `dnsmasq` (all variants) and `odhcpd-ipv6only` are deselected. `/etc/config/dhcp`
used to be owned by the dnsmasq package; keep your own copy across flashes with `/etc/sysupgrade.conf` and check with
`sysupgrade -l`.

`kmod-igb` (Intel i350-T4) and `CONFIG_GRUB_EFI_IMAGES` are pinned explicitly. `chrony-nts` replaces plain `chrony`.

Not in any OpenWrt feed, so the workflow clones them into `package/` and logs the commits in `sources.txt`:
- `qosmate` and `luci-app-qosmate` from `hudra0`, by default the newest `vX.Y.Z` release tag of each
- `luci-app-temp-status` from `gSpotx2f/luci-app-temp-status` (latest HEAD)

Feeds are not pinned: each run takes their current heads and records them in `sources.txt`.

## Run it
Actions -> "Build HP Z240 (OpenWrt + Linux 7.3, x86/64)" -> Run workflow.

Inputs:
- **dry_run** (default on): sources, 7.3 patch, feeds, extra packages, `make defconfig`, pre-checks, host tools, download of
  **all** sources with hash verification, kernel patch application (`target/linux/prepare`), then kernel source checks. No
  compile. Untick it for the full build (image uploaded as an artifact).
- **openwrt_ref** (default: the pinned commit): change only together with a patch that applies to it.
- **qosmate_ref / luci_qosmate_ref** (default `latest-release`): `latest-release`, `main`, a tag, a branch or a commit. Keep
  them matched.

Logs of every run (even failed ones) are pushed to branch `ci-logs-dry` / `ci-logs-build`: `sources.txt`,
`selected-packages.txt`, `resolved.diffconfig`, `resolved.config`, `pre-check.log`, `download.log`, `kernel-prepare.log`,
`src-check.log`, and for full builds `post-check.log` and `build-tail.log`.

## CPU frequency reporting
`CONFIG_CPUFREQ_ARCH_CUR_FREQ=y` is set for x86/64 (OpenWrt's generic config turns it off). Without it, `scaling_cur_freq`
with `intel_pstate` returns the policy minimum (800000) whatever the real clock is.

## What check.sh verifies
- **pre:** the patched tree selects 7.3.7 for x86, the testing kernel is on in `.config`, every requested package is `=y`, plain
  `chrony` and `vsftpd-tls` are not, the key dependencies (including QoSmate's kernel modules) were pulled in, the EFI ext4
  image is enabled, `kmod-igb` is selected.
- **src:** the prepared source is 7.3.7 and has the expected Intel P-state, NVMe, ext4 and igb options.
- **post:** image exists, is a valid gzip and > 8 MB (+ SHA256), the manifest lists every package and kernel 7.3.7, the rootfs
  has the binaries, the qosmate and temp-status files, and the NIC, QoS, flow offload, SMB, NVMe and ext4 drivers.

## What no check can tell you
Whether it boots and behaves on the Z240 (NIC, flow offload, QoS, stability over time, CPU frequency scaling).
`/etc/config/qosmate`, `/etc/z240-net-tune.sh` and your other custom files need to be in `/etc/sysupgrade.conf` to survive a
flash. The rootfs partition keeps OpenWrt's default size.

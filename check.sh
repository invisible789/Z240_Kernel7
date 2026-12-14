#!/usr/bin/env bash
# Automated checks for the HP Z240 (x86/64) OpenWrt + Linux 7.x build (branch 7.4_Rc_Releases: 7.4-rc).
#   check.sh pre  <openwrt-dir>   after "make defconfig": source tree, extra packages, .config, dependencies
#   check.sh src  <openwrt-dir>   after "make target/linux/prepare": prepared kernel source and kernel .config
#   check.sh post <openwrt-dir>   after the full build: image, manifest, rootfs
# Exit code 0 only if every check passed. "skip" and "info" lines are not failures.
set -u
STAGE="${1:?usage: check.sh pre|src|post <openwrt-dir>}"
DIR="${2:?usage: check.sh pre|src|post <openwrt-dir>}"
cd "$DIR" || { echo "no such dir: $DIR"; exit 2; }

KSERIES=7.4
KVER=7.4-rc7     # OpenWrt LINUX_VERSION; must match target/linux/generic/kernel-7.4 from patches/
KSRCVER=7.4.0-rc7   # VERSION.PATCHLEVEL.SUBLEVEL+EXTRAVERSION of the kernel source Makefile
KREL=$KVER          # uname -r and /lib/modules/<KREL>: OpenWrt builds with KERNELRELEASE=$(LINUX_VERSION)
KMAN=${KVER/-rc/_rc}   # version of the kernel package in the manifest (apk wants _rcN)
case $KVER in *-rc*) KSUFFIX=-${KVER#*-} ;; *) KSUFFIX=.${KVER##*.} ;; esac

fail=0
ok()   { echo "  ok    $*"; }
bad()  { echo "  FAIL  $*"; fail=1; }
skip() { echo "  skip  $*"; }
info() { echo "  info  $*"; }
chk()  { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
has_glob() { compgen -G "$1" >/dev/null; }
# $1 = rootfs dir, $2 = module name: shipped as a .ko in the image, or built into the kernel (modules.builtin).
has_driver() {
  [ -f "$1/lib/modules/$KREL/$2.ko" ] && return 0
  grep -qs "/$2\.ko$" build_dir/target-*/linux-x86_64/linux-$KVER/modules.builtin
}

# Packages the user asked for (all must end up =y in the resolved .config and in the manifest).
REQUESTED="luci block-mount e2fsprogs kmod-fs-ext4 nvme-cli kmod-nvme libnvme vsftpd luci-app-aria2 chrony-nts ethtool \
luci-app-adblock unbound-anchor unbound-checkconf luci-app-unbound unbound-control luci-app-ksmbd luci-app-temp-status qosmate luci-app-qosmate odhcpd jq coreutils-sleep"

# Dependencies that must be pulled in by the requested packages (proves dependency resolution worked).
# Kernel modules matter more than usual here: official OpenWrt feeds have no kmods for this kernel, so anything missing
# cannot be added later with apk.
DEPS="aria2 adblock unbound-daemon ksmbd-server kmod-fs-ksmbd tc-full ip-full kmod-sched-cake kmod-ifb kmod-veth libgnutls ca-bundle ucode ucode-mod-ubus ucode-mod-uci ucode-mod-fs \
kmod-sched kmod-netem kmod-sched-ctinfo kmod-sched-red luci-lib-jsonc lua firewall4 kmod-nft-offload ppp ppp-mod-pppoe kmod-pppoe odhcp6c"

# Pinned explicitly in z240.diffconfig: the i350-T4 NIC driver. Without it the router has no network.
NIC="kmod-igb"
# x86/64 generic DEVICE_PACKAGES for hardware the Z240 does not have; deselected in z240.diffconfig.
UNUSED="kmod-amazon-ena kmod-amd-xgbe kmod-bnx2 kmod-dwmac-intel kmod-e1000e kmod-e1000 kmod-forcedeth kmod-igc kmod-ixgbe kmod-r8169 kmod-tg3 kmod-drm-i915"
# Guest/virtualisation and unused bus drivers taken out of the kernel (bare metal).
NOVM="HYPERVISOR_GUEST PARAVIRT XEN KVM_GUEST HYPERV VIRTIO VMWARE_VMCI VMXNET3 VMWARE_PVSCSI FUSION MISC_RTSX"

kernel_src_checks() {
  local ksrc kcfg
  ksrc=$(ls -d build_dir/target-*/linux-x86_64/linux-$KSERIES* 2>/dev/null | head -1)
  if [ -z "$ksrc" ]; then bad "prepared kernel source not found (run target/linux/prepare first)"; return; fi
  echo "[src] prepared kernel source ($ksrc)"
  chk "kernel source is $KSRCVER" bash -c '[ "$(sed -n "s/^VERSION = //p;s/^PATCHLEVEL = //p;s/^SUBLEVEL = //p" "$1/Makefile" | head -3 | paste -sd.)$(sed -n "s/^EXTRAVERSION = *//p" "$1/Makefile" | head -1)" = "$2" ]' _ "$ksrc" "$KSRCVER"
  chk "OpenWrt flow offload target source is in the prepared tree" test -f "$ksrc/net/netfilter/xt_FLOWOFFLOAD.c"
  kcfg="$ksrc/.config"
  if [ ! -f "$kcfg" ]; then
    skip "kernel .config not generated at this stage (only exists after configure/compile)"
    return
  fi
  chk "kernel: Intel P-state driver enabled (X86_INTEL_PSTATE=y)" grep -q '^CONFIG_X86_INTEL_PSTATE=y' "$kcfg"
  chk "kernel: NVMe block driver enabled" grep -qE '^CONFIG_BLK_DEV_NVME=(y|m)' "$kcfg"
  chk "kernel: ext4 enabled" grep -qE '^CONFIG_EXT4_FS=(y|m)' "$kcfg"
  chk "kernel: CPUFREQ_ARCH_CUR_FREQ=y (scaling_cur_freq shows the real clock)" grep -q '^CONFIG_CPUFREQ_ARCH_CUR_FREQ=y' "$kcfg"
  chk "kernel: Intel igb (i350) enabled" grep -qE '^CONFIG_IGB=(y|m)' "$kcfg"
  for o in HARDENED_USERCOPY FORTIFY_SOURCE SLAB_FREELIST_HARDENED SLAB_FREELIST_RANDOM STACKPROTECTOR; do
    chk "kernel hardening: $o is on" grep -q "^CONFIG_$o=y" "$kcfg"
  done
  chk "kernel: HZ=1000" grep -q '^CONFIG_HZ=1000$' "$kcfg"
  for o in $NOVM; do
    chk "kernel: $o is off (bare metal)" bash -c '! grep -qE "^CONFIG_$1=(y|m)" "$2"' _ "$o" "$kcfg"
  done
  chk "kernel: built-in simpledrm console kept (DRM_SIMPLEDRM=y)" grep -q '^CONFIG_DRM_SIMPLEDRM=y' "$kcfg"
  echo "[src] CPU frequency / idle related kernel options (informational; compare with the stable 25.12 kernel if CPUs stick at a low clock)"
  grep -E '^(# )?CONFIG_(CPU_FREQ|CPU_FREQ_DEFAULT_GOV_[A-Z]+|CPU_FREQ_GOV_[A-Z]+|X86_INTEL_PSTATE|X86_PCC_CPUFREQ|X86_ACPI_CPUFREQ|ACPI_CPPC_LIB|ACPI_PROCESSOR|INTEL_IDLE|CPU_IDLE_GOV_[A-Z]+|HZ|NO_HZ[A-Z_]*|HWP_[A-Z_]*|X86_AMD_PSTATE)[= ]' "$kcfg" | sed 's/^/  info  /'
  info "kernel source dir: $ksrc"
}

case "$STAGE" in
pre)
  echo "[pre] source tree"
  chk "x86 testing kernel is $KSERIES" grep -q "^KERNEL_TESTING_PATCHVER:=$KSERIES\$" target/linux/x86/Makefile
  chk "generic kernel-$KSERIES pins $KVER" grep -qx "LINUX_VERSION-$KSERIES = $KSUFFIX" target/linux/generic/kernel-$KSERIES
  chk "kernel-$KSERIES has a source hash for $KVER" grep -qE "^LINUX_KERNEL_HASH-$KVER = [0-9a-f]{64}$" target/linux/generic/kernel-$KSERIES
  chk "patch directory x86/patches-$KSERIES exists" test -d target/linux/x86/patches-$KSERIES
  chk "x86/64 default packages include kmod-igb (i350-T4)" grep -q 'kmod-igb' target/linux/x86/image/64.mk
  chk "x86/64 config sets CPUFREQ_ARCH_CUR_FREQ=y" grep -q '^CONFIG_CPUFREQ_ARCH_CUR_FREQ=y' target/linux/x86/64/config-$KSERIES
  for o in HARDENED_USERCOPY FORTIFY_SOURCE SLAB_FREELIST_HARDENED SLAB_FREELIST_RANDOM; do
    chk "generic config-$KSERIES keeps $o on, x86 does not override" bash -c 'grep -q "^CONFIG_$1=y" target/linux/generic/config-$2 && ! grep -q "CONFIG_$1 is not set" target/linux/x86/config-$2 target/linux/x86/64/config-$2' _ "$o" "$KSERIES"
  done
  chk "x86/64 config sets HZ_1000" grep -q '^CONFIG_HZ_1000=y' target/linux/x86/64/config-$KSERIES
  chk "x86/64 config turns guest support off (HYPERVISOR_GUEST)" grep -q '^# CONFIG_HYPERVISOR_GUEST is not set' target/linux/x86/64/config-$KSERIES
  chk "no leftover CPUFREQ_ARCH_CUR_FREQ is-not-set in generic/x86 config" bash -c '! grep -q "CPUFREQ_ARCH_CUR_FREQ is not set" target/linux/generic/config-$1 target/linux/x86/config-$1 target/linux/x86/64/config-$1' _ "$KSERIES"
  chk "KernelPackage fs-ext4 is defined" grep -q '^define KernelPackage/fs-ext4' package/kernel/linux/modules/fs.mk
  chk "KernelPackage nvme is defined" grep -q '^define KernelPackage/nvme' package/kernel/linux/modules/block.mk
  if [ -d feeds ]; then
    echo "[pre] feeds installed"
    chk "feed package luci" test -e package/feeds/luci/luci
    chk "feed package chrony (provides the chrony-nts variant)" test -e package/feeds/packages/chrony
    chk "feed package vsftpd" test -e package/feeds/packages/vsftpd
    chk "feed package nvme-cli" test -e package/feeds/packages/nvme-cli
    chk "feed package libnvme" test -e package/feeds/packages/libnvme
    chk "feed package unbound" test -e package/feeds/packages/unbound
    chk "feed package luci-app-ksmbd" test -e package/feeds/luci/luci-app-ksmbd
    chk "feed package luci-app-aria2" test -e package/feeds/luci/luci-app-aria2
    chk "feed package luci-app-adblock" test -e package/feeds/luci/luci-app-adblock
    chk "feed package luci-app-unbound" test -e package/feeds/luci/luci-app-unbound
  else
    skip "feeds not fetched yet"
  fi
  echo "[pre] extra packages (not in any feed)"
  chk "package/qosmate is present" test -f package/qosmate/Makefile
  chk "package/luci-app-temp-status is present" test -f package/luci-app-temp-status/Makefile
  if [ -f .config ]; then
    echo "[pre] .config selects what we expect"
    chk "target x86/64 generic selected" grep -q '^CONFIG_TARGET_x86_64_DEVICE_generic=y' .config
    chk "testing kernel selected (CONFIG_TESTING_KERNEL=y)" grep -q '^CONFIG_TESTING_KERNEL=y' .config
    chk "build is for Linux $KSERIES (CONFIG_LINUX_${KSERIES/./_}=y)" grep -q "^CONFIG_LINUX_${KSERIES/./_}=y" .config
    chk "ext4 rootfs enabled" grep -q '^CONFIG_TARGET_ROOTFS_EXT4FS=y' .config
    chk "GRUB EFI images enabled (EFI ext4 combined image)" grep -q '^CONFIG_GRUB_EFI_IMAGES=y' .config
    chk "GRUB boot options: quiet, performance governor, C1 max, SMT off, mitigations off, tsc reliable" grep -q '^CONFIG_GRUB_BOOTOPTS="quiet cpufreq.default_governor=performance intel_idle.max_cstate=1 nosmt mitigations=off tsc=reliable"' .config
    chk "userspace built -O2 for x86-64-v3 / Skylake" grep -q '^CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -march=x86-64-v3 -mtune=skylake"' .config
    chk "kernel built for x86-64-v3 / Skylake (KCFLAGS)" grep -q '^CONFIG_KERNEL_CFLAGS="-march=x86-64-v3 -mtune=skylake"' .config
    chk "rootfs partition size unchanged (104 MB, keeps nvme0n1p4)" grep -q '^CONFIG_TARGET_ROOTFS_PARTSIZE=104$' .config
    chk "kernel partition size unchanged (16 MB)" grep -q '^CONFIG_TARGET_KERNEL_PARTSIZE=16$' .config
    for o in PKG_ASLR_PIE_ALL PKG_CC_STACKPROTECTOR_REGULAR PKG_FORTIFY_SOURCE_1 PKG_RELRO_FULL KERNEL_CC_STACKPROTECTOR_REGULAR; do
      chk "hardening on: $o" grep -q "^CONFIG_$o=y" .config
    done
    chk "GRUB timeout 2 s" grep -q '^CONFIG_GRUB_TIMEOUT="2"' .config
    chk "preinit failsafe wait 1 s" grep -q '^CONFIG_TARGET_PREINIT_TIMEOUT=1$' .config
    for p in $REQUESTED; do
      chk "requested package $p selected" grep -q "^CONFIG_PACKAGE_${p}=y" .config
    done
    for p in $NIC; do
      chk "NIC driver $p selected (i350-T4)" grep -q "^CONFIG_PACKAGE_${p}=y" .config
    done
    chk "plain chrony is NOT selected (chrony-nts replaces it)" bash -c '! grep -q "^CONFIG_PACKAGE_chrony=y" .config'
    for p in dnsmasq dnsmasq-full dnsmasq-dhcpv6 odhcpd-ipv6only; do
      chk "$p is NOT selected (Unbound + odhcpd full, no dnsmasq)" bash -c '! grep -q "^CONFIG_PACKAGE_'"$p"'=y" .config'
    done
    for p in $UNUSED; do
      chk "$p is NOT selected (hardware not present)" bash -c '! grep -q "^CONFIG_PACKAGE_'"$p"'=y" .config'
    done
    chk "vsftpd-tls is NOT selected (conflicts with vsftpd)" bash -c '! grep -q "^CONFIG_PACKAGE_vsftpd-tls=y" .config'
    echo "[pre] dependencies pulled in by the requested packages"
    for p in $DEPS; do
      chk "dependency $p selected" grep -q "^CONFIG_PACKAGE_${p}=y" .config
    done
    info "selected packages in .config: $(grep -c '^CONFIG_PACKAGE_.*=y' .config)"
  else
    skip ".config not generated yet (run make defconfig first)"
  fi
  ;;
src)
  kernel_src_checks
  ;;
post)
  echo "[post] build output"
  out=bin/targets/x86/64
  img=$(ls $out/*generic-ext4-combined-efi.img.gz 2>/dev/null | head -1)
  if [ -n "$img" ]; then
    ok "EFI ext4 image: $img"
    chk "image is larger than 8 MB" test "$(stat -c %s "$img")" -gt 8000000
    chk "image is a valid gzip file" gzip -t "$img"
    (cd "$(dirname "$img")" && sha256sum "$(basename "$img")" > SHA256SUMS.z240 && echo "  info  $(cat SHA256SUMS.z240)")
  else
    bad "no *generic-ext4-combined-efi.img.gz in $out/"
  fi
  man=$(ls $out/*.manifest 2>/dev/null | head -1)
  if [ -n "$man" ]; then
    echo "[post] package manifest ($man)"
    for p in $REQUESTED $DEPS $NIC; do
      chk "manifest has $p" grep -q "^${p} - " "$man"
    done
    chk "manifest has no plain chrony" bash -c '! grep -q "^chrony - " "'"$man"'"'
    chk "manifest has no dnsmasq of any variant" bash -c '! grep -qE "^dnsmasq(-[a-z0-9]+)? - " "'"$man"'"'
    chk "manifest has no odhcpd-ipv6only (full odhcpd instead)" bash -c '! grep -q "^odhcpd-ipv6only - " "'"$man"'"'
    for p in $UNUSED; do
      chk "manifest has no $p" bash -c '! grep -q "^'"$p"' - " "'"$man"'"'
    done
    chk "kernel in manifest is $KMAN" grep -q "^kernel - ${KMAN//./\\.}[~-]" "$man"
    # security fixes that made this rebuild (2026-12-14): each package at least at the fixed release
    for pv in unbound-daemon=1.26.3 busybox=1.38.0-r7 dropbear=2026.95 libopenssl3=3.5.10 libexpat=2.8.5 libcap=2.78; do
      chk "manifest ${pv%%=*} >= ${pv#*=}" bash -c 'v=$(sed -n "s/^$1 - //p" "$3" | head -1); [ -n "$v" ] && [ "$(printf "%s\n%s\n" "$2" "$v" | sort -V | head -1)" = "$2" ]' _ "${pv%%=*}" "${pv#*=}" "$man"
    done
    info "kernel: $(grep '^kernel - ' "$man" | head -1)"
  else
    bad "no manifest file found"
  fi
  kernel_src_checks
  root=$(ls -d build_dir/target-*/root-x86 2>/dev/null | head -1)
  if [ -n "$root" ]; then
    echo "[post] rootfs contents ($root)"
    chk "preinit failsafe wait is 1 s in the rootfs" grep -q '^fs_failsafe_wait_timeout=1$' "$root/lib/preinit/00_preinit.conf"
    for reg in backend_reg.md5 frontend_reg.md5; do
      chk "QoSmate $reg present and every listed file matches (offline health check)" bash -c 'f="$1/etc/qosmate.d/$2"; [ -s "$f" ] || exit 1; while read -r sum path; do [ "$(md5sum "$1$path" 2>/dev/null | cut -d" " -f1)" = "$sum" ] || exit 1; done < "$f"' _ "$root" "$reg"
    done
    b_cnt=$(sed -n 's/^backend_count|//p' "$DIR/../qosmate-stamp.txt" 2>/dev/null)
    chk "QoSmate backend registry lists the ${b_cnt:-?} files of the init script's list" bash -c '[ -n "$2" ] && [ "$(grep -c . "$1/etc/qosmate.d/backend_reg.md5")" = "$2" ]' _ "$root" "$b_cnt"
    chk "QoSmate frontend registry lists 14 files" bash -c '[ "$(grep -c . "$1/etc/qosmate.d/frontend_reg.md5")" = 14 ]' _ "$root"
    chk "vsftpd binary installed" test -x "$root/usr/sbin/vsftpd"
    chk "chronyd installed" test -x "$root/usr/sbin/chronyd"
    chk "chronyd is linked against GnuTLS (NTS)" bash -c 'grep -aq "gnutls" "'"$root"'/usr/sbin/chronyd"'
    chk "unbound installed" test -x "$root/usr/sbin/unbound"
    chk "unbound-control installed" test -x "$root/usr/sbin/unbound-control"
    chk "unbound-checkconf installed" test -x "$root/usr/sbin/unbound-checkconf"
    chk "unbound-anchor installed" test -x "$root/usr/sbin/unbound-anchor"
    chk "nvme-cli installed" test -x "$root/usr/sbin/nvme"
    chk "ethtool installed" test -x "$root/usr/sbin/ethtool"
    chk "aria2c installed" test -x "$root/usr/bin/aria2c"
    chk "ksmbd installed" has_glob "$root/usr/sbin/ksmbd*"
    chk "block (block-mount) installed" test -x "$root/sbin/block"
    chk "e2fsck installed" has_glob "$root/usr/sbin/e2fsck"
    chk "odhcpd binary installed" test -x "$root/usr/sbin/odhcpd"
    chk "no dnsmasq binary in the rootfs" test ! -e "$root/usr/sbin/dnsmasq"
    chk "unbound odhcpd lease script installed (ucode)" test -x "$root/usr/lib/unbound/odhcpd.uc"
    chk "unbound-control installed" test -x "$root/usr/sbin/unbound-control"
    if [ -e "$root/etc/config/dhcp" ]; then
      info "/etc/config/dhcp is present in the image"
    else
      info "/etc/config/dhcp is absent in the image (odhcpd creates it at first boot); keep your own with /etc/sysupgrade.conf"
    fi
    stamp="$DIR/../qosmate-stamp.txt"
    if [ -f "$stamp" ]; then
      b_ver=$(sed -n 's/^backend|\([^|]*\)|.*/\1/p' "$stamp"); b_ch=$(sed -n 's/^backend|[^|]*|\(.*\)/\1/p' "$stamp")
      f_ver=$(sed -n 's/^frontend|\([^|]*\)|.*/\1/p' "$stamp"); f_ch=$(sed -n 's/^frontend|[^|]*|\(.*\)/\1/p' "$stamp")
      chk "qosmate backend version stamped in the image (VERSION=\"$b_ver\", UPD_CHANNEL=\"$b_ch\")" bash -c 'grep -q "^VERSION=\"$1\"" "$3" && grep -q "^UPD_CHANNEL=\"$2\"" "$3"' _ "$b_ver" "$b_ch" "$root/etc/init.d/qosmate"
      chk "qosmate backend has no leftover VERSION=\"dev\"" bash -c '! grep -q "^VERSION=\"dev\"" "$1"' _ "$root/etc/init.d/qosmate"
      chk "luci-app-qosmate version stamped in the image (UI_VERSION $f_ver, channel $f_ch)" bash -c 'grep -q "^const UI_VERSION = .$1.;" "$3" && grep -q "^const UI_UPD_CHANNEL = .$2.;" "$3"' _ "$f_ver" "$f_ch" "$root/www/luci-static/resources/view/qosmate/settings.js"
    else
      bad "qosmate-stamp.txt not found next to the openwrt dir (version stamping did not run)"
    fi
    chk "qosmate script installed (v1.10.0+ path)" test -x "$root/usr/lib/qosmate/qosmate.sh"
    chk "qosmate defaults installed (v1.10.0+ path)" test -f "$root/usr/share/qosmate/qosmate-defaults"
    for lib in tc hfsc-hybrid cake htb; do chk "qosmate TC library $lib installed" test -f "$root/usr/lib/qosmate/qosmate-lib-$lib.sh"; done
    chk "qosmate autorate scripts in /usr/lib/qosmate" test -x "$root/usr/lib/qosmate/qosmate-autorate.sh" -a -f "$root/usr/lib/qosmate/qosmate-autorate-tc.sh"
    for f in /etc/qosmate.sh /etc/qosmate-autorate.sh /etc/qosmate-autorate-tc.sh /etc/qosmate.d/qosmate-defaults; do
      chk "no legacy QoSmate file $f in the image" test ! -e "$root$f"
    done
    chk "QoSmate first-boot script installed (uci-defaults/95-qosmate-registry)" test -x "$root/etc/uci-defaults/95-qosmate-registry"
    chk "QoSmate pristine copy of every registered file (/usr/share/qosmate/image, identical)" bash -c 'for r in backend_reg.md5 frontend_reg.md5; do while read -r sum path; do cmp -s "$1$path" "$1/usr/share/qosmate/image$path" || exit 1; done < "$1/etc/qosmate.d/$r"; done' _ "$root"
    chk "QoSmate pristine copy of the hotplug script" cmp -s "$root/etc/hotplug.d/iface/13-qosmateHotplug" "$root/usr/share/qosmate/image/etc/hotplug.d/iface/13-qosmateHotplug"
    chk "qosmate init script installed" test -x "$root/etc/init.d/qosmate"
    chk "qosmate default config installed" test -f "$root/etc/config/qosmate"
    chk "luci-app-qosmate LuCI files installed" has_glob "$root/www/luci-static/resources/view/qosmate*"
    chk "temp-status rpcd script installed" test -f "$root/usr/share/rpcd/ucode/luci.temp-status"
    chk "ext4 kernel support present (module or built in)" bash -c 'compgen -G "'"$root"'/lib/modules/*/ext4.ko" >/dev/null || grep -q "^kmod-fs-ext4 - " "'"$man"'"'
    chk "rootfs has modules for $KREL only" bash -c '[ "$(ls "$1/lib/modules/")" = "$2" ]' _ "$root" "$KREL"
    for m in igb sch_cake sch_hfsc ifb veth act_ctinfo pppoe nft_flow_offload ksmbd nvme ext4; do
      chk "driver $m present (module or built in)" has_driver "$root" "$m"
    done
  else
    skip "rootfs dir not found (not fatal; manifest checks above still apply)"
  fi
  ;;
*)
  echo "usage: check.sh pre|src|post <openwrt-dir>"; exit 2 ;;
esac

echo
if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASSED ($STAGE)"; else echo "CHECKS FAILED ($STAGE) - do not flash"; fi
exit "$fail"

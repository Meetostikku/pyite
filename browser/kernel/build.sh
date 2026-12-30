#!/bin/sh
# browser/kernel/build.sh SRC.tar.xz BASE.config FRAGMENT OUT.tar
# Runs inside the pinned Debian container (build.py --kernel): cross-compiles the browser VM's i386 kernel and writes
# OUT.tar with boot/vmlinuz-virt, boot/config-<version> and lib/modules/<version>, uncompressed (the image is zstd).
set -eu
src=$1 base=$2 frag=$3 out=$4
w=$(mktemp -d)
tar -xJf "$src" -C "$w"
cd "$w"/linux-*
export ARCH=i386 CROSS_COMPILE=i686-linux-gnu- KBUILD_BUILD_USER=pyite KBUILD_BUILD_HOST=pyite \
       KBUILD_BUILD_TIMESTAMP="$(date -u -d @"$SOURCE_DATE_EPOCH")"
cp "$base" .config
./scripts/kconfig/merge_config.sh -m .config "$frag" >/dev/null
make -s olddefconfig
for o in IPV6_SEG6_LWTUNNEL IPV6_SEG6_HMAC NET_SCH_ETS MAC80211_HWSIM; do   # merge_config drops what it can't set
  grep -Eq "^CONFIG_$o=[ym]" .config || { echo "build.sh: CONFIG_$o didn't stick" >&2; exit 1; }
done
grep -qx 'CONFIG_MODULE_SIG_KEY="certs/signing_key.pem"' .config || { echo "build.sh: module signing key isn't the build's own" >&2; exit 1; }
! grep -q '^CONFIG_MODULE_COMPRESS=y' .config || { echo "build.sh: modules would be compressed" >&2; exit 1; }
grep -qx 'CONFIG_HZ=100' .config || { echo "build.sh: HZ isn't 100" >&2; exit 1; }
make -s -j"${JOBS:-$(nproc)}" bzImage modules
v=$(make -s kernelrelease)
d="$w/out"
make -s modules_install INSTALL_MOD_PATH="$d" INSTALL_MOD_STRIP=1
rm -f "$d/lib/modules/$v/build" "$d/lib/modules/$v/source"
grep -q 'sch_ets.ko:' "$d/lib/modules/$v/modules.dep" || { echo "build.sh: modules.dep is missing modules" >&2; exit 1; }
mkdir -p "$d/boot"
cp arch/x86/boot/bzImage "$d/boot/vmlinuz-virt"
cp .config "$d/boot/config-$v"
tar --sort=name --mtime=@"$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner -cf "$out" -C "$d" boot lib
echo "build.sh: $v → $out"

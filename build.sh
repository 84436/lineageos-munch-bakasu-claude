#!/bin/bash
# Build the LineageOS munch kernel with BakaSU and repack the stock boot.img.
#
#   ./build.sh [DATE]            build (DATE like 20261221, default: newest)
#   ./build.sh --fetch [DATE]    only download everything
#   ./build.sh --config [DATE]   download, patch, configure and check; no compile
#
# Env: BAKASU_REF  BakaSU tag, branch or commit (default below)
#      WORK        downloads and kernel tree (default /opt/munch if it exists, else ./work)
set -euo pipefail

BAKASU_REF=${BAKASU_REF:-v1.0.0}
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -z "${WORK:-}" ]; then
  if [ -d /opt/munch ]; then WORK=/opt/munch; else WORK=$HERE/work; fi
fi
AOSP=https://android.googlesource.com
KERNEL_REPO=https://github.com/LineageOS/android_kernel_xiaomi_sm8250
BAKASU_REPO=https://github.com/Baka-SU/BakaSU
# TARGET_KERNEL_CONFIG from the device repos (sm8250-common, then munch)
FRAGMENTS=(
  vendor/kona-perf_defconfig
  vendor/debugfs.config
  vendor/xiaomi/sm8250-common.config
  vendor/xiaomi/munch.config
)

MODE=build
case "${1:-}" in
  --fetch|--config) MODE=${1#--}; shift ;;
  -*) sed -n '2,9p' "$0"; exit 1 ;;
esac
DATE=${1:-}

step() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# download URL FILE [SHA256]
download() {
  [ -f "$2" ] || { curl -fsSL --retry 3 "$1" -o "$2.tmp" && mv "$2.tmp" "$2"; } || die "cannot download $1"
  [ -z "${3:-}" ] || echo "$3  $2" | sha256sum -c --quiet || { rm -f "$2"; die "sha256 mismatch: $1"; }
}

# manifest_rev PROJECT: its revision in build-manifest.xml
manifest_rev() {
  python3 - "$STOCK/build-manifest.xml" "$1" <<'PY'
import sys, xml.etree.ElementTree as ET
print(next(p.get("revision") for p in ET.parse(sys.argv[1]).iter("project") if p.get("name") == sys.argv[2]))
PY
}

# ---------------------------------------------------------------- downloads

step "Looking up LineageOS munch build ${DATE:-(newest)}"
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
curl -fsSL --retry 3 https://download.lineageos.org/api/v2/devices/munch/builds -o "$WORK/builds.json"
INFO=$(python3 - "$WORK/builds.json" "$DATE" <<'PY'
import json, sys
builds = json.load(open(sys.argv[1]))
want = sys.argv[2]
b = next((b for b in builds if not want or b["date"].replace("-", "") == want), None)
if not b:
    sys.exit("build %s not found, available: %s" % (want, ", ".join(x["date"] for x in builds)))
boot = next(f for f in b["files"] if f["filename"] == "boot.img")
print(b["date"].replace("-", ""), b["version"], boot["url"], boot["sha256"])
PY
)
read -r DATE LOS BOOT_URL BOOT_SHA <<<"$INFO"
echo "lineage-$LOS-$DATE-nightly-munch"

STOCK=$WORK/stock-$LOS-$DATE
mkdir -p "$STOCK"
download "$BOOT_URL" "$STOCK/boot.img" "$BOOT_SHA"
download "${BOOT_URL%/*}/build-manifest.xml" "$STOCK/build-manifest.xml"

KERNEL_REV=$(manifest_rev LineageOS/android_kernel_xiaomi_sm8250)
CLANG_REV=$(manifest_rev platform/prebuilts/clang/host/linux-x86)
MKBOOTIMG_REV=$(manifest_rev platform/system/tools/mkbootimg)

MKBOOTIMG=$WORK/mkbootimg-$MKBOOTIMG_REV
if [ ! -d "$MKBOOTIMG" ]; then
  rm -rf "$MKBOOTIMG.tmp" && mkdir "$MKBOOTIMG.tmp"
  curl -fsSL --retry 3 "$AOSP/platform/system/tools/mkbootimg/+archive/$MKBOOTIMG_REV.tar.gz" | tar -xz -C "$MKBOOTIMG.tmp"
  mv "$MKBOOTIMG.tmp" "$MKBOOTIMG"
fi

# Stock kernel version string, e.g.
# Linux version 4.19.325-...-g71b13e62f057 (user@host) (Android (..., based on r563880c) clang version ...
python3 "$MKBOOTIMG/unpack_bootimg.py" --boot_img "$STOCK/boot.img" --out "$STOCK/unpacked" >/dev/null
STOCK_VERSION=$(grep -a -m1 -oE 'Linux version [0-9][^#]*' "$STOCK/unpacked/kernel" | head -n1)
RELEASE=$(awk '{print $3}' <<<"$STOCK_VERSION")
CLANG=clang-$(grep -oE 'based on r[0-9]+[a-z]?' <<<"$STOCK_VERSION" | awk '{print $3}')
echo "kernel commit: $KERNEL_REV"
echo "stock kernel: $RELEASE ($CLANG)"

K=$WORK/kernel
BK=$K/KernelSU

# Only bin/ and lib/ are needed; two parallel downloads are twice as fast as the full archive.
fetch_clang() {
  [ ! -d "$WORK/$CLANG" ] || return 0
  local t=$WORK/$CLANG.tmp d p pids=()
  rm -rf "$t" && mkdir -p "$t/bin" "$t/lib" || return 1
  for d in bin lib; do
    curl -fsSL --retry 3 "$AOSP/platform/prebuilts/clang/host/linux-x86/+archive/$CLANG_REV/$CLANG/$d.tar.gz" | tar -xz -C "$t/$d" &
    pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || return 1; done
  mv "$t" "$WORK/$CLANG"
}
fetch_kernel() {
  git -C "$K" cat-file -e "$KERNEL_REV^{commit}" 2>/dev/null ||
    git -C "$K" fetch -q --depth 1 "$KERNEL_REPO" "$KERNEL_REV" || return 1
  # Check a new tree out here, so the first build does not have to.
  [ -f "$K/Makefile" ] || git -C "$K" checkout -q --detach "$KERNEL_REV"
}
# BakaSU needs its full history: the version code is a commit count.
fetch_bakasu() {
  [ -d "$BK/.git" ] || git clone -q "$BAKASU_REPO" "$BK" || return 1
  git -C "$BK" fetch -q --tags origin
}

step "Downloading $CLANG, kernel and BakaSU source (skipped if present)"
[ -d "$K/.git" ] || git init -q "$K"
fetch_clang & P1=$!
fetch_kernel & P2=$!
fetch_bakasu & P3=$!
wait $P1 || die "cannot download $CLANG"
wait $P2 || die "cannot fetch kernel $KERNEL_REV"
wait $P3 || die "cannot fetch BakaSU"

if [ "$MODE" = fetch ]; then
  step "Downloads ready in $WORK"
  exit 0
fi

# ---------------------------------------------------------------- source tree

step "Preparing kernel source with BakaSU $BAKASU_REF"
# The tree and its out/ are kept between runs, so make only rebuilds what changed.
git -C "$K" checkout -q -f --detach "$KERNEL_REV"
BAKASU_COMMIT=$(git -C "$BK" rev-parse -q --verify "origin/$BAKASU_REF^{commit}" ||
  git -C "$BK" rev-parse -q --verify "$BAKASU_REF^{commit}") || die "no BakaSU ref $BAKASU_REF"
git -C "$BK" checkout -q -f --detach "$BAKASU_COMMIT"
BAKASU=$(git -C "$BK" describe --abbrev=0 --tags)-$(git -C "$BK" rev-parse --short=8 HEAD)

# Same edits as BakaSU's kernel/setup.sh, without its git pull/checkout
ln -sfn ../KernelSU/kernel "$K/drivers/kernelsu"
printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >>"$K/drivers/Makefile"
sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$K/drivers/Kconfig"

step "Applying manual hooks"
git -C "$K" apply "$HERE/patches/bakasu-manual-hooks-4.19.patch" || die "hook patch no longer applies.
Redo the hooks by hand in $K (https://bakasu.org/guide/manual-integrate.html), then save them with:
  git -C $K diff fs kernel > $HERE/patches/bakasu-manual-hooks-4.19.patch"
cp "$HERE/configs/ksu.config" "$K/arch/arm64/configs/vendor/ksu.config"
# Stock release ends in -g<commit>; without this, local changes would add "-dirty"
printf '%s\n' "-g${RELEASE##*-g}" >"$K/.scmversion"

# ---------------------------------------------------------------- config

export PATH=$WORK/$CLANG/bin:$PATH
MAKE=(make -C "$K" O=out ARCH=arm64 LLVM=1 LLVM_IAS=1)

step "Configuring"
"${MAKE[@]}" "${FRAGMENTS[@]}" vendor/ksu.config </dev/null >"$WORK/config.log" 2>&1 ||
  { tail -n 30 "$WORK/config.log"; die "configuration failed, see $WORK/config.log"; }

GOT=$("${MAKE[@]}" -s --no-print-directory kernelrelease | tail -n1)
[ "$GOT" = "$RELEASE" ] || die "kernel release differs from stock: $GOT, expected $RELEASE"

options() { grep -E '^(CONFIG_|# CONFIG_.* is not set)' | grep -v 'CONFIG_KSU' | sort; }
"$K/scripts/extract-ikconfig" "$STOCK/unpacked/kernel" >"$STOCK/config"
[ -s "$STOCK/config" ] || die "cannot read the config from the stock kernel"
diff <(options <"$STOCK/config") <(options <"$K/out/.config") >"$WORK/config.diff" ||
  { cat "$WORK/config.diff"; die "config differs from the stock kernel (< stock, > ours)"; }
while read -r line; do
  grep -qxF "$line" "$K/out/.config" || die "option not set: $line"
done < <(grep '^CONFIG_' "$HERE/configs/ksu.config")
echo "release matches stock; config identical apart from KSU options"

if [ "$MODE" = config ]; then step "Ready to compile"; exit 0; fi

# ---------------------------------------------------------------- compile

step "Compiling (log: $WORK/build.log)"
"${MAKE[@]}" -j"$(nproc)" Image >"$WORK/build.log" 2>&1 ||
  { grep -nE 'error|You lost|incompatible hook' "$WORK/build.log" | tail -n 20 || true; tail -n 20 "$WORK/build.log"; die "build failed"; }
IMAGE=$K/out/arch/arm64/boot/Image

# Same text up to the "(user@host)" part, and same compiler
BUILT_VERSION=$(grep -a -m1 -oE 'Linux version [0-9][^#]*' "$IMAGE" | head -n1)
strip_host() { sed -E 's/ \([^ ()]+@[^ ()]+\)//'; }
[ "$(strip_host <<<"$BUILT_VERSION")" = "$(strip_host <<<"$STOCK_VERSION")" ] ||
  die "version string differs from stock: $BUILT_VERSION"

# Every hook in the patch must be referenced by its object file
while read -r obj hook; do
  llvm-nm "$K/out/$obj" | grep -E " U $hook(\.cfi_jt)?$" >/dev/null || die "$obj does not call $hook"
done <<'EOF'
fs/exec.o ksu_handle_execveat
fs/exec.o ksu_handle_post_execveat
fs/open.o ksu_handle_faccessat
fs/stat.o ksu_handle_stat
fs/stat.o ksu_handle_newfstat_ret
fs/stat.o ksu_handle_fstat64_ret
kernel/reboot.o ksu_handle_sys_reboot
EOF
echo "version string matches stock; all hook calls present"

# ---------------------------------------------------------------- repack

step "Repacking boot.img"
NAME=lineage-$LOS-$DATE-bakasu-$BAKASU
OUT=$HERE/out/$NAME
BOOT=boot-lineage-$LOS-$DATE-munch-bakasu-$BAKASU.img
mkdir -p "$OUT"
cp "$IMAGE" "$OUT/Image"
mapfile -d '' -t ARGS < <(python3 "$MKBOOTIMG/unpack_bootimg.py" --boot_img "$STOCK/boot.img" \
  --out "$STOCK/unpacked" --format=mkbootimg -0)
python3 "$MKBOOTIMG/mkbootimg.py" "${ARGS[@]}" --kernel "$OUT/Image" -o "$OUT/$BOOT"

TOOLCHAIN=$(sed -E 's/^Linux version [^ ]+ \([^)]*\) \(//; s/, LLD .*//' <<<"$BUILT_VERSION")
cat >"$OUT/BUILD-INFO.txt" <<EOF
LineageOS build : lineage-$LOS-$DATE-nightly-munch
Stock boot.img  : $BOOT_URL
                  sha256 $BOOT_SHA
Kernel source   : $KERNEL_REPO @ $KERNEL_REV
Kernel release  : $RELEASE
BakaSU          : $BAKASU (commit $BAKASU_COMMIT)
Toolchain       : $TOOLCHAIN
Built           : $(date -u +%Y-%m-%dT%H:%M:%SZ)

$(cd "$OUT" && sha256sum Image "$BOOT")
EOF

step "Done"
cat "$OUT/BUILD-INFO.txt"
echo
echo "Output: $OUT"
echo "Flash:  fastboot flash boot $OUT/$BOOT"
echo "Undo:   fastboot flash boot $STOCK/boot.img"

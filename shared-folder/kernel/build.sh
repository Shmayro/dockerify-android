#!/bin/bash
# Builds 9p.ko and 9pnet.ko for the kernel of the image's Android 11 (x86_64).
# Run from the root of the repository; about 15 minutes, 8 GB of disk:
#
#   docker run --rm --platform linux/amd64 -v "$PWD/shared-folder:/shared-folder" \
#     ubuntu@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 \
#     bash /shared-folder/kernel/build.sh
#
# The result is written to shared-folder/modules. Everything that ends up in
# the modules is pinned, so the same files come out each time (SHA256SUMS).
set -euo pipefail

# The commit "uname -r" names in Android: 5.4.86-android11-2-00006-gae78026f427c-ab7595864
KERNEL_COMMIT=ae78026f427c6692765ce1c2996d0a9cb6e486ef
KERNEL_LOCALVERSION=-android11-2-00006-gae78026f427c-ab7595864
# The compiler that built it, from the branch master-kernel-build-2021.
CLANG_COMMIT=6e3223f76384455acde43affde3df0ea9df66c0d
CLANG_VERSION=clang-r416183b
GOOGLESOURCE=https://android.googlesource.com

HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$HERE/../modules}
JOBS=${JOBS:-$(nproc)}

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl make gcc libc6-dev bc bison flex \
  libssl-dev libelf-dev cpio kmod patch python3 rsync xz-utils libncurses6 >/dev/null
# This clang asks for the older ncurses.
ln -sf libncurses.so.6 /usr/lib/x86_64-linux-gnu/libncurses.so.5
ln -sf libtinfo.so.6 /usr/lib/x86_64-linux-gnu/libtinfo.so.5

mkdir -p /k/src /k/clang
echo "Downloading the kernel and the compiler ..."
curl -sSfL --retry 3 "$GOOGLESOURCE/kernel/common/+archive/$KERNEL_COMMIT.tar.gz" | tar -xz -C /k/src
curl -sSfL --retry 3 "$GOOGLESOURCE/platform/prebuilts/clang/host/linux-x86/+archive/$CLANG_COMMIT/$CLANG_VERSION.tar.gz" | tar -xz -C /k/clang

cd /k/src
patch -p1 < "$HERE/9p-android.patch"
# config.gz is /proc/config.gz of the running Android.
gzip -dc "$HERE/config.gz" > .config
./scripts/config -d LOCALVERSION_AUTO --set-str LOCALVERSION "$KERNEL_LOCALVERSION" -m NET_9P -m 9P_FS

export PATH=/k/clang/bin:$PATH
export KBUILD_BUILD_TIMESTAMP="2021-07-29 20:54:47 UTC" KBUILD_BUILD_USER=dockerify KBUILD_BUILD_HOST=dockerify
kmake() { nice make -s -j"$JOBS" ARCH=x86_64 LLVM=1 LLVM_IAS=1 HOSTCFLAGS=-fcommon KCFLAGS=-Wno-error "$@"; }
kmake olddefconfig
echo "Building $(kmake kernelrelease) ..."
# The whole kernel is needed once, for the checksums of the symbols it exports.
kmake vmlinux
kmake modules_prepare
kmake M=net/9p modules
kmake M=fs/9p KBUILD_EXTRA_SYMBOLS=/k/src/net/9p/Module.symvers modules

mkdir -p "$OUT" /k/out
llvm-strip --strip-debug net/9p/9pnet.ko -o /k/out/9pnet.ko
llvm-strip --strip-debug fs/9p/9p.ko -o /k/out/9p.ko
modinfo -F vermagic /k/out/9p.ko
cd /k/out
if [ -f "$OUT/SHA256SUMS" ] && ! sha256sum -c "$OUT/SHA256SUMS"; then
  echo "Different from the committed modules, which are left as they are."
  echo "If you changed the patch or the kernel, delete modules/SHA256SUMS and build again."
  exit 1
fi
sha256sum 9p.ko 9pnet.ko > SHA256SUMS
cp 9p.ko 9pnet.ko SHA256SUMS "$OUT/"

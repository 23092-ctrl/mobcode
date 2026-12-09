#!/usr/bin/env sh
# Fetch and prepare the proot runtime bundled as Android "native libraries".
#
# Why jniLibs: Android 10+ forbids executing files from the app data dir; the
# native library dir is the one executable location an app owns. Files there
# must be named lib*.so, so binaries are renamed and their ELF dependencies
# patched (libtalloc.so.2 -> libtalloc.so, Termux RUNPATH removed).
#
# Sources (Termux build of proot for Android/bionic):
#   proot          GPL-2.0   https://github.com/termux/proot
#   libtalloc      LGPL-3.0  https://talloc.samba.org
#   libandroid-shmem BSD-3   https://github.com/termux/libandroid-shmem
# The Alpine rootfs is NOT bundled: the app downloads it on first use and
# verifies its SHA-256 (see app/lib/linuxenv/linux_env.dart).
#
# Requires: curl, ar, tar, patchelf (pip install patchelf).
set -eu
REPO=https://packages.termux.dev/apt/termux-main
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/app/android/app/src/main/jniLibs/arm64-v8a"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
curl -sSf "$REPO/dists/stable/main/binary-aarch64/Packages" -o Packages
fetch() {
  f=$(awk -v p="Package: $1" '$0==p{found=1} found&&/^Filename:/{print $2; exit}' Packages)
  sha=$(awk -v p="Package: $1" '$0==p{found=1} found&&/^SHA256:/{print $2; exit}' Packages)
  curl -sSf "$REPO/$f" -o "$1.deb"
  echo "$sha  $1.deb" | sha256sum -c - >/dev/null
  mkdir -p "x$1" && (cd "x$1" && ar x "../$1.deb" && tar xf data.tar.*)
}
fetch proot; fetch libtalloc; fetch libandroid-shmem
U=data/data/com.termux/files/usr
mkdir -p "$OUT"
cp xproot/$U/bin/proot "$OUT/libproot.so"
cp xproot/$U/libexec/proot/loader "$OUT/libproot-loader.so"
cp xlibtalloc/$U/lib/libtalloc.so.2.* "$OUT/libtalloc.so"
cp xlibandroid-shmem/$U/lib/libandroid-shmem.so "$OUT/libandroid-shmem.so"
patchelf --replace-needed libtalloc.so.2 libtalloc.so --remove-rpath "$OUT/libproot.so"
patchelf --set-soname libtalloc.so --remove-rpath "$OUT/libtalloc.so"
patchelf --remove-rpath "$OUT/libandroid-shmem.so"
ls -la "$OUT"

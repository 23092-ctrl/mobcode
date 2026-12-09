#!/usr/bin/env sh
# Build the Rust core for Android and drop it into the Flutter app's jniLibs.
#
# Prerequisites (one-time):
#   rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
#   cargo install cargo-ndk
#   export ANDROID_NDK_HOME=~/Android/ndk/<version>
#
# Without this step the app still works: it falls back to the Dart
# implementation (search without .gitignore support, slower on huge repos).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/app/android/app/src/main/jniLibs"
: "${ANDROID_NDK_HOME:=$(ls -d "$HOME"/Android/ndk/* 2>/dev/null | sort -V | tail -1)}"
export ANDROID_NDK_HOME
cd "$ROOT/core"
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -P 24 -o "$OUT" build --release
ls -la "$OUT"/*/libmobcode_core.so

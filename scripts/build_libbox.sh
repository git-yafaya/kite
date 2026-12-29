#!/usr/bin/env bash
# 用 sing-box 官方构建脚本编出 libbox.aar, 放到 android/app/libs/.
set -euo pipefail

SING_BOX_VERSION=v1.14.12
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/sing-box"

export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
# gomobile 要在 PATH 里找到 gobind
export PATH="$(go env GOPATH)/bin:$PATH"

if [ ! -d "$SRC" ]; then
  git clone --depth 1 -b "$SING_BOX_VERSION" https://github.com/SagerNet/sing-box.git "$SRC"
fi
# 源码目录还停在旧版本时, 换到上面写的版本
if [ "$(git -C "$SRC" describe --tags)" != "$SING_BOX_VERSION" ]; then
  git -C "$SRC" fetch --depth 1 origin tag "$SING_BOX_VERSION"
  git -C "$SRC" checkout --detach "$SING_BOX_VERSION"
fi

# 只编 arm64: 真机和 Apple Silicon 上的模拟器都是 arm64. 标签沿用官方脚本, 不改.
(cd "$SRC" && go run ./cmd/internal/build_libbox -target android -platform android/arm64)

mkdir -p "$ROOT/android/app/libs"
cp "$SRC/libbox.aar" "$ROOT/android/app/libs/libbox.aar"
echo "libbox.aar -> android/app/libs/"

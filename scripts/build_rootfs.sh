#!/bin/bash
# ============================================================================
# 生成内嵌真 Linux 引擎所需的 Alpine fakefs rootfs。
#
# 流程（在 macOS CI runner 上运行）：
#   1) 用 host clang + brew libarchive 编译 iSH 的 fakefsify 工具（host 可执行）；
#   2) 下载 Alpine minirootfs aarch64 tar.gz；
#   3) fakefsify 把 tar.gz 转成 fakefs 格式（data/ + meta.db）；
#   4) 打成未压缩 rootfs.tar 供 App bundle 使用（Swift 侧纯 Swift 解包 tar）。
#
# 输出：
#   Sources/ISHApp/Resources/rootfs.tar
#
# 说明：fakefs 是 iSH 为 iOS 设计的文件系统（符号链接/权限/设备节点存 SQLite，
# 文件内容存 data/ 目录），规避 iOS APFS 沙箱限制。Alpine rootfs 必须转成此格式
# 才能在内嵌 iSH 内核里挂载并可 apk 装包。
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ISH_DIR="$ROOT/deps/ish"
HOST_BUILD="$ISH_DIR/build-host"
OUT="$ROOT/Sources/ISHApp/Resources/rootfs.tar"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ROOTFS_URL="https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.0-aarch64.tar.gz"

log() { echo "[build_rootfs] $*"; }

# --- 前置检查 ---
[ -f "$ISH_DIR/meson.build" ] || { echo "deps/ish not initialized" >&2; exit 1; }
command -v meson >/dev/null || { echo "meson missing" >&2; exit 1; }
command -v ninja >/dev/null || { echo "ninja missing" >&2; exit 1; }

# libarchive（brew Apple Silicon 路径）
if [ -d "/opt/homebrew/opt/libarchive" ]; then
  export PKG_CONFIG_PATH="/opt/homebrew/opt/libarchive/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
  export CFLAGS="${CFLAGS:-} -I/opt/homebrew/opt/libarchive/include"
  export LDFLAGS="${LDFLAGS:-} -L/opt/homebrew/opt/libarchive/lib"
elif [ -d "/usr/local/opt/libarchive" ]; then
  export PKG_CONFIG_PATH="/usr/local/opt/libarchive/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
  export CFLAGS="${CFLAGS:-} -I/usr/local/opt/libarchive/include"
  export LDFLAGS="${LDFLAGS:-} -L/usr/local/opt/libarchive/lib"
fi

# --- 1. host 编译 fakefsify ---
log "configuring host meson build..."
if [ ! -f "$HOST_BUILD/build.ninja" ]; then
  meson setup "$HOST_BUILD" "$ISH_DIR" \
    --buildtype=release \
    -Dlog="" \
    -Dlog_handler=dprintf \
    -Dkernel=ish \
    -Dengine=asbestos \
    -Dguest_arch=arm64 \
    -Djit=false \
    -Djit_emit=false
fi
log "building fakefsify (host tool)..."
ninja -C "$HOST_BUILD" tools/fakefsify
FAKEFSIFY="$HOST_BUILD/tools/fakefsify"
[ -x "$FAKEFSIFY" ] || { echo "fakefsify not built" >&2; exit 1; }

# --- 2. 下载 Alpine rootfs ---
log "downloading Alpine minirootfs..."
curl -fsSL --retry 5 --retry-delay 3 "$ROOTFS_URL" -o "$WORK/rootfs.tar.gz"

# --- 3. 转换成 fakefs ---
log "converting to fakefs format..."
"$FAKEFSIFY" "$WORK/rootfs.tar.gz" "$WORK/fakefs"

# 校验产物结构
[ -d "$WORK/fakefs/data" ] || { echo "fakefs missing data/" >&2; exit 1; }
[ -f "$WORK/fakefs/meta.db" ] || { echo "fakefs missing meta.db" >&2; exit 1; }
[ -x "$WORK/fakefs/data/bin/sh" ] || log "WARNING: /bin/sh not executable in data/ (fakefs 权限存于 meta.db，通常无妨)"

# --- 4. 打包未压缩 tar（在 fakefs 目录内，解包后直接得到 data/ 与 meta.db）---
# 用裸 tar 而非 tar.gz：Swift 侧纯 Swift 解析 tar，避免在 iOS 上解 gzip
# （Compression 框架 gzip API 在部分 SDK 不可用，且无 /usr/bin/gzip）。
log "packaging rootfs.tar (uncompressed)..."
mkdir -p "$(dirname "$OUT")"
( cd "$WORK/fakefs" && tar -cf "$OUT" data meta.db )

log "=== done ==="
ls -lh "$OUT"
echo "ROOTFS_BUILD_OK=$OUT"

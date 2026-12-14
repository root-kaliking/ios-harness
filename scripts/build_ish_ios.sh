#!/bin/bash
# ============================================================================
# 在 iOS (arm64) 上编译 iSH ARM64 引擎静态库，供 ISH 主 App 内嵌。
#
# 输入：deps/ish（OpenMinis/ish-arm64 submodule，CI 需 --recurse-submodules）
# 输出：
#   deps/build-out/lib/libish.a
#   deps/build-out/lib/libish_emu.a
#   deps/build-out/lib/libfakefs.a
#   deps/build-out/include/ish/**  （内核头文件，供 Obj-C 桥接层）
#
# 引擎为 GPLv3（见 deps/ish/LICENSE）。本脚本及集成产物遵循 GPLv3。
# 阶段0 已在 macos-26 (Apple Silicon M1) runner 验证可行。
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ISH_DIR="$ROOT/deps/ish"
OUT_DIR="$ROOT/deps/build-out"
BUILD_DIR="$ISH_DIR/build-ios"

log() { echo "[build_ish] $*"; }

# --- 前置检查 ---
command -v meson >/dev/null || { echo "meson missing" >&2; exit 1; }
command -v ninja >/dev/null || { echo "ninja missing" >&2; exit 1; }
xcode-select -p >/dev/null || { echo "Xcode CLT missing" >&2; exit 1; }
[ -f "$ISH_DIR/meson.build" ] || { echo "deps/ish not initialized; run git submodule update --init --recursive" >&2; exit 1; }

# --- lld / VDSO 兜底（阶段0 验证：此 runner 的 brew llvm 无 ld.lld）---
LLVM_BIN="$(brew --prefix llvm 2>/dev/null)/bin" || LLVM_BIN=""
if [ -n "$LLVM_BIN" ] && [ -d "$LLVM_BIN" ]; then
  export PATH="$LLVM_BIN:$PATH"
  if [ ! -e "$LLVM_BIN/ld.lld" ]; then
    FOUND=$(find "$(dirname "$LLVM_BIN")" -name 'ld.lld' -type f 2>/dev/null | head -1 || true)
    if [ -n "$FOUND" ]; then
      ln -sf "$FOUND" "$LLVM_BIN/ld.lld"
      log "linked ld.lld -> $FOUND"
    fi
  fi
fi
if [ ! -e "${LLVM_BIN:-/nonexistent}/ld.lld" ]; then
  log "lld unavailable -> VDSO stub (core libs unaffected)"
  sed -i '' 's/^if clang.found()/if false/' "$ISH_DIR/vdso/arm64/meson.build"
fi

# --- iOS 交叉编译配置 ---
IOS_SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CROSS_FILE="$ISH_DIR/cross-ios.ini"
cat > "$CROSS_FILE" <<EOF
[binaries]
c = ['clang', '-arch', 'arm64', '-isysroot', '$IOS_SDK', '-miphoneos-version-min=16.0']
ar = 'ar'
strip = 'strip'
pkg-config = 'false'

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'

[built-in options]
c_args = []
c_link_args = ['-L$IOS_SDK/usr/lib']

[properties]
needs_exe_wrapper = true
sys_root = '$IOS_SDK'
library_dirs = ['$IOS_SDK/usr/lib']
EOF

cd "$ISH_DIR"
if [ ! -f "$BUILD_DIR/build.ninja" ]; then
  log "meson setup..."
  meson setup "$BUILD_DIR" \
    --cross-file "$CROSS_FILE" \
    --buildtype=release \
    -Db_ndebug=true \
    -Dlog="" \
    -Dlog_handler=nslog \
    -Dkernel=ish \
    -Dengine=asbestos \
    -Dguest_arch=arm64 \
    -Djit=true \
    -Djit_emit=false
else
  log "meson already configured"
fi

log "ninja build static libs..."
ninja -C "$BUILD_DIR" libish.a libish_emu.a libfakefs.a

# --- 输出产物 ---
mkdir -p "$OUT_DIR/lib" "$OUT_DIR/include/ish"
cp "$BUILD_DIR/libish.a" "$BUILD_DIR/libish_emu.a" "$BUILD_DIR/libfakefs.a" "$OUT_DIR/lib/"

# 内核头文件（供 Obj-C 桥接层 #include "ish/kernel/..."）
for d in emu kernel fs util platform asbestos; do
  if [ -d "$ISH_DIR/$d" ]; then
    mkdir -p "$OUT_DIR/include/ish/$d"
    cp "$ISH_DIR/$d"/*.h "$OUT_DIR/include/ish/$d/" 2>/dev/null || true
  fi
done
for f in debug.h misc.h xX_main_Xx.h; do
  [ -f "$ISH_DIR/$f" ] && cp "$ISH_DIR/$f" "$OUT_DIR/include/ish/"
done
# 架构特定头文件
[ -d "$ISH_DIR/emu/arch/arm64" ] && { mkdir -p "$OUT_DIR/include/ish/emu/arch/arm64"; cp "$ISH_DIR/emu/arch/arm64"/*.h "$OUT_DIR/include/ish/emu/arch/arm64/" 2>/dev/null || true; }
[ -d "$ISH_DIR/kernel/arch/arm64" ] && { mkdir -p "$OUT_DIR/include/ish/kernel/arch/arm64"; cp "$ISH_DIR/kernel/arch/arm64"/*.h "$OUT_DIR/include/ish/kernel/arch/arm64/" 2>/dev/null || true; }
[ -d "$ISH_DIR/asbestos/guest-arm64" ] && { mkdir -p "$OUT_DIR/include/ish/asbestos/guest-arm64"; cp "$ISH_DIR/asbestos/guest-arm64"/*.h "$OUT_DIR/include/ish/asbestos/guest-arm64/" 2>/dev/null || true; }
[ -d "$ISH_DIR/fs/proc" ] && { mkdir -p "$OUT_DIR/include/ish/fs/proc"; cp "$ISH_DIR/fs/proc"/*.h "$OUT_DIR/include/ish/fs/proc/" 2>/dev/null || true; }

log "=== 产物 ==="
ls -lh "$OUT_DIR/lib"/*.a
lipo -info "$OUT_DIR/lib/libish.a"
echo "ISH_BUILD_OK"

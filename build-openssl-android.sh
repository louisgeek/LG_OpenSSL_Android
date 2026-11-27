#!/usr/bin/env bash
# ==============================================================================
# build-openssl-android.sh — 用 Android NDK 编译 OpenSSL（静态库 / 动态库）
#
# 用法：
#   ./build-openssl-android.sh                       # 默认编译 4 个架构（动态库）
#   ./build-openssl-android.sh arm64-v8a             # 只编译 arm64-v8a
#   ./build-openssl-android.sh arm64-v8a x86_64      # 编译多个架构
#   ./build-openssl-android.sh --static arm64-v8a    # 改编译 .a 静态库
#   ./build-openssl-android.sh --clean               # 清空构建产物
#   ./build-openssl-android.sh --help                # 查看全部说明
#
# 环境变量（可用环境变量覆盖默认值）：
#   ANDROID_NDK_ROOT   NDK 路径（官方要求），例如 /path/to/android-ndk
#   ANDROID_API        最低 API，默认 24
#   OPENSSL_VERSION    源码版本，默认 3.5.9 LTS（官网当前 LTS，支持到 2030）
#   OPENSSL_SHARED     1=动态库（默认），0=静态库
#   ANDROID_ARCHS      架构列表，空格分隔
#
# 官方指南：源码包内 INSTALL.md -> NOTES-ANDROID.md
#   https://github.com/openssl/openssl/blob/openssl-3.5/NOTES-ANDROID.md
#
# 输出：
#   ./openssl-android/<arch>/lib/libssl.so    libcrypto.so（Android target 原生无版本号）
#   ./openssl-android/<arch>/include/openssl/*.h
#
# 官方仅在 Linux 实测；macOS 应可用；Windows 建议 MSYS2（NOTES-ANDROID.md）。
# ==============================================================================

set -euo pipefail

# --------------------------- 可配置项 ----------------------------------------
VERSION="${OPENSSL_VERSION:-3.5.9}"
API="${ANDROID_API:-24}"
NDK="${ANDROID_NDK_ROOT:-}"
ARCHS="${ANDROID_ARCHS:-arm64-v8a armeabi-v7a x86 x86_64}"
SHARED="${OPENSSL_SHARED:-1}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/openssl-$VERSION"
BUILD="$ROOT/.build-openssl-android"
PREFIX="$ROOT/openssl-android"

# --------------------------- 参数解析 ----------------------------------------
CLEAN=0
POSITIONAL=""
for arg in "$@"; do
  case "$arg" in
    --clean)   CLEAN=1 ;;
    --shared)  SHARED=1 ;;
    --static)  SHARED=0 ;;
    -h|--help)
      sed -n '3,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) POSITIONAL="$POSITIONAL $arg" ;;
  esac
done
if [[ -n "$POSITIONAL" ]]; then ARCHS="${POSITIONAL# }"; fi

if (( CLEAN )); then
  rm -rf "$BUILD" "$PREFIX"
  echo "已清理：$BUILD 和 $PREFIX"
  exit 0
fi

# --------------------------- 环境检查 ----------------------------------------
# Windows 路径转 POSIX（Git Bash / MSYS2）
if command -v cygpath >/dev/null 2>&1 && [[ "$NDK" == [A-Za-z]:* ]]; then
  NDK="$(cygpath -u "$NDK")"
fi

if [[ -z "$NDK" || ! -d "$NDK" ]]; then
  echo "错误：请设置 ANDROID_NDK_ROOT，指向已安装的 Android NDK 目录。" >&2
  exit 1
fi

case "$(uname -s)" in
  Linux*)   HOST_TAG=linux-x86_64 ;;
  Darwin*)  HOST_TAG=darwin-x86_64 ;;
  MINGW*|MSYS*|CYGWIN*) HOST_TAG=windows-x86_64 ;;
  *) echo "错误：不支持的主机系统 $(uname -s)" >&2; exit 1 ;;
esac

# 官方前置要求：perl 和 make
for TOOL in perl make; do
  if ! command -v "$TOOL" >/dev/null 2>&1; then
    echo "错误：缺少 $TOOL，请先安装（官方 NOTES-ANDROID.md 的前置要求）。" >&2
    exit 1
  fi
done

TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"
if [[ ! -d "$TOOLCHAIN" ]]; then
  echo "错误：找不到 NDK 工具链：$TOOLCHAIN" >&2
  exit 1
fi

JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
# 官方 NOTES-ANDROID.md 要求：configure 和 make 两个阶段都要有 ANDROID_NDK_ROOT；
# PATH 里放带 API 号的 clang wrapper，OpenSSL 会自行推导 CROSS_COMPILE。
export ANDROID_NDK_ROOT="$NDK"
export PATH="$TOOLCHAIN:$PATH"

# --------------------------- 获取源码 ----------------------------------------
download() {
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 "$1" -o "$2"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$2" "$1"
  else
    echo "错误：需要 curl 或 wget 下载源码。" >&2
    return 1
  fi
}

if [[ ! -f "$SRC/Configure" ]]; then
  ARCHIVE="$ROOT/openssl-$VERSION.tar.gz"
  URL="https://github.com/openssl/openssl/releases/download/openssl-$VERSION/openssl-$VERSION.tar.gz"
  echo "下载 OpenSSL $VERSION ..."
  if ! download "$URL" "$ARCHIVE"; then
    echo "下载失败，回退官网地址 ..." >&2
    rm -f "$ARCHIVE"
    download "https://www.openssl.org/source/openssl-$VERSION.tar.gz" "$ARCHIVE"
  fi
  tar -xzf "$ARCHIVE" -C "$ROOT"
fi

mkdir -p "$BUILD" "$PREFIX"

# --------------------------- 架构映射 ----------------------------------------
target_for() {
  case "$1" in
    arm64-v8a)    echo "android-arm64" ;;
    armeabi-v7a)  echo "android-arm" ;;
    x86)          echo "android-x86" ;;
    x86_64)       echo "android-x86_64" ;;
    *) echo "错误：不支持的架构 $1（可选 arm64-v8a armeabi-v7a x86 x86_64）" >&2; return 1 ;;
  esac
}

host_for() {
  case "$1" in
    arm64-v8a)    echo "aarch64-linux-android" ;;
    armeabi-v7a)  echo "armv7a-linux-androideabi" ;;
    x86)          echo "i686-linux-android" ;;
    x86_64)       echo "x86_64-linux-android" ;;
  esac
}

# 打印单个 so 的 16K 页对齐状态：读 ELF PT_LOAD 段的 Align 列（llvm-readelf -lW）。
# 64 位 ABI 要求所有 LOAD 段 Align >= 0x4000（Android 15+ 16KB 页要求）；
# 32 位设备均为 4K 页，Align >= 0x1000 即可，无需 16K。
print_page_alignment() {
  local ARCH="$1" SO="$2"
  local EXPECT="0x1000" LABEL="4K"
  if [[ "$ARCH" == arm64-v8a || "$ARCH" == x86_64 ]]; then
    EXPECT="0x4000"
    LABEL="16K"
  fi
  local NAME ALIGNS A SHOWN="" ALL_OK=1
  NAME="$(basename "$SO")"
  ALIGNS=$("$TOOLCHAIN/llvm-readelf" -lW "$SO" 2>/dev/null | awk '$1=="LOAD"{print $NF}' || true)
  if [[ -z "$ALIGNS" ]]; then
    echo "  $NAME  16K对齐检查：无法读取程序头，跳过"
    return
  fi
  while read -r A; do
    SHOWN+="$A "
    (( A < EXPECT )) && ALL_OK=0
  done <<< "$ALIGNS"
  if (( ALL_OK )); then
    echo "  $NAME  LOAD Align= ${SHOWN% } → ${LABEL}对齐 ✓"
  else
    echo "  $NAME  LOAD Align= ${SHOWN% } → 未达${LABEL}对齐 ✗"
  fi
}

# --------------------------- 逐架构编译 --------------------------------------
for ARCH in $ARCHS; do
  TARGET="$(target_for "$ARCH")"
  HOST_TRIPLE="$(host_for "$ARCH")"
  WORK="$BUILD/$ARCH"
  OUT="$PREFIX/$ARCH"

  echo ""
  echo "========== 编译 $ARCH  ($TARGET, API $API) =========="

  if [[ ! -x "$TOOLCHAIN/$HOST_TRIPLE$API-clang" ]]; then
    echo "错误：$TOOLCHAIN/$HOST_TRIPLE$API-clang 不存在，检查 ANDROID_API 是否被该 NDK 支持。" >&2
    exit 1
  fi

  rm -rf "$WORK" "$OUT"
  cp -a "$SRC" "$WORK"
  cd "$WORK"

  # 不显式设 CC（官方要求让 Configure 自行推导 CROSS_COMPILE）；
  # ar/ranlib/strip 用 NDK 的 llvm 版本。
  export AR=llvm-ar
  export RANLIB=llvm-ranlib
  export STRIP=llvm-strip
  export CFLAGS="-fPIC"

  OPTIONS=(
    "$TARGET"
    "-D__ANDROID_API__=$API"
    "--prefix=$OUT"
    "--openssldir=$OUT/ssl"
    "no-tests"
    "no-docs"
  )
  # 官方 NOTES-ANDROID.md：Android 15 (API 35+) 的 64 位库可能需要 16 KB 页。
  # 3.6.0+ 默认支持；更早版本需显式加 max-page-size=16384。
  # 16 KB 对齐的 so 在 4 KB 设备上也能加载，所以 64 位一律开启。
  if [[ "$ARCH" == arm64-v8a || "$ARCH" == x86_64 ]]; then
    OPTIONS+=("-Wl,-z,max-page-size=16384")
  fi
  if (( SHARED == 0 )); then OPTIONS+=("no-shared"); fi

  ./Configure "${OPTIONS[@]}"
  make -j"$JOBS" build_libs
  make install_sw

  # 官方 android-* target 定义了 shared_extension => ".so"，产物和 SONAME
  # 都是 libssl.so / libcrypto.so，本身不带版本号，无需重命名。
  if (( SHARED )); then
    for NAME in ssl crypto; do
      if [[ ! -f "$OUT/lib/lib$NAME.so" ]]; then
        echo "警告：缺少 $OUT/lib/lib$NAME.so，检查是否误用了非 android-* target。" >&2
      fi
    done
  fi

  echo "完成 → $OUT"
done

# --------------------------- 汇总 --------------------------------------------
echo ""
echo "================ 编译完成 ================"
for ARCH in $ARCHS; do
  OUT="$PREFIX/$ARCH"
  echo "--- $ARCH ---"
  if (( SHARED == 0 )); then
    ls -lh "$OUT/lib/libssl.a" "$OUT/lib/libcrypto.a" 2>/dev/null || true
  else
    ls -lh "$OUT/lib"/libssl.so* "$OUT/lib"/libcrypto.so* 2>/dev/null || true
    if [[ -x "$TOOLCHAIN/llvm-readelf" ]]; then
      echo "SONAME:"
      "$TOOLCHAIN/llvm-readelf" -d "$OUT/lib/libssl.so" 2>/dev/null | grep -i soname || true
      "$TOOLCHAIN/llvm-readelf" -d "$OUT/lib/libcrypto.so" 2>/dev/null | grep -i soname || true
      echo "页对齐状态："
      print_page_alignment "$ARCH" "$OUT/lib/libssl.so"
      print_page_alignment "$ARCH" "$OUT/lib/libcrypto.so"
    fi
  fi
done
echo ""
echo "头文件：$PREFIX/<arch>/include/openssl"
echo ""
if (( SHARED )); then
  echo "官方 android-* target 的 SONAME 就是 libssl.so / libcrypto.so（无版本号）。"
  echo "若看到 .so.3，说明误用了非 android-* target。"
  echo "CMake 示例（动态库）："
  echo "  set(OPENSSL_DIR \"$PREFIX/\${ANDROID_ABI}\")"
  echo "  include_directories(\${OPENSSL_DIR}/include)"
  echo "  add_library(ssl SHARED IMPORTED)"
  echo "  add_library(crypto SHARED IMPORTED)"
  echo "  set_target_properties(ssl PROPERTIES IMPORTED_LOCATION \${OPENSSL_DIR}/lib/libssl.so)"
  echo "  set_target_properties(crypto PROPERTIES IMPORTED_LOCATION \${OPENSSL_DIR}/lib/libcrypto.so)"
  echo "  target_link_libraries(native-lib ssl crypto)"
else
  echo "CMake 示例（静态库）："
  echo "  set(OPENSSL_DIR \"$PREFIX/\${ANDROID_ABI}\")"
  echo "  include_directories(\${OPENSSL_DIR}/include)"
  echo "  target_link_libraries(native-lib \${OPENSSL_DIR}/lib/libssl.a \${OPENSSL_DIR}/lib/libcrypto.a)"
fi

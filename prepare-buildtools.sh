#!/usr/bin/env bash
# 在有网络的 Linux 上运行：下载 CMake 到构建包，供目标机离线编译 bundled 依赖
# 也可提前把 cmake-*-linux-x86_64.tar.gz 放到 buildtools/ 目录，脚本会直接使用
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
VER="${1:-4.5.1}"
DEST="$KIT/buildtools/cmake"

if [ -x "$DEST/bin/cmake" ]; then
  echo "CMake 已存在：$DEST/bin/cmake"
  exit 0
fi

mkdir -p "$KIT/buildtools"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 优先使用用户手动下载好的安装包
LOCAL="$(find "$KIT/buildtools" -maxdepth 1 -name 'cmake-*-linux-x86_64.tar.gz' -print -quit 2>/dev/null || true)"
if [ -n "$LOCAL" ]; then
  echo "使用本地安装包：$LOCAL"
  cp -f "$LOCAL" "$TMP/cmake.tar.gz"
else
  SHORT="v${VER%.*}"
  URLS=(
    "${CMAKE_URL:-}"
    "https://cmake.org/files/${SHORT}/cmake-${VER}-linux-x86_64.tar.gz"
    "https://github.com/Kitware/CMake/releases/download/v${VER}/cmake-${VER}-linux-x86_64.tar.gz"
  )
  OK=0
  for URL in "${URLS[@]}"; do
    [ -n "$URL" ] || continue
    echo "尝试下载：$URL"
    if curl -fL --connect-timeout 15 --max-time 300 --retry 2 "$URL" -o "$TMP/cmake.tar.gz"; then
      OK=1
      break
    fi
    echo '下载失败，尝试下一个源...'
  done
  [ "$OK" -eq 1 ] || {
    echo '所有下载源均失败。请手动下载 CMake Linux x86_64 tar.gz 并放到：'
    echo "  $KIT/buildtools/"
    echo '然后重新运行本脚本；也可设置 CMAKE_URL 指定下载源。'
    exit 1
  }
fi

tar -xzf "$TMP/cmake.tar.gz" -C "$TMP"
SRC="$(find "$TMP" -maxdepth 1 -type d -name 'cmake-*-linux-x86_64' -print -quit)"
[ -x "$SRC/bin/cmake" ] || { echo 'CMake 解压失败或结构不符合预期'; exit 1; }
rm -rf "$DEST"
mv "$SRC" "$DEST"
echo "==> 完成：$DEST/bin/cmake"
echo '目标机运行 build-offline.sh 时会自动把该目录加入 PATH。'
echo '注意：若目标机 glibc 版本过低，请改用与目标机同版本系统下载此包。'

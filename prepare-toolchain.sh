#!/usr/bin/env bash
# 在有网络的 Linux/WSL 上运行：把 Rust 工具链复制进构建包，供目标机离线编译
# 支持 rustup 安装（~/.cargo、/usr/local/cargo）与系统包安装（/usr/bin/cargo）
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
CHANNEL="${1:-1.100.0}"

HAS_RUSTUP=0
if command -v rustup >/dev/null 2>&1; then HAS_RUSTUP=1; fi

if [ "$HAS_RUSTUP" -eq 1 ]; then
  echo "==> 安装/确认工具链 $CHANNEL ..."
  rustup toolchain install "$CHANNEL" --profile minimal
  rustup default "$CHANNEL"
else
  echo '! 未检测到 rustup，将使用系统 cargo/rustc（系统安装的工具链可能无法完整复制）'
fi

CARGO_BIN="$(command -v cargo || true)"
if [ -z "$CARGO_BIN" ]; then
  for c in "$HOME/.cargo/bin/cargo" /usr/local/cargo/bin/cargo /root/.cargo/bin/cargo /usr/bin/cargo; do
    if [ -x "$c" ]; then CARGO_BIN="$c"; break; fi
  done
fi
[ -n "$CARGO_BIN" ] || { echo '未找到 cargo 可执行文件'; exit 1; }
CARGO_DIR="$(cd "$(dirname "$CARGO_BIN")" && pwd)"

SYSTEM_BIN=0
case "$CARGO_DIR" in
  /usr/bin|/bin|/usr/local/bin) SYSTEM_BIN=1 ;;
esac

CARGO_HOME=''
if [ "$SYSTEM_BIN" -eq 0 ]; then
  CARGO_HOME="$(cd "$CARGO_DIR/.." && pwd)"
else
  # /usr/bin/cargo 不能反推出 /usr，改从常见 rustup 位置找
  for c in "${CARGO_HOME:-}" "$HOME/.cargo" /usr/local/cargo /root/.cargo; do
    if [ -n "$c" ] && [ -d "$c/bin" ]; then CARGO_HOME="$c"; break; fi
  done
fi

RUSTUP_HOME=''
if [ "$HAS_RUSTUP" -eq 1 ]; then
  RUSTUP_HOME="$(rustup show home 2>/dev/null || true)"
  if [ -z "$RUSTUP_HOME" ] || [ ! -d "$RUSTUP_HOME" ]; then
    for r in "$HOME/.rustup" /usr/local/rustup /root/.rustup; do
      if [ -d "$r" ]; then RUSTUP_HOME="$r"; break; fi
    done
  fi
fi

echo "   cargo     = $CARGO_BIN"
echo "   CARGO_HOME  = ${CARGO_HOME:-（无）}"
echo "   RUSTUP_HOME = ${RUSTUP_HOME:-（无）}"

echo '==> 复制工具链到构建包 ...'
rm -rf "$KIT/toolchain"
mkdir -p "$KIT/toolchain/cargo/bin"

if [ -n "$RUSTUP_HOME" ] && [ -d "$RUSTUP_HOME" ]; then
  cp -a "$RUSTUP_HOME" "$KIT/toolchain/rustup"
fi

if [ -n "$CARGO_HOME" ] && [ -d "$CARGO_HOME/bin" ]; then
  cp -a "$CARGO_HOME/bin" "$KIT/toolchain/cargo/bin"
else
  echo '! 未找到完整的 rustup bin 目录，改为只复制 cargo / rustc 可执行文件'
  cp -Lf "$CARGO_BIN" "$KIT/toolchain/cargo/bin/cargo"
  RUSTC_BIN="$(command -v rustc || true)"
  if [ -n "$RUSTC_BIN" ]; then cp -Lf "$RUSTC_BIN" "$KIT/toolchain/cargo/bin/rustc"; fi
  echo '  注意：系统安装的 Rust 可能依赖 /usr/lib/rustlib 等目录，复制到其他机器后不一定可用。'
  echo '  建议：在目标机联网安装 Rust，或改用 rustup 安装后重新执行本脚本。'
fi

echo '==> 完成'
echo "   $KIT/toolchain"
echo '传到最后目标机后，build-offline.sh 会自动使用这里的工具链（若完整可用）。'

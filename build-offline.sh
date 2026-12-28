#!/usr/bin/env bash
# 在 Linux 上离线编译并生成可一键安装/更新/卸载/重装的部署包
# 用法：./build-offline.sh
# 构建完成后不会自动安装；请解压生成的 tar.gz 后单独执行 sudo bash install.sh
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
cd "$KIT"
. "$KIT/vw-common.sh"

read_cfg() {
  local file="$1" key="$2" default="$3" val
  val="$(grep -E "^[[:space:]]*${key}=" "$file" 2>/dev/null | head -n1 | cut -d= -f2- || true)"
  val="$(echo "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  [ -n "$val" ] && echo "$val" || echo "$default"
}

VERSION="$(read_cfg build.config Version 1.0.0)"
FEATURES="$(read_cfg build.config DbFeatures sqlite)"
PROFILE="$(read_cfg build.config CargoProfile release-low)"
DOMAIN="$(read_cfg deploy.config Domain http://localhost:8000)"
PORT="$(read_cfg deploy.config Port 8000)"
ADDRESS="$(read_cfg deploy.config Address 127.0.0.1)"

echo '=============================================='
echo ' Vaultwarden Linux 离线构建'
echo " 版本: $VERSION | profile: $PROFILE | features: $FEATURES"
echo '=============================================='
if ! vw_require_build_database_clients "$FEATURES"; then
  echo '数据库客户端开发库未就绪，已取消构建。'
  exit 1
fi
if [ "$(id -u)" -eq 0 ]; then
  echo '! 检测到以 root 运行：编译阶段不需要 root，建议用普通用户执行 ./build-offline.sh'
  echo '  仅 --install 步骤需要 root，可在编译完成后单独 sudo bash install.sh'
  if [ -n "${SUDO_USER:-}" ]; then
    SUDO_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
    if [ -n "$SUDO_HOME" ] && [ -x "$SUDO_HOME/.cargo/bin/cargo" ]; then
      export PATH="$SUDO_HOME/.cargo/bin:$PATH"
      export CARGO_HOME="${CARGO_HOME:-$SUDO_HOME/.cargo}"
      export RUSTUP_HOME="${RUSTUP_HOME:-$SUDO_HOME/.rustup}"
      echo "  已回退到 $SUDO_USER 的 cargo：$SUDO_HOME/.cargo/bin/cargo"
    fi
  fi
fi
[ -f source/Cargo.toml ] || { echo '缺少 source/Cargo.toml，构建包不完整'; exit 1; }
[ -f web-vault/index.html ] || { echo '缺少 web-vault/index.html，构建包不完整'; exit 1; }
if ! command -v cargo >/dev/null 2>&1; then
  if [ -x "$KIT/toolchain/cargo/bin/cargo" ]; then
    export CARGO_HOME="$KIT/toolchain/cargo"
    export RUSTUP_HOME="$KIT/toolchain/rustup"
    export PATH="$CARGO_HOME/bin:$PATH"
    echo "使用构建包内自带的 Rust 工具链：$CARGO_HOME/bin/cargo"
  else
    echo '未找到 cargo。请先在目标机安装 Rust（https://rustup.rs），'
    echo '或联网运行 prepare-toolchain.sh 把工具链放进构建包后重新打包。'
    exit 1
  fi
fi
command -v cargo >/dev/null || { echo 'cargo 不可用'; exit 1; }

if [ -x "$KIT/buildtools/cmake/bin/cmake" ]; then
  export PATH="$KIT/buildtools/cmake/bin:$PATH"
  echo "使用构建包内自带的 CMake：$KIT/buildtools/cmake/bin/cmake"
fi
if echo "$FEATURES" | grep -qE 'pg_bundled|mysql_bundled|vendored_openssl'; then
  command -v cmake >/dev/null 2>&1 || {
    echo '缺少 cmake：bundled 依赖需要它。请在有网 Linux 上运行 prepare-buildtools.sh 后重新打包，或在目标机安装 cmake。'
    exit 1
  }
  if ! command -v c++ >/dev/null 2>&1 && ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1; then
    echo '缺少 C++ 编译器（c++/g++/clang++）：bundled 依赖从源码编译需要它。'
    echo '安装：sudo apt install -y build-essential  或  sudo yum install -y gcc-c++'
    echo '如已装在非标准路径，可设置 CXX=/path/to/c++ 后重试。'
    exit 1
  fi
  if echo "$FEATURES" | grep -q 'vendored_openssl'; then
    command -v perl >/dev/null 2>&1 || { echo '缺少 perl：vendored_openssl 从源码编译 OpenSSL 需要它'; exit 1; }
  fi
fi

CARGO_CFG="$KIT/cargo-config-linux.toml"
cat > "$CARGO_CFG" <<EOF
[source.crates-io]
replace-with = "vendored-sources"

[source.vendored-sources]
directory = "$KIT/cargo-vendor"
EOF

if [ -f source/Cargo.lock ]; then
  awk '
    /^source = "git\+/ {
      line = $0
      sub(/\r$/, "", line)
      sub(/^source = "/, "", line)
      sub(/"$/, "", line)
      if (seen[line]++) next
      print ""
      print "[source.\"" line "\"]"
      rest = line
      sub(/^git\+/, "", rest)
      sub(/#.*$/, "", rest)
      q = ""
      if (index(rest, "?") > 0) {
        url = substr(rest, 1, index(rest, "?") - 1)
        q = substr(rest, index(rest, "?") + 1)
      } else {
        url = rest
      }
      print "git = \"" url "\""
      n = split(q, parts, "&")
      for (i = 1; i <= n; i++) {
        if (parts[i] == "") continue
        eq = index(parts[i], "=")
        if (eq > 0) {
          print substr(parts[i], 1, eq - 1) " = \"" substr(parts[i], eq + 1) "\""
        }
      }
      print "replace-with = \"vendored-sources\""
    }
  ' source/Cargo.lock >> "$CARGO_CFG"
fi

JOBS="$(read_cfg build.config CargoJobs '')"
if [ -n "$JOBS" ]; then
  export CARGO_BUILD_JOBS="$JOBS"
  echo "cargo 并发数：$JOBS"
fi
if command -v free >/dev/null 2>&1; then
  echo '当前内存：'
  free -h | head -n 2
fi
if [ "$PROFILE" = "release" ]; then
  echo '! release profile 使用 fat LTO + 单 codegen unit，链接阶段内存占用很高。'
  echo '  若构建被 SIGKILL（signal 9）终止，请把 build.config 中 CargoProfile 改为 release-low。'
fi

echo '==> [1/4] 离线编译 ...'
if ! (
  cd source
  VW_VERSION="$VERSION" cargo build --offline --config "$CARGO_CFG" --profile "$PROFILE" --features "$FEATURES"
); then
  echo '编译失败，请根据上方错误日志处理：'
  echo '  - 若提示 cmake / c++ / perl 缺失，请先安装对应构建工具'
  echo '  - 若是 signal 9 / SIGKILL（内存不足）：把 build.config 中 CargoProfile 改为 release-low，必要时加 CargoJobs=1'
  exit 1
fi
BIN="source/target/$PROFILE/vaultwarden"
[ -f "$BIN" ] || { echo "未找到编译产物：$BIN"; exit 1; }
chmod +x "$BIN"

STAMP="$(date +%Y%m%d-%H%M%S)"
PKG="Vaultwarden-Linux-$VERSION-$STAMP"
echo "==> [2/4] 组装部署目录 $PKG ..."
mkdir -p "$PKG"
cp -f "$BIN" "$PKG/vaultwarden"
cp -a web-vault "$PKG/web-vault"
for f in vw-common.sh install.sh update.sh uninstall.sh reinstall.sh restore-backup.sh reset-admin-password.sh deploy.config install-linux.config; do
  cp -f "$f" "$PKG/$f"
done
echo "$FEATURES" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -E '^(sqlite|sqlite_system|mysql|postgresql)$' > "$PKG/db-features.txt" || true
chmod +x "$PKG"/*.sh

PROBE_HOST="$ADDRESS"
[ "$PROBE_HOST" = "0.0.0.0" ] && PROBE_HOST="127.0.0.1"
SITE="$(echo "$DOMAIN" | sed -E 's#^https?://##; s#/.*$##')"
[ -n "$SITE" ] || SITE="_"
cat > "$PKG/vaultwarden.conf" <<EOF
# Vaultwarden Nginx 反代示例（证书路径为占位值，请按实际环境修改）
map \$http_upgrade \$connection_upgrade {
    default upgrade;
    ''      close;
}
server {
    listen 80;
    server_name $SITE;
    location /.well-known/acme-challenge/ { root /var/www/html; }
    location / { return 301 https://\$host\$request_uri; }
}
server {
    listen 443 ssl http2;
    server_name $SITE;
    ssl_certificate     /etc/nginx/ssl/vaultwarden/fullchain.pem;
    ssl_certificate_key /etc/nginx/ssl/vaultwarden/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    client_max_body_size 100m;
    location /notifications/hub {
        proxy_pass http://$PROBE_HOST:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$connection_upgrade;
        proxy_set_header Host \$host;
        proxy_read_timeout 3600s;
    }
    location / {
        proxy_pass http://$PROBE_HOST:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

echo '==> [3/4] 打包 ...'
tar -czf "$PKG.tar.gz" "$PKG"

echo '==> [4/4] 完成'
echo "   部署目录：$KIT/$PKG"
echo "   部署压缩包：$KIT/$PKG.tar.gz"
echo ''
echo '如需安装：'
echo "   cd \"$KIT/$PKG\" && sudo bash install.sh"
echo '或将 tar.gz 复制到其他 Linux 机器：'
echo '   tar -xzf <包> && cd <目录> && sudo bash install.sh'

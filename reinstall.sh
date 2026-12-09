#!/usr/bin/env bash
# Vaultwarden 一键重装（Linux）：备份 → 删旧服务与程序 → 用本包重装 → 恢复数据 → 启动
. "$(cd "$(dirname "$0")" && pwd)/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash reinstall.sh"; exit 1; }
SRC="$(cd "${1:-$(dirname "$0")}" && pwd)"

echo '=============================================='
echo ' Vaultwarden 一键重装（Linux）'
echo " 发布包: $SRC | 程序: $InstallPath"
echo '=============================================='
[ -f "$SRC/vaultwarden" ] || { echo "发布包不完整：$SRC"; exit 1; }

if [ "${FORCE:-0}" != "1" ]; then
  echo ''
  read -r -p '确认重装请输入 Y（其他任意输入取消）: ' ans
  [ "$ans" = 'Y' ] || [ "$ans" = 'y' ] || { echo '已取消重装。'; exit 0; }
fi

vw_stop_service
echo '==> [1/5] 备份数据与配置'
BAK="$(vw_backup_data reinstall)"
[ -f "$DataPath/.env" ] && cp "$DataPath/.env" "$BAK/.env"
echo "   备份完成：$BAK"

echo "==> [2/5] 删除旧程序目录"
rm -rf "$InstallPath"

if [ ! -d "$DataPath" ]; then
  RESTORE="${RESTORE_FROM:-}"
  if [ -z "$RESTORE" ]; then
    RESTORE="$(find "$BackupPath" -maxdepth 1 -type d \( -name 'uninstall-*' -o -name 'reinstall-*' \) 2>/dev/null | sort -r | head -n1)"
  fi
  if [ -n "$RESTORE" ] && [ -d "$RESTORE" ]; then
    echo "==> [3/5] 数据目录不存在，从备份恢复：$RESTORE"
    mkdir -p "$DataPath"
    cp -a "$RESTORE/." "$DataPath/" || { echo "数据恢复失败，备份仍在：$RESTORE"; exit 1; }
  else
    echo '==> [3/5] 未找到可恢复备份，将使用全新数据目录'
    mkdir -p "$DataPath"
  fi
else
  echo '==> [3/5] 数据目录存在，无需恢复'
fi

echo '==> [4/5] 复制新程序并恢复配置'
vw_copy_bundle "$SRC"
[ -f "$BAK/.env" ] && cp "$BAK/.env" "$DataPath/.env"
ENV_FILE="$(vw_write_env)"
if ! id -u "$RunUser" >/dev/null 2>&1; then
  useradd --system --home "$DataPath" --shell /usr/sbin/nologin "$RunUser"
fi
cat > "/etc/systemd/system/$ServiceName.service" <<EOF
[Unit]
Description=$ServiceName (Bitwarden-compatible server)
After=network-online.target
[Service]
Type=simple
User=$RunUser
Group=$RunUser
WorkingDirectory=$DataPath
Environment=ENV_FILE=$ENV_FILE
ExecStart=$InstallPath/vaultwarden
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
[Install]
WantedBy=multi-user.target
EOF
chown -R "$RunUser:$RunUser" "$InstallPath" "$DataPath"

echo "==> [5/5] 启动服务 $ServiceName"
vw_start_service
vw_health || { echo "健康检查未通过：journalctl -u $ServiceName -n 50，备份在 $BAK"; exit 1; }
echo "==> 重装完成！服务: $ServiceName | 备份: $BAK | 访问: $Domain"
echo "==> Nginx 配置未自动安装，请按需手动复制包内 $ServiceName.conf 并修改证书路径后启用"

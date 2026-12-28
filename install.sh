#!/usr/bin/env bash
# Vaultwarden 一键安装（Linux）
# 用法：sudo bash install.sh
. "$(cd "$(dirname "$0")" && pwd)/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash install.sh"; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"

echo '=============================================='
echo ' Vaultwarden 一键安装（Linux）'
echo " 程序: $InstallPath | 数据: $DataPath | 服务: $ServiceName"
echo '=============================================='
[ -f "$SRC/vaultwarden" ] || { echo '发布包不完整：缺少 Linux 版 vaultwarden（该包可能只含 Windows 版 vaultwarden.exe，请在打包配置中设置 LinuxBinaryPath 后重新打包）'; exit 1; }
[ -d "$SRC/web-vault" ] || { echo '发布包不完整：缺少 web-vault'; exit 1; }

DB_TYPE="${DbType:-sqlite}"
if ! vw_require_runtime_database_client "$DB_TYPE"; then
  echo '数据库客户端运行库未就绪，已取消安装。'
  exit 1
fi

mkdir -p "$DataPath"
vw_copy_bundle "$SRC"
[ -f "$SRC/deploy.config" ] && cp -f "$SRC/deploy.config" "$InstallPath/deploy.config"
[ -f "$SRC/install-linux.config" ] && cp -f "$SRC/install-linux.config" "$InstallPath/install-linux.config"
ENV_FILE="$(vw_write_env)"

if ! id -u "$RunUser" >/dev/null 2>&1; then
  useradd --system --home "$DataPath" --shell /usr/sbin/nologin "$RunUser"
fi
cat > "/etc/systemd/system/$ServiceName.service" <<EOF
[Unit]
Description=$ServiceName (Bitwarden-compatible server)
After=network-online.target
Wants=network-online.target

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
chmod 0600 "$ENV_FILE"

vw_start_service
echo '==> 等待服务就绪（最长 60 秒）...'
vw_health || { echo "健康检查未通过：journalctl -u $ServiceName -n 50"; exit 1; }
cat <<EOF

安装完成！
  服务管理   systemctl status|restart|stop $ServiceName
  访问地址   $Domain（本机 http://127.0.0.1:$Port）
  数据目录   $DataPath（含 rsa_key 私钥与 db.sqlite3，务必备份）
  维护脚本   $InstallPath/update.sh / reinstall.sh / uninstall.sh / reset-admin-password.sh
  更新方式   将新离线包解压到 $InstallPath/updates/ 后运行 $InstallPath/update.sh（无需再填参数）
  HTTPS      包内 $ServiceName.conf 为 Nginx 反代示例（证书路径是占位值），
             请自行复制到 /etc/nginx/sites-available/ 并修改后启用：
             sudo cp "$SRC/$ServiceName.conf" /etc/nginx/sites-available/$ServiceName.conf
             sudo ln -s /etc/nginx/sites-available/$ServiceName.conf /etc/nginx/sites-enabled/$ServiceName.conf
             sudo nginx -t && sudo systemctl reload nginx
EOF

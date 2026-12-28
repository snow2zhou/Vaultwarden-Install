#!/usr/bin/env bash
# Vaultwarden 一键更新（Linux）
# 用法：sudo bash update.sh [新包目录]
# 未指定目录时，自动使用 <InstallPath>/updates 中的新包。
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash update.sh"; exit 1; }
SRC="${1:-}"
if [ -z "$SRC" ]; then
  if ! SRC="$(vw_resolve_update_source "$InstallPath" "$SCRIPT_DIR" "")"; then
    echo "未找到更新包。请将新离线包解压到 $InstallPath/updates/，或执行：sudo bash update.sh <新包目录>"
    exit 1
  fi
fi

echo '=============================================='
echo ' Vaultwarden 一键更新（Linux）'
echo " 新包: $SRC | 程序: $InstallPath"
echo '=============================================='
[ -f "$SRC/vaultwarden" ] || { echo "新包不完整：$SRC 缺少 vaultwarden"; exit 1; }
[ -d "$SRC/web-vault" ] || { echo "新包不完整：$SRC 缺少 web-vault"; exit 1; }
[ -d "$InstallPath" ] || { echo "未找到现有安装 $InstallPath，请先执行 install.sh"; exit 1; }

DB_TYPE="${DbType:-sqlite}"
if ! vw_require_runtime_database_client "$DB_TYPE"; then
  echo '数据库客户端运行库未就绪，已取消更新。'
  exit 1
fi

echo "==> [1/4] 停止服务 $ServiceName"
vw_stop_service

echo '==> [2/4] 备份数据（保留最近 3 份）'
BAK="$(vw_backup_data update)"
echo "   备份完成：$BAK"

echo '==> [3/4] 覆盖程序文件（保留 .env、deploy.config 与数据）'
vw_copy_bundle "$SRC"

echo '==> [4/4] 启动并健康检查'
vw_start_service
if ! vw_health; then
  echo '[错误] 更新后健康检查未通过，可回滚：'
  echo "   sudo systemctl stop $ServiceName && cp -a $BAK/. $DataPath/ && sudo systemctl start $ServiceName"
  exit 1
fi
vw_complete_update_source "$InstallPath" "$SRC"
echo "==> 更新完成！数据备份：$BAK（账号密码不变）"
echo "   安装目录内已可直接运行：update.sh / reinstall.sh / uninstall.sh / reset-admin-password.sh"


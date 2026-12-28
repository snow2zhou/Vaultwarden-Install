#!/usr/bin/env bash
# Vaultwarden 一键卸载（Linux）
# 用法：sudo bash uninstall.sh       默认保留数据
#       sudo REMOVE_DATA=1 bash uninstall.sh   连数据一起删除（删除前完整备份）
. "$(cd "$(dirname "$0")" && pwd)/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash uninstall.sh"; exit 1; }

echo '=============================================='
echo ' Vaultwarden 一键卸载（Linux）'
echo " 程序: $InstallPath | 数据: $DataPath"
echo '=============================================='
[ -d "$InstallPath" ] || { echo "未找到安装目录：$InstallPath（可能已卸载）"; exit 1; }

if [ "${FORCE:-0}" != "1" ]; then
  echo ''
  read -r -p '确认卸载请输入 Y（其他任意输入取消）: ' ans
  [ "$ans" = 'Y' ] || [ "$ans" = 'y' ] || { echo '已取消卸载。'; exit 0; }
fi

vw_stop_service
echo '==> [1/3] 备份数据与配置'
BAK="$(vw_backup_data uninstall)"
[ -f "$DataPath/.env" ] && cp "$DataPath/.env" "$BAK/.env"
echo "   备份完成：$BAK"

echo "==> [2/3] 删除服务 $ServiceName"
systemctl disable "$ServiceName" 2>/dev/null || true
rm -f "/etc/systemd/system/$ServiceName.service"
systemctl daemon-reload

echo "==> [3/3] 删除程序目录 $InstallPath"
cd /
rm -rf "$InstallPath"
if [ "${REMOVE_DATA:-0}" = "1" ]; then
  rm -rf "$DataPath"
  echo "   数据目录已删除：$DataPath"
else
  echo "   数据目录已保留：$DataPath（含 rsa_key 私钥与数据库）"
fi
echo "==> 卸载完成！完整备份：$BAK"

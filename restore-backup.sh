#!/usr/bin/env bash
# Vaultwarden 一键从备份恢复（Linux）
# 用法：sudo bash restore-backup.sh [备份目录或备份名]；FORCE=1 可跳过确认
. "$(cd "$(dirname "$0")" && pwd)/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash restore-backup.sh"; exit 1; }

echo '=============================================='
echo ' Vaultwarden 从备份恢复（Linux）'
echo " 程序: $InstallPath | 数据: $DataPath"
echo '=============================================='
BACKUP="${1:-}"
if [ -z "$BACKUP" ]; then
  mapfile -t cands < <(find "$BackupPath" -maxdepth 1 -mindepth 1 -type d \
    \( -name 'reinstall-*' -o -name 'update-*' -o -name 'uninstall-*' -o -name 'before-restore-*' \) \
    -printf '%f\n' 2>/dev/null | sort -r | head -n 10)
  [ "${#cands[@]}" -gt 0 ] || { echo "未找到备份目录：$BackupPath"; exit 1; }
  echo '可用备份（按时间倒序）：'
  for i in "${!cands[@]}"; do echo "  $((i + 1))) ${cands[$i]}"; done
  read -r -p '选择编号或输入备份路径 [1]: ' pick
  pick="${pick:-1}"
  if [[ "$pick" =~ ^[0-9]+$ ]]; then
    n=$((pick - 1))
    if [ "$n" -lt 0 ] || [ "$n" -ge "${#cands[@]}" ]; then echo '编号超出范围'; exit 1; fi
    BACKUP="$BackupPath/${cands[$n]}"
  fi
fi
if [ ! -d "$BACKUP" ] && [ -d "$BackupPath/$BACKUP" ]; then BACKUP="$BackupPath/$BACKUP"; fi
[ -d "$BACKUP" ] || { echo "备份目录不存在：$BACKUP"; exit 1; }

if [ "${FORCE:-0}" != "1" ]; then
  echo "即将用备份覆盖当前数据目录：$DataPath"
  echo "备份来源：$BACKUP"
  read -r -p '确认恢复请输入 Y（其他任意输入取消）: ' ans
  [ "$ans" = 'Y' ] || [ "$ans" = 'y' ] || { echo '已取消恢复。'; exit 0; }
fi

SAFETY=''
vw_stop_service
if [ -d "$DataPath" ]; then
  SAFETY="$(vw_backup_data before-restore)"
  echo "   恢复前已自动备份当前数据：$SAFETY"
fi
mkdir -p "$DataPath"
cp -a "$BACKUP/." "$DataPath/" || { echo "数据恢复失败，恢复前备份仍在：$SAFETY" >&2; exit 1; }
ENV_FILE="$(vw_write_env)"
if [ -x "$InstallPath/vaultwarden" ]; then
  vw_start_service
  vw_health || { echo "健康检查未通过：journalctl -u $ServiceName -n 50"; exit 1; }
else
  echo "! 未找到程序 $InstallPath/vaultwarden，请先运行 reinstall.sh 恢复程序"
fi
echo '==> 恢复完成：'"$BACKUP"
[ -z "$SAFETY" ] || echo "   恢复前数据备份：$SAFETY"

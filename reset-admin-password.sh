#!/usr/bin/env bash
# Vaultwarden 重置管理页 ADMIN_TOKEN（Linux）
# 用法：sudo bash reset-admin-password.sh
. "$(cd "$(dirname "$0")" && pwd)/vw-common.sh"
vw_load_config
[ "$EUID" -eq 0 ] || { echo "请用 root 运行：sudo bash reset-admin-password.sh"; exit 1; }

EXE="$InstallPath/vaultwarden"
ENV_FILE="$DataPath/.env"
[ -x "$EXE" ] || { echo "未找到程序：$EXE，请先安装"; exit 1; }
[ -f "$ENV_FILE" ] || { echo "未找到配置：$ENV_FILE"; exit 1; }

echo '==> [1/3] 停止服务'
vw_stop_service
echo '==> [2/3] 请按提示输入两遍新密码（生成 Argon2id）'
LINE="$("$EXE" hash 2>/dev/null | grep -m1 '^ADMIN_TOKEN=' || true)"
HASH="$(printf '%s' "$LINE" | sed -E "s/^ADMIN_TOKEN='([^']+)'.*/\1/")"
case "$HASH" in
  \$argon2id\$*) ;;
  *) echo '未获取到有效 Argon2id 哈希，ADMIN_TOKEN 未改动'; exit 1 ;;
esac
grep -vE '^[[:space:]]*#?[[:space:]]*ADMIN_TOKEN=' "$ENV_FILE" > "$ENV_FILE.tmp" || true
printf "ADMIN_TOKEN='%s'\n" "$HASH" >> "$ENV_FILE.tmp"
mv "$ENV_FILE.tmp" "$ENV_FILE"
chmod 0600 "$ENV_FILE"
echo '   已写入 ADMIN_TOKEN'

echo '==> [3/3] 启动服务'
vw_start_service
vw_health || echo '!! 健康检查未通过，请检查服务状态'
echo '==> 完成！请用新密码访问 /admin 管理页'

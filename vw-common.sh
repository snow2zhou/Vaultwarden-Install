#!/usr/bin/env bash
# Vaultwarden 部署脚本公共函数（由各脚本 source）
set -euo pipefail

VW_CFG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deploy.config"
[ -f "$VW_CFG" ] || VW_CFG="${VW_CFG}.example"

vw_load_config() {
  while IFS='=' read -r key value; do
    key="$(echo "$key" | tr -d '[:space:]')"
    case "$key" in
      ''|'#'*) continue ;;
    esac
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    export "$key=$value"
  done < "$VW_CFG"
  local override
  override="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/install-linux.config"
  if [ -f "$override" ]; then
    while IFS='=' read -r key value; do
      key="$(echo "$key" | tr -d '[:space:]')"
      case "$key" in
        ''|'#'*) continue ;;
      esac
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      [ -n "$value" ] && export "$key=$value"
    done < "$override"
  fi
  InstallPath="${LinuxInstallPath:-/opt/vaultwarden}"
  DataPath="${LinuxDataPath:-/var/lib/vaultwarden}"
  BackupPath="${LinuxBackupPath:-/opt/vaultwarden-backup}"
  : "${ServiceName:=vaultwarden}"
  : "${RunUser:=vaultwarden}"
  : "${Address:=127.0.0.1}"
  : "${Port:=8000}"
  : "${Domain:=http://localhost:$Port}"
}

vw_stop_service() {
  if systemctl is-active --quiet "$ServiceName" 2>/dev/null; then
    systemctl stop "$ServiceName"
  fi
}

vw_start_service() {
  systemctl daemon-reload
  systemctl enable --now "$ServiceName"
}

vw_backup_data() {
  local tag="$1" stamp dest
  stamp="$(date +%Y%m%d-%H%M%S)"
  dest="$BackupPath/$tag-$stamp"
  mkdir -p "$dest"
  if [ -d "$DataPath" ]; then
    cp -a "$DataPath/." "$dest/" || { echo "数据备份失败，已中止：$dest" >&2; return 1; }
  fi
  find "$BackupPath" -maxdepth 1 -type d -name "$tag-*" | sort -r | tail -n +4 | xargs -r rm -rf
  echo "$dest"
}

vw_write_env() {
  local envfile="$DataPath/.env"
  if [ ! -f "$envfile" ]; then
    local tpl
    tpl="$(dirname "$VW_CFG")/.env.template"
    [ -f "$tpl" ] && cp "$tpl" "$envfile" || : > "$envfile"
  fi
  for pair in "DATA_FOLDER=$DataPath" "WEB_VAULT_FOLDER=$InstallPath/web-vault" \
              "ROCKET_ADDRESS=$Address" "ROCKET_PORT=$Port" "DOMAIN=$Domain"; do
    key="${pair%%=*}"
    if grep -qE "^[[:space:]]*#?[[:space:]]*${key}=" "$envfile"; then
      sed -i -E "s|^[[:space:]]*#?[[:space:]]*${key}=.*|${pair}|" "$envfile"
    else
      echo "$pair" >> "$envfile"
    fi
  done
  chmod 0600 "$envfile"
  echo "$envfile"
}

vw_health() {
  for _ in $(seq 1 30); do
    sleep 2
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:$Port/api/config" 2>/dev/null || true)"
    case "$code" in
      1??|2??|3??|4??) return 0 ;;
    esac
  done
  return 1
}

vw_copy_bundle() {
  local src="$1"
  mkdir -p "$InstallPath"
  install -m 0755 "$src/vaultwarden" "$InstallPath/vaultwarden"
  rm -rf "$InstallPath/web-vault"
  cp -a "$src/web-vault" "$InstallPath/web-vault"
}

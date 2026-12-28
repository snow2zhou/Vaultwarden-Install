#!/usr/bin/env bash
# Vaultwarden 部署脚本公共函数（由各脚本 source）
set -euo pipefail

VW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VW_CFG="$VW_DIR/deploy.config"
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

vw_prompt_db_retry() {
  if [ ! -t 0 ] || [ "${VW_NO_WAIT:-0}" = "1" ]; then
    return 1
  fi
  local answer
  read -r -p '安装完成后按回车重试，输入 q 退出: ' answer || return 1
  [ "$answer" = "q" ] || [ "$answer" = "Q" ] && return 1
  return 0
}

vw_has_pg_build_client() {
  if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libpq 2>/dev/null; then
    return 0
  fi
  command -v pg_config >/dev/null 2>&1
}

vw_has_pg_runtime_client() {
  if command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -qE 'libpq\.so'; then
    return 0
  fi
  ls /usr/lib*/libpq.so* /usr/local/lib*/libpq.so* /lib*/libpq.so* 2>/dev/null | grep -q .
}

vw_has_mysql_build_client() {
  if command -v pkg-config >/dev/null 2>&1; then
    if pkg-config --exists mysqlclient 2>/dev/null || pkg-config --exists libmariadb 2>/dev/null || pkg-config --exists mariadb 2>/dev/null; then
      return 0
    fi
  fi
  command -v mysql_config >/dev/null 2>&1
}

vw_has_mysql_runtime_client() {
  if command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -qE 'libmariadb\.so|libmysqlclient\.so'; then
    return 0
  fi
  ls /usr/lib*/libmariadb.so* /usr/lib*/libmysqlclient.so* /usr/local/lib*/libmariadb.so* /usr/local/lib*/libmysqlclient.so* /lib*/libmariadb.so* /lib*/libmysqlclient.so* 2>/dev/null | grep -q .
}

vw_print_mysql_build_hint() {
  echo '缺少 MySQL/MariaDB 客户端开发库，构建机需要安装：'
  echo '  Debian/Ubuntu: sudo apt update && sudo apt install -y pkg-config libmariadb-dev'
  echo '                 如果系统使用 MySQL，可用：sudo apt install -y pkg-config default-libmysqlclient-dev'
  echo '  RHEL/Rocky/Alma: sudo dnf install -y pkgconf-pkg-config mariadb-connector-c-devel'
  echo '  Alpine:          sudo apk add pkgconf mariadb-dev'
}

vw_print_pg_build_hint() {
  echo '缺少 PostgreSQL 客户端开发库，构建机需要安装：'
  echo '  Debian/Ubuntu: sudo apt update && sudo apt install -y pkg-config libpq-dev'
  echo '  RHEL/Rocky/Alma: sudo dnf install -y pkgconf-pkg-config libpq-devel'
  echo '  Alpine:          sudo apk add pkgconf libpq-dev'
}

vw_print_mysql_runtime_hint() {
  echo '目标机缺少 MySQL/MariaDB 客户端运行库（libmariadb.so / libmysqlclient.so）。请先安装：'
  echo '  Debian/Ubuntu: sudo apt update && sudo apt install -y libmariadb3'
  echo '                 如果使用 MySQL，可用：sudo apt install -y libmysqlclient21'
  echo '  RHEL/Rocky/Alma: sudo dnf install -y mariadb-connector-c'
  echo '  Alpine:          sudo apk add mariadb-connector-c'
}

vw_print_pg_runtime_hint() {
  echo '目标机缺少 PostgreSQL 客户端运行库（libpq.so）。请先安装：'
  echo '  Debian/Ubuntu: sudo apt update && sudo apt install -y libpq5'
  echo '  RHEL/Rocky/Alma: sudo dnf install -y libpq'
  echo '  Alpine:          sudo apk add libpq'
}

vw_require_build_database_clients() {
  local features="$1" need_pg=0 need_mysql=0 ok=1 fid
  while IFS= read -r fid; do
    fid="$(printf '%s' "$fid" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
    case "$fid" in
      postgresql|postgres) need_pg=1 ;;
      mysql|mariadb) need_mysql=1 ;;
    esac
  done < <(printf '%s\n' "$features" | tr ',' '\n')
  while :; do
    ok=1
    if [ "$need_pg" -eq 1 ] && ! vw_has_pg_build_client; then
      vw_print_pg_build_hint
      ok=0
    fi
    if [ "$need_mysql" -eq 1 ] && ! vw_has_mysql_build_client; then
      vw_print_mysql_build_hint
      ok=0
    fi
    if [ "$ok" -eq 1 ]; then
      return 0
    fi
    echo ''
    vw_prompt_db_retry || return 1
    echo '==> 重新检测数据库客户端开发库 ...'
  done
}

vw_require_runtime_database_client() {
  local db_type="${1:-sqlite}" ok=1
  db_type="$(printf '%s' "$db_type" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  case "$db_type" in
    ''|sqlite|sqlite_system) return 0 ;;
    postgres) db_type='postgresql' ;;
    mariadb) db_type='mysql' ;;
  esac
  if [ "$db_type" != 'postgresql' ] && [ "$db_type" != 'mysql' ]; then
    echo "未知数据库类型：$db_type（可选 sqlite / postgresql / mysql）"
    return 1
  fi
  while :; do
    ok=1
    if [ "$db_type" = 'postgresql' ] && ! vw_has_pg_runtime_client; then
      vw_print_pg_runtime_hint
      ok=0
    elif [ "$db_type" = 'mysql' ] && ! vw_has_mysql_runtime_client; then
      vw_print_mysql_runtime_hint
      ok=0
    fi
    if [ "$ok" -eq 1 ]; then
      return 0
    fi
    echo ''
    vw_prompt_db_retry || return 1
    echo '==> 重新检测数据库客户端运行库 ...'
  done
}

vw_copy_bundle() {
  local src="$1" f src_abs dst_abs
  mkdir -p "$InstallPath"
  install -m 0755 "$src/vaultwarden" "$InstallPath/vaultwarden"
  rm -rf "$InstallPath/web-vault"
  cp -a "$src/web-vault" "$InstallPath/web-vault"
  mkdir -p "$InstallPath/updates"

  for f in vw-common.sh update.sh uninstall.sh reinstall.sh restore-backup.sh reset-admin-password.sh; do
    [ -f "$src/$f" ] || continue
    src_abs="$(readlink -f "$src/$f" 2>/dev/null || echo "$src/$f")"
    dst_abs="$(readlink -f "$InstallPath/$f" 2>/dev/null || echo "$InstallPath/$f")"
    [ "$src_abs" = "$dst_abs" ] && continue
    install -m 0755 "$src/$f" "$InstallPath/$f"
  done
}

vw_resolve_update_source() {
  local install="$1" script_dir="$2" explicit="${3:-}" updates candidate
  updates="$install/updates"
  if [ -n "$explicit" ] && [ -f "$explicit/vaultwarden" ] && [ -d "$explicit/web-vault" ]; then
    (cd "$explicit" && pwd)
    return 0
  fi
  if [ -f "$updates/vaultwarden" ] && [ -d "$updates/web-vault" ]; then
    (cd "$updates" && pwd)
    return 0
  fi
  if [ -d "$updates" ]; then
    for candidate in "$updates"/*; do
      [ -d "$candidate" ] || continue
      case "$(basename "$candidate")" in applied-*) continue ;; esac
      if [ -f "$candidate/vaultwarden" ] && [ -d "$candidate/web-vault" ]; then
        (cd "$candidate" && pwd)
        return 0
      fi
    done
  fi
  if [ -n "$script_dir" ] && [ "$(readlink -f "$script_dir" 2>/dev/null || echo "$script_dir")" != "$(readlink -f "$install" 2>/dev/null || echo "$install")" ] \
      && [ -f "$script_dir/vaultwarden" ] && [ -d "$script_dir/web-vault" ]; then
    (cd "$script_dir" && pwd)
    return 0
  fi
  return 1
}

vw_complete_update_source() {
  local install="$1" src="$2" updates src_abs updates_abs stamp applied
  updates="$install/updates"
  src_abs="$(readlink -f "$src" 2>/dev/null || echo "$src")"
  updates_abs="$(readlink -f "$updates" 2>/dev/null || echo "$updates")"
  stamp="$(date +%Y%m%d-%H%M%S)"
  if [ "$src_abs" = "$updates_abs" ]; then
    applied="$updates/applied-updates-$stamp"
    mkdir -p "$applied"
    shopt -s nullglob dotglob
    for item in "$updates"/*; do
      [ "$item" = "$applied" ] && continue
      mv "$item" "$applied/" || { echo "   ! 归档已应用的更新包失败：$item" >&2; shopt -u nullglob dotglob; return 1; }
    done
    shopt -u nullglob dotglob
    echo "   已归档已应用的更新包：$applied"
  else
    case "$src_abs" in
      "$updates_abs"/*)
        applied="$updates/applied-$(basename "$src_abs")-$stamp"
        mv "$src_abs" "$applied" && echo "   已归档已应用的更新包：$applied"
        ;;
    esac
  fi
}


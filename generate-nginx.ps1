# 生成 Vaultwarden Nginx 反向代理配置（由 package.bat 调用）
param(
  [Parameter(Mandatory = $true)][string]$OutDir,
  [string]$Config = ''
)
$ErrorActionPreference = 'Stop'
if (-not $Config) { $Config = Join-Path $PSScriptRoot 'deploy.config' }
if (-not (Test-Path $Config)) { $Config = Join-Path $PSScriptRoot 'deploy.config.example' }

$cfg = @{}
foreach ($line in (Get-Content $Config -Encoding UTF8)) {
  if ($line -match '^\s*#') { continue }
  if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') { $cfg[$Matches[1]] = $Matches[2] }
}
function Vw([string]$key, [string]$default) {
  if ($cfg.ContainsKey($key) -and $cfg[$key]) { return [string]$cfg[$key] }
  return $default
}

$domain = Vw 'NginxDomain' ''
if (-not $domain) {
  $domain = (Vw 'Domain' 'vw.example.com') -replace '^https?://', '' -replace '/.*$', ''
}
if (-not $domain) { $domain = '_' }
$port    = Vw 'Port' '8000'
$svc     = Vw 'ServiceName' 'Vaultwarden'
$cert    = Vw 'SslCert' '/etc/nginx/ssl/vaultwarden/fullchain.pem'
$key     = Vw 'SslKey' '/etc/nginx/ssl/vaultwarden/privkey.pem'
$maxBody = Vw 'MaxBodySize' '100m'

$conf = @"
# Vaultwarden Nginx 反向代理（由 package.bat 生成）
# 注意：证书路径为占位示例，请按实际环境修改，然后执行：
#   sudo nginx -t && sudo systemctl reload nginx
# 若使用 Let's Encrypt，推荐：sudo certbot --nginx -d $domain
# Vaultwarden 依赖 HTTPS（Web Crypto API），请勿长期以纯 HTTP 对外提供服务。

map `$http_upgrade `$connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 80;
    server_name $domain;

    # certbot webroot 校验目录（certbot --nginx 可忽略）
    location /.well-known/acme-challenge/ {
        root /var/www/html;
    }
    location / {
        return 301 https://`$host`$request_uri;
    }
}

server {
    listen 443 ssl http2;
    server_name $domain;

    # ---- 按实际情况修改以下两行 ----
    ssl_certificate     $cert;
    ssl_certificate_key $key;
    ssl_protocols TLSv1.2 TLSv1.3;

    client_max_body_size $maxBody;   # 附件 / Send 上传大小上限

    # WebSocket 通知（Vaultwarden /notifications/hub）
    location /notifications/hub {
        proxy_pass http://127.0.0.1:$port;
        proxy_http_version 1.1;
        proxy_set_header Upgrade `$http_upgrade;
        proxy_set_header Connection `$connection_upgrade;
        proxy_set_header Host `$host;
        proxy_set_header X-Real-IP `$remote_addr;
        proxy_read_timeout 3600s;
    }

    location / {
        proxy_pass http://127.0.0.1:$port;
        proxy_http_version 1.1;
        proxy_set_header Host `$host;
        proxy_set_header X-Real-IP `$remote_addr;
        proxy_set_header X-Forwarded-For `$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto `$scheme;
        proxy_read_timeout 300s;
    }
}
"@
$conf = $conf -replace "`r`n", "`n"
$outFile = Join-Path $OutDir "$svc.conf"
[System.IO.File]::WriteAllText($outFile, $conf, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "已生成 Nginx 配置：$outFile（域名 $domain，反代 127.0.0.1:$port）"

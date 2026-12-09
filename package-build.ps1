# Vaultwarden 离线部署包构建器（由 package.bat 调用）
param(
  [string]$Config = '', [switch]$Manual,
  [string]$Version = '', [string]$DbFeatures = '', [string]$WebVaultVersion = '',
  [string]$InstallPath = '', [string]$DataPath = '', [string]$BackupPath = '',
  [string]$ServiceName = '', [string]$ServiceDisplayName = '',
  [string]$Address = '', [string]$Port = '', [string]$Domain = '',
  [string]$LinuxInstallPath = '', [string]$LinuxDataPath = '', [string]$LinuxBackupPath = '', [string]$RunUser = '',
  [string]$NginxDomain = '', [string]$SslCert = '', [string]$SslKey = '', [string]$MaxBodySize = '',
  [string]$WebVaultLocalDir = '', [string]$CargoVendorDir = '', [string]$CargoUseLocalCache = '',
  [string]$VaultwardenSourceDir = '', [string]$UseFetchedVersions = '', [string]$Bundle = '',
  [string]$DbType = '', [string]$DbHost = '', [string]$DbName = '', [string]$DbUser = '',
  [string]$DbPassword = '', [string]$DbSqlitePath = '', [string]$DbPort = '',
  [string]$CargoProfile = '', [string]$LinuxBinaryPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'vw-common.ps1')

function Read-KvFile([string]$path) {
  $map = @{}
  foreach ($line in (Get-Content $path -Encoding UTF8)) {
    if ($line -match '^\s*#') { continue }
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') { $map[$Matches[1]] = $Matches[2] }
  }
  return $map
}
function Pick([hashtable]$cfg, [string]$key, [string]$cli, [string]$default) {
  if ($cli) { return $cli }
  if ($cfg.ContainsKey($key) -and $cfg[$key]) { return [string]$cfg[$key] }
  return $default
}
function Ask([string]$label, [string]$default) {
  $v = Read-Host "$label [$default]"
  if (-not $v) { $v = $default }
  return $v
}

$cfg = @{}
if ($Config) {
  if (-not (Test-Path $Config)) { throw "配置文件不存在：$Config" }
  $cfg = Read-KvFile $Config
}

$Version          = Pick $cfg 'Version' $Version '1.0.0'
$DbFeatures       = Pick $cfg 'DbFeatures' $DbFeatures 'sqlite,vendored_openssl'
$WebVaultVersion  = Pick $cfg 'WebVaultVersion' $WebVaultVersion 'v2026.10.1'
$WebVaultLocalDir = Pick $cfg 'WebVaultLocalDir' $WebVaultLocalDir ''
$CargoVendorDir   = Pick $cfg 'CargoVendorDir' $CargoVendorDir ''
$CargoUseLocalCache = Pick $cfg 'CargoUseLocalCache' $CargoUseLocalCache ''
$VaultwardenSourceDir = Pick $cfg 'VaultwardenSourceDir' $VaultwardenSourceDir ''
$UseFetchedVersions = Pick $cfg 'UseFetchedVersions' $UseFetchedVersions ''
$DbType = Pick $cfg 'DbType' $DbType ''
$DbHost = Pick $cfg 'DbHost' $DbHost 'localhost'
$DbName = Pick $cfg 'DbName' $DbName 'vaultwarden'
$DbUser = Pick $cfg 'DbUser' $DbUser 'vaultwarden'
$DbPassword = Pick $cfg 'DbPassword' $DbPassword ''
$DbSqlitePath = Pick $cfg 'DbSqlitePath' $DbSqlitePath ''
$DbPort = Pick $cfg 'DbPort' $DbPort ''
$CargoProfile = Pick $cfg 'CargoProfile' $CargoProfile 'release-low'
$LinuxBinaryPath = Pick $cfg 'LinuxBinaryPath' $LinuxBinaryPath ''
$InstallPath      = Pick $cfg 'InstallPath' $InstallPath 'C:\Program Files\Vaultwarden'
$DataPath         = Pick $cfg 'DataPath' $DataPath 'C:\ProgramData\Vaultwarden'
$BackupPath       = Pick $cfg 'BackupPath' $BackupPath "$DataPath-backup"
$ServiceName      = Pick $cfg 'ServiceName' $ServiceName 'Vaultwarden'
$ServiceDisplayName = Pick $cfg 'ServiceDisplayName' $ServiceDisplayName $ServiceName
$Address          = Pick $cfg 'Address' $Address '127.0.0.1'
$Port             = Pick $cfg 'Port' $Port '8000'
$Domain           = Pick $cfg 'Domain' $Domain "http://localhost:$Port"
$LinuxInstallPath = Pick $cfg 'LinuxInstallPath' $LinuxInstallPath '/opt/vaultwarden'
$LinuxDataPath    = Pick $cfg 'LinuxDataPath' $LinuxDataPath '/var/lib/vaultwarden'
$LinuxBackupPath  = Pick $cfg 'LinuxBackupPath' $LinuxBackupPath '/opt/vaultwarden-backup'
$RunUser          = Pick $cfg 'RunUser' $RunUser 'vaultwarden'
$NginxDomain      = Pick $cfg 'NginxDomain' $NginxDomain ''
$SslCert          = Pick $cfg 'SslCert' $SslCert '/etc/nginx/ssl/vaultwarden/fullchain.pem'
$SslKey           = Pick $cfg 'SslKey' $SslKey '/etc/nginx/ssl/vaultwarden/privkey.pem'
$MaxBodySize      = Pick $cfg 'MaxBodySize' $MaxBodySize '100m'

if ($Manual) {
  $Version = Ask '版本号' $Version
  $DbFeatures = Ask '数据库 feature（sqlite/mysql/postgresql，逗号分隔）' $DbFeatures
  $WebVaultVersion = Ask 'web-vault 版本' $WebVaultVersion
  $InstallPath = Ask 'Windows 程序目录' $InstallPath
  $DataPath = Ask 'Windows 数据目录' $DataPath
  $BackupPath = Ask 'Windows 备份目录' $BackupPath
  $ServiceName = Ask 'Windows 服务名' $ServiceName
  $ServiceDisplayName = Ask '服务显示名' $ServiceDisplayName
  $Address = Ask '监听地址' $Address
  $Port = Ask '监听端口' $Port
  $Domain = Ask '对外访问地址' $Domain
  $LinuxInstallPath = Ask 'Linux 程序目录' $LinuxInstallPath
  $LinuxDataPath = Ask 'Linux 数据目录' $LinuxDataPath
  $LinuxBackupPath = Ask 'Linux 备份目录' $LinuxBackupPath
  $RunUser = Ask 'Linux 运行用户' $RunUser
  $NginxDomain = Ask 'Nginx 域名' $NginxDomain
  $SslCert = Ask 'SSL 证书路径（占位即可）' $SslCert
  $SslKey = Ask 'SSL 私钥路径（占位即可）' $SslKey
}
if (-not $NginxDomain) { $NginxDomain = ($Domain -replace '^https?://', '' -replace '/.*$', '') }
if (-not $ServiceDisplayName) { $ServiceDisplayName = $ServiceName }

$versionsFile = Join-Path $PSScriptRoot 'offline-cache\versions.json'
if ($UseFetchedVersions -match '^(1|true|yes)$' -and (Test-Path $versionsFile)) {
  $meta = Get-Content $versionsFile -Raw -Encoding UTF8 | ConvertFrom-Json
  if ($meta.vaultwarden) { $Version = [string]$meta.vaultwarden }
  if ($meta.webvault) { $WebVaultVersion = [string]$meta.webvault }
  if (-not $VaultwardenSourceDir -and $meta.sourceDir) { $VaultwardenSourceDir = [string]$meta.sourceDir }
  if (-not $WebVaultLocalDir -and $meta.webVaultDir) { $WebVaultLocalDir = [string]$meta.webVaultDir }
  Write-Host "==> 使用已拉取的版本：Vaultwarden $Version / web-vault $WebVaultVersion"
}
$Version = $Version.TrimStart('v')

$dbTokens = @($DbFeatures -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($dbTokens -match '(?i)^(mssql|sqlserver)$') {
  throw 'Vaultwarden 基于 Diesel，不支持 MSSQL/SQL Server 后端；可用：sqlite、mysql、postgresql'
}
$validDb = @('sqlite', 'sqlite_system', 'mysql', 'postgresql')
$enabledDb = @($dbTokens | Where-Object { $validDb -contains $_ })
if ($enabledDb.Count -eq 0) {
  throw "DbFeatures 至少需要一个数据库后端（sqlite / mysql / postgresql），当前：$DbFeatures"
}
$knownFeatures = @('sqlite', 'sqlite_system', 'mysql', 'postgresql', 'vendored_openssl',
                   'enable_mimalloc', 's3', 'pg_bundled', 'mysql_bundled')
$unknown = @($dbTokens | Where-Object { $knownFeatures -notcontains $_ })
if ($unknown.Count -gt 0) {
  throw "未知 feature：$($unknown -join ', ')（注意 postgresql 不要写成 pgsql）"
}
Write-Host "==> 已启用数据库后端：$($enabledDb -join ', ')"
if ($dbTokens -contains 'postgresql' -and $dbTokens -notcontains 'pg_bundled') {
  Write-Host '   提示：Windows 若未预装 libpq，可在 DbFeatures 加 pg_bundled（自动编译 libpq）'
}
if ($dbTokens -contains 'mysql' -and $dbTokens -notcontains 'mysql_bundled') {
  Write-Host '   提示：Windows 若未预装 libmysqlclient，可加 mysql_bundled（自动编译客户端库）'
}
$useBundled = ($dbTokens -contains 'pg_bundled') -or ($dbTokens -contains 'mysql_bundled')

Write-Host '=============================================='
Write-Host " Vaultwarden 离线部署包构建：$Version"
Write-Host " 配置来源: $(if ($Config) { $Config } elseif ($Manual) { '手动输入' } else { '命令行参数' })"
Write-Host '=============================================='

$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$BuildRoot = $Root
if ($VaultwardenSourceDir) {
  if (-not (Test-Path (Join-Path $VaultwardenSourceDir 'Cargo.toml'))) {
    throw "Vaultwarden 源码目录无效（找不到 Cargo.toml）：$VaultwardenSourceDir"
  }
  $BuildRoot = (Resolve-Path $VaultwardenSourceDir).Path
  Write-Host "==> 使用外部源码构建：$BuildRoot"
}

Write-Host "==> [1/5] 编译 vaultwarden（profile: $CargoProfile）..."
if (-not $Bundle) {
  $missing = @()
  if ($dbTokens -contains 'vendored_openssl' -and -not (Get-Command perl -ErrorAction SilentlyContinue)) {
    $missing += 'Perl（https://strawberryperl.com/，vendored_openssl 从源码编译 OpenSSL 必需）'
  }
  if (($dbTokens -contains 'pg_bundled' -or $dbTokens -contains 'mysql_bundled') -and -not (Get-Command cmake -ErrorAction SilentlyContinue)) {
    $missing += 'CMake（https://cmake.org/download/，bundled 数据库客户端库必需）'
  }
  if ($missing.Count -gt 0) {
    throw "缺少构建工具，请安装后重新打开终端（刷新 PATH）再运行：`n  $($missing -join "`n  ")"
  }
}
Push-Location $BuildRoot
try {
  $env:VW_VERSION = $Version
  if (-not $Bundle) {
    $vendorCfg = Join-Path $PSScriptRoot 'offline-cache\cargo-config.toml'
    if (-not $CargoVendorDir) { $CargoVendorDir = Join-Path $PSScriptRoot 'offline-cache\cargo-vendor' }
    if ($CargoUseLocalCache -match '^(1|true|yes)$') {
      Write-Host '   使用本机 cargo 缓存（--offline，跳过 vendor）'
      cargo build --offline --profile $CargoProfile --features $DbFeatures
    } elseif (Test-Path $vendorCfg) {
      Write-Host "   使用本地 cargo vendor：$CargoVendorDir（--offline）"
      cargo build --offline --config "$vendorCfg" --profile $CargoProfile --features $DbFeatures
    } elseif ($useBundled) {
      Write-Host '   使用 bundled 依赖，跳过 --locked 以便更新 Cargo.lock'
      cargo build --profile $CargoProfile --features $DbFeatures
    } else {
      cargo build --profile $CargoProfile --features $DbFeatures --locked
    }
    if ($LASTEXITCODE -ne 0) { throw "cargo build 失败（退出码 $LASTEXITCODE）" }
  }
} finally { Pop-Location }
if ($Bundle) {
  if (-not (Test-Path $Bundle)) { throw "发布包不存在：$Bundle" }
  $tmpBundle = Join-Path $env:TEMP "vw-bundle-$([guid]::NewGuid())"
  Expand-Archive -Path $Bundle -DestinationPath $tmpBundle -Force
  $exe = (Get-ChildItem $tmpBundle -Recurse -Filter 'vaultwarden.exe' | Select-Object -First 1).FullName
} else {
  $exe = Join-Path $BuildRoot "target\$CargoProfile\vaultwarden.exe"
}
if (-not $exe -or -not (Test-Path $exe)) { throw '编译产物 vaultwarden.exe 未找到' }

$tmp = Join-Path $env:TEMP "vw-pack-$([guid]::NewGuid())"
$web = ''

if ($Bundle) {
  $candidate = Join-Path $tmpBundle 'web-vault'
  if (-not (Test-Path $candidate)) {
    $hit = Get-ChildItem $tmpBundle -Directory | Where-Object { $_.Name -like 'web-vault*' } | Select-Object -First 1
    if ($hit) { $candidate = $hit.FullName }
  }
  if (Test-Path $candidate) {
    $web = $candidate
    Write-Host '==> [2/5] 使用发布包内已有的 web-vault（不下载）'
  }
}

if (-not $web) {
  $local = $WebVaultLocalDir
  if (-not $local) { $local = Join-Path $PSScriptRoot 'offline-cache\web-vault' }
  if ($local -and (Test-Path (Join-Path $local 'index.html'))) {
    $web = (Resolve-Path $local).Path
    Write-Host "==> [2/5] 使用本地 web-vault：$web（不下载）"
  }
}

if (-not $web) {
  Write-Host "==> [2/5] 下载 web-vault $WebVaultVersion ..."
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $tar = Join-Path $tmp 'web.tar.gz'
  $url = "https://github.com/dani-garcia/bw_web_builds/releases/download/$WebVaultVersion/bw_web_${WebVaultVersion}.tar.gz"
  Invoke-WebRequest -Uri $url -OutFile $tar
  tar -xzf $tar -C $tmp
  $web = Join-Path $tmp 'web-vault'
  if (-not (Test-Path $web)) {
    $hit = Get-ChildItem $tmp -Directory | Where-Object { $_.Name -like 'web-vault*' } | Select-Object -First 1
    if ($hit) { $web = $hit.FullName }
  }
  if (-not (Test-Path $web)) { throw 'web-vault 解压失败' }
}

Write-Host '==> [3/5] 组装部署目录 ...'
$outRoot = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $outRoot | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$configBase = 'Deploy'
if ($Config) {
  $configBase = [System.IO.Path]::GetFileNameWithoutExtension($Config)
  $configBase = $configBase -replace '(?i)^package-', ''
  $configBase = $configBase.Trim('-')
}
if (-not $configBase) { $configBase = 'Deploy' }
$configBase = $configBase -replace '[^\w\-]', '-'
$pkgName = "Vaultwarden-$configBase-$Version-$stamp"
$stage = Join-Path $outRoot $pkgName
Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item -Force $exe (Join-Path $stage 'vaultwarden.exe')
if ($LinuxBinaryPath -and (Test-Path $LinuxBinaryPath)) {
  Copy-Item -Force (Resolve-Path $LinuxBinaryPath).Path (Join-Path $stage 'vaultwarden')
  Write-Host '   已把 Linux 二进制 vaultwarden 纳入离线包'
} else {
  Write-Host '   ! 未配置 LinuxBinaryPath，本包只能用于 Windows 安装'
}
Copy-Item -Recurse -Force $web (Join-Path $stage 'web-vault')
Copy-Item -Force (Join-Path $BuildRoot '.env.template') (Join-Path $stage '.env.template')
Copy-Item -Force (Join-Path $PSScriptRoot 'install.config.example') (Join-Path $stage 'install.config.example')
[System.IO.File]::WriteAllLines((Join-Path $stage 'db-features.txt'), [string[]]$enabledDb, (New-Object System.Text.UTF8Encoding($false)))
foreach ($f in @('vw-common.ps1','install.ps1','update.ps1','uninstall.ps1','reinstall.ps1','reset-admin-password.ps1','generate-nginx.ps1')) {
  Copy-Item -Force (Join-Path $PSScriptRoot $f) (Join-Path $stage $f)
}
foreach ($f in @('install.bat','update.bat','uninstall.bat','reinstall.bat','reset-admin-password.bat')) {
  Copy-Item -Force (Join-Path $PSScriptRoot $f) (Join-Path $stage $f)
}
$winswCache = Join-Path $PSScriptRoot 'offline-cache\WinSW-x64.exe'
if (Test-Path $winswCache) {
  Assert-WinSwExe $winswCache
  Copy-Item -Force $winswCache (Join-Path $stage 'WinSW-x64.exe')
  Write-Host '   已把 WinSW 纳入离线包（安装时无需联网）'
} else {
  Write-Host '   ! 离线缓存中没有 WinSW-x64.exe，安装时可能需要联网下载'
}
foreach ($f in @('vw-common.sh','install.sh','update.sh','uninstall.sh','reinstall.sh','reset-admin-password.sh')) {
  Copy-Item -Force (Join-Path $PSScriptRoot $f) (Join-Path $stage $f)
}

Write-Host '==> [4/5] 写入 deploy.config 并生成 Nginx 配置 ...'
$cfgLines = @(
  '# Vaultwarden 离线包部署配置（打包时生成，可按需修改）',
  "InstallPath=$InstallPath", "DataPath=$DataPath", "BackupPath=$BackupPath",
  "ServiceName=$ServiceName", "ServiceDisplayName=$ServiceDisplayName",
  "Address=$Address", "Port=$Port", "Domain=$Domain",
  "LinuxInstallPath=$LinuxInstallPath", "LinuxDataPath=$LinuxDataPath",
  "LinuxBackupPath=$LinuxBackupPath", "RunUser=$RunUser",
  "NginxDomain=$NginxDomain", "SslCert=$SslCert", "SslKey=$SslKey", "MaxBodySize=$MaxBodySize",
  "DbType=$DbType", "DbHost=$DbHost", "DbName=$DbName", "DbUser=$DbUser",
  "DbPassword=$DbPassword", "DbSqlitePath=$DbSqlitePath", "DbPort=$DbPort"
)
$deployCfg = Join-Path $stage 'deploy.config'
[System.IO.File]::WriteAllText($deployCfg, (($cfgLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))

$winCfg = @(
  "# 由 $configBase.config 生成（Windows 安装配置，可直接修改）",
  "InstallPath=$InstallPath", "DataPath=$DataPath", "BackupPath=$BackupPath",
  "ServiceName=$ServiceName", "ServiceDisplayName=$ServiceDisplayName",
  "Address=$Address", "Port=$Port", "Domain=$Domain",
  "DbType=$DbType", "DbSqlitePath=$DbSqlitePath", "DbHost=$DbHost",
  "DbName=$DbName", "DbUser=$DbUser", "DbPassword=$DbPassword", "DbPort=$DbPort"
)
[System.IO.File]::WriteAllText((Join-Path $stage 'install-windows.config'), (($winCfg -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
$linCfg = @(
  "# 由 $configBase.config 生成（Linux 安装配置，可直接修改）",
  "LinuxInstallPath=$LinuxInstallPath", "LinuxDataPath=$LinuxDataPath",
  "LinuxBackupPath=$LinuxBackupPath", "ServiceName=$ServiceName", "RunUser=$RunUser",
  "Address=$Address", "Port=$Port", "Domain=$Domain",
  "DbType=$DbType", "DbSqlitePath=$DbSqlitePath", "DbHost=$DbHost",
  "DbName=$DbName", "DbUser=$DbUser", "DbPassword=$DbPassword", "DbPort=$DbPort"
)
[System.IO.File]::WriteAllText((Join-Path $stage 'install-linux.config'), (($linCfg -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
& (Join-Path $PSScriptRoot 'generate-nginx.ps1') -OutDir $stage -Config $deployCfg

$archive = if ((Pick $cfg 'ArchiveFormat' '') -eq 'zip') { "$stage.zip" } else { "$stage.tar.gz" }
Write-Host "==> [5/5] 打包为离线包（格式: $([System.IO.Path]::GetExtension($archive))）..."
Remove-Item -Force $archive -ErrorAction SilentlyContinue
if ($archive.EndsWith('.zip')) {
  $safeTime = Get-Date '2020-01-01 00:00:00'
  Get-ChildItem -Path $stage -Recurse -Force | ForEach-Object {
    try {
      if ($_.LastWriteTime -lt (Get-Date '1980-01-01') -or $_.LastWriteTime -gt (Get-Date '2107-12-31')) {
        $_.LastWriteTime = $safeTime
      }
    } catch { }
  }
  Compress-Archive -Path $stage -DestinationPath $archive -Force
} else {
  & tar.exe -czf "$archive" -C (Split-Path -Parent $stage) (Split-Path -Leaf $stage)
  if ($LASTEXITCODE -ne 0) { throw "tar.gz 压缩失败（退出码 $LASTEXITCODE）" }
}
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
if ($tmpBundle) { Remove-Item -Recurse -Force $tmpBundle -ErrorAction SilentlyContinue }

Write-Host ''
Write-Host '=============================================='
Write-Host "完成：$archive"
Write-Host "部署目录：$stage"
Write-Host "域名: $NginxDomain | 反代: 127.0.0.1:$Port | 服务: $ServiceName"
Write-Host 'Windows 双击 install.bat；Linux 用 sudo bash install.sh'
Write-Host 'Nginx 配置证书路径为占位值，请按实际环境修改后再启用'
Write-Host '=============================================='

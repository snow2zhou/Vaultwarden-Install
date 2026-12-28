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
  [string]$CargoProfile = '', [string]$LinuxBinaryPath = '',
  [string]$MySqlClientDir = '', [string]$MySqlClientVersion = '', [string]$MySqlClientLibName = '',
  [string]$PostgreSqlDir = '', [string]$UseVcpkg = '', [string]$BundleDbDlls = '',
  [switch]$CheckDbClients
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

function Get-VwProgramDirs {
  $dirs = @()
  foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
    $root = $drive.Root
    if ($root -notmatch '^[A-Za-z]:\\$') { continue }
    foreach ($name in @('Program Files', 'Program Files (x86)')) {
      $path = $root.TrimEnd('\') + '\' + $name
      if (Test-Path -LiteralPath $path) { $dirs += $path }
    }
  }
  return @($dirs | Select-Object -Unique)
}

function Get-VwMySqlVersion([string]$root) {
  $checks = @(
    @{ File = 'include\mysql\mariadb_version.h'; Pattern = 'MARIADB_PACKAGE_VERSION\s+"([^"]+)"' },
    @{ File = 'include\mariadb_version.h'; Pattern = 'MARIADB_PACKAGE_VERSION\s+"([^"]+)"' },
    @{ File = 'include\mysql\mysql_version.h'; Pattern = '(?:LIBMYSQL_VERSION|MYSQL_SERVER_VERSION)\s+"([^"]+)"' },
    @{ File = 'include\mysql_version.h'; Pattern = '(?:LIBMYSQL_VERSION|MYSQL_SERVER_VERSION)\s+"([^"]+)"' }
  )
  foreach ($check in $checks) {
    $path = Join-Path $root $check.File
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $content = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    if ($content -match $check.Pattern) { return $Matches[1] }
  }
  return ''
}

function Test-VwMySqlRoot([string]$dir) {
  if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $false }
  $lib = Join-Path $dir 'lib'
  $include = Join-Path $dir 'include'
  if (-not (Test-Path -LiteralPath $lib) -or -not (Test-Path -LiteralPath $include)) { return $false }
  $hasLib = (Test-Path (Join-Path $lib 'libmariadb.lib')) -or
            (Test-Path (Join-Path $lib 'mysqlclient.lib')) -or
            (Test-Path (Join-Path $lib 'libmysql.lib'))
  $hasHeader = (Test-Path (Join-Path $include 'mysql\mysql.h')) -or
               (Test-Path (Join-Path $include 'mysql.h')) -or
               (Test-Path (Join-Path $include 'mysql\mariadb_version.h')) -or
               (Test-Path (Join-Path $include 'mariadb_version.h'))
  return $hasLib -and $hasHeader
}

function Get-VwMySqlRoots {
  $roots = @()
  foreach ($programDir in Get-VwProgramDirs) {
    foreach ($pattern in @('MariaDB*', 'MySQL*')) {
      $hits = @(Get-ChildItem -LiteralPath $programDir -Filter $pattern -Directory -ErrorAction SilentlyContinue)
      foreach ($hit in $hits) {
        $roots += $hit.FullName
        if ($hit.Name -like 'MySQL*') {
          $subs = @(Get-ChildItem -LiteralPath $hit.FullName -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'MySQL Server*' -or $_.Name -like 'MySQL Connector*' })
          foreach ($sub in $subs) { $roots += $sub.FullName }
        }
      }
    }
  }
  return @($roots | Select-Object -Unique)
}

function Resolve-VwMySqlClient([string]$RootDir, [string]$VersionOverride, [string]$LibNameOverride) {
  $root = $RootDir
  if ($root) {
    if (-not (Test-VwMySqlRoot $root)) {
      throw "MySqlClientDir 无效：$root（应为 64 位 MariaDB/MySQL 安装根目录，包含 include\mysql.h 与 lib\libmariadb.lib / mysqlclient.lib / libmysql.lib）"
    }
  } else {
    foreach ($candidate in Get-VwMySqlRoots) {
      if (Test-VwMySqlRoot $candidate) { $root = $candidate; break }
    }
    if (-not $root) {
      throw "未找到 MariaDB/MySQL 客户端开发库（需要 64 位 include 头文件与 lib\libmariadb.lib / mysqlclient.lib / libmysql.lib）。`n  请安装 MariaDB x64：https://mariadb.org/download/ 或 MySQL x64：https://dev.mysql.com/downloads/installer/（勾选客户端/开发组件）；`n  若安装在非标准目录，请在 package.config 设置 MySqlClientDir（例如 D:\Program Files\MariaDB 13.1）。"
    }
  }
  $lib = Join-Path $root 'lib'
  $include = Join-Path $root 'include'
  $libName = $LibNameOverride
  if (-not $libName) {
    if (Test-Path (Join-Path $lib 'libmariadb.lib')) { $libName = 'libmariadb' }
    elseif (Test-Path (Join-Path $lib 'mysqlclient.lib')) { $libName = 'mysqlclient' }
    elseif (Test-Path (Join-Path $lib 'libmysql.lib')) { $libName = 'libmysql' }
    else { throw "客户端库目录中未找到 libmariadb.lib / mysqlclient.lib / libmysql.lib：$lib" }
  } elseif (-not (Test-Path (Join-Path $lib "$libName.lib"))) {
    throw "指定的 MySqlClientLibName=$libName 在 $lib 中不存在"
  }
  $version = $VersionOverride
  if (-not $version) { $version = Get-VwMySqlVersion $root }
  if (-not $version) {
    throw "无法从 $root 的头文件读取客户端版本；请在 package.config 设置 MySqlClientVersion（例如 3.4.12 或 8.0.32）"
  }
  $env:MYSQLCLIENT_LIB_DIR = $lib
  $env:MYSQLCLIENT_INCLUDE_DIR = $include
  $env:MYSQLCLIENT_VERSION = $version
  $env:MYSQLCLIENT_LIBNAME = $libName
  $script:VwMySqlRoot = $root
  $script:VwMySqlLibDir = $lib
  $script:VwMySqlLibName = $libName
  Write-Host "==> 已使用 MariaDB/MySQL 客户端：$root"
  Write-Host "    MYSQLCLIENT_LIB_DIR=$lib"
  Write-Host "    MYSQLCLIENT_VERSION=$version | MYSQLCLIENT_LIBNAME=$libName"
}

function Test-VwPostgresRoot([string]$dir) {
  if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $false }
  return (Test-Path (Join-Path $dir 'lib\libpq.lib')) -and
         ((Test-Path (Join-Path $dir 'include\libpq-fe.h')) -or (Test-Path (Join-Path $dir 'include\postgres_ext.h')))
}

function Get-VwPostgresRoots {
  $roots = @()
  foreach ($programDir in Get-VwProgramDirs) {
    $pgDir = Join-Path $programDir 'PostgreSQL'
    if (Test-Path -LiteralPath $pgDir) {
      $subs = @(Get-ChildItem -LiteralPath $pgDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
      foreach ($sub in $subs) { $roots += $sub.FullName }
    }
    foreach ($hit in @(Get-ChildItem -LiteralPath $programDir -Filter 'PostgreSQL*' -Directory -ErrorAction SilentlyContinue)) {
      $roots += $hit.FullName
    }
  }
  return @($roots | Select-Object -Unique)
}

function Resolve-VwPostgreSqlClient([string]$RootDir) {
  $root = $RootDir
  if ($root) {
    if (-not (Test-VwPostgresRoot $root)) {
      throw "PostgreSqlDir 无效：$root（应为 64 位 PostgreSQL 安装根目录，包含 lib\libpq.lib 和 include\libpq-fe.h）"
    }
  } else {
    foreach ($candidate in Get-VwPostgresRoots) {
      if (Test-VwPostgresRoot $candidate) { $root = $candidate; break }
    }
    if (-not $root) {
      throw "未找到 PostgreSQL 客户端开发库（需要 64 位 lib\libpq.lib 与 include\libpq-fe.h）。`n  请安装 PostgreSQL x64：https://www.postgresql.org/download/windows/；`n  若安装在非标准目录，请在 package.config 设置 PostgreSqlDir（例如 D:\Program Files\PostgreSQL\18）。"
    }
  }
  $lib = Join-Path $root 'lib'
  $include = Join-Path $root 'include'
  $bin = Join-Path $root 'bin'
  $env:PQ_LIB_DIR = $lib
  $env:PQ_INCLUDE_DIR = $include
  if (Test-Path -LiteralPath $bin) { $env:PATH = "$bin;$env:PATH" }
  $script:VwPostgresRoot = $root
  $script:VwPostgresBinDir = $bin
  Write-Host "==> 已使用 PostgreSQL 客户端：$root"
  Write-Host "    PQ_LIB_DIR=$lib"
}

function Get-VwPeImports([string]$Path) {
  if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
  $data = [System.IO.File]::ReadAllBytes($Path)
  if ($data.Length -lt 0x40) { return @() }
  $pe = [BitConverter]::ToInt32($data, 0x3C)
  if ($pe -lt 0 -or $pe + 24 -gt $data.Length) { return @() }
  if ($data[$pe] -ne 0x50 -or $data[$pe + 1] -ne 0x45) { return @() }
  $sectionCount = [BitConverter]::ToUInt16($data, $pe + 6)
  $optSize = [BitConverter]::ToUInt16($data, $pe + 20)
  $opt = $pe + 24
  $magic = [BitConverter]::ToUInt16($data, $opt)
  if ($magic -eq 0x10B) { $dd = $opt + 96 }
  elseif ($magic -eq 0x20B) { $dd = $opt + 112 }
  else { return @() }
  $importRva = [BitConverter]::ToUInt32($data, $dd + 8)
  if ($importRva -eq 0) { return @() }
  $sections = $opt + $optSize
  function Convert-Rva([uint32]$rva) {
    for ($i = 0; $i -lt $sectionCount; $i++) {
      $s = $sections + ($i * 40)
      if ($s + 40 -gt $data.Length) { break }
      $vSize = [BitConverter]::ToUInt32($data, $s + 8)
      $vAddr = [BitConverter]::ToUInt32($data, $s + 12)
      $rawSize = [BitConverter]::ToUInt32($data, $s + 16)
      $rawPtr = [BitConverter]::ToUInt32($data, $s + 20)
      if ($rva -ge $vAddr -and $rva -lt ($vAddr + [Math]::Max($vSize, $rawSize))) {
        $off = [int]($rawPtr + ($rva - $vAddr))
        if ($off -ge 0 -and $off -lt $data.Length) { return $off }
      }
    }
    return -1
  }
  $desc = Convert-Rva $importRva
  if ($desc -lt 0) { return @() }
  $names = @()
  while ($desc + 20 -le $data.Length) {
    $nameRva = [BitConverter]::ToUInt32($data, $desc + 12)
    if ($nameRva -eq 0) { break }
    $nameOff = Convert-Rva $nameRva
    if ($nameOff -ge 0) {
      $end = $nameOff
      while ($end -lt $data.Length -and $data[$end] -ne 0) { $end++ }
      $len = $end - $nameOff
      if ($len -gt 0 -and $len -lt 260) {
        $name = [System.Text.Encoding]::ASCII.GetString($data, $nameOff, $len)
        if ($names -notcontains $name) { $names += $name }
      }
    }
    $desc += 20
  }
  return $names
}

function Copy-VwRuntimeDllClosure([string[]]$Roots, [string[]]$SearchDirs, [string]$DestDir) {
  $copied = @{}
  $missing = @{}
  $queue = New-Object 'System.Collections.Generic.Queue[string]'
  foreach ($r in $Roots) {
    if ($r -and (Test-Path -LiteralPath $r)) { $queue.Enqueue($r) }
  }
  while ($queue.Count -gt 0) {
    $file = $queue.Dequeue()
    $name = Split-Path -Leaf $file
    $key = $name.ToLowerInvariant()
    if ($copied.ContainsKey($key)) { continue }
    $dst = Join-Path $DestDir $name
    if ([System.IO.Path]::GetFullPath($file) -ne [System.IO.Path]::GetFullPath($dst)) {
      Copy-Item -Force -LiteralPath $file -Destination $dst
    }
    $copied[$key] = $true
    Write-Host "   打包运行库：$name  <- $file"
    foreach ($imp in (Get-VwPeImports $file)) {
      $impKey = $imp.ToLowerInvariant()
      if ($impKey.StartsWith('api-ms-win-') -or $impKey.StartsWith('ext-ms-')) { continue }
      if ($copied.ContainsKey($impKey)) { continue }
      $found = $null
      foreach ($dir in $SearchDirs) {
        if (-not $dir) { continue }
        $cand = Join-Path $dir $imp
        if (Test-Path -LiteralPath $cand) { $found = $cand; break }
      }
      if ($found) { $queue.Enqueue($found) } else { $missing[$impKey] = $true }
    }
  }
  if ($missing.Count -gt 0) {
    $missingText = ($missing.Keys | Sort-Object) -join ', '
    Write-Host "   ! 未随包复制的外部依赖（通常为 Windows 系统库或 VC++ 运行库）：$missingText"
  }
  return @($copied.Keys)
}

function Get-VwDbRuntimeDllRoots {
  $roots = @()
  $search = @()
  if ($script:VwPostgresBinDir -and (Test-Path -LiteralPath $script:VwPostgresBinDir)) {
    $search += $script:VwPostgresBinDir
    $dll = Join-Path $script:VwPostgresBinDir 'libpq.dll'
    if (Test-Path -LiteralPath $dll) { $roots += $dll }
  }
  if ($script:VwPostgresRoot) {
    $search += (Join-Path $script:VwPostgresRoot 'bin')
    $search += (Join-Path $script:VwPostgresRoot 'lib')
  }
  if ($script:VwMySqlLibDir -and $script:VwMySqlLibName) {
    $search += $script:VwMySqlLibDir
    $dll = Join-Path $script:VwMySqlLibDir ($script:VwMySqlLibName + '.dll')
    if (Test-Path -LiteralPath $dll) { $roots += $dll }
  }
  if ($script:VwMySqlRoot) {
    $search += (Join-Path $script:VwMySqlRoot 'lib')
    $search += (Join-Path $script:VwMySqlRoot 'bin')
  }
  return @{ Roots = @($roots | Select-Object -Unique); SearchDirs = @($search | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique) }
}

$cfg = @{}
if ($Config) {
  if (-not (Test-Path $Config)) { throw "配置文件不存在：$Config" }
  $cfg = Read-KvFile $Config
}

$Version          = Pick $cfg 'Version' $Version '1.0.0'
$DbFeatures       = Pick $cfg 'DbFeatures' $DbFeatures 'sqlite'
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
$MySqlClientDir   = Pick $cfg 'MySqlClientDir' $MySqlClientDir ''
if (-not $MySqlClientDir) { $MySqlClientDir = Pick $cfg 'MariaDBDir' '' '' }
$MySqlClientVersion = Pick $cfg 'MySqlClientVersion' $MySqlClientVersion ''
$MySqlClientLibName = Pick $cfg 'MySqlClientLibName' $MySqlClientLibName ''
$PostgreSqlDir    = Pick $cfg 'PostgreSqlDir' $PostgreSqlDir ''
if (-not $PostgreSqlDir) { $PostgreSqlDir = Pick $cfg 'PostgresDir' '' '' }
$UseVcpkg         = Pick $cfg 'UseVcpkg' $UseVcpkg '0'
$BundleDbDlls     = Pick $cfg 'BundleDbDlls' $BundleDbDlls '1'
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
  $UseVcpkg = Ask '是否使用 vcpkg 探测数据库客户端（仅 Windows，0=否，1=是）' $UseVcpkg
  $BundleDbDlls = Ask '是否把数据库客户端 DLL 及依赖打包进离线包（1=是，0=否）' $BundleDbDlls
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
$vcpkgEnabled = ($UseVcpkg.Trim().ToLowerInvariant() -match '^(1|true|yes|on)$') -or ($env:VW_USE_VCPKG -eq '1')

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
$knownFeatures = @('sqlite', 'sqlite_system', 'mysql', 'postgresql',
                   'vendored_openssl', 'enable_mimalloc', 's3', 'pg_bundled', 'mysql_bundled')
$unknown = @($dbTokens | Where-Object { $knownFeatures -notcontains $_ })
if ($unknown.Count -gt 0) {
  throw "未知 feature：$($unknown -join ', ')（注意 postgresql 不要写成 pgsql）"
}
Write-Host "==> 已启用数据库后端：$($enabledDb -join ', ')"
if ($dbTokens -contains 'postgresql') {
  Write-Host '   将自动探测 PostgreSQL（libpq）；也可在 package.config 设置 PostgreSqlDir。'
}
if ($dbTokens -contains 'mysql') {
  Write-Host '   将自动探测 MariaDB/MySQL 客户端；也可在 package.config 设置 MySqlClientDir。'
}
$useBundled = $false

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

$cargoToml = Get-Content (Join-Path $BuildRoot 'Cargo.toml') -Encoding UTF8
$cargoText = $cargoToml -join "`n"
if ($cargoText -match '(?m)^\s*rust-version\s*=\s*"([^"]+)"\s*$') {
  $requiredRust = $Matches[1]
  $rustcOut = & rustc --version 2>&1 | Out-String
  if ($rustcOut -match 'rustc\s+(\d+\.\d+(?:\.\d+)?)') {
    $installedRust = [version]$Matches[1]
    $required = [version]$requiredRust
    if ($installedRust -lt $required) {
      throw "Rust 版本过低：已安装 $installedRust，本源码要求 >= $required。请升级 Rust 后重试。"
    }
    Write-Host "   Rust 版本检查通过：$installedRust（要求 >= $required）"
  } else {
    throw "无法读取 Rust 版本：$rustcOut"
  }
}

$featureNames = @()
$inFeatures = $false
foreach ($line in $cargoToml) {
  if ($line -match '^\s*\[features\]\s*$') { $inFeatures = $true; continue }
  if ($inFeatures -and $line -match '^\s*\[') { break }
  if ($inFeatures -and $line -match '^\s*([A-Za-z0-9_-]+)\s*=') { $featureNames += $Matches[1] }
}
$cargoDbFeatures = @($dbTokens | Where-Object { $featureNames -contains $_ })
if ($cargoDbFeatures.Count -eq 0) {
  throw "所选 DbFeatures 在当前源码中均不可用。源码支持的 feature：$($featureNames -join ', ')"
}
$unsupported = @($dbTokens | Where-Object { $featureNames -notcontains $_ })
if ($unsupported.Count -gt 0) {
  Write-Warning "当前源码不支持这些 feature，将忽略：$($unsupported -join ', ')"
  Write-Host '   说明：Vaultwarden 1.38+ 已移除 vendored_openssl / pg_bundled / mysql_bundled。'
  Write-Host '   若使用 PostgreSQL/MySQL，请预装 libpq / libmysqlclient。'
}
$cargoFeatures = $cargoDbFeatures -join ','
Write-Host "==> 实际编译 feature：$cargoFeatures"
if (-not $Bundle) {
  $needDbNames = @()
  if ($cargoDbFeatures -contains 'mysql') { $needDbNames += 'MySQL/MariaDB 开发库' }
  if ($cargoDbFeatures -contains 'postgresql') { $needDbNames += 'PostgreSQL 开发库' }
  if ($needDbNames.Count -gt 0) {
    if ($vcpkgEnabled) {
      Write-Host "==> UseVcpkg=1：跳过本地数据库开发库检测（$($needDbNames -join ' / ')），改由 vcpkg 提供"
    } else {
      Write-Host "==> 预检测数据库客户端开发库（$($needDbNames -join ' / ')）..."
      while ($true) {
        try {
          if ($cargoDbFeatures -contains 'mysql') {
            Resolve-VwMySqlClient $MySqlClientDir $MySqlClientVersion $MySqlClientLibName
          }
          if ($cargoDbFeatures -contains 'postgresql') {
            Resolve-VwPostgreSqlClient $PostgreSqlDir
          }
          break
        } catch {
          Write-Host ''
          Write-Host "[预检测] $($_.Exception.Message)"
          if ($CheckDbClients) { throw }
          if (-not (Wait-VwRetryPrompt '安装客户端开发库后按回车重试检测（修改 package.config 请按 q 退出后重新运行 package.bat）')) {
            throw
          }
          Write-Host '==> 重新检测数据库客户端开发库 ...'
        }
      }
    }
  }
}
if ($CheckDbClients) {
  Write-Host '==> 客户端库检查完成（未执行编译）。'
  exit 0
}

Write-Host "==> [1/5] 编译 vaultwarden（profile: $CargoProfile）..."
if (-not $Bundle) {
  $missing = @()
  if ($cargoDbFeatures -contains 'vendored_openssl' -and -not (Get-Command perl -ErrorAction SilentlyContinue)) {
    $missing += 'Perl（https://strawberryperl.com/，vendored_openssl 从源码编译 OpenSSL 必需）'
  }
  if (($cargoDbFeatures -contains 'pg_bundled' -or $cargoDbFeatures -contains 'mysql_bundled') -and -not (Get-Command cmake -ErrorAction SilentlyContinue)) {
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
    $modeMismatch = $false
    foreach ($pkg in @('mysqlclient-sys', 'pq-sys')) {
      $pkgBuildDir = Join-Path $BuildRoot "target\$CargoProfile\build\$pkg"
      if (-not (Test-Path -LiteralPath $pkgBuildDir)) { continue }
      foreach ($outFile in @(Get-ChildItem -LiteralPath $pkgBuildDir -Recurse -Filter 'stdout' -File -ErrorAction SilentlyContinue)) {
        if ($outFile.FullName -notmatch '\\run\\stdout$') { continue }
        $outText = [string](Get-Content -LiteralPath $outFile.FullName -Raw -ErrorAction SilentlyContinue)
        $usedVcpkg = $outText -match 'vcpkg'
        if ($usedVcpkg -ne $vcpkgEnabled) { $modeMismatch = $true }
      }
    }
    if ($vcpkgEnabled) {
      Remove-Item Env:VCPKGRS_DISABLE -ErrorAction SilentlyContinue
      Remove-Item Env:NO_VCPKG -ErrorAction SilentlyContinue
      foreach ($envName in @('PQ_LIB_DIR', 'PQ_INCLUDE_DIR', 'PQ_LIB_DIR_X86_64_PC_WINDOWS_MSVC',
                             'MYSQLCLIENT_LIB_DIR', 'MYSQLCLIENT_INCLUDE_DIR', 'MYSQLCLIENT_VERSION',
                             'MYSQLCLIENT_LIBNAME', 'MYSQLCLIENT_LIB_DIR_X86_64_PC_WINDOWS_MSVC')) {
        Remove-Item "Env:$envName" -ErrorAction SilentlyContinue
      }
      $vcpkgLinkFlags = '-C link-arg=secur32.lib -C link-arg=shlwapi.lib -C link-arg=shell32.lib -C link-arg=crypt32.lib -C link-arg=bcrypt.lib -C link-arg=ws2_32.lib'
      if ($env:RUSTFLAGS -notmatch 'link-arg=secur32\.lib') {
        if ($env:RUSTFLAGS) { $env:RUSTFLAGS = "$($env:RUSTFLAGS) $vcpkgLinkFlags" } else { $env:RUSTFLAGS = $vcpkgLinkFlags }
      }
    } else {
      # vcpkg crate 会抢先使用 PATH/注册表中 vcpkg 的静态库，覆盖 MySqlClientDir / PostgreSqlDir 配置；
      # UseVcpkg 未启用时禁用它，确保使用 Resolve-Vw* 指定的 MariaDB/PostgreSQL 客户端库。
      $env:VCPKGRS_DISABLE = '1'
      $env:NO_VCPKG = '1'
    }
    if ($modeMismatch) {
      Write-Host '==> 检测到旧构建缓存的数据库链接方式与当前 UseVcpkg 配置不一致，清理 mysqlclient-sys / pq-sys 后重新编译 ...'
      $oldEap = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        foreach ($pkg in @('mysqlclient-sys', 'pq-sys')) {
          $pkgBuildDir = Join-Path $BuildRoot "target\$CargoProfile\build\$pkg"
          if (Test-Path -LiteralPath $pkgBuildDir) {
            & cargo clean --profile $CargoProfile -p $pkg 2>&1 | Out-Null
          }
        }
      } finally {
        $ErrorActionPreference = $oldEap
      }
    }
    if (-not $CargoVendorDir) { $CargoVendorDir = Join-Path $PSScriptRoot 'offline-cache\cargo-vendor' }
    if ($CargoUseLocalCache -match '^(1|true|yes)$') {
      Write-Host '   使用本机 cargo 缓存（--offline，跳过 vendor）'
      cargo build --offline --profile $CargoProfile --features $cargoFeatures
    } elseif (Test-Path -LiteralPath $CargoVendorDir) {
      $tmpCfg = Join-Path $env:TEMP "vw-cargo-config-$([guid]::NewGuid()).toml"
      try {
        New-VwCargoConfig $CargoVendorDir (Join-Path $BuildRoot 'Cargo.lock') $tmpCfg
        Write-Host "   使用本地 cargo vendor：$CargoVendorDir（--offline）"
        cargo build --offline --config "$tmpCfg" --profile $CargoProfile --features $cargoFeatures
      } finally {
        Remove-Item -Force $tmpCfg -ErrorAction SilentlyContinue
      }
    } elseif ($useBundled) {
      Write-Host '   使用 bundled 依赖，跳过 --locked 以便更新 Cargo.lock'
      cargo build --profile $CargoProfile --features $cargoFeatures
    } else {
      cargo build --profile $CargoProfile --features $cargoFeatures --locked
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
if ($Bundle) {
  foreach ($dll in @(Get-ChildItem -LiteralPath $tmpBundle -Filter '*.dll' -File -ErrorAction SilentlyContinue)) {
    Copy-Item -Force -LiteralPath $dll.FullName -Destination (Join-Path $stage $dll.Name)
  }
}
if ($BundleDbDlls -match '^(1|true|yes|on)$' -and -not $Bundle) {
  $dllInfo = Get-VwDbRuntimeDllRoots
  if ($dllInfo.Roots.Count -gt 0) {
    Write-Host '==> 打包数据库客户端运行库及其依赖 ...'
    $null = Copy-VwRuntimeDllClosure $dllInfo.Roots $dllInfo.SearchDirs $stage
  } else {
    Write-Host '   ! BundleDbDlls=1，但未找到数据库客户端 DLL（libpq.dll / libmariadb.dll），目标机仍需安装对应客户端。'
  }
}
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
foreach ($f in @('vw-common.ps1','install.ps1','update.ps1','uninstall.ps1','reinstall.ps1','restore-backup.ps1','reset-admin-password.ps1','generate-nginx.ps1')) {
  Copy-Item -Force (Join-Path $PSScriptRoot $f) (Join-Path $stage $f)
}
foreach ($f in @('install.bat','update.bat','uninstall.bat','reinstall.bat','restore-backup.bat','reset-admin-password.bat')) {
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
foreach ($f in @('vw-common.sh','install.sh','update.sh','uninstall.sh','reinstall.sh','restore-backup.sh','reset-admin-password.sh')) {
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

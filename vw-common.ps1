# Vaultwarden 部署脚本公共函数（由各脚本 dot-source）
$ErrorActionPreference = 'Stop'

function Read-VwConfig([string]$Path = '') {
  if (-not $Path) { $Path = Join-Path $PSScriptRoot 'deploy.config' }
  if (-not (Test-Path $Path)) { $Path = Join-Path $PSScriptRoot 'deploy.config.example' }
  $cfg = @{}
  foreach ($line in (Get-Content $Path -Encoding UTF8)) {
    if ($line -match '^\s*#') { continue }
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') { $cfg[$Matches[1]] = $Matches[2] }
  }
  return $cfg
}

function Merge-VwConfig([hashtable]$base, [string]$path) {
  if (-not $path -or -not (Test-Path $path)) { return $base }
  foreach ($line in (Get-Content $path -Encoding UTF8)) {
    if ($line -match '^\s*#') { continue }
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
      $key = $Matches[1]
      $val = $Matches[2]
      if ($val) { $base[$key] = $val }
    }
  }
  return $base
}

function Ask-VwInstall([hashtable]$cfg) {
  function Ask([string]$key, [string]$label, [string]$default) {
    $v = Read-Host "$label [$default]"
    if (-not $v) { $v = $default }
    $cfg[$key] = $v
  }
  Ask 'InstallPath' 'Windows 程序目录' (Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden')
  Ask 'DataPath' 'Windows 数据目录' (Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden')
  Ask 'ServiceName' 'Windows 服务名' (Get-Vw $cfg 'ServiceName' 'Vaultwarden')
  Ask 'ServiceDisplayName' '服务显示名' (Get-Vw $cfg 'ServiceDisplayName' (Get-Vw $cfg 'ServiceName' 'Vaultwarden'))
  Ask 'Address' '监听地址' (Get-Vw $cfg 'Address' '127.0.0.1')
  Ask 'Port' '监听端口' (Get-Vw $cfg 'Port' '8000')
  Ask 'Domain' '对外访问地址' (Get-Vw $cfg 'Domain' 'http://localhost:8000')
  $db = Read-Host "数据库类型 sqlite/postgresql/mysql [$(Get-Vw $cfg 'DbType' 'sqlite')]"
  if ($db) { $cfg['DbType'] = $db }
  return $cfg
}

function Get-Vw([hashtable]$cfg, [string]$key, [string]$default) {
  if ($cfg.ContainsKey($key) -and $cfg[$key]) { return [string]$cfg[$key] }
  return $default
}

function Request-VwAdmin([string]$script, [string]$extra = '') {
  $wi = [Security.Principal.WindowsIdentity]::GetCurrent()
  if (([Security.Principal.WindowsPrincipal]$wi).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return }
  Write-Host '需要管理员权限，正在请求提升（UAC 弹窗请选择“是”）...'
  $inner = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$script`""
  if ($extra) { $inner += " $extra" }
  $inner += ' & pause'
  try {
    Start-Process cmd.exe -Verb RunAs -ArgumentList '/c', $inner | Out-Null
  } catch {
    Write-Host '[错误] 无法获取管理员权限，请改用管理员账户打开 PowerShell 后执行本脚本。'
    exit 1
  }
  exit
}

function Read-DbFeatures([string]$dir) {
  $f = Join-Path $dir 'db-features.txt'
  if (Test-Path $f) { return @(Get-Content $f | Where-Object { $_.Trim() }) }
  return @('sqlite')
}

function Set-VwDatabase([string]$envFile, [hashtable]$cfg, [string]$dataPath, [string]$dir) {
  $available = Read-DbFeatures $dir
  $type = ''
  if ($cfg.ContainsKey('DbType') -and $cfg['DbType']) { $type = ([string]$cfg['DbType']).ToLowerInvariant() }
  if (-not $type) {
    Write-Host ''
    Write-Host '选择数据库类型：'
    Write-Host '  1) SQLite（默认，零配置）'
    Write-Host "  2) PostgreSQL$(if ($available -notcontains 'postgresql') { '（本次构建未启用）' })"
    Write-Host "  3) MySQL / MariaDB$(if ($available -notcontains 'mysql') { '（本次构建未启用）' })"
    $pick = Read-Host '请输入 1/2/3 [1]'
    if (-not $pick) { $pick = '1' }
    $type = switch ($pick) { '2' { 'postgresql' } '3' { 'mysql' } default { 'sqlite' } }
  } else {
    Write-Host "   使用配置中的数据库类型：$type"
  }
  if ($available -notcontains $type) {
    throw "本次构建未包含 $type 后端，请重新打包并在 DbFeatures 中加入 $type"
  }

  $url = ''
  if ($type -eq 'sqlite') {
    $dbFile = Get-Vw $cfg 'DbSqlitePath' ''
    if (-not $dbFile) { $dbFile = Join-Path $dataPath 'db.sqlite3' }
    $url = 'sqlite://' + $dbFile.Replace('\', '/')
  } else {
    $defPort = if ($type -eq 'postgresql') { '5432' } else { '3306' }
    $dbHost = Get-Vw $cfg 'DbHost' ''
    if (-not $dbHost) { $dbHost = Read-Host "数据库主机 [localhost]"; if (-not $dbHost) { $dbHost = 'localhost' } }
    $port = ''
    if ($cfg.ContainsKey('DbPort') -and $cfg['DbPort']) { $port = [string]$cfg['DbPort'] }
    # 允许 DbHost 写成 host:port（含 [IPv6]:port），拆出端口避免拼出 host:port1:port2
    if ($dbHost -match '^(\[[^\]]+\]|[^:]+):(\d+)$') {
      $dbHost = $Matches[1]
      if (-not $port) { $port = $Matches[2] }
    } elseif ($dbHost.Contains(':') -and $dbHost -notmatch '^\[') {
      $dbHost = "[$dbHost]"   # 裸 IPv6
    }
    if (-not $port) { $port = $defPort }
    $name = Get-Vw $cfg 'DbName' ''
    if (-not $name) { $name = Read-Host "库名 [vaultwarden]"; if (-not $name) { $name = 'vaultwarden' } }
    $user = Get-Vw $cfg 'DbUser' ''
    if (-not $user) { $user = Read-Host "用户名 [vaultwarden]"; if (-not $user) { $user = 'vaultwarden' } }
    if ($cfg.ContainsKey('DbPassword')) {
      $pass = [string]$cfg['DbPassword']
    } else {
      $pass = Read-Host '数据库密码（可留空）'
    }
    $scheme = $type
    $url = "${scheme}://$([uri]::EscapeDataString($user)):$([uri]::EscapeDataString($pass))@${dbHost}:${port}/$name"
  }

  $cfg['DbType'] = $type
  if ($type -eq 'sqlite') {
    $cfg['DbSqlitePath'] = $dbFile
  } else {
    $cfg['DbHost'] = $dbHost
    $cfg['DbPort'] = $port
    $cfg['DbName'] = $name
    $cfg['DbUser'] = $user
    $cfg['DbPassword'] = $pass
  }

  $lines = @(Get-Content $envFile | Where-Object { $_ -notmatch '^\s*#?\s*DATABASE_URL=' })
  $lines += "DATABASE_URL=$url"
  [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "   已设置 DATABASE_URL（$type）"
}

function Test-VwBinary([string]$installPath, [string]$databaseDirs = '') {
  $exe = Join-Path $installPath 'vaultwarden.exe'
  if (-not (Test-Path $exe)) { throw "未找到程序：$exe" }
  $oldPath = $env:PATH
  if ($databaseDirs) { $env:PATH = "$databaseDirs;$oldPath" }
  $code = $null
  try {
    $oldEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $out = & $exe --version 2>&1 | Out-String
      $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldEap }
  } finally { $env:PATH = $oldPath }
  if ($code -ne 0) {
    $hint = if ($databaseDirs) { "`n当前自检已临时加入 PATH：$databaseDirs" } else { '' }
    throw "vaultwarden.exe 无法启动（退出码 $code）：$out`n常见原因：缺少 VC++ 运行库，或缺少当前离线包编译进去的数据库客户端 DLL（libpq.dll / libmariadb.dll）。$hint"
  }
  Write-Host "   二进制自检通过：$($out.Trim())"
}

function Assert-WinSwExe([string]$path) {
  if (-not (Test-Path $path)) { throw "WinSW 不存在：$path" }
  $len = (Get-Item $path).Length
  if ($len -lt 10240) { throw "WinSW 文件过小（$len 字节），很可能下载到了错误页面：$path" }
  $fs = [System.IO.File]::OpenRead($path)
  try {
    $buf = New-Object byte[] 2
    [void]$fs.Read($buf, 0, 2)
    if ([char]$buf[0] -ne 'M' -or [char]$buf[1] -ne 'Z') {
      throw "WinSW 不是有效的 Windows 可执行文件（缺少 MZ 文件头）：$path。请删除后重新下载 WinSW-x64.exe"
    }
    $fs.Position = 0x3C
    $off = New-Object byte[] 4
    [void]$fs.Read($off, 0, 4)
    $pe = [BitConverter]::ToInt32($off, 0)
    if ($pe -lt 0x40 -or $pe -gt $len - 24) { throw "WinSW PE 头无效：$path，请重新下载" }
    $fs.Position = $pe
    $sig = New-Object byte[] 4
    [void]$fs.Read($sig, 0, 4)
    if ($sig[0] -ne 0x50 -or $sig[1] -ne 0x45) { throw "WinSW 不是有效的 PE 程序：$path，请重新下载" }
    $mach = New-Object byte[] 2
    [void]$fs.Read($mach, 0, 2)
    if ([BitConverter]::ToUInt16($mach, 0) -eq 0x8664 -and -not [Environment]::Is64BitOperatingSystem) {
      throw "WinSW-x64.exe 是 64 位程序，但当前系统是 32 位。请下载 WinSW-x86.exe 并改名为 WinSW-x64.exe 放入包目录"
    }
  } finally { $fs.Dispose() }
}

function Get-VwProgramRoots {
  $roots = @()
  foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
    $root = $drive.Root
    if ($root -notmatch '^[A-Za-z]:\\$') { continue }
    foreach ($name in @('Program Files', 'Program Files (x86)')) {
      $path = $root.TrimEnd('\') + '\' + $name
      if (Test-Path -LiteralPath $path) { $roots += $path }
    }
  }
  return @($roots | Select-Object -Unique)
}

function New-VwCargoConfig([string]$VendorDir, [string]$LockFile, [string]$OutFile) {
  $lines = @()
  $lines += '[source.crates-io]'
  $lines += 'replace-with = "vendored-sources"'
  $seen = @{}
  if ($LockFile -and (Test-Path -LiteralPath $LockFile)) {
    foreach ($line in (Get-Content -LiteralPath $LockFile -Encoding UTF8)) {
      if ($line -notmatch '^source = "(git\+[^"]+)"') { continue }
      $src = $Matches[1]
      if ($seen.ContainsKey($src)) { continue }
      $seen[$src] = $true
      $rest = $src -replace '^git\+', ''
      $query = ''
      $hashIdx = $rest.IndexOf('#')
      if ($hashIdx -ge 0) { $rest = $rest.Substring(0, $hashIdx) }
      $qIdx = $rest.IndexOf('?')
      if ($qIdx -ge 0) {
        $query = $rest.Substring($qIdx + 1)
        $url = $rest.Substring(0, $qIdx)
      } else {
        $url = $rest
      }
      $lines += ''
      $lines += ('[source."' + $src + '"]')
      $lines += ('git = "' + $url + '"')
      if ($query) {
        foreach ($part in ($query -split '&')) {
          if (-not $part) { continue }
          $eq = $part.IndexOf('=')
          if ($eq -gt 0) {
            $lines += ($part.Substring(0, $eq) + ' = "' + $part.Substring($eq + 1) + '"')
          }
        }
      }
      $lines += 'replace-with = "vendored-sources"'
    }
  }
  $lines += ''
  $lines += '[source.vendored-sources]'
  $lines += ('directory = "' + $VendorDir.Replace('\', '/') + '"')
  [System.IO.File]::WriteAllText($OutFile, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

function Confirm-VwSameInstance {
  if ($env:VW_NO_WAIT -eq '1') { return $false }
  try { if ([Console]::IsInputRedirected) { return $false } } catch { return $false }
  try {
    $ans = Read-Host '确认这是同一个 Vaultwarden 实例并继续安装吗？输入 Y 继续，其他取消'
  } catch { return $false }
  return ($ans -eq 'Y' -or $ans -eq 'y')
}

function Wait-VwRetryPrompt([string]$Prompt = '安装完成后按回车重试，输入 q 退出') {
  if ($env:VW_NO_WAIT -eq '1') { return $false }
  try {
    if ([Console]::IsInputRedirected) { return $false }
  } catch { return $false }
  try {
    $answer = Read-Host $Prompt
  } catch { return $false }
  if ($answer -match '^[qQ]$') { return $false }
  return $true
}

function Get-VwDatabaseClientPath([string]$dbType, [hashtable]$cfg = $null, [string]$ExtraDir = '') {
  $type = if ($dbType) { $dbType.Trim().ToLowerInvariant() } else { '' }
  if ($type -eq 'postgres') { $type = 'postgresql' }
  if ($type -eq 'mariadb') { $type = 'mysql' }
  if (-not $type -or $type -eq 'sqlite' -or $type -eq 'sqlite_system') { return $null }
  $names = switch ($type) {
    'postgresql' { @('libpq.dll') }
    'mysql' { @('libmariadb.dll', 'libmysql.dll', 'libmysqlclient.dll') }
    default { @() }
  }
  if ($names.Count -eq 0) { return $null }

  $dirs = @()
  # 优先检查离线包/安装目录里随包附带的客户端 DLL，避免目标机必须另装客户端
  if ($ExtraDir -and (Test-Path -LiteralPath $ExtraDir)) {
    $dirs += $ExtraDir
    $dirs += (Join-Path $ExtraDir 'lib')
    $dirs += (Join-Path $ExtraDir 'bin')
  }
  if ($PSScriptRoot) { $dirs += $PSScriptRoot }
  if ($cfg) {
    $installHint = Get-Vw $cfg 'InstallPath' ''
    if ($installHint) { $dirs += $installHint }
  }
  $pathValue = if ($env:PATH) { $env:PATH } else { '' }
  foreach ($entry in ($pathValue -split ';')) {
    $trimmed = $entry.Trim().Trim('"')
    if ($trimmed) { $dirs += $trimmed }
  }
  if ($cfg) {
    $hints = @()
    if ($type -eq 'postgresql') {
      $hints += (Get-Vw $cfg 'PostgreSqlDir' '')
      $hints += (Get-Vw $cfg 'PostgresDir' '')
    } else {
      $hints += (Get-Vw $cfg 'MySqlClientDir' '')
      $hints += (Get-Vw $cfg 'MariaDBDir' '')
    }
    foreach ($hint in $hints) {
      if (-not $hint -or -not (Test-Path -LiteralPath $hint)) { continue }
      $dirs += $hint
      $dirs += (Join-Path $hint 'bin')
      $dirs += (Join-Path $hint 'lib')
      $dirs += (Join-Path $hint 'lib\opt')
    }
    $installDir = Get-Vw $cfg 'InstallPath' ''
    if ($installDir) {
      $svcName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
      $xmlPath = Join-Path $installDir "${svcName}-service.xml"
      if (Test-Path -LiteralPath $xmlPath) {
        try {
          [xml]$svcXml = Get-Content -LiteralPath $xmlPath -Raw -Encoding UTF8
          foreach ($envItem in @($svcXml.service.env)) {
            if ($envItem.GetAttribute('name') -eq 'PATH') {
              foreach ($entry in ($envItem.GetAttribute('value') -split ';')) {
                $trimmed = $entry.Trim().Trim('"')
                if ($trimmed) { $dirs += $trimmed }
              }
            }
          }
        } catch { }
      }
    }
  }
  foreach ($programDir in Get-VwProgramRoots) {
    $pgParent = Join-Path $programDir 'PostgreSQL'
    if (Test-Path -LiteralPath $pgParent) {
      foreach ($sub in @(Get-ChildItem -LiteralPath $pgParent -Directory -ErrorAction SilentlyContinue)) {
        $dirs += (Join-Path $sub.FullName 'bin')
      }
    }
    foreach ($hit in @(Get-ChildItem -LiteralPath $programDir -Filter 'PostgreSQL*' -Directory -ErrorAction SilentlyContinue)) {
      $dirs += (Join-Path $hit.FullName 'bin')
    }
    foreach ($hit in @(Get-ChildItem -LiteralPath $programDir -Filter 'MariaDB*' -Directory -ErrorAction SilentlyContinue)) {
      $dirs += (Join-Path $hit.FullName 'lib')
      $dirs += (Join-Path $hit.FullName 'bin')
    }
    foreach ($hit in @(Get-ChildItem -LiteralPath $programDir -Filter 'MySQL*' -Directory -ErrorAction SilentlyContinue)) {
      $dirs += (Join-Path $hit.FullName 'lib')
      $dirs += (Join-Path $hit.FullName 'bin')
      foreach ($sub in @(Get-ChildItem -LiteralPath $hit.FullName -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'MySQL Server*' -or $_.Name -like 'MySQL Connector*' })) {
        $dirs += (Join-Path $sub.FullName 'lib')
        $dirs += (Join-Path $sub.FullName 'bin')
      }
    }
  }

  foreach ($name in $names) {
    foreach ($dir in @($dirs | Select-Object -Unique)) {
      $candidate = Join-Path $dir $name
      if (Test-Path -LiteralPath $candidate) { return (Resolve-Path -LiteralPath $candidate).Path }
    }
  }
  return $null
}

function Assert-VwDatabaseClient([string]$dbType, [hashtable]$cfg = $null, [switch]$NoWait, [string]$Context = '', [string]$ExtraDir = '') {
  $type = if ($dbType) { $dbType.Trim().ToLowerInvariant() } else { '' }
  if ($type -eq 'postgres') { $type = 'postgresql' }
  if ($type -eq 'mariadb') { $type = 'mysql' }
  if (-not $type -or $type -eq 'sqlite' -or $type -eq 'sqlite_system') { return '' }
  if ($type -ne 'postgresql' -and $type -ne 'mysql') {
    throw "未知数据库类型：$dbType（可选 sqlite / postgresql / mysql）"
  }
  while ($true) {
    $dll = Get-VwDatabaseClientPath $type $cfg $ExtraDir
    if ($dll) {
      Write-Host "   已检测到数据库客户端：$dll"
      return (Split-Path -Parent $dll)
    }
    Write-Host ''
    Write-Host '[预检测] 数据库客户端运行库未找到：'
    if ($Context) { Write-Host "  说明：$Context" }
    if ($type -eq 'postgresql') {
      Write-Host '  PostgreSQL 需要 64 位 libpq.dll。请安装 PostgreSQL x64：https://www.postgresql.org/download/windows/'
      Write-Host '  安装时保留默认客户端组件即可；若装在非标准目录，可在 deploy.config 增加 PostgreSqlDir=安装根目录'
    } else {
      Write-Host '  MySQL/MariaDB 需要 64 位 libmariadb.dll 或 libmysql.dll。请安装 MariaDB x64：https://mariadb.org/download/'
      Write-Host '  或 MySQL x64：https://dev.mysql.com/downloads/installer/（勾选客户端组件）'
      Write-Host '  若装在非标准目录，可在 deploy.config 增加 MySqlClientDir=安装根目录'
    }
    Write-Host '  脚本会自动扫描各磁盘 Program Files、PATH 以及现有服务配置中的路径。'
    if ($NoWait -or -not (Wait-VwRetryPrompt '安装完成后按回车重试检测，输入 q 取消')) {
      if ($type -eq 'postgresql') { throw '未找到 PostgreSQL 客户端运行库 libpq.dll，已取消。请安装后重新运行本脚本。' }
      throw '未找到 MySQL/MariaDB 客户端运行库（libmariadb.dll / libmysql.dll），已取消。请安装后重新运行本脚本。'
    }
    Write-Host '==> 重新检测数据库客户端运行库 ...'
  }
}

function Get-VwPackageDbFeatureTypes([string]$packageDir, [string]$dbType = '') {
  $types = @()
  if ($packageDir) {
    $featFile = Join-Path $packageDir 'db-features.txt'
    if (Test-Path -LiteralPath $featFile) {
      foreach ($line in (Get-Content -LiteralPath $featFile -Encoding UTF8)) {
        $t = $line.Trim().ToLowerInvariant()
        if ($t -eq 'postgresql' -or $t -eq 'postgres') {
          if ($types -notcontains 'postgresql') { $types += 'postgresql' }
        } elseif ($t -eq 'mysql' -or $t -eq 'mariadb') {
          if ($types -notcontains 'mysql') { $types += 'mysql' }
        }
      }
    }
  }
  $dt = if ($dbType) { $dbType.Trim().ToLowerInvariant() } else { '' }
  if ($dt -eq 'postgres') { $dt = 'postgresql' }
  if ($dt -eq 'mariadb') { $dt = 'mysql' }
  if (($dt -eq 'postgresql' -or $dt -eq 'mysql') -and ($types -notcontains $dt)) { $types += $dt }
  return $types
}

function Expand-VwClientDirs([string]$dllDir) {
  $dirs = @()
  if (-not $dllDir) { return $dirs }
  foreach ($part in ($dllDir -split ';')) {
    $d = $part.Trim()
    if (-not $d) { continue }
    if ($dirs -notcontains $d) { $dirs += $d }
    $leaf = (Split-Path -Leaf $d)
    if ($leaf -and $leaf.ToLowerInvariant() -eq 'lib') {
      $siblingBin = Join-Path (Split-Path -Parent $d) 'bin'
      if ((Test-Path -LiteralPath $siblingBin) -and ($dirs -notcontains $siblingBin)) { $dirs += $siblingBin }
    }
  }
  return $dirs
}

function Assert-VwPackageDatabaseClients([string]$packageDir, [string]$dbType = 'sqlite', [hashtable]$cfg = $null, [switch]$NoWait) {
  $types = @(Get-VwPackageDbFeatureTypes $packageDir $dbType)
  if ($types.Count -eq 0) { return '' }
  Write-Host '==> 预检测数据库客户端运行库 ...'
  $allDirs = @()
  foreach ($t in $types) {
    $context = ''
    if ($t -eq 'mysql') {
      $context = '当前离线包启用了 mysql 后端（见 db-features.txt），程序启动时 Windows 会加载 libmariadb.dll / libmysql.dll，即使实际只连接 PostgreSQL 或 SQLite 也需要该 DLL 可被找到。'
    } elseif ($t -eq 'postgresql') {
      $context = '当前离线包启用了 postgresql 后端（见 db-features.txt），程序启动时 Windows 会加载 libpq.dll，即使实际只连接 MySQL 或 SQLite 也需要该 DLL 可被找到。'
    }
    $dir = Assert-VwDatabaseClient $t $cfg -NoWait:$NoWait -Context $context -ExtraDir $packageDir
    foreach ($d in (Expand-VwClientDirs $dir)) {
      if ($allDirs -notcontains $d) { $allDirs += $d }
    }
  }
  return ($allDirs -join ';')
}

function Write-VwWrapper([string]$installPath, [string]$serviceName, [string]$displayName, [string]$envFile, [string]$databaseBinDir = '') {
  $exe = Join-Path $installPath "${serviceName}-service.exe"
  $xml = Join-Path $installPath "${serviceName}-service.xml"
  $bundled = Join-Path $PSScriptRoot 'WinSW-x64.exe'
  if (Test-Path $bundled) {
    Copy-Item -Force $bundled $exe
  } elseif (-not (Test-Path $exe)) {
      Write-Host '   本地未找到 WinSW，正在联网下载（超时 60 秒）...'
      $ProgressPreference = 'SilentlyContinue'
      Invoke-WebRequest -Uri 'https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe' -OutFile $exe -TimeoutSec 60
    $ProgressPreference = 'Continue'
  }
  $dbEnvLine = ''
  if ($databaseBinDir) {
    $machinePath = [Environment]::GetEnvironmentVariable('PATH', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('PATH', 'User')
    $pathValue = "$installPath;$databaseBinDir;$machinePath;$userPath"
    $escapedPath = [System.Security.SecurityElement]::Escape($pathValue)
    $dbEnvLine = "  <env name=`"PATH`" value=`"$escapedPath`" />"
  }
  $content = @"
<service>
  <id>$serviceName</id>
  <name>$displayName</name>
  <description>Bitwarden-compatible password manager server</description>
  <executable>$installPath\vaultwarden.exe</executable>
  <workingdirectory>$installPath</workingdirectory>
  <env name="ENV_FILE" value="$envFile" />
$dbEnvLine
  <log mode="roll-by-size"><sizeThreshold>10240</sizeThreshold><keepFiles>8</keepFiles></log>
</service>
"@
  Assert-WinSwExe $exe
  [System.IO.File]::WriteAllText($xml, $content, (New-Object System.Text.UTF8Encoding($false)))
  return $exe
}

function Stop-VwService([string]$serviceName) {
  $svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
  if (-not $svc) { Write-Host "   服务 $serviceName 不存在，跳过停止"; return }
  sc.exe stop $serviceName | Out-Null
  foreach ($i in 1..15) {
    Start-Sleep -Seconds 2
    if ((Get-Service $serviceName -ErrorAction SilentlyContinue).Status -eq 'Stopped') { return }
    Write-Host "   等待停止... ($i)"
  }
  throw "服务 $serviceName 停止超时，请手动检查：sc query $serviceName"
}

function Register-VwService([string]$wrapperExe, [string]$serviceName) {
  $oldEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    Write-Host '   - 清理旧服务（如有）...'
    & $wrapperExe uninstall 2>$null | Out-Null
    Write-Host '   - 注册服务...'
    & $wrapperExe install 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "WinSW install 失败（退出码 $LASTEXITCODE）" }
    Write-Host '   - 配置崩溃自动重启...'
    sc.exe failure $serviceName reset= 86400 actions= restart/10000/restart/30000/restart/60000 | Out-Null
    Write-Host '   - 启动服务...'
    & $wrapperExe start 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "WinSW start 失败（退出码 $LASTEXITCODE）" }
    Start-Sleep -Seconds 3
    $svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    if (-not $svc -or $svc.Status -ne 'Running') {
      $dir = Split-Path -Parent $wrapperExe
      foreach ($n in @("$serviceName-service.out.log", "$serviceName-service.err.log")) {
        $p = Join-Path $dir $n
        if (Test-Path $p) {
          Write-Host "   --- $n (最后 20 行) ---"
          Get-Content $p -Tail 20
        }
      }
      throw "服务 $serviceName 启动失败，请查看上方 WinSW 日志"
    }
  } finally {
    $ErrorActionPreference = $oldEap
  }
}

function Remove-VwService([string]$wrapperExe, [string]$serviceName) {
  $oldEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $wrapperExe stop 2>$null | Out-Null
    & $wrapperExe uninstall 2>$null | Out-Null
    if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
      sc.exe delete $serviceName | Out-Null
    }
  } finally {
    $ErrorActionPreference = $oldEap
  }
}

function Backup-VwData([string]$dataPath, [string]$backupPath, [string]$tag) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $dest = Join-Path $backupPath "$tag-$stamp"
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  if (Test-Path $dataPath) {
    robocopy $dataPath $dest /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "数据备份失败，已中止（未删除任何东西）：$dest" }
  }
  Get-ChildItem $backupPath -Directory -Filter "$tag-*" -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -Skip 3 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  return $dest
}

function Write-VwEnv([string]$installPath, [string]$dataPath, [string]$address, [string]$port, [string]$domain) {
  $envFile = Join-Path $installPath '.env'
  $lines = @()
  if (Test-Path $envFile) {
    $lines = @(Get-Content $envFile | Where-Object { $_ -notmatch '^\s*(DATA_FOLDER|WEB_VAULT_FOLDER|ROCKET_ADDRESS|ROCKET_PORT|DOMAIN)=' })
  } else {
    $tpl = Join-Path $PSScriptRoot '.env.template'
    if (Test-Path $tpl) {
      $lines = @(Get-Content $tpl | Where-Object { $_ -notmatch '^\s*(DATA_FOLDER|WEB_VAULT_FOLDER|ROCKET_ADDRESS|ROCKET_PORT|DOMAIN)=' })
    }
  }
  $dataFolder = $dataPath.Replace('\', '/')
  $webFolder = ($installPath.TrimEnd('\') + '\web-vault').Replace('\', '/')
  if ($dataFolder -match '\s') { $dataFolder = '"' + $dataFolder + '"' }
  if ($webFolder -match '\s') { $webFolder = '"' + $webFolder + '"' }
  $lines += "DATA_FOLDER=$dataFolder"
  $lines += "WEB_VAULT_FOLDER=$webFolder"
  $lines += "ROCKET_ADDRESS=$address"
  $lines += "ROCKET_PORT=$port"
  $lines += "DOMAIN=$domain"
  [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
  return $envFile
}

function Show-VwServiceLogs([string]$wrapperExe, [int]$lines = 30) {
  if (-not $wrapperExe) { return }
  $dir = Split-Path -Parent $wrapperExe
  $base = [System.IO.Path]::GetFileNameWithoutExtension($wrapperExe)
  foreach ($n in @("$base.out.log", "$base.err.log")) {
    $p = Join-Path $dir $n
    if (Test-Path $p) {
      Write-Host "   --- $n (最后 $lines 行) ---"
      Get-Content $p -Tail $lines
    }
  }
}

function Wait-VwHealthy([string]$port, [string]$serviceName = '', [string]$wrapperExe = '', [string]$address = '127.0.0.1') {
  $probeHost = $address
  if (-not $probeHost -or $probeHost -eq '0.0.0.0') { $probeHost = '127.0.0.1' }
  if ($probeHost -eq '::') { $probeHost = '[::1]' }
  $probeUrl = "http://${probeHost}:$port/api/config"
  Write-Host "   探测地址：$probeUrl"
  foreach ($i in 1..30) {
    Start-Sleep -Seconds 2
    if ($serviceName) {
      $svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
      if (-not $svc -or $svc.Status -ne 'Running') {
        Write-Host "   ! 服务 $serviceName 已停止，无需继续等待"
        Show-VwServiceLogs $wrapperExe
        return $false
      }
    }
    $code = $null
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
      $code = & curl.exe -s -o NUL -w '%{http_code}' --noproxy '*' --max-time 3 $probeUrl 2>$null
    } else {
      try { $code = [string](Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 -Uri $probeUrl).StatusCode } catch { if ($_.Exception.Response) { $code = [string][int]$_.Exception.Response.StatusCode } }
    }
    if ($code -match '^[1-4][0-9][0-9]$') { return $true }
    Write-Host "   等待中... ($i) HTTP=$code"
  }
  Write-Host '   ! 健康检查超时，诊断信息：'
  Show-VwServiceLogs $wrapperExe
  return $false
}

function Copy-VwBundle([string]$source, [string]$installPath) {
  New-Item -ItemType Directory -Force -Path $installPath | Out-Null
  Copy-Item -Force (Join-Path $source 'vaultwarden.exe') (Join-Path $installPath 'vaultwarden.exe')
  Remove-Item -Recurse -Force (Join-Path $installPath 'web-vault') -ErrorAction SilentlyContinue
  Copy-Item -Recurse -Force (Join-Path $source 'web-vault') (Join-Path $installPath 'web-vault')
  New-Item -ItemType Directory -Force -Path (Join-Path $installPath 'updates') | Out-Null

  foreach ($dll in @(Get-ChildItem -LiteralPath $source -Filter '*.dll' -File -ErrorAction SilentlyContinue)) {
    Copy-Item -Force -LiteralPath $dll.FullName -Destination (Join-Path $installPath $dll.Name)
  }
  $featFile = Join-Path $source 'db-features.txt'
  if (Test-Path -LiteralPath $featFile) {
    Copy-Item -Force -LiteralPath $featFile -Destination (Join-Path $installPath 'db-features.txt')
  }

  $srcFull = [System.IO.Path]::GetFullPath($source).TrimEnd('\')
  $dstFull = [System.IO.Path]::GetFullPath($installPath).TrimEnd('\')
  if ($srcFull -ne $dstFull) {
    $maintenance = @(
      'vw-common.ps1',
      'update.ps1', 'update.bat',
      'reinstall.ps1', 'reinstall.bat',
      'restore-backup.ps1', 'restore-backup.bat',
      'uninstall.ps1', 'uninstall.bat',
      'reset-admin-password.ps1', 'reset-admin-password.bat'
    )
    foreach ($file in $maintenance) {
      $from = Join-Path $source $file
      if (Test-Path $from) { Copy-Item -Force $from (Join-Path $installPath $file) }
    }
  }
}

function Write-VwDeployConfig([string]$installPath, [hashtable]$cfg) {
  $keys = @(
    'InstallPath', 'DataPath', 'BackupPath', 'ServiceName', 'ServiceDisplayName',
    'Address', 'Port', 'Domain',
    'DbType', 'DbSqlitePath', 'DbHost', 'DbPort', 'DbName', 'DbUser', 'DbPassword',
    'MySqlClientDir', 'MySqlClientVersion', 'MySqlClientLibName', 'PostgreSqlDir',
    'LinuxInstallPath', 'LinuxDataPath', 'LinuxBackupPath', 'RunUser'
  )
  $lines = @('# Vaultwarden installed deployment config (auto-generated)')
  foreach ($key in $keys) {
    $value = Get-Vw $cfg $key ''
    if ($value) { $lines += "$key=$value" }
  }
  $path = Join-Path $installPath 'deploy.config'
  [System.IO.File]::WriteAllLines($path, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
  return $path
}

function Resolve-VwUpdateSource([string]$installPath, [string]$scriptRoot, [string]$explicit) {
  $candidates = @()
  if ($explicit) { $candidates += $explicit }

  $updatesDir = Join-Path $installPath 'updates'
  if (Test-Path $updatesDir) {
    $candidates += $updatesDir
    $subDirs = @(Get-ChildItem -Path $updatesDir -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -notlike 'applied-*' } | Sort-Object LastWriteTime -Descending)
    foreach ($dir in $subDirs) { $candidates += $dir.FullName }
  }

  if ($scriptRoot) {
    $sr = [System.IO.Path]::GetFullPath($scriptRoot).TrimEnd('\')
    $ip = [System.IO.Path]::GetFullPath($installPath).TrimEnd('\')
    if ($sr -ne $ip) { $candidates += $sr }
  }

  foreach ($candidate in $candidates) {
    if (-not $candidate -or -not (Test-Path $candidate)) { continue }
    if ((Test-Path (Join-Path $candidate 'vaultwarden.exe')) -and
        (Test-Path (Join-Path $candidate 'web-vault'))) {
      return (Resolve-Path $candidate).Path
    }
  }
  return $null
}

function Complete-VwUpdateSource([string]$installPath, [string]$source) {
  if (-not $source -or -not (Test-Path $source)) { return }
  $updatesDir = [System.IO.Path]::GetFullPath((Join-Path $installPath 'updates')).TrimEnd('\')
  $srcFull = [System.IO.Path]::GetFullPath($source).TrimEnd('\')
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  if (-not (Test-Path -LiteralPath $updatesDir)) { New-Item -ItemType Directory -Force -Path $updatesDir | Out-Null }
  if ($srcFull -eq $updatesDir) {
    $applied = Join-Path $updatesDir "applied-updates-$stamp"
    try {
      New-Item -ItemType Directory -Force -Path $applied | Out-Null
      foreach ($item in @(Get-ChildItem -LiteralPath $updatesDir -Force | Where-Object { $_.FullName -ne $applied })) {
        Move-Item -LiteralPath $item.FullName -Destination (Join-Path $applied $item.Name) -Force
      }
      Write-Host "   已归档已应用的更新包：$applied"
    }
    catch { Write-Host "   ! 更新包已应用，但归档旧更新目录失败：$($_.Exception.Message)" }
  } elseif ($srcFull.StartsWith($updatesDir + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    $applied = Join-Path $updatesDir "applied-$(Split-Path -Leaf $srcFull)-$stamp"
    try { Move-Item -Path $srcFull -Destination $applied -Force; Write-Host "   已归档已应用的更新包：$applied" }
    catch { Write-Host "   ! 更新包已应用，但归档旧更新目录失败：$($_.Exception.Message)" }
  }
}


function Clear-VwLegacyGlobalEnv([string]$installPath, [string]$dataPath, [string]$port) {
  $dataFolder = $dataPath.Replace('\', '/')
  $webFolder = (($installPath.TrimEnd('\') + '\web-vault').Replace('\', '/'))
  foreach ($scope in @('Machine', 'User')) {
    foreach ($name in @('DATA_FOLDER', 'WEB_VAULT_FOLDER', 'ROCKET_PORT')) {
      $value = [Environment]::GetEnvironmentVariable($name, $scope)
      if ([string]::IsNullOrWhiteSpace($value)) { continue }
      $trimmed = $value.Trim('"').Replace('\', '/')
      $owned = switch ($name) {
        'DATA_FOLDER' { $trimmed -eq $dataFolder -or $trimmed -eq $dataPath.Replace('\', '/') }
        'WEB_VAULT_FOLDER' { $trimmed -eq $webFolder }
        'ROCKET_PORT' { $trimmed -eq $port }
        default { $false }
      }
      if ($owned) {
        [Environment]::SetEnvironmentVariable($name, $null, $scope)
        Write-Host "   已清理旧版遗留的 $scope 环境变量：$name"
      }
    }
  }
}

function Assert-VwIsolation([string]$installPath, [string]$dataPath, [string]$serviceName, [switch]$AllowExisting) {
  $marker = Join-Path $installPath "${serviceName}-service.xml"
  $envFile = Join-Path $installPath '.env'
  $envData = ''
  $envWeb = ''
  if (Test-Path -LiteralPath $envFile) {
    foreach ($line in (Get-Content -LiteralPath $envFile -Encoding UTF8)) {
      if ($line -match '^\s*DATA_FOLDER\s*=\s*(.*)$') { $envData = $Matches[1].Trim().Trim('"') }
      elseif ($line -match '^\s*WEB_VAULT_FOLDER\s*=\s*(.*)$') { $envWeb = $Matches[1].Trim().Trim('"') }
    }
  }
  $expectedData = $dataPath.Replace('\', '/')
  $expectedWeb = (($installPath.TrimEnd('\') + '\web-vault').Replace('\', '/'))
  if ($envData -and $envData.Replace('\', '/') -ne $expectedData) {
    throw "检测到 $installPath\.env 的 DATA_FOLDER 指向其他数据目录（$envData）。请先备份并修正该实例，或改用独立 InstallPath/DataPath。"
  }
  if ($envWeb -and $envWeb.Replace('\', '/') -ne $expectedWeb) {
    throw "检测到 $installPath\.env 的 WEB_VAULT_FOLDER 指向其他目录（$envWeb）。请先备份并修正该实例，或改用独立 InstallPath/DataPath。"
  }
  $envMatches = ($envData -and $envWeb -and $envData.Replace('\', '/') -eq $expectedData -and $envWeb.Replace('\', '/') -eq $expectedWeb)
  if (-not $AllowExisting -and -not $envMatches) {
    $hasExe = (Test-Path -LiteralPath (Join-Path $installPath 'vaultwarden.exe'))
    $hasDb = (Test-Path -LiteralPath (Join-Path $dataPath 'db.sqlite3'))
    $hasMarker = (Test-Path -LiteralPath $marker)
    if (($hasExe -or $hasDb) -and -not $hasMarker) {
      $what = if ($hasDb) { "数据目录已包含 db.sqlite3：$dataPath" } else { "程序目录已包含 vaultwarden.exe：$installPath" }
      Write-Host ''
      Write-Warning "检测到已有实例痕迹（$what），但 $installPath 缺少 ${serviceName}-service.xml 标记。"
      Write-Warning '若这是之前安装/重装中断后残留的同一实例数据，可继续安装；否则请改用独立 InstallPath/DataPath。'
      if (-not (Confirm-VwSameInstance)) {
        if ($hasDb) {
          throw "目标数据目录可能已属于其他实例（发现 db.sqlite3）：$dataPath。请改用独立的 DataPath，或确认这是同一服务的升级。"
        }
        throw "目标程序目录已包含其他 Vaultwarden 安装：$installPath。请改用独立的 InstallPath，或使用 update/reinstall 维护同一个服务。"
      }
      Write-Host '==> 已确认沿用当前数据目录继续安装 ...'
    }
  }
}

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

  $lines = @(Get-Content $envFile | Where-Object { $_ -notmatch '^\s*#?\s*DATABASE_URL=' })
  $lines += "DATABASE_URL=$url"
  [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "   已设置 DATABASE_URL（$type）"
}

function Test-VwBinary([string]$installPath) {
  $exe = Join-Path $installPath 'vaultwarden.exe'
  if (-not (Test-Path $exe)) { throw "未找到程序：$exe" }
  $oldEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = & $exe --version 2>&1 | Out-String
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $oldEap }
  if ($code -ne 0) {
    throw "vaultwarden.exe 无法启动（退出码 $code）：$out`n常见原因：缺少 VC++ 运行库、libpq.dll 或 libmariadb.dll"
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

function Write-VwWrapper([string]$installPath, [string]$serviceName, [string]$displayName, [string]$envFile) {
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
  $content = @"
<service>
  <id>$serviceName</id>
  <name>$displayName</name>
  <description>Bitwarden-compatible password manager server</description>
  <executable>$installPath\vaultwarden.exe</executable>
  <workingdirectory>$installPath</workingdirectory>
  <env name="ENV_FILE" value="$envFile" />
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
}

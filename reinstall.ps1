# Vaultwarden 一键重装（Windows）
# 双击 reinstall.bat 运行：备份 → 删除旧服务与程序 → 用本包重装 → 恢复数据与配置 → 启动
param([string]$Source = '', [switch]$Force, [string]$RestoreFrom = '')
. "$PSScriptRoot\vw-common.ps1"
$extra = if ($Source) { "-Source `"$Source`"" } else { '' }
if ($Force) { $extra += ' -Force' }
if ($RestoreFrom) { $extra += " -RestoreFrom `"$RestoreFrom`"" }
Request-VwAdmin $PSCommandPath $extra

$cfg = Read-VwConfig
$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$dataPath    = Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden'
$backupPath  = Get-Vw $cfg 'BackupPath' "$dataPath-backup"
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$displayName = Get-Vw $cfg 'ServiceDisplayName' $serviceName
$address     = Get-Vw $cfg 'Address' '127.0.0.1'
$port        = Get-Vw $cfg 'Port' '8000'
$domain      = Get-Vw $cfg 'Domain' "http://localhost:$port"

if (-not $Source) {
  $Source = Resolve-VwUpdateSource -installPath $installPath -scriptRoot $PSScriptRoot -explicit ''
}

Write-Host '=============================================='
Write-Host ' Vaultwarden 一键重装（Windows）'
Write-Host " 发布包: $Source | 程序: $installPath"
Write-Host '=============================================='
try {
  if (-not $Source) {
    throw "未找到重装包。请把新离线包解压到 $installPath\updates\，或运行 reinstall.bat -Source <新包目录>。"
  }
  if (-not (Test-Path (Join-Path $Source 'vaultwarden.exe'))) { throw "发布包结构不正确：$Source" }
  if (-not $Force) {
    Write-Host ''
    Write-Warning '即将删除旧安装并用本包重装（会先完整备份，随后恢复数据与配置）！'
    $ans = Read-Host '确认重装请输入 Y（其他任意输入取消）'
    if ($ans -ne 'Y' -and $ans -ne 'y') { Write-Host '已取消重装。'; return }
  }

  $preDbType = ([string](Get-Vw $cfg 'DbType' 'sqlite')).Trim().ToLowerInvariant()
  $dbClientDir = Assert-VwPackageDatabaseClients $Source $preDbType $cfg

  Write-Host "==> [1/6] 停止并删除旧服务 $serviceName ..."
  Stop-VwService $serviceName
  $wrapper = Join-Path $installPath "${serviceName}-service.exe"
  if (Test-Path $wrapper) { Remove-VwService $wrapper $serviceName }

  Write-Host '==> [2/6] 备份数据与配置 ...'
  $bak = Backup-VwData $dataPath $backupPath 'reinstall'
  $envFile = Join-Path $installPath '.env'
  if (Test-Path $envFile) { Copy-Item $envFile (Join-Path $bak '.env') -Force }
  Write-Host "   备份完成：$bak"

  Write-Host "==> [3/6] 删除旧程序文件（保留维护脚本、配置与 updates） ..."
  foreach ($old in @(
    (Join-Path $installPath 'vaultwarden.exe'),
    (Join-Path $installPath 'web-vault'),
    (Join-Path $installPath "${serviceName}-service.exe"),
    (Join-Path $installPath "${serviceName}-service.xml")
  )) {
    Remove-Item -Recurse -Force $old -ErrorAction SilentlyContinue
  }
  New-Item -ItemType Directory -Force -Path $installPath | Out-Null

  if (-not (Test-Path $dataPath)) {
    $restore = $RestoreFrom
    if (-not $restore) {
      $cand = Get-ChildItem $backupPath -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(uninstall|reinstall)-' } | Sort-Object Name -Descending | Select-Object -First 1
      if ($cand) { $restore = $cand.FullName }
    }
    if ($restore -and (Test-Path $restore)) {
      Write-Host "==> [4/6] 数据目录不存在，从备份恢复：$restore"
      New-Item -ItemType Directory -Force -Path $dataPath | Out-Null
      robocopy $restore $dataPath /E /NFL /NDL /NJH /NJS /NP | Out-Null
      if ($LASTEXITCODE -ge 8) { throw "数据恢复失败，备份仍在：$restore" }
    }
  } else {
    Write-Host '==> [4/6] 数据目录存在，无需恢复'
  }

  Write-Host '==> [5/6] 复制新程序、恢复 .env 并生成配置 ...'
  Copy-VwBundle $Source $installPath
  if (Test-Path (Join-Path $bak '.env')) { Copy-Item (Join-Path $bak '.env') $envFile -Force }
  $envFile = Write-VwEnv $installPath $dataPath $address $port $domain
  $cfg['InstallPath'] = $installPath
  $cfg['DataPath'] = $dataPath
  $cfg['BackupPath'] = $backupPath
  $cfg['ServiceName'] = $serviceName
  $cfg['ServiceDisplayName'] = $displayName
  $cfg['Address'] = $address
  $cfg['Port'] = $port
  $cfg['Domain'] = $domain
  Write-VwDeployConfig $installPath $cfg | Out-Null
  Test-VwBinary $installPath $dbClientDir

  Write-Host "==> [6/6] 注册服务 $serviceName 并启动 ..."
  $wrapper = Write-VwWrapper $installPath $serviceName $displayName $envFile $dbClientDir
  Register-VwService $wrapper $serviceName
  if (-not (Wait-VwHealthy $port $serviceName $wrapper $address)) { throw "重装后健康检查未通过，请检查上方日志" }
  Complete-VwUpdateSource $installPath $Source

  Write-Host ''
  Write-Host '==> 重装完成！'
  Write-Host " 服务名: $serviceName | 数据: $dataPath"
  Write-Host " 备份: $bak | 访问: $domain"
  Write-Host ' 账号密码与私钥均已恢复，与重装前一致'
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
  Write-Host '（如已进入删除阶段，完整备份仍在上方提示的目录，可人工恢复）'
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

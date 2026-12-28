# Vaultwarden 一键更新（Windows）
# 双击 update.bat 运行；自动：停服 → 备份数据(留3份) → 覆盖程序 → 启动+健康检查
param([string]$Source = '')
. "$PSScriptRoot\vw-common.ps1"
$extra = if ($Source) { "-Source `"$Source`"" } else { '' }
Request-VwAdmin $PSCommandPath $extra

$cfg = Read-VwConfig
$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$dataPath    = Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden'
$backupPath  = Get-Vw $cfg 'BackupPath' "$dataPath-backup"
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$port        = Get-Vw $cfg 'Port' '8000'
$address     = Get-Vw $cfg 'Address' '127.0.0.1'

if (-not $Source) {
  $Source = Resolve-VwUpdateSource -installPath $installPath -scriptRoot $PSScriptRoot -explicit ''
}


Write-Host '=============================================='
Write-Host ' Vaultwarden 一键更新（Windows）'
Write-Host " 新包: $Source | 程序: $installPath"
Write-Host '=============================================='
try {
  if (-not $Source) {
    throw "未找到更新包。请把新离线包解压到 $installPath\updates\（可直接放文件或一个子目录），或运行 update.bat -Source <新包目录>。"
  }
  if (-not (Test-Path (Join-Path $Source 'vaultwarden.exe'))) { throw "新包结构不正确：找不到 vaultwarden.exe（$Source）" }
  if (-not (Test-Path (Join-Path $Source 'web-vault'))) { throw "新包结构不正确：找不到 web-vault（$Source）" }
  if (-not (Test-Path $installPath)) { throw "未找到现有安装 $installPath，请先双击 install.bat" }
  $preDbType = ([string](Get-Vw $cfg 'DbType' 'sqlite')).Trim().ToLowerInvariant()
  $dbClientDir = Assert-VwPackageDatabaseClients $Source $preDbType $cfg
  $wrapper = Join-Path $installPath "${serviceName}-service.exe"

  Write-Host "==> [1/4] 停止服务 $serviceName ..."
  Stop-VwService $serviceName

  Write-Host '==> [2/4] 备份数据目录（保留最近 3 份）...'
  $bak = Backup-VwData $dataPath $backupPath 'update'
  Write-Host "   备份完成：$bak"

  Write-Host '==> [3/4] 覆盖程序文件（保留 .env 与数据）...'
  Copy-VwBundle $Source $installPath
  $cfg['InstallPath'] = $installPath
  $cfg['DataPath'] = $dataPath
  $cfg['BackupPath'] = $backupPath
  $cfg['ServiceName'] = $serviceName
  $cfg['Address'] = $address
  $cfg['Port'] = $port
  $cfg['Domain'] = Get-Vw $cfg 'Domain' "http://localhost:$port"
  Write-VwDeployConfig $installPath $cfg | Out-Null
  Test-VwBinary $installPath $dbClientDir
  $envFile = Join-Path $installPath '.env'
  $displayName = Get-Vw $cfg 'ServiceDisplayName' $serviceName
  $wrapper = Write-VwWrapper $installPath $serviceName $displayName $envFile $dbClientDir

  Write-Host '==> [4/4] 启动并健康检查 ...'
  & $wrapper start | Out-Null
  if (-not (Wait-VwHealthy $port $serviceName $wrapper $address)) {
    Write-Host '[错误] 更新后健康检查未通过，可回滚：'
    Write-Host "   & '$wrapper' stop; Copy-Item '$bak\*' '$dataPath' -Recurse -Force; & '$wrapper' start"
    throw '健康检查未通过'
  }
  Complete-VwUpdateSource $installPath $Source
  Write-Host ''
  Write-Host '==> 更新完成！'
  Write-Host "   数据备份: $bak"
  Write-Host '   .env 与数据库/密钥均已保留，账号密码不变'
  Write-Host "   后续维护：直接运行 $installPath\update.bat / reinstall.bat / uninstall.bat / reset-admin-password.bat"
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
  Write-Host '（更新已中止；旧程序与数据均未被破坏）'
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

# Vaultwarden 一键从备份恢复（Windows）
param([string]$BackupDir = '', [switch]$Force, [switch]$SkipService)
. "$PSScriptRoot\vw-common.ps1"
$extra = ''
if ($BackupDir) { $extra += " -BackupDir `"$BackupDir`"" }
if ($Force) { $extra += ' -Force' }
if ($SkipService) { $extra += ' -SkipService' }
Request-VwAdmin $PSCommandPath $extra

$cfg = Read-VwConfig
$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$dataPath = Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden'
$backupPath = Get-Vw $cfg 'BackupPath' "$dataPath-backup"
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$displayName = Get-Vw $cfg 'ServiceDisplayName' $serviceName
$port = Get-Vw $cfg 'Port' '8000'
$address = Get-Vw $cfg 'Address' '127.0.0.1'
$domain = Get-Vw $cfg 'Domain' "http://localhost:$port"

Write-Host '=============================================='
Write-Host ' Vaultwarden 从备份恢复（Windows）'
Write-Host " 程序: $installPath | 数据: $dataPath"
Write-Host '=============================================='
$safety = ''
try {
  if (-not $BackupDir) {
    $cands = @(Get-ChildItem -LiteralPath $backupPath -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^(reinstall|update|uninstall|before-restore)-' } |
      Sort-Object Name -Descending)
    if ($cands.Count -eq 0) { throw "未找到备份目录：$backupPath" }
    Write-Host '可用备份（按时间倒序）：'
    for ($i = 0; $i -lt [Math]::Min($cands.Count, 10); $i++) { Write-Host "  $($i + 1)) $($cands[$i].Name)" }
    $pick = Read-Host '选择编号或输入完整备份路径 [1]'
    if (-not $pick) { $pick = '1' }
    if ($pick -match '^\d+$') {
      $n = [int]$pick
      if ($n -lt 1 -or $n -gt $cands.Count) { throw "编号超出范围（1-$($cands.Count)）" }
      $BackupDir = $cands[$n - 1].FullName
    } else { $BackupDir = $pick }
  }
  if (-not (Test-Path -LiteralPath $BackupDir)) { throw "备份目录不存在：$BackupDir" }
  if (-not $Force) {
    Write-Warning "即将用备份覆盖当前数据目录：$dataPath"
    Write-Warning "备份来源：$BackupDir"
    $ans = Read-Host '确认恢复请输入 Y（其他任意输入取消）'
    if ($ans -ne 'Y' -and $ans -ne 'y') { Write-Host '已取消恢复。'; return }
  }
  Stop-VwService $serviceName
  if (Test-Path -LiteralPath $dataPath) {
    $safety = Backup-VwData $dataPath $backupPath 'before-restore'
    Write-Host "   恢复前已自动备份当前数据：$safety"
  }
  New-Item -ItemType Directory -Force -Path $dataPath | Out-Null
  robocopy $BackupDir $dataPath /E /NFL /NDL /NJH /NJS /NP /XF .env deploy.config | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "数据恢复失败（robocopy $LASTEXITCODE），恢复前备份仍在：$safety" }
  $bakEnv = Join-Path $BackupDir '.env'
  if (Test-Path -LiteralPath $bakEnv) {
    Copy-Item -Force -LiteralPath $bakEnv -Destination (Join-Path $installPath '.env')
    Write-Host '   已恢复 .env 配置'
  }
  if (-not (Test-Path (Join-Path $installPath 'vaultwarden.exe'))) {
    throw "安装目录中缺少 vaultwarden.exe，请先运行 reinstall.bat 恢复程序：$installPath"
  }
  $envFile = Write-VwEnv $installPath $dataPath $address $port $domain
  $dbClientDir = Assert-VwPackageDatabaseClients $installPath (Get-Vw $cfg 'DbType' 'sqlite') $cfg
  Test-VwBinary $installPath $dbClientDir
  if (-not $SkipService) {
    $wrapper = Write-VwWrapper $installPath $serviceName $displayName $envFile $dbClientDir
    Register-VwService $wrapper $serviceName
    if (-not (Wait-VwHealthy $port $serviceName $wrapper $address)) { throw '恢复后健康检查未通过，请检查服务日志' }
  }
  Write-Host ''
  Write-Host "==> 恢复完成：$BackupDir"
  if ($safety) { Write-Host "   恢复前数据备份：$safety" }
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

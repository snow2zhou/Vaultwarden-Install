# Vaultwarden 一键卸载（Windows）
# 双击 uninstall.bat 运行；默认保留数据目录，-RemoveData 才删除数据
param([switch]$Force, [switch]$RemoveData, [switch]$ClearLegacyGlobalEnv)
. "$PSScriptRoot\vw-common.ps1"
$extra = ''
if ($Force) { $extra += ' -Force' }
if ($RemoveData) { $extra += ' -RemoveData' }
Request-VwAdmin $PSCommandPath $extra

$cfg = Read-VwConfig
$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$dataPath    = Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden'
$backupPath  = Get-Vw $cfg 'BackupPath' "$dataPath-backup"
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$port        = Get-Vw $cfg 'Port' '8000'

Write-Host '=============================================='
Write-Host ' Vaultwarden 一键卸载（Windows）'
Write-Host " 程序: $installPath | 数据: $dataPath"
Write-Host '=============================================='
try {
  if (-not (Test-Path $installPath)) { throw "未找到安装目录：$installPath（可能已卸载）" }
  if (-not $Force) {
    Write-Host ''
    Write-Warning '即将删除 Windows 服务与程序目录（数据默认保留，可加 -RemoveData 一并删除，删除前会完整备份）！'
    $ans = Read-Host '确认卸载请输入 Y（其他任意输入取消）'
    if ($ans -ne 'Y' -and $ans -ne 'y') { Write-Host '已取消卸载。'; return }
  }

  Write-Host "==> [1/4] 停止服务 $serviceName ..."
  Stop-VwService $serviceName

  Write-Host '==> [2/4] 备份数据与配置 ...'
  $bak = Backup-VwData $dataPath $backupPath 'uninstall'
  $envFile = Join-Path $installPath '.env'
  if (Test-Path $envFile) { Copy-Item $envFile (Join-Path $bak '.env') -Force }
  Write-Host "   备份完成：$bak"

  Write-Host "==> [3/4] 删除服务 $serviceName 与防火墙规则 ..."
  $wrapper = Join-Path $installPath "${serviceName}-service.exe"
  if (Test-Path $wrapper) { Remove-VwService $wrapper $serviceName }
  elseif (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) { sc.exe delete $serviceName | Out-Null }
  netsh advfirewall firewall delete rule name="Vaultwarden $serviceName" 2>$null | Out-Null

  Write-Host "==> [4/4] 删除程序目录 $installPath ..."
  Push-Location $env:TEMP
  try {
    Remove-Item $installPath -Recurse -Force
  } finally {
    Pop-Location
  }
  if ($ClearLegacyGlobalEnv) {
    Write-Host '==> 清理旧版遗留的全局环境变量（仅删除与当前实例匹配的值）...'
    Clear-VwLegacyGlobalEnv $installPath $dataPath $port
  }
  if ($RemoveData) {
    Remove-Item $dataPath -Recurse -Force
    Write-Host "   数据目录已删除：$dataPath"
  } else {
    Write-Host "   数据目录已保留：$dataPath（含 rsa_key 私钥与数据库）"
  }

  Write-Host ''
  Write-Host '==> 卸载完成！'
  Write-Host " 完整备份: $bak"
  Write-Host ' 重装保留账号：获取新包后双击 reinstall.bat（自动恢复数据）'
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
  Write-Host '（卸载已中止：服务/程序/数据均未删除）'
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

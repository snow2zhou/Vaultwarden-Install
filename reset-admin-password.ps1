# Vaultwarden 重置管理页 ADMIN_TOKEN（Windows）
# 双击 reset-admin-password.bat：交互输入新密码 → 生成 Argon2id → 写入 .env → 重启服务
param()
. "$PSScriptRoot\vw-common.ps1"
Request-VwAdmin $PSCommandPath

$cfg = Read-VwConfig
$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$port        = Get-Vw $cfg 'Port' '8000'
$address     = Get-Vw $cfg 'Address' '127.0.0.1'

Write-Host '=============================================='
Write-Host ' Vaultwarden 重置管理页密码'
Write-Host '=============================================='
try {
  $exe = Join-Path $installPath 'vaultwarden.exe'
  $envFile = Join-Path $installPath '.env'
  if (-not (Test-Path $exe)) { throw "未找到程序：$exe，请先安装" }
  if (-not (Test-Path $envFile)) { throw "未找到配置：$envFile" }

  Write-Host '==> [1/3] 停止服务 ...'
  Stop-VwService $serviceName

  Write-Host '==> [2/3] 请在下方提示输入两遍新密码（输入内容不回显）...'
  $raw = & $exe hash 2>$null
  $line = $raw | Where-Object { "$_" -like 'ADMIN_TOKEN=*' } | Select-Object -First 1
  $hash = ''
  if ($line -and "$line" -match "ADMIN_TOKEN='([^']+)'") { $hash = $Matches[1] }
  if (-not $hash -or $hash -notmatch '^\$argon2id\$') { throw '未获取到有效的 Argon2id 哈希，ADMIN_TOKEN 未改动' }

  $lines = @(Get-Content $envFile | Where-Object { $_ -notmatch '^\s*#?\s*ADMIN_TOKEN=' })
  $lines += "ADMIN_TOKEN='$hash'"
  [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host '   已写入 ADMIN_TOKEN'

  Write-Host '==> [3/3] 启动服务 ...'
  $wrapper = Join-Path $installPath "${serviceName}-service.exe"
  & $wrapper start | Out-Null
  if (-not (Wait-VwHealthy $port $serviceName $wrapper $address)) { Write-Host '!! 健康检查未通过，请检查上方日志' }
  Write-Host ''
  Write-Host '==> 完成！请用新密码访问 /admin 管理页'
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

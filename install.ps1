# Vaultwarden 一键安装（Windows）
# 双击 install.bat：先选「按配置文件安装」或「手动交互输入」
# 命令行：-Config xxx.config / -Manual / -Force / -AllowExistingData
param([switch]$Force, [switch]$Manual, [string]$Config = '', [switch]$AllowExistingData)
. "$PSScriptRoot\vw-common.ps1"
$extra = ''
if ($Force) { $extra += ' -Force' }
if ($Manual) { $extra += ' -Manual' }
if ($Config) { $extra += " -Config `"$Config`"" }
if ($AllowExistingData) { $extra += ' -AllowExistingData' }
Request-VwAdmin $PSCommandPath $extra

$cfg = Read-VwConfig
if (-not $Manual -and -not $Config) {
  Write-Host '=============================================='
  Write-Host ' Vaultwarden 安装方式'
  Write-Host '=============================================='
  Write-Host '  1) 按配置文件安装（列出当前目录 install-windows*.config）'
  Write-Host '  2) 手动交互输入'
  $mode = Read-Host '请选择 1 或 2 [1]'
  if (-not $mode) { $mode = '1' }
  if ($mode -eq '2') {
    $Manual = $true
  } else {
    $configs = @(Get-ChildItem -Path $PSScriptRoot -Filter 'install-windows*.config' -File | Sort-Object Name)
    if ($configs.Count -eq 0) { $configs = @(Get-ChildItem -Path $PSScriptRoot -Filter 'install.config' -File) }
    if ($configs.Count -eq 0) {
      Write-Host '   未找到 install*.config，改为手动交互输入'
      $Manual = $true
    } else {
      Write-Host '   可用配置：'
      for ($i = 0; $i -lt $configs.Count; $i++) { Write-Host "     $($i + 1)) $($configs[$i].Name)" }
      $pick = Read-Host '   选择编号或直接输入路径 [1]'
      if (-not $pick) { $pick = '1' }
      if ($pick -match '^\d+$') {
        $n = [int]$pick
        if ($n -ge 1 -and $n -le $configs.Count) { $Config = $configs[$n - 1].FullName }
      } else { $Config = $pick }
      if (-not (Test-Path $Config)) { throw "配置文件不存在：$Config" }
    }
  }
}
if ($Config) { $cfg = Merge-VwConfig $cfg $Config }
if ($Manual) { $cfg = Ask-VwInstall $cfg }

$installPath = Get-Vw $cfg 'InstallPath' 'C:\Program Files\Vaultwarden'
$dataPath    = Get-Vw $cfg 'DataPath' 'C:\ProgramData\Vaultwarden'
$backupPath  = Get-Vw $cfg 'BackupPath' "$dataPath-backup"
$serviceName = Get-Vw $cfg 'ServiceName' 'Vaultwarden'
$displayName = Get-Vw $cfg 'ServiceDisplayName' $serviceName
$address     = Get-Vw $cfg 'Address' '127.0.0.1'
$port        = Get-Vw $cfg 'Port' '8000'
$domain      = Get-Vw $cfg 'Domain' "http://localhost:$port"

Write-Host '=============================================='
Write-Host ' Vaultwarden 一键安装（Windows）'
Write-Host " 程序: $installPath | 数据: $dataPath | 服务: $serviceName"
Write-Host '=============================================='
try {
  if (-not (Test-Path (Join-Path $PSScriptRoot 'vaultwarden.exe'))) { throw '发布包不完整：缺少 vaultwarden.exe' }
  if (-not (Test-Path (Join-Path $PSScriptRoot 'web-vault'))) { throw '发布包不完整：缺少 web-vault 目录' }
  if (-not $Force -and (Get-Service -Name $serviceName -ErrorAction SilentlyContinue)) {
    throw "服务 $serviceName 已存在。日常升级请双击 update.bat；覆盖重装请双击 reinstall.bat"
  }

  $preDbType = ([string](Get-Vw $cfg 'DbType' 'sqlite')).Trim().ToLowerInvariant()
  $dbClientDir = Assert-VwPackageDatabaseClients $PSScriptRoot $preDbType $cfg

  Write-Host '==> [1/4] 复制程序文件 ...'
  Assert-VwIsolation $installPath $dataPath $serviceName -AllowExisting:$AllowExistingData
  New-Item -ItemType Directory -Force -Path $dataPath | Out-Null
  Copy-VwBundle $PSScriptRoot $installPath

  Write-Host '==> [2/4] 生成配置 .env ...'
  $envFile = Write-VwEnv $installPath $dataPath $address $port $domain
  Set-VwDatabase $envFile $cfg $dataPath $PSScriptRoot
  $chosenDbType = ([string]$cfg['DbType']).Trim().ToLowerInvariant()
  if ($chosenDbType -and $chosenDbType -ne $preDbType) {
    $dbClientDir = Assert-VwPackageDatabaseClients $PSScriptRoot $chosenDbType $cfg
  }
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

  Write-Host "==> [3/4] 注册并启动服务 $serviceName ..."
  $wrapper = Write-VwWrapper $installPath $serviceName $displayName $envFile $dbClientDir
  Register-VwService $wrapper $serviceName

  Write-Host '==> [4/4] 等待服务就绪（最长 60 秒）...'
  if (-not (Wait-VwHealthy $port $serviceName $wrapper $address)) { throw "服务已启动但健康检查未通过，请检查上方日志" }

  Write-Host ''
  Write-Host '==> 安装完成！'
  Write-Host " 服务名:   $serviceName"
  Write-Host " 访问地址: $domain（本机 http://127.0.0.1:$port）"
  Write-Host " 数据目录: $dataPath（含 rsa_key 私钥与 db.sqlite3，务必备份）"
  Write-Host " 维护脚本: $installPath\update.bat / reinstall.bat / uninstall.bat / reset-admin-password.bat"
  Write-Host " 更新方式: 将新离线包解压到 $installPath\updates\ 后运行 $installPath\update.bat（无需再填参数）"
  Write-Host ' HTTPS:    正式环境请在反向代理启用 TLS（Web Vault 必须使用 HTTPS）'
} catch {
  Write-Host ''
  Write-Host "[错误] $($_.Exception.Message)"
}
Write-Host ''
Read-Host '按回车键关闭窗口' | Out-Null

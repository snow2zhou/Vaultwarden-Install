# Vaultwarden 离线部署包生成器 · 交互菜单（由 package.bat 调用）
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot

if ($args.Count -gt 0) {
  & "$dir\package-build.ps1" @args
  return
}

Write-Host '============================================'
Write-Host ' Vaultwarden - 离线部署包生成器'
Write-Host '============================================'
Write-Host ''
Write-Host '请选择生成方式：'
Write-Host '  1) 从配置文件生成（列出当前目录的 *.config）'
Write-Host '  2) 手动填入参数生成（逐项交互提问）'
Write-Host ''
$mode = Read-Host '请输入 1 或 2 [1]'
if (-not $mode) { $mode = '1' }
if ($mode -eq '2') {
  & "$dir\package-build.ps1" -Manual
  return
}
if ($mode -ne '1') {
  Write-Host '无效选择，已退出。'
  return
}

$configs = @(Get-ChildItem -Path $dir -Filter '*.config' -File | Sort-Object Name)
if ($configs.Count -eq 0) {
  Write-Host ''
  Write-Host '当前目录没有 *.config 文件。'
  Write-Host '请复制 package.config.example 为 package.config 并修改后重试，或选择模式 2 手动输入。'
  return
}

Write-Host ''
Write-Host '可用配置文件：'
for ($i = 0; $i -lt $configs.Count; $i++) {
  Write-Host "  $($i + 1)) $($configs[$i].Name)"
}
Write-Host ''
$pick = Read-Host '选择编号或直接输入配置文件路径 [1]'
if (-not $pick) { $pick = '1' }

$cfg = ''
if ($pick -match '^\d+$') {
  $n = [int]$pick
  if ($n -lt 1 -or $n -gt $configs.Count) {
    Write-Host "编号超出范围（有效 1-$($configs.Count)）"
    return
  }
  $cfg = $configs[$n - 1].FullName
} else {
  $cfg = $pick
}
if (-not (Test-Path $cfg)) {
  Write-Host "配置文件不存在：$cfg"
  return
}
Write-Host ''
Write-Host "==> 使用配置：$cfg"
& "$dir\package-build.ps1" -Config $cfg

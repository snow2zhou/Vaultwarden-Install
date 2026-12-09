# 离线构建准备：下载 web-vault + 生成 cargo vendor（需联网运行一次）
param(
  [string]$WebVaultVersion = 'v2026.10.1',
  [string]$BuildRoot = '',
  [switch]$UpdateLock,
  [switch]$RegenerateLock,
  [switch]$SkipWebVault,
  [switch]$SkipCargo
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'vw-common.ps1')
$dir = $PSScriptRoot
$cache = Join-Path $dir 'offline-cache'
$webDir = Join-Path $cache 'web-vault'
$vendorDir = Join-Path $cache 'cargo-vendor'
$vendorCfg = Join-Path $cache 'cargo-config.toml'
if (-not $BuildRoot) {
  $root = (Resolve-Path (Join-Path $dir '..\..')).Path
} else {
  if (-not (Test-Path (Join-Path $BuildRoot 'Cargo.toml'))) {
    throw "BuildRoot 无效（找不到 Cargo.toml）：$BuildRoot"
  }
  $root = (Resolve-Path $BuildRoot).Path
}
Write-Host "构建源码目录：$root"

New-Item -ItemType Directory -Force -Path $cache | Out-Null

if ($SkipWebVault) {
  Write-Host '==> 跳过 web-vault（已指定 -SkipWebVault）'
} elseif (Test-Path (Join-Path $webDir 'index.html')) {
  Write-Host "==> web-vault 已存在，跳过下载：$webDir"
} else {
  Write-Host "==> 下载 web-vault $WebVaultVersion ..."
  $tmp = Join-Path $env:TEMP "vw-web-$([guid]::NewGuid())"
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $tar = Join-Path $tmp 'web.tar.gz'
  $url = "https://github.com/dani-garcia/bw_web_builds/releases/download/$WebVaultVersion/bw_web_${WebVaultVersion}.tar.gz"
  Invoke-WebRequest -Uri $url -OutFile $tar
  tar -xzf $tar -C $tmp
  $src = Join-Path $tmp 'web-vault'
  if (-not (Test-Path $src)) {
    $hit = Get-ChildItem $tmp -Directory | Where-Object { $_.Name -like 'web-vault*' } | Select-Object -First 1
    if ($hit) { $src = $hit.FullName }
  }
  if (-not (Test-Path (Join-Path $src 'index.html'))) { throw 'web-vault 内容不完整（缺少 index.html）' }
  New-Item -ItemType Directory -Force -Path $webDir | Out-Null
  Copy-Item -Recurse -Force (Join-Path $src '*') $webDir
  Remove-Item -Recurse -Force $tmp
  Write-Host "   web-vault 已就绪：$webDir"
}

$winsw = Join-Path $cache 'WinSW-x64.exe'
if (-not (Test-Path $winsw)) {
  Write-Host '==> 下载 WinSW（Windows 服务包装器）...'
  $ProgressPreference = 'SilentlyContinue'
  Invoke-WebRequest -Uri 'https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe' -OutFile $winsw -TimeoutSec 60
  $ProgressPreference = 'Continue'
  Write-Host "   WinSW 已就绪：$winsw"
} else {
  Write-Host '==> WinSW 已存在，跳过下载'
}
Assert-WinSwExe $winsw

if (-not $SkipCargo) {
  if ($UpdateLock -or $RegenerateLock) {
    Push-Location $root
    try {
      if ($RegenerateLock) {
        Write-Host '==> 完整重建 Cargo.lock（可能升到与源码不兼容的版本）...'
        $p = Start-Process -FilePath 'cargo' -ArgumentList 'generate-lockfile' -NoNewWindow -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "cargo generate-lockfile 失败（退出码 $($p.ExitCode)）" }
      } else {
        Write-Host '==> 更新 Cargo.lock（保留现有版本，只增补新依赖）...'
        $p = Start-Process -FilePath 'cargo' -ArgumentList 'fetch' -NoNewWindow -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "cargo fetch 失败（退出码 $($p.ExitCode)）" }
      }
    } finally { Pop-Location }
  }
  Write-Host '==> 生成 cargo vendor ...'
  $outFile = Join-Path $env:TEMP "vw-vendor-out-$([guid]::NewGuid()).txt"
  $errFile = Join-Path $env:TEMP "vw-vendor-err-$([guid]::NewGuid()).txt"
  $proc = Start-Process -FilePath 'cargo' `
    -ArgumentList @('vendor', '--versioned-dirs', "`"$vendorDir`"") `
    -WorkingDirectory $root -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $outFile -RedirectStandardError $errFile
  $errText = Get-Content $errFile -Raw -ErrorAction SilentlyContinue
  if ($errText -match 'Blocking waiting for file lock') {
    Write-Host '   检测到其他 cargo 进程占用缓存锁，已等待其释放（属正常提示）'
  }
  if ($proc.ExitCode -ne 0) {
    throw "cargo vendor 失败（退出码 $($proc.ExitCode)）：$errText"
  }
  $text = Get-Content $outFile -Raw
  [System.IO.File]::WriteAllText($vendorCfg, $text, (New-Object System.Text.UTF8Encoding($false)))
  Remove-Item -Force $outFile, $errFile -ErrorAction SilentlyContinue
  Write-Host "   vendor 目录：$vendorDir"
  Write-Host "   vendor 配置：$vendorCfg"
}

Write-Host ''
Write-Host '离线准备完成。后续运行 package.bat 时会自动使用这些本地文件，不再联网下载。'

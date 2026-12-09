# 放到 Vaultwarden 源码根目录后双击运行：为这份源码准备离线依赖
# 通过 prepare-source-offline.bat 启动；也可命令行执行
param(
  [string]$CacheDir = '',
  [switch]$SkipLockUpdate,
  [switch]$RegenerateLock
)
$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
$noBom = New-Object System.Text.UTF8Encoding($false)

Write-Host '=============================================='
Write-Host ' Vaultwarden 源码离线依赖准备'
Write-Host " 源码目录：$src"
Write-Host '=============================================='

if (-not (Test-Path (Join-Path $src 'Cargo.toml'))) {
  throw '当前目录没有 Cargo.toml。请把本脚本复制到 Vaultwarden 源码根目录后再双击运行。'
}

if (-not $CacheDir) {
  $cur = $src
  for ($i = 0; $i -lt 5; $i++) {
    $cur = Split-Path -Parent $cur
    if (-not $cur) { break }
    if (Test-Path (Join-Path $cur 'cargo-vendor')) { $CacheDir = $cur; break }
  }
}
if (-not $CacheDir) {
  $CacheDir = Read-Host '请输入 offline-cache 目录路径（可把文件夹拖进窗口）'
}
if (-not $CacheDir) { throw '未指定 offline-cache 目录' }
$CacheDir = $CacheDir.Trim().Trim('"')
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null }
$CacheDir = (Resolve-Path $CacheDir).Path
$vendorDir = Join-Path $CacheDir 'cargo-vendor'
$vendorCfg = Join-Path $CacheDir 'cargo-config.toml'
New-Item -ItemType Directory -Force -Path $vendorDir | Out-Null

Write-Host "==> [1/4] 检查并注入 bundled feature ..."
$cargo = Join-Path $src 'Cargo.toml'
$t = [System.IO.File]::ReadAllText($cargo, $noBom)
$a = 'vendored_openssl = ["openssl/vendored"]'
if ($t.Contains('pg_bundled') -eq $false) {
  if ($t.Contains($a)) {
    $t = $t.Replace($a, $a + "`npg_bundled = [""dep:pq-sys""]`nmysql_bundled = [""dep:mysqlclient-sys""]")
    Write-Host '   已注入 pg_bundled / mysql_bundled'
  } else { Write-Host '   ! 未找到 vendored_openssl 锚点，跳过注入' }
}
if ($t -notmatch '(?m)^pq-sys\s*=') {
  $deps = "`npq-sys = { version = ""0.7.10"", features = [""bundled""], optional = true }" +
          "`nmysqlclient-sys = { version = ""0.5.5"", features = [""bundled""], optional = true }"
  $t2 = [regex]::Replace($t, '(?m)^(openssl\s*=\s*"[^"]+"[^\r\n]*)$', '$1' + $deps)
  if ($t2 -ne $t) {
    $t = $t2
    Write-Host '   已注入 pq-sys / mysqlclient-sys 依赖'
  } else { Write-Host '   ! 未找到 openssl 锚点，跳过依赖注入' }
}
[System.IO.File]::WriteAllText($cargo, $t, $noBom)

Write-Host "==> [2/4] 更新 Cargo.lock（需联网）..."
if ($SkipLockUpdate) {
  Write-Host '   已跳过（指定 -SkipLockUpdate）'
} elseif ($RegenerateLock) {
  Write-Host '   ! 完整重建 Cargo.lock（可能把依赖升到与源码不兼容的版本）'
  $p = Start-Process -FilePath 'cargo' -ArgumentList 'generate-lockfile' -WorkingDirectory $src -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "cargo generate-lockfile 失败（退出码 $($p.ExitCode)）" }
} else {
  $action = if (Test-Path (Join-Path $src 'Cargo.lock')) { 'fetch' } else { 'generate-lockfile' }
  Write-Host "   cargo $action（保留现有版本，只增补新依赖）"
  $p = Start-Process -FilePath 'cargo' -ArgumentList $action -WorkingDirectory $src -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "cargo $action 失败（退出码 $($p.ExitCode)）" }
}

Write-Host "==> [3/4] 生成 cargo vendor 到 $vendorDir ..."
$outFile = Join-Path $env:TEMP "vw-vendor-out-$([guid]::NewGuid()).txt"
$errFile = Join-Path $env:TEMP "vw-vendor-err-$([guid]::NewGuid()).txt"
$proc = Start-Process -FilePath 'cargo' `
  -ArgumentList @('vendor', '--versioned-dirs', "`"$vendorDir`"") `
  -WorkingDirectory $src -NoNewWindow -Wait -PassThru `
  -RedirectStandardOutput $outFile -RedirectStandardError $errFile
$errText = Get-Content $errFile -Raw -ErrorAction SilentlyContinue
if ($proc.ExitCode -ne 0) { throw "cargo vendor 失败（退出码 $($proc.ExitCode)）：$errText" }
$configText = Get-Content $outFile -Raw
[System.IO.File]::WriteAllText($vendorCfg, $configText, $noBom)
Remove-Item -Force $outFile, $errFile -ErrorAction SilentlyContinue

Write-Host '==> [4/4] 完成！'
Write-Host "   vendor 目录：$vendorDir"
Write-Host "   vendor 配置：$vendorCfg"
Write-Host '   构建时请在配置中设置：'
Write-Host "   VaultwardenSourceDir=$src"
Write-Host '   UseFetchedVersions='  # 手动设版本时留空

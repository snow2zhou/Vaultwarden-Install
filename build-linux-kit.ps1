# Windows 端：生成 Linux 离线构建包（zip），上传到 Linux 后运行里面的 build-offline.sh
param(
  [string]$Config = '',
  [string]$SourceDir = '',
  [string]$VendorDir = '',
  [string]$WebVaultDir = '',
  [string]$ScriptsDir = '',
  [string]$OutDir = '',
  [switch]$Manual
)
$ErrorActionPreference = 'Stop'
$kitRoot = $PSScriptRoot
Set-Location $kitRoot
$noBom = New-Object System.Text.UTF8Encoding($false)
if (-not $ScriptsDir) {
  if (Test-Path (Join-Path $kitRoot 'vw-common.sh')) { $ScriptsDir = $kitRoot }
  else { $ScriptsDir = Join-Path $kitRoot '..\deploy' }
}
if (-not $OutDir) { $OutDir = Join-Path $kitRoot 'dist' }

$cfg = @{}
if (-not $Config -and -not $Manual) {
  Write-Host '=============================================='
  Write-Host ' Vaultwarden Linux 构建包生成方式'
  Write-Host '=============================================='
  Write-Host '  1) 从配置文件生成（列出当前目录 *.config）'
  Write-Host '  2) 手动填入参数'
  $mode = Read-Host '请选择 1 或 2 [1]'
  if (-not $mode) { $mode = '1' }
  if ($mode -eq '2') { $Manual = $true }
}
if ($Manual) {
  $cfg['Version'] = Read-Host '版本号 [1.0.0]'
  if (-not $cfg['Version']) { $cfg['Version'] = '1.0.0' }
  $cfg['DbFeatures'] = Read-Host '数据库 feature（sqlite/mysql/postgresql）[sqlite]'
  if (-not $cfg['DbFeatures']) { $cfg['DbFeatures'] = 'sqlite' }
  $cfg['CargoProfile'] = Read-Host 'Cargo profile [release-low]'
  if (-not $cfg['CargoProfile']) { $cfg['CargoProfile'] = 'release-low' }
  $cfg['VaultwardenSourceDir'] = Read-Host 'Vaultwarden 源码目录（可拖入）'
  $cfg['LinuxInstallPath'] = Read-Host 'Linux 程序目录 [/opt/vaultwarden]'
  $cfg['LinuxDataPath'] = Read-Host 'Linux 数据目录 [/var/lib/vaultwarden]'
  $cfg['ServiceName'] = Read-Host '服务名 [Vaultwarden]'
  $cfg['RunUser'] = Read-Host '运行用户 [vaultwarden]'
  $cfg['Address'] = Read-Host '监听地址 [127.0.0.1]'
  $cfg['Port'] = Read-Host '监听端口 [8000]'
  $cfg['Domain'] = Read-Host '对外访问地址 [http://localhost:8000]'
} else {
  if (-not $Config) {
    $configs = @(Get-ChildItem -Path $kitRoot -Filter '*.config' -File | Sort-Object Name)
    if ($configs.Count -eq 0) { throw "当前目录没有 *.config：$kitRoot" }
    Write-Host '可用配置：'
    for ($i = 0; $i -lt $configs.Count; $i++) { Write-Host "  $($i + 1)) $($configs[$i].Name)" }
    $pick = Read-Host '选择编号或直接输入路径 [1]'
    if (-not $pick) { $pick = '1' }
    if ($pick -match '^\d+$') {
      $n = [int]$pick
      if ($n -lt 1 -or $n -gt $configs.Count) { throw "编号超出范围（1-$($configs.Count)）" }
      $Config = $configs[$n - 1].FullName
    } else { $Config = $pick }
  }
  if (-not (Test-Path $Config)) { throw "配置文件不存在：$Config" }
  Write-Host "==> 使用配置：$Config"
  foreach ($line in (Get-Content $Config -Encoding UTF8)) {
    if ($line -match '^\s*#') { continue }
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') { $cfg[$Matches[1]] = $Matches[2] }
  }
}
function Vw([string]$key, [string]$default) {
  if ($cfg.ContainsKey($key) -and $cfg[$key]) { return [string]$cfg[$key] }
  return $default
}

if (-not $SourceDir) {
  $candidate = Vw 'VaultwardenSourceDir' ''
  if ($candidate -and (Test-Path (Join-Path $candidate 'Cargo.toml'))) { $SourceDir = $candidate }
}
if (-not $SourceDir -or -not (Test-Path (Join-Path $SourceDir 'Cargo.toml'))) {
  throw "请设置 VaultwardenSourceDir，或用 -SourceDir 指定已解压的 Vaultwarden 源码目录"
}
if (-not $VendorDir) {
  $localVendorDir = Join-Path $kitRoot 'offline-cache\cargo-vendor'
  if (Test-Path $localVendorDir) { $VendorDir = $localVendorDir }
  else { $VendorDir = Join-Path $kitRoot '..\deploy\offline-cache\cargo-vendor' }
}
if (-not $WebVaultDir) {
  $localWebVaultDir = Join-Path $kitRoot 'offline-cache\web-vault'
  if (Test-Path (Join-Path $localWebVaultDir 'index.html')) { $WebVaultDir = $localWebVaultDir }
  else { $WebVaultDir = Join-Path $kitRoot '..\deploy\offline-cache\web-vault' }
}
if (-not (Test-Path $VendorDir)) {
  throw "cargo vendor 目录不存在：$VendorDir。请先运行 prepare-offline.ps1，或用 -VendorDir 指定目录。"
}
$vendorMark = Get-ChildItem -Path $VendorDir -Recurse -Filter '.cargo-checksum.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $vendorMark) {
  throw "cargo vendor 目录为空或不完整：$VendorDir。请先运行 prepare-offline.ps1，或用 -VendorDir 指定目录。"
}
if (-not (Test-Path (Join-Path $WebVaultDir 'index.html'))) {
  throw "web-vault 不存在：$WebVaultDir。请先运行 prepare-offline.ps1，或用 -WebVaultDir 指定包含 index.html 的目录。"
}

$version = (Vw 'Version' '').Trim().TrimStart('v')
if (-not $version) {
  $cargoToml = Join-Path $SourceDir 'Cargo.toml'
  if (Test-Path -LiteralPath $cargoToml) {
    $hit = Select-String -LiteralPath $cargoToml -Pattern '^\s*version\s*=\s*"([^"]+)"' | Select-Object -First 1
    if ($hit) { $version = $hit.Matches[0].Groups[1].Value }
  }
}
if (-not $version) { $version = '1.0.0' }
$version = $version.TrimStart('v') -replace '[^\w\.\-]', '-'
$name = [System.IO.Path]::GetFileNameWithoutExtension($Config) -replace '(?i)^package-', ''
if (-not $name) { $name = 'linux' }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stage = Join-Path $OutDir "Vaultwarden-Linux-BuildKit-$name-$version-$stamp"
Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Write-Host '==> 复制源码 / vendor / web-vault ...'
robocopy $SourceDir (Join-Path $stage 'source') /E /XD target .git /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "复制源码失败（robocopy $LASTEXITCODE）" }
robocopy $VendorDir (Join-Path $stage 'cargo-vendor') /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "复制 vendor 失败（robocopy $LASTEXITCODE）" }
robocopy $WebVaultDir (Join-Path $stage 'web-vault') /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "复制 web-vault 失败（robocopy $LASTEXITCODE）" }

$cacheRoot = Join-Path $kitRoot 'offline-cache'
if (-not (Test-Path $cacheRoot)) { $cacheRoot = Join-Path $kitRoot '..\deploy\offline-cache' }
$cmakePkg = Get-ChildItem -Path $cacheRoot -Filter 'cmake-*-linux-x86_64.tar.gz' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if ($cmakePkg) {
  New-Item -ItemType Directory -Force -Path (Join-Path $stage 'buildtools') | Out-Null
  Copy-Item -Force $cmakePkg.FullName (Join-Path $stage "buildtools\$($cmakePkg.Name)")
  Write-Host "   已把 CMake 安装包纳入构建包：$($cmakePkg.Name)"
} else {
  Write-Host '   ! offline-cache 中未找到 cmake-*-linux-x86_64.tar.gz，目标机离线时需另行准备'
}

Write-Host '==> 复制脚本并生成配置 ...'
foreach ($f in @('vw-common.sh','install.sh','update.sh','uninstall.sh','reinstall.sh','restore-backup.sh','reset-admin-password.sh')) {
  Copy-Item -Force (Join-Path $ScriptsDir $f) (Join-Path $stage $f)
}
Copy-Item -Force (Join-Path $kitRoot 'build-offline.sh') (Join-Path $stage 'build-offline.sh')
Copy-Item -Force (Join-Path $kitRoot 'prepare-toolchain.sh') (Join-Path $stage 'prepare-toolchain.sh')
Copy-Item -Force (Join-Path $kitRoot 'prepare-buildtools.sh') (Join-Path $stage 'prepare-buildtools.sh')
Copy-Item -Force (Join-Path $kitRoot 'README.md') (Join-Path $stage 'README.md')
Copy-Item -Force (Join-Path $kitRoot 'QUICKSTART.md') (Join-Path $stage 'QUICKSTART.md')

$buildCfg = @(
  '# Linux 离线构建参数（由 package.config 生成）',
  "Version=$version",
  "DbFeatures=$(Vw 'DbFeatures' 'sqlite')",
  "CargoProfile=$(Vw 'CargoProfile' 'release-low')",
  "CargoJobs=$(Vw 'CargoJobs' '')",
  "ServiceName=$(Vw 'ServiceName' 'Vaultwarden')",
  "RunUser=$(Vw 'RunUser' 'vaultwarden')"
)
[System.IO.File]::WriteAllText((Join-Path $stage 'build.config'), (($buildCfg -join "`n") + "`n"), $noBom)

$deployCfg = @(
  '# Linux 部署配置（由 package.config 生成）',
  "LinuxInstallPath=$(Vw 'LinuxInstallPath' '/opt/vaultwarden')",
  "LinuxDataPath=$(Vw 'LinuxDataPath' '/var/lib/vaultwarden')",
  "LinuxBackupPath=$(Vw 'LinuxBackupPath' '/opt/vaultwarden-backup')",
  "ServiceName=$(Vw 'ServiceName' 'Vaultwarden')",
  "RunUser=$(Vw 'RunUser' 'vaultwarden')",
  "Address=$(Vw 'Address' '127.0.0.1')",
  "Port=$(Vw 'Port' '8000')",
  "Domain=$(Vw 'Domain' 'http://localhost:8000')"
)
[System.IO.File]::WriteAllText((Join-Path $stage 'deploy.config'), (($deployCfg -join "`n") + "`n"), $noBom)
$installCfg = $deployCfg + @(
  '',
  "DbType=$(Vw 'DbType' 'sqlite')",
  "DbSqlitePath=$(Vw 'DbSqlitePath' '')",
  "DbHost=$(Vw 'DbHost' '')",
  "DbPort=$(Vw 'DbPort' '')",
  "DbName=$(Vw 'DbName' 'vaultwarden')",
  "DbUser=$(Vw 'DbUser' 'vaultwarden')",
  "DbPassword=$(Vw 'DbPassword' '')"
)
[System.IO.File]::WriteAllText((Join-Path $stage 'install-linux.config'), (($installCfg -join "`n") + "`n"), $noBom)

$archive = if ((Vw 'ArchiveFormat' 'tar.gz') -eq 'zip') { "$stage.zip" } else { "$stage.tar.gz" }
Remove-Item -Force $archive -ErrorAction SilentlyContinue
Write-Host "==> 压缩中（格式: $([System.IO.Path]::GetExtension($archive))）..."
if ($archive.EndsWith('.zip')) {
  $safeTime = Get-Date '2020-01-01 00:00:00'
  Get-ChildItem -Path $stage -Recurse -Force | ForEach-Object {
    try {
      if ($_.LastWriteTime -lt (Get-Date '1980-01-01') -or $_.LastWriteTime -gt (Get-Date '2107-12-31')) {
        $_.LastWriteTime = $safeTime
      }
    } catch { }
  }
  Compress-Archive -Path $stage -DestinationPath $archive -Force
} else {
  & tar.exe -czf "$archive" -C (Split-Path -Parent $stage) (Split-Path -Leaf $stage)
  if ($LASTEXITCODE -ne 0) { throw "tar.gz 压缩失败（退出码 $LASTEXITCODE）" }
}
Write-Host ''
Write-Host "完成：$archive"
Write-Host '上传到 Linux 后：tar -xzf <包> && cd <目录> && chmod +x build-offline.sh && ./build-offline.sh'

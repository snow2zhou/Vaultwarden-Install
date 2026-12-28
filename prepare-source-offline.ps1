# 放到 Vaultwarden 源码根目录后双击运行：为这份源码准备离线依赖
# 通过 prepare-source-offline.bat 启动；也可命令行执行
param(
  [string]$CacheDir = '',
  [string]$Mirror = '',
  [switch]$Manual,
  [switch]$SkipLockUpdate,
  [switch]$RegenerateLock,
  [switch]$ForceVendor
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

$autoDetected = $false
if (-not $CacheDir) {
  # 自动识别 offline-cache：从源码目录向上查找（最多 10 层）
  # 优先按目录名 offline-cache 识别，其次按缓存标记（cargo-vendor / cargo-config.toml / web-vault）
  $markers = @('cargo-vendor', 'cargo-config.toml', 'web-vault')
  $cur = $src
  for ($i = 0; $i -lt 10; $i++) {
    $parent = Split-Path -Parent $cur
    if (-not $parent -or $parent -eq $cur) { break }
    if ((Split-Path -Leaf $parent) -ieq 'offline-cache') { $CacheDir = $parent; break }
    foreach ($m in $markers) {
      if (Test-Path (Join-Path $parent $m)) { $CacheDir = $parent; break }
    }
    if ($CacheDir) { break }
    $cur = $parent
  }
}
if (-not $CacheDir) {
  # 源码目录不在 offline-cache 内时，再找同级的 offline-cache
  $cur = $src
  for ($i = 0; $i -lt 10; $i++) {
    $parent = Split-Path -Parent $cur
    if (-not $parent -or $parent -eq $cur) { break }
    $sibling = Join-Path $parent 'offline-cache'
    if (Test-Path $sibling) { $CacheDir = $sibling; break }
    $cur = $parent
  }
}
if ($CacheDir) { $autoDetected = $true }
if ($autoDetected) { Write-Host "==> 自动识别 offline-cache 目录：$CacheDir" }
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

# 查找 cargo.exe：优先 PATH，其次 Rust 默认安装位置（Start-Process 不依赖当前 PATH）
function Resolve-VwCargoExe {
  $cmd = Get-Command 'cargo' -CommandType Application -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $candidates = @()
  if ($env:CARGO_HOME) { $candidates += (Join-Path $env:CARGO_HOME 'bin\cargo.exe') }
  if ($env:USERPROFILE) { $candidates += (Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe') }
  if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Rust\.cargo\bin\cargo.exe') }
  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c)) { return $c }
  }
  return ''
}

# 按本机路径写完整 vendor 配置：除 crates.io 外，还要替换 Cargo.lock 中的 git 依赖
function Write-VendorConfig {
  param([string]$Path, [string]$Directory, [string]$LockFile)
  $dirText = $Directory.Replace('\', '/').TrimEnd('/')
  $lines = @()
  $lines += '[source.crates-io]'
  $lines += 'replace-with = "vendored-sources"'
  $seen = @{}
  if ($LockFile -and (Test-Path -LiteralPath $LockFile)) {
    foreach ($line in (Get-Content -LiteralPath $LockFile -Encoding UTF8)) {
      if ($line -notmatch '^source = "(git\+[^"]+)"') { continue }
      $sourceId = $Matches[1]
      if ($seen.ContainsKey($sourceId)) { continue }
      $seen[$sourceId] = $true
      $rest = $sourceId -replace '^git\+', ''
      $query = ''
      $hashIdx = $rest.IndexOf('#')
      if ($hashIdx -ge 0) { $rest = $rest.Substring(0, $hashIdx) }
      $qIdx = $rest.IndexOf('?')
      if ($qIdx -ge 0) {
        $query = $rest.Substring($qIdx + 1)
        $url = $rest.Substring(0, $qIdx)
      } else {
        $url = $rest
      }
      $lines += ''
      $lines += ('[source."' + $sourceId + '"]')
      $lines += ('git = "' + $url + '"')
      if ($query) {
        foreach ($part in ($query -split '&')) {
          if (-not $part) { continue }
          $eq = $part.IndexOf('=')
          if ($eq -gt 0) {
            $lines += ($part.Substring(0, $eq) + ' = "' + $part.Substring($eq + 1) + '"')
          }
        }
      }
      $lines += 'replace-with = "vendored-sources"'
    }
  }
  $lines += ''
  $lines += '[source.vendored-sources]'
  $lines += ('directory = "' + $dirText + '"')
  [System.IO.File]::WriteAllText($Path, (($lines -join "`n") + "`n"), $noBom)
}

function Test-VendorGitComplete {
  param([string]$Directory, [string]$LockFile)
  if (-not (Test-Path -LiteralPath $LockFile)) { return $true }
  $lines = @(Get-Content -LiteralPath $LockFile -Encoding UTF8)
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -notmatch '^name = "([^"]+)"') { continue }
    $pkg = $Matches[1]
    $ver = ''
    $isGit = $false
    $limit = [Math]::Min($i + 8, $lines.Count)
    for ($j = $i + 1; $j -lt $limit; $j++) {
      $l = $lines[$j]
      if ($l -match '^\[\[package\]\]') { break }
      if ($l -match '^version = "([^"]+)"') { $ver = $Matches[1] }
      elseif ($l -match '^source = "git\+') { $isGit = $true }
    }
    if ($isGit -and $ver) {
      if (-not (Test-Path -LiteralPath (Join-Path $Directory "$pkg-$ver")) -and
          -not (Test-Path -LiteralPath (Join-Path $Directory $pkg))) {
        return $false
      }
    }
  }
  return $true
}

# 镜像源：rsproxy / ustc / sjtu / tuna，也可直接填 sparse+... 索引 URL；off 强制官方源
if (-not $Mirror) { $Mirror = [string]$env:VW_CARGO_MIRROR }
$mirrorUrls = @{
  rsproxy = 'sparse+https://rsproxy.cn/index/'
  ustc    = 'sparse+https://mirrors.ustc.edu.cn/crates.io-index/'
  sjtu    = 'sparse+https://mirror.sjtu.edu.cn/crates.io-index/'
  tuna    = 'sparse+https://mirrors.tuna.tsinghua.edu.cn/crates.io-index/'
}
if ($Mirror -and $Mirror -ine 'off') {
  $key = $Mirror.Trim().ToLowerInvariant()
  $index = if ($mirrorUrls.ContainsKey($key)) { $mirrorUrls[$key] } else { $Mirror.Trim() }
  $env:CARGO_REGISTRIES_CRATES_IO_INDEX = $index
  Write-Host "==> 使用 crates.io 镜像：$index"
} elseif ($Mirror -ieq 'off') {
  $env:CARGO_REGISTRIES_CRATES_IO_INDEX = 'sparse+https://index.crates.io/'
  Write-Host '==> 强制使用官方 sparse 源'
}
$env:CARGO_NET_RETRY = '5'

# 已有可用 vendor（非空且配置不旧于 Cargo.lock）时，跳过联网下载和逐包解包
$vendorItems = @(Get-ChildItem -LiteralPath $vendorDir -Directory -ErrorAction SilentlyContinue)
if ($Manual) {
  Write-Host '==> 手动模式：不执行任何联网 cargo 命令'
  if ($vendorItems.Count -eq 0) {
    throw "手动模式需要在 $vendorDir 中事先放好 cargo-vendor（可从另一台机器复制），然后重新运行。"
  }
  $skipNetwork = $true
} else {
  $lock = Join-Path $src 'Cargo.lock'
  $cfgTime = if (Test-Path $vendorCfg) { (Get-Item $vendorCfg).LastWriteTime } else { [datetime]::MinValue }
  $lockTime = if (Test-Path $lock) { (Get-Item $lock).LastWriteTime } else { [datetime]::MaxValue }
  $gitComplete = Test-VendorGitComplete $vendorDir $lock
  if (-not $gitComplete) { Write-Host '==> vendor 缺少 Cargo.lock 中的 Git 依赖，将联网补齐 ...' }
  $skipNetwork = -not $ForceVendor -and $vendorItems.Count -gt 0 -and (Test-Path $vendorCfg) -and $cfgTime -ge $lockTime -and $gitComplete
  if ($skipNetwork) { Write-Host '==> 检测到已有 vendor 且新于 Cargo.lock，跳过下载与解包' }
}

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

$cargoExe = Resolve-VwCargoExe
if (-not $skipNetwork -and -not $cargoExe) {
  throw '未找到 cargo.exe。请先安装 Rust（https://rustup.rs/），或把 %USERPROFILE%\.cargo\bin 加入 PATH；若只是从其他电脑复制完整 cargo-vendor，请运行 prepare-source-offline-manual.bat。'
}

if ($skipNetwork) {
  Write-Host '==> [2/4] 跳过 Cargo.lock 联网更新（已有 vendor）'
  Write-Host '==> [3/4] 按本机路径写入 vendor 配置'
  Write-VendorConfig -Path $vendorCfg -Directory $vendorDir -LockFile (Join-Path $src 'Cargo.lock')
} else {
Write-Host "==> [2/4] 更新 Cargo.lock（需联网）..."
if ($SkipLockUpdate) {
  Write-Host '   已跳过（指定 -SkipLockUpdate）'
} elseif ($RegenerateLock) {
  Write-Host '   ! 完整重建 Cargo.lock（可能把依赖升到与源码不兼容的版本）'
  $p = Start-Process -FilePath $cargoExe -ArgumentList 'generate-lockfile' -WorkingDirectory $src -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "cargo generate-lockfile 失败（退出码 $($p.ExitCode)）" }
} else {
  $action = if (Test-Path (Join-Path $src 'Cargo.lock')) { 'fetch' } else { 'generate-lockfile' }
  Write-Host "   cargo $action（保留现有版本，只增补新依赖）"
  $p = Start-Process -FilePath $cargoExe -ArgumentList $action -WorkingDirectory $src -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "cargo $action 失败（退出码 $($p.ExitCode)）" }
}

Write-Host "==> [3/4] 生成 cargo vendor 到 $vendorDir ..."
$outFile = Join-Path $env:TEMP "vw-vendor-out-$([guid]::NewGuid()).txt"
$errFile = Join-Path $env:TEMP "vw-vendor-err-$([guid]::NewGuid()).txt"
$proc = Start-Process -FilePath $cargoExe `
  -ArgumentList @('vendor', '--versioned-dirs', "`"$vendorDir`"") `
  -WorkingDirectory $src -NoNewWindow -Wait -PassThru `
  -RedirectStandardOutput $outFile -RedirectStandardError $errFile
$errText = Get-Content $errFile -Raw -ErrorAction SilentlyContinue
if ($proc.ExitCode -ne 0) { throw "cargo vendor 失败（退出码 $($proc.ExitCode)）：$errText" }
Write-VendorConfig -Path $vendorCfg -Directory $vendorDir -LockFile (Join-Path $src 'Cargo.lock')
Remove-Item -Force $outFile, $errFile -ErrorAction SilentlyContinue
}

Write-Host '==> [4/4] 完成！'
if ($Manual) { Write-Host '   手动模式：未执行联网下载' }
Write-Host "   vendor 目录：$vendorDir"
Write-Host "   vendor 配置：$vendorCfg"
Write-Host '   构建时请在配置中设置：'
Write-Host "   VaultwardenSourceDir=$src"
Write-Host '   UseFetchedVersions='  # 手动设版本时留空

# 拉取最新版 Vaultwarden 源码与 web-vault 到离线缓存目录（需联网运行一次）
param(
  [string]$SourceDir = '',
  [string]$WebVaultDir = '',
  [switch]$UseMatchedWebVault,
  [switch]$NoPatchCargo
)
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
$cache = Join-Path $dir 'offline-cache'
if (-not $SourceDir) { $SourceDir = Join-Path $cache 'vaultwarden-src' }
if (-not $WebVaultDir) { $WebVaultDir = Join-Path $cache 'web-vault' }
$noBom = New-Object System.Text.UTF8Encoding($false)
$headers = @{ 'User-Agent' = 'vaultwarden-offline-packager' }

function Get-LatestTag([string]$repo) {
  $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers $headers
  if (-not $rel.tag_name) { throw "无法获取 $repo 的最新版本 tag" }
  return [string]$rel.tag_name
}
function Patch-Cargo([string]$src) {
  if ($NoPatchCargo) { return }
  $p = Join-Path $src 'Cargo.toml'
  if (-not (Test-Path $p)) { throw "源码缺少 Cargo.toml：$src" }
  $t = [System.IO.File]::ReadAllText($p, $noBom)
  $a = 'vendored_openssl = ["openssl/vendored"]'
  if ($t.Contains('pg_bundled') -eq $false) {
    if ($t.Contains($a)) {
      $t = $t.Replace($a, $a + "`npg_bundled = [""dep:pq-sys""]`nmysql_bundled = [""dep:mysqlclient-sys""]")
    } else { Write-Host '   ! 未找到 vendored_openssl 锚点，跳过 feature 注入' }
  }
  if ($t -notmatch '(?m)^pq-sys\s*=') {
    $deps = "`npq-sys = { version = ""0.7.10"", features = [""bundled""], optional = true }" +
            "`nmysqlclient-sys = { version = ""0.5.5"", features = [""bundled""], optional = true }"
    $t2 = [regex]::Replace($t, '(?m)^(openssl\s*=\s*"[^"]+"[^\r\n]*)$', '$1' + $deps)
    if ($t2 -ne $t) { $t = $t2 } else { Write-Host '   ! 未找到 openssl 锚点，跳过依赖注入' }
  }
  [System.IO.File]::WriteAllText($p, $t, $noBom)
  Write-Host '   已注入 pg_bundled / mysql_bundled（如原本没有）'
}

Write-Host '==> 查询最新版本 ...'
$srcTag = Get-LatestTag 'dani-garcia/vaultwarden'
$webTag = Get-LatestTag 'dani-garcia/bw_web_builds'
Write-Host "   Vaultwarden: $srcTag | web-vault: $webTag"

New-Item -ItemType Directory -Force -Path $cache, $SourceDir | Out-Null
$tmp = Join-Path $env:TEMP "vw-fetch-$([guid]::NewGuid())"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

Write-Host "==> 下载 Vaultwarden 源码 $srcTag ..."
$srcTar = Join-Path $tmp 'src.tar.gz'
Invoke-WebRequest -Uri "https://github.com/dani-garcia/vaultwarden/archive/refs/tags/$srcTag.tar.gz" -OutFile $srcTar
tar -xzf $srcTar -C $tmp
$extracted = Get-ChildItem $tmp -Directory | Where-Object { $_.Name -like 'vaultwarden*' } | Select-Object -First 1
if (-not $extracted) { throw 'Vaultwarden 源码解压失败' }
$dest = Join-Path $SourceDir $srcTag
Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
Move-Item -Path $extracted.FullName -Destination $dest
Patch-Cargo $dest
Write-Host "   源码目录：$dest"

if ($UseMatchedWebVault) {
  $df = Join-Path $dest 'docker\Dockerfile.debian'
  if (Test-Path $df) {
    $m = [regex]::Match((Get-Content $df -Raw), 'docker\.io/vaultwarden/web-vault:v([0-9][0-9.]*)')
    if ($m.Success) {
      $webTag = 'v' + $m.Groups[1].Value
      Write-Host "   按 Vaultwarden 源码指定的 web-vault：$webTag"
    } else {
      Write-Host '   ! 未在 Dockerfile 中找到 web-vault 版本，仍用最新版'
    }
  } else {
    Write-Host '   ! 未找到 docker/Dockerfile.debian，仍用最新版'
  }
}

Write-Host "==> 下载 web-vault $webTag ..."
$webTar = Join-Path $tmp 'web.tar.gz'
Invoke-WebRequest -Uri "https://github.com/dani-garcia/bw_web_builds/releases/download/$webTag/bw_web_${webTag}.tar.gz" -OutFile $webTar
$webTmp = Join-Path $tmp 'web'
New-Item -ItemType Directory -Force -Path $webTmp | Out-Null
tar -xzf $webTar -C $webTmp
$webSrc = Join-Path $webTmp 'web-vault'
if (-not (Test-Path $webSrc)) {
  $hit = Get-ChildItem $webTmp -Directory | Where-Object { $_.Name -like 'web-vault*' } | Select-Object -First 1
  if ($hit) { $webSrc = $hit.FullName }
}
if (-not (Test-Path (Join-Path $webSrc 'index.html'))) { throw 'web-vault 内容不完整' }
New-Item -ItemType Directory -Force -Path $WebVaultDir | Out-Null
Copy-Item -Recurse -Force (Join-Path $webSrc '*') $WebVaultDir
Write-Host "   web-vault 目录：$WebVaultDir"
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue

$info = [ordered]@{ vaultwarden = $srcTag; webvault = $webTag; sourceDir = $dest; webVaultDir = $WebVaultDir }
$info | ConvertTo-Json | ForEach-Object { [System.IO.File]::WriteAllText((Join-Path $cache 'versions.json'), $_, $noBom) }
Write-Host ''
Write-Host '完成。构建时请在配置中设置：'
Write-Host "  VaultwardenSourceDir=$dest"
Write-Host "  UseFetchedVersions=1"

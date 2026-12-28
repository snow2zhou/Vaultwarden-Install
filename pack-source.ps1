# 打包当前源码/脚本/配置 + Git 历史，便于复制到另一台电脑继续开发
param(
  [string]$OutDir = '',
  [ValidateSet('zip', 'tar.gz')][string]$Format = 'zip',
  [switch]$IncludeOfflineCache,
  [switch]$IncludeArtifacts,
  [switch]$IncludeDist,
  [switch]$NoGit
)
$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $repo 'dist' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stageName = "Vaultwarden-Source-$stamp"
$stageRoot = Join-Path $env:TEMP "vw-src-pack-$([guid]::NewGuid().ToString('N'))"
$stage = Join-Path $stageRoot $stageName
New-Item -ItemType Directory -Force -Path $stage | Out-Null

$inGit = $false
if (-not $NoGit) {
  $inside = & git -C $repo rev-parse --is-inside-work-tree 2>$null
  $inGit = ($LASTEXITCODE -eq 0 -and $inside -eq 'true')
}

$skipTop = @()
if (-not $IncludeOfflineCache) { $skipTop += 'offline-cache' }
if (-not $IncludeArtifacts) { $skipTop += 'artifacts' }
if (-not $IncludeDist) { $skipTop += 'dist' }
$skipAny = @('target', 'bin', 'obj', '.vs', '.git')

if ($inGit) {
  $OutputEncoding = [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
  $tracked = @(((& git -C $repo ls-files -z) -join "`0") -split "`0" | Where-Object { $_ })
  $untracked = @(((& git -C $repo ls-files --others --exclude-standard -z) -join "`0") -split "`0" | Where-Object { $_ })
  $untrackedSet = @{}
  foreach ($rel in $untracked) { $untrackedSet[$rel] = $true }
  foreach ($rel in @($tracked) + @($untracked)) {
    $parts = $rel -split '/'
    if ($untrackedSet.ContainsKey($rel)) {
      if ($skipTop -contains $parts[0]) { continue }
      $skip = $false
      foreach ($p in $parts) { if ($skipAny -contains $p) { $skip = $true; break } }
      if ($skip) { continue }
    }
    $srcFile = Join-Path $repo $rel
    if (-not (Test-Path -LiteralPath $srcFile)) { continue }
    $dstFile = Join-Path $stage $rel
    $dstDir = Split-Path -Parent $dstFile
    if ($dstDir -and -not (Test-Path -LiteralPath $dstDir)) {
      New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
    }
    Copy-Item -Force -LiteralPath $srcFile -Destination $dstFile
  }
} else {
  $excludeDirs = @('.git', 'target', 'bin', 'obj', '.vs')
  foreach ($d in $skipTop) { $excludeDirs += (Join-Path $repo $d) }
  $rcArgs = @($repo, $stage, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD') + $excludeDirs +
            @('/XF', '*.log', '*.user', '*.suo', '*.userosscache')
  & robocopy @rcArgs | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "复制工作区失败（robocopy $LASTEXITCODE）" }
}

if ($inGit) {
  $bundle = Join-Path $stage 'git-history.bundle'
  Write-Host '==> 导出 Git 历史包 ...'
  & git -C $repo bundle create $bundle --all
  if ($LASTEXITCODE -ne 0) { throw 'git bundle create 失败' }
  $branch = (& git -C $repo branch --show-current).Trim()
  if (-not $branch) { $branch = 'main' }
  $head = (& git -C $repo rev-parse HEAD).Trim()
  $meta = @("Branch=$branch", "Head=$head")
  $remotes = & git -C $repo remote -v 2>$null
  foreach ($line in @($remotes)) {
    if ($line -match '^(\S+)\s+(\S+)\s+\(fetch\)$') {
      $url = $Matches[2] -replace '://[^/@]+@', '://***@'
      $meta += ("Remote=$($Matches[1])`t$url")
    }
  }
  [System.IO.File]::WriteAllLines((Join-Path $stage 'git-restore.txt'), [string[]]$meta, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "   分支: $branch | HEAD: $head"
} else {
  Write-Host '! 未检测到 Git 仓库，跳过 Git 历史导出（可用 -NoGit 显式跳过）'
}

$archive = Join-Path $OutDir "$stageName.$Format"
if ($Format -eq 'tar.gz') {
  if (Test-Path -LiteralPath $archive) { Remove-Item -Force $archive }
  & tar.exe -czf $archive -C $stageRoot $stageName
  if ($LASTEXITCODE -ne 0) { throw "tar 打包失败（$LASTEXITCODE）" }
} else {
  if (Test-Path -LiteralPath $archive) { Remove-Item -Force $archive }
  Compress-Archive -Path $stage -DestinationPath $archive -Force
}
Remove-Item -Recurse -Force $stageRoot
Write-Host ''
Write-Host '==> 源码打包完成'
Write-Host "   压缩包：$archive"
Write-Host '   复制到其他电脑解压后，进入解压目录运行 restore-git-history.bat（或 .sh）还原 Git 历史。'

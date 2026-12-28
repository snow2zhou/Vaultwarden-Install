# 在解压后的源码包目录中运行：还原 Git 历史，保留当前工作区内容
param([switch]$Force)
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
Set-Location $dir

$bundle = Join-Path $dir 'git-history.bundle'
if (-not (Test-Path -LiteralPath $bundle)) { throw "未找到 Git 历史包：$bundle" }
$metaFile = Join-Path $dir 'git-restore.txt'
if (-not (Test-Path -LiteralPath $metaFile)) { throw "未找到 Git 元数据：$metaFile" }

$gitDir = Join-Path $dir '.git'
if (Test-Path -LiteralPath $gitDir) {
  if (-not $Force) { throw '当前目录已存在 .git；如要重建请加 -Force（会删除现有 .git）。' }
  Remove-Item -Recurse -Force $gitDir
}

Write-Host '==> 初始化 Git 仓库并从 git-history.bundle 还原历史 ...'
& git init -q
if ($LASTEXITCODE -ne 0) { & git init; if ($LASTEXITCODE -ne 0) { throw 'git init 失败' } }
& git fetch -q $bundle '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*'
if ($LASTEXITCODE -ne 0) { throw 'git fetch 失败' }

$meta = @{}
$remotes = @()
foreach ($line in (Get-Content -LiteralPath $metaFile -Encoding UTF8)) {
  if ($line -match '^([^=]+)=(.*)$') {
    $key = $Matches[1]
    if ($key -eq 'Remote') { $remotes += ($Matches[2] -split "`t", 2) }
    else { $meta[$key] = $Matches[2] }
  }
}
$branch = if ($meta.ContainsKey('Branch') -and $meta['Branch']) { $meta['Branch'] } else { 'main' }
$ref = "refs/remotes/origin/$branch"
if (-not (& git show-ref --verify --quiet $ref)) {
  $first = & git for-each-ref --format='%(refname:short)' 'refs/remotes/origin' | Select-Object -First 1
  if (-not $first) { throw 'Git 历史包中未找到任何分支' }
  $branch = ($first -replace '^origin/', '')
  $ref = "refs/remotes/origin/$branch"
}

& git branch -f $branch $ref
if ($LASTEXITCODE -ne 0) { throw "创建分支 $branch 失败" }
& git symbolic-ref HEAD "refs/heads/$branch"
if ($LASTEXITCODE -ne 0) { throw '设置 HEAD 失败' }
# --mixed：只重建索引，不改动工作区文件，保留解压出来的当前内容
& git reset --mixed HEAD | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'git reset --mixed 失败' }

foreach ($pair in $remotes) {
  if ($pair.Count -lt 2) { continue }
  $name = $pair[0]; $url = $pair[1]
  if (-not (& git remote get-url $name 2>$null)) {
    & git remote add $name $url
    Write-Host "   已恢复远程：$name -> $url"
  }
}

Write-Host ''
Write-Host '==> Git 历史还原完成'
Write-Host "   当前分支：$branch"
& git log -1 --oneline
Write-Host '   当前工作区内容已保留（未执行 checkout/reset --hard），可直接 git status / commit / pull。'

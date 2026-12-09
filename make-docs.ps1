# 把当前目录下的 Markdown 说明文档合并生成一份带目录的 HTML（离线可用，无外部依赖）
param(
  [string[]]$Docs = @('README.md','QUICKSTART.md','OFFLINE-PREPARE.md'),
  [string]$Out = 'DOCS.html',
  [string]$Title = 'Vaultwarden 离线部署文档'
)
$ErrorActionPreference = 'Stop'
$noBom = New-Object System.Text.UTF8Encoding($false)

function Escape-Html([string]$s) {
  return $s.Replace('&','&amp;').Replace('<','&lt;').Replace('>','&gt;').Replace('"','&quot;')
}
function Convert-Inline([string]$s) {
  $s = [regex]::Replace($s, '`([^`]+)`', '<code>$1</code>')
  $s = [regex]::Replace($s, '\*\*([^*]+)\*\*', '<strong>$1</strong>')
  $s = [regex]::Replace($s, '\[([^\]]+)\]\(([^)]+)\)', '<a href="$2">$1</a>')
  return $s
}
function Convert-Markdown([string]$md, [string]$prefix, [ref]$toc) {
  $lines = $md -split "`r?`n"
  $out = New-Object System.Collections.Generic.List[string]
  $inCode = $false; $inList = $false; $inQuote = $false; $inTable = $false; $tableHead = $true; $tableCols = @()
  $i = 0
  function Close-All {
    param($out, [ref]$inList, [ref]$inQuote, [ref]$inTable)
    if ($inList.Value) { $out.Add('</ul>'); $inList.Value = $false }
    if ($inQuote.Value) { $out.Add('</blockquote>'); $inQuote.Value = $false }
    if ($inTable.Value) { $out.Add('</tbody></table>'); $inTable.Value = $false }
  }
  while ($i -lt $lines.Count) {
    $line = $lines[$i]
    if ($line -match '^```\s*$') {
      if ($inCode) { $out.Add('</code></pre>'); $inCode = $false }
      else { Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable); $out.Add('<pre><code>'); $inCode = $true }
      $i++; continue
    }
    if ($inCode) { $out.Add((Escape-Html $line)); $i++; continue }
    if ($line -match '^(#{1,6})\s+(.*)$') {
      $level = $Matches[1].Length; $text = Convert-Inline (Escape-Html $Matches[2])
      $id = "$prefix-h$($out.Count)"
      $toc.Value.Add(@{ Level = $level; Text = $Matches[2]; Id = $id })
      Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable)
      $out.Add("<h$level id=`"$id`">$text</h$level>")
      $i++; continue
    }
    if ($line -match '^\s*(---+|\*\*\*+)\s*$') {
      Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable); $out.Add('<hr>')
      $i++; continue
    }
    $isTable = $false
    if ($line -match '^\s*\|.*\|\s*$' -and ($i + 1) -lt $lines.Count -and $lines[$i+1] -match '^\s*\|?[\s:|-]+\|?\s*$' -and $lines[$i+1].Contains('-')) {
      $isTable = $true
    }
    if ($isTable) {
      Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable)
      $tableCols = @(); $tableHead = $true
      $cells = ($line.Trim('|') -split '\|') | ForEach-Object { Convert-Inline (Escape-Html $_.Trim()) }
      $out.Add('<table><thead><tr>')
      foreach ($c in $cells) { $out.Add("<th>$c</th>"); $tableCols += $c }
      $out.Add('</tr></thead><tbody>')
      $inTable = $true; $i += 2; continue
    }
    if ($inTable -and $line -match '^\s*\|.*\|\s*$') {
      $cells = ($line.Trim('|') -split '\|') | ForEach-Object { Convert-Inline (Escape-Html $_.Trim()) }
      $out.Add('<tr>')
      foreach ($c in $cells) { $out.Add("<td>$c</td>") }
      $out.Add('</tr>')
      $i++; continue
    }
    if ($inTable) { Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable) }
    if ($line -match '^\s*[-*]\s+(.*)$') {
      if (-not $inList) { Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable); $out.Add('<ul>'); $inList = $true }
      $out.Add("<li>$(Convert-Inline (Escape-Html $Matches[1]))</li>")
      $i++; continue
    }
    if ($inList) { $out.Add('</ul>'); $inList = $false }
    if ($line -match '^>\s?(.*)$') {
      if (-not $inQuote) { $out.Add('<blockquote>'); $inQuote = $true }
      $out.Add("<p>$(Convert-Inline (Escape-Html $Matches[1]))</p>")
      $i++; continue
    }
    if ($inQuote) { $out.Add('</blockquote>'); $inQuote = $false }
    if ($line.Trim() -eq '') { $i++; continue }
    $out.Add("<p>$(Convert-Inline (Escape-Html $line))</p>")
    $i++
  }
  Close-All $out ([ref]$inList) ([ref]$inQuote) ([ref]$inTable)
  return ($out -join "`n")
}

$css = @'
body { font-family: "Microsoft YaHei", "PingFang SC", "Segoe UI", sans-serif; max-width: 960px; margin: 0 auto; padding: 24px; color: #1f2328; line-height: 1.7; background: #fdfdfd; }
h1,h2,h3,h4 { color: #0b5394; margin-top: 1.4em; border-bottom: 1px solid #d0d7de; padding-bottom: 4px; }
h1 { font-size: 1.8em; }
pre { background: #f6f8fa; border: 1px solid #d0d7de; border-radius: 6px; padding: 12px; overflow-x: auto; }
code { background: #f0f1f3; border-radius: 4px; padding: 1px 5px; font-family: Consolas, "Courier New", monospace; font-size: .92em; }
pre code { background: none; padding: 0; }
table { border-collapse: collapse; margin: 12px 0; width: 100%; }
th, td { border: 1px solid #d0d7de; padding: 6px 10px; text-align: left; vertical-align: top; }
th { background: #eef2f7; }
blockquote { border-left: 4px solid #0b5394; background: #f2f7fb; margin: 12px 0; padding: 8px 14px; color: #334; }
a { color: #0b5394; }
nav#toc { background: #f6f8fa; border: 1px solid #d0d7de; border-radius: 6px; padding: 12px 20px; margin-bottom: 24px; }
nav#toc ul { margin: 4px 0; padding-left: 22px; }
hr { border: none; border-top: 1px solid #d0d7de; margin: 20px 0; }
'@

$body = New-Object System.Collections.Generic.List[string]
$body.Add('<h1>' + (Escape-Html $Title) + '</h1>')
$tocItems = New-Object System.Collections.Generic.List[object]
$docIndex = 0
foreach ($doc in $Docs) {
  $path = Join-Path $PSScriptRoot $doc
  if (-not (Test-Path $path)) { Write-Host "! 跳过不存在的文档：$doc"; continue }
  $md = [System.IO.File]::ReadAllText($path, $noBom)
  $docIndex++
  $body.Add('<section>')
  $body.Add((Convert-Markdown $md "d$docIndex" ([ref]$tocItems)))
  $body.Add('</section><hr>')
}
$nav = New-Object System.Collections.Generic.List[string]
$nav.Add('<nav id="toc"><strong>目录</strong><ul>')
foreach ($it in $tocItems) {
  if ($it.Level -le 3) {
    $pad = if ($it.Level -eq 1) { '' } elseif ($it.Level -eq 2) { 'margin-left:16px;' } else { 'margin-left:32px;' }
    $nav.Add("<li style=`"$pad`"><a href=`"#$($it.Id)`">$(Escape-Html $it.Text)</a></li>")
  }
}
$nav.Add('</ul></nav>')
$html = "<!DOCTYPE html><html lang=`"zh-CN`"><head><meta charset=`"utf-8`"><title>$(Escape-Html $Title)</title><style>$css</style></head><body>" + (($nav + $body) -join "`n") + '</body></html>'
$outPath = Join-Path $PSScriptRoot $Out
[System.IO.File]::WriteAllText($outPath, $html, $noBom)
Write-Host "已生成：$outPath"

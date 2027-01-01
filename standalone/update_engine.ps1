# Engine part of the one-click update (called by update.ps1 after the game is up to date).
# ASCII only: Windows PowerShell 5 reads .ps1 files as ANSI. Chinese messages are \u escapes.
#
# Only for packages built with the GeoRocker engine (luanti.exe carries the version tag "-georocker");
# a package with the official Luanti engine is left alone.
# The engine lives on the "engine" branch of the repo (win64\ = the bin folder, win64\engine.txt = manifest
# "file <name> <size> <sha256>", written by engine\publish.ps1). Only files whose hash differs are downloaded,
# usually just luanti.exe. Replaced files are kept in bin_backup\.
# "share <path> <size> <sha256>" lines are files outside bin (the engine's shaders, client/shaders/...), served from
# win64/share/<path> and put at <Root>\<path>; only paths under client/shaders/ are accepted.

param([string]$Root = "")

$ErrorActionPreference = "Stop"
$Repo = "jatestrella/GeoRocker"
$Branch = "engine"
function T($s) { [regex]::Unescape($s) }
function Say($m, $c = "Cyan") { Write-Host $m -ForegroundColor $c }

if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))) }
$Root = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
$bin = Join-Path $Root "bin"
$exe = Join-Path $bin "luanti.exe"
if (-not (Test-Path $exe)) { exit 0 }
$tag = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($exe))
if ($tag.IndexOf("-georocker") -lt 0) { exit 0 }     # official Luanti engine: not ours to update

$running = Get-Process luanti -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase) }
if ($running) { Say (T '\u8acb\u5148\u95dc\u6389\u904a\u6232\u518d\u66f4\u65b0') "Yellow"; exit 1 }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = "SilentlyContinue"
$hdr = @{ "User-Agent" = "georocker-updater" }
Say (T '\u6b63\u5728\u6aa2\u67e5\u5f15\u64ce\u2026')
try {
	$sha = (Invoke-RestMethod -UseBasicParsing -Headers $hdr -Uri ("https://api.github.com/repos/{0}/commits/{1}" -f $Repo, $Branch)).sha
	$base = "https://raw.githubusercontent.com/{0}/{1}/win64/" -f $Repo, $sha
	$man = [string](Invoke-RestMethod -UseBasicParsing -Headers $hdr -Uri ($base + "engine.txt"))
} catch {
	Say (T '\u9023\u4e0d\u4e0a GitHub\uff0c\u5f15\u64ce\u9019\u6b21\u6c92\u6709\u66f4\u65b0') "Yellow"; exit 0
}

$built = ""
$files = @()
foreach ($l in ($man -split "`n")) {
	if ($l -match '^\s*built\s*=\s*(.*?)\s*$') { $built = $matches[1] }
	elseif ($l -match '^\s*file\s+([A-Za-z0-9._+-]+)\s+(\d+)\s+([0-9a-fA-F]{64})\s*$') {
		$files += [pscustomobject]@{ Name = $matches[1]; Size = [int64]$matches[2]; Hash = $matches[3].ToUpper();
			Url = $matches[1]; Local = (Join-Path $bin $matches[1]); Tmp = $matches[1] }
	}
	elseif ($l -match '^\s*share\s+(client/shaders/[A-Za-z0-9._/+-]+)\s+(\d+)\s+([0-9a-fA-F]{64})\s*$' -and $matches[1] -notmatch '\.\.|//') {
		$rel = $matches[1]
		$files += [pscustomobject]@{ Name = $rel; Size = [int64]$matches[2]; Hash = $matches[3].ToUpper();
			Url = ("share/" + $rel); Local = (Join-Path $Root ($rel -replace '/', '\')); Tmp = ("share_" + ($rel -replace '/', '_')) }
	}
}
if (-not ($files | Where-Object { $_.Name -eq "luanti.exe" })) { Say (T '\u5f15\u64ce\u6e05\u55ae\u4e0d\u5b8c\u6574\uff0c\u5f15\u64ce\u9019\u6b21\u6c92\u6709\u66f4\u65b0') "Yellow"; exit 0 }

$need = @()
foreach ($f in $files) {
	$p = $f.Local
	if (-not (Test-Path $p) -or (Get-Item $p).Length -ne $f.Size -or (Get-FileHash -Algorithm SHA256 $p).Hash -ne $f.Hash) { $need += $f }
}
if ($need.Count -eq 0) { Say ((T '\u5f15\u64ce\u5df2\u7d93\u662f\u6700\u65b0\u7248') + "  (" + $built + ")") "Green"; exit 0 }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "georocker_engine"
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory -Force $tmp | Out-Null
$mb = [Math]::Round((($need | Measure-Object -Property Size -Sum).Sum) / 1MB, 1)
Say ((T '\u4e0b\u8f09\u65b0\u5f15\u64ce\u2026') + " " + $need.Count + " " + (T '\u500b\u6a94\u6848') + ", " + $mb + " MB")
foreach ($f in $need) {
	$out = Join-Path $tmp $f.Tmp
	try { Invoke-WebRequest -UseBasicParsing -Headers $hdr -Uri ($base + $f.Url) -OutFile $out }
	catch { Say (T '\u9023\u4e0d\u4e0a GitHub\uff0c\u5f15\u64ce\u9019\u6b21\u6c92\u6709\u66f4\u65b0') "Yellow"; exit 0 }
	if ((Get-Item $out).Length -ne $f.Size -or (Get-FileHash -Algorithm SHA256 $out).Hash -ne $f.Hash) {
		Say (T '\u4e0b\u8f09\u7684\u5f15\u64ce\u6a94\u6848\u4e0d\u5b8c\u6574\uff0c\u5f15\u64ce\u9019\u6b21\u6c92\u6709\u66f4\u65b0') "Red"; exit 1
	}
}

# Swap: old files -> bin_backup, new files in place; on any error put the old ones back
$bk = Join-Path $Root "bin_backup"
if (Test-Path $bk) { Remove-Item $bk -Recurse -Force }
New-Item -ItemType Directory -Force $bk | Out-Null
$done = @()
try {
	foreach ($f in $need) {
		$p = $f.Local
		if (Test-Path $p) { Copy-Item $p (Join-Path $bk $f.Tmp) -Force }
		$dir = Split-Path -Parent $p
		if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
		Copy-Item (Join-Path $tmp $f.Tmp) $p -Force
		$done += $f
	}
} catch {
	foreach ($f in $done) {
		$b = Join-Path $bk $f.Tmp
		if (Test-Path $b) { Copy-Item $b $f.Local -Force } else { Remove-Item $f.Local -Force -ErrorAction SilentlyContinue }
	}
	Say (T '\u5f15\u64ce\u66f4\u65b0\u5931\u6557\uff0c\u5df2\u7d93\u63db\u56de\u539f\u672c\u7684\u5f15\u64ce') "Red"
	Say $_.Exception.Message "DarkGray"
	exit 1
}
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Say ((T '\u5f15\u64ce\u66f4\u65b0\u5b8c\u6210\uff01') + "  (" + $built + ")") "Green"
exit 0

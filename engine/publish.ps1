# Publish a GeoRocker engine build for the one-click updater (standalone\update_engine.ps1).
# ASCII only (Windows PowerShell 5 reads .ps1 files as ANSI).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File games\georocker\engine\publish.ps1 [-Bin <bin folder>] [-Message <commit message>]
#
# Copies the bin folder (default: <Luanti root>\bin_georocker) to win64\ on the "engine" branch, writes
# win64\engine.txt ("file <name> <size> <sha256>" for every file), commits and pushes. The engine's shaders
# (<Luanti root>\client\shaders, some are patched) go to win64\share\client\shaders ("share <path> ..." lines). The engine branch has
# no common history with main; the server only fetches its own branch, so it never downloads the engine.
# Nothing is committed when the files are the same as the published ones.

param([string]$Bin = "", [string]$Message = "")

$ErrorActionPreference = "Stop"
$game = Split-Path -Parent $PSScriptRoot
if (-not $Bin) { $Bin = Join-Path (Split-Path -Parent (Split-Path -Parent $game)) "bin_georocker" }
$Bin = [System.IO.Path]::GetFullPath($Bin)
$exe = Join-Path $Bin "luanti.exe"
if (-not (Test-Path $exe)) { throw "No luanti.exe in $Bin" }
if ([System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($exe)).IndexOf("-georocker") -lt 0) {
	throw "$exe is not a GeoRocker engine build (no -georocker version tag)"
}

# Native git: stderr must not turn into errors under "Stop" (PowerShell 5); check the exit code instead
function Invoke-Git { $ErrorActionPreference = "Continue"; & git.exe -C $script:at @args 2>&1 | ForEach-Object { "$_" }; if ($LASTEXITCODE -ne 0) { throw "git $args failed" } }
function Try-Git { $ErrorActionPreference = "Continue"; & git.exe -C $script:at @args 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) }

$wt = Join-Path ([System.IO.Path]::GetTempPath()) "georocker_engine_publish"
$script:at = $game
if (Test-Path $wt) { Try-Git worktree remove --force $wt | Out-Null; if (Test-Path $wt) { Remove-Item $wt -Recurse -Force } }
Try-Git worktree prune | Out-Null
$have = Try-Git fetch -q origin engine
if ($have) {
	Invoke-Git worktree add -q -B engine $wt FETCH_HEAD
	$script:at = $wt
} else {
	Invoke-Git worktree add -q --detach $wt
	$script:at = $wt
	Invoke-Git checkout -q --orphan engine
	Invoke-Git rm -rq --cached .
	Get-ChildItem $wt -Force | Where-Object { $_.Name -ne ".git" } | Remove-Item -Recurse -Force
}

try {
	$dst = Join-Path $wt "win64"
	if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
	New-Item -ItemType Directory -Force $dst | Out-Null
	$built = (Get-Item $exe).LastWriteTime.ToString("yyyy-MM-dd HH:mm")
	$patch = (& git.exe -C $game rev-parse --short HEAD)
	$lines = @("# GeoRocker engine for Windows x64: Luanti 5.15.1 + games\georocker\engine patches", ("built = " + $built), ("game = " + $patch))
	foreach ($f in Get-ChildItem $Bin -File | Sort-Object Name) {
		Copy-Item $f.FullName (Join-Path $dst $f.Name)
		$lines += ("file {0} {1} {2}" -f $f.Name, $f.Length, (Get-FileHash -Algorithm SHA256 $f.FullName).Hash.ToLower())
	}
	$root = Split-Path -Parent $Bin
	$shaders = Join-Path $root "client\shaders"
	if (Test-Path $shaders) {
		foreach ($f in Get-ChildItem $shaders -File -Recurse | Sort-Object FullName) {
			$rel = "client/shaders/" + $f.FullName.Substring($shaders.Length + 1).Replace('\', '/')
			$to = Join-Path $dst ("share/" + $rel)
			New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
			Copy-Item $f.FullName $to
			$lines += ("share {0} {1} {2}" -f $rel, $f.Length, (Get-FileHash -Algorithm SHA256 $f.FullName).Hash.ToLower())
		}
	}
	[System.IO.File]::WriteAllLines((Join-Path $dst "engine.txt"), $lines)
	[System.IO.File]::WriteAllLines((Join-Path $wt "README.md"), @(
		"# GeoRocker engine builds",
		"",
		"win64/ is the bin folder of the GeoRocker engine (Luanti 5.15.1 with the patches in games/georocker/engine on main).",
		"The one-click updater (standalone/update_engine.ps1) reads win64/engine.txt and downloads the files that changed.",
		"Published with engine/publish.ps1. Source and licenses: see main."))
	Invoke-Git add -A -f
	if (Try-Git diff --cached --quiet) { Write-Host "Engine unchanged (built $built); nothing published."; return }
	if (-not $Message) { $Message = "Engine build $built" }
	$msgFile = Join-Path ([System.IO.Path]::GetTempPath()) "georocker_engine_msg.txt"
	[System.IO.File]::WriteAllText($msgFile, $Message)
	Invoke-Git commit -q -F $msgFile
	Invoke-Git push -q origin engine
	Write-Host ("Published engine built " + $built + ": " + (& git.exe -C $wt rev-parse --short HEAD))
} finally {
	$script:at = $game
	Try-Git worktree remove --force $wt | Out-Null
}

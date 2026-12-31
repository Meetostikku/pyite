# pyite: set up, start, update and stop PYITE on Windows 11. It wraps up.ps1 (docs/INSTALL.md); the Windows
# installer (PYITE-Setup.exe) puts both, with pyite.cmd, in %LOCALAPPDATA%\PYITE and on your PATH.
#   pyite up [options]     set up the PYITE VM, or start it and re-run the installer (up.ps1's options: -Size L,
#                          -Areas linux,automation, -Videos all, -Yes, -DryRun, ...)
#   pyite start            start the VM as it is (the web UI comes up with it), no installer
#   pyite stop             stop the VM: frees its memory; labs and progress are kept
#   pyite update           get the newest release into the VM, then re-run the installer
#   pyite areas            choose which areas' lab images are installed (asks, showing each size)
#   pyite areas add linux  / pyite areas drop telephony     the same without questions
#   pyite videos           list the lesson videos by area and choose which to keep for offline use
#   pyite videos get linux / pyite videos rm linux / pyite videos get all
#   pyite open             open the web UI (http://localhost:8080)
#   pyite status | version | help
# The VM is $env:PYITE_VM (default pyite). Plain Windows PowerShell 5.1; keep this file ASCII.
$ErrorActionPreference = "Continue"
$Name = if ($env:PYITE_VM) { $env:PYITE_VM } else { "pyite" }
$Here = $PSScriptRoot
$Up = Join-Path $Here "up.ps1"
$Shipped = if (Test-Path (Join-Path $Here "VERSION")) { (Get-Content (Join-Path $Here "VERSION") -Raw).Trim() } else { "" }

function Fail([string]$msg) { Write-Host $msg; exit 1 }
function Mp {
  $mp = (Get-Command multipass -ErrorAction SilentlyContinue).Source
  if (-not $mp -and (Test-Path "$env:ProgramFiles\Multipass\bin\multipass.exe")) { $mp = "$env:ProgramFiles\Multipass\bin\multipass.exe" }
  if (-not $mp) { Fail "Multipass isn't installed: run pyite up, which says how to get it." }
  return $mp
}
function NeedVm {
  $mp = Mp
  & $mp info $Name *> $null
  if ($LASTEXITCODE -ne 0) { Fail "There is no PYITE VM ($Name) yet: run pyite up" }
  return $mp
}
function RunUp([string[]]$a) {
  if (-not (Test-Path $Up)) { Fail "up.ps1 isn't next to pyite.ps1 ($Here): reinstall PYITE (PYITE-Setup.exe)." }
  & powershell -NoProfile -ExecutionPolicy Bypass -File $Up @a
  exit $LASTEXITCODE
}
# after an update, the VM's copies of up.ps1 and pyite.ps1 are the new release's: bring them here for next time
function Refresh {
  $mp = Mp
  foreach ($f in @(@("/pyite/vm/up.ps1", "up.ps1"), @("/pyite/packaging/windows/pyite.ps1", "pyite.ps1"), @("/pyite/VERSION", "VERSION"))) {
    & $mp transfer "${Name}:$($f[0])" (Join-Path $Here "$($f[1]).new") 2>$null
    if ($LASTEXITCODE -eq 0) { Move-Item -Force (Join-Path $Here "$($f[1]).new") (Join-Path $Here $f[1]) }
  }
}

$cmd = if ($args.Count) { $args[0] } else { "help" }
$rest = @(if ($args.Count -gt 1) { $args[1..($args.Count - 1)] })
switch ($cmd) {
  "up" {
    # a VM without PYITE yet gets the release this installer came with, not a git clone
    $a = $rest
    if ($Shipped -and ($rest -notcontains "-Release") -and ($rest -notcontains "-Source")) { $a = @("-Release", $Shipped) + $rest }
    RunUp $a
  }
  "update" {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $Up -Release latest @rest
    $r = $LASTEXITCODE
    if ($r -eq 0) { Refresh }
    exit $r
  }
  "start" { $mp = NeedVm; & $mp start $Name; if ($LASTEXITCODE -eq 0) { Write-Host "PYITE is running: http://localhost:8080" } }
  "stop" { $mp = NeedVm; & $mp stop $Name; if ($LASTEXITCODE -eq 0) { Write-Host "PYITE stopped (labs and progress are kept). Start it again: pyite start" } }
  "areas" {
    if (-not $rest.Count) { RunUp @("-OnlyAreas") }
    elseif ($rest[0] -eq "add" -and $rest.Count -ge 2) { RunUp @("-AddAreas", $rest[1]) }
    elseif ($rest[0] -eq "drop" -and $rest.Count -ge 2) { RunUp @("-DropAreas", $rest[1]) }
    else { Fail "usage: pyite areas [add|drop AREA[,AREA...]]" }
  }
  "videos" {
    $mp = NeedVm
    if ($rest.Count -and ($rest[0] -eq "get" -or $rest[0] -eq "rm")) {
      if ($rest.Count -lt 2) { Fail "usage: pyite videos $($rest[0]) AREA... (or all)" }
      & $mp exec $Name -- labctl videos @rest; exit $LASTEXITCODE
    }
    if ($rest.Count -and $rest[0] -ne "list") { Fail "usage: pyite videos [get|rm AREA... | all]" }
    & $mp exec $Name -- labctl videos list
    $tsv = (& $mp exec $Name -- labctl videos list --tsv | Out-String).Trim()
    if (-not $tsv -or [Console]::IsInputRedirected) { exit 0 }
    $ids = @($tsv -split "`n" | ForEach-Object { ($_ -split "`t")[0] })
    $a = (Read-Host "Numbers to download, e.g. 1,3 (all = every area; Enter = none)").Trim() -replace '\s', ''
    if (-not $a) { exit 0 }
    $pick = @()
    if ($a -eq "all") { $pick = @("all") } else {
      foreach ($x in ($a -split ',')) {
        $n = 0
        if (-not ([int]::TryParse($x, [ref]$n) -and $n -ge 1 -and $n -le $ids.Count)) { Fail "Type numbers from 1 to $($ids.Count), or all" }
        $pick += $ids[$n - 1]
      }
    }
    & $mp exec $Name -- labctl videos get @pick; exit $LASTEXITCODE
  }
  "open" { Start-Process "http://localhost:8080" }
  "status" { $mp = Mp; Write-Host "pyite $Shipped"; & $mp info $Name 2>$null; if ($LASTEXITCODE -ne 0) { Write-Host "No PYITE VM ($Name) yet: pyite up" } }
  { $_ -in "version", "--version" } { Write-Host "pyite $Shipped" }
  { $_ -in "help", "-h", "--help", "/?" } {
    Get-Content $PSCommandPath | Select-Object -First 14 | ForEach-Object { $_ -replace '^# ?', '' }
  }
  default { Fail "unknown command: $cmd (pyite help lists them)" }
}

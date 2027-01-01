# Create (or start) the PYITE VM on Windows 11 (Home or Pro) and provision it: the Windows twin of vm/up.sh.
# The VM is an Ubuntu 24.04 VM made by Multipass on Windows' own hypervisor (Multipass's "hcs" driver).
# It needs the Virtual Machine Platform feature on, and no security setting changed.
# In a console it asks four questions (machine size, lab versions, the VS Code extension, areas), each with a default,
# then shows a summary to confirm. On an existing VM the defaults are its current choices.
#   powershell -ExecutionPolicy Bypass -File up.ps1              # ask; new VM: size M (16 GB, 8 CPUs), or S on a smaller machine
#   powershell -ExecutionPolicy Bypass -File up.ps1 -Yes         # ask nothing: take every default
#   powershell -ExecutionPolicy Bypass -File up.ps1 -Size L      # S M L XL XXL (docs/MACHINE_SIZES.md; or PYITE_SIZE)
#   powershell -ExecutionPolicy Bypass -File up.ps1 -NoSrLinux   # FRR only (or PYITE_NO_SRLINUX=1); -WithSrLinux puts it back
#   powershell -ExecutionPolicy Bypass -File up.ps1 -Areas linux,automation   # only these image sets (images.yaml
#                                    # sets:, Gitea #1487; or PYITE_AREAS); default: every set but opensearch (optional). -AddAreas containers adds
#                                    # sets later, asking nothing; -DropAreas telephony leaves sets out
#   powershell -ExecutionPolicy Bypass -File up.ps1 -VsCode      # build the VS Code extension and install it (-NoVsCode: don't)
#   powershell -ExecutionPolicy Bypass -File up.ps1 -DryRun      # ask as usual, show what it would do, change nothing
# It asks nothing when input is redirected, or when switches gave every answer; then a switch's answer counts,
# a missing size takes the default, SR Linux stays as it is, and VS Code is skipped unless -VsCode or -Yes.
#   ... -Name pyite2                     # another VM (default pyite); its UI is at http://pyite2.mshome.net:8080
#   ... -Source C:\path\pyite.bundle     # install from a git bundle (or another git URL) instead of GitHub
#   ... -NoLocalhost                     # don't make localhost reach the VM (vm\localhost.ps1): use <name>.mshome.net
#   ... -Release latest                  # install a release tarball (latest, or a version such as 0.3.2) instead of git;
#                                        # an update keeps progress, packs and videos (packaging/pyite-sync.sh)
#   ... -Source C:\path\pyite-0.3.2.tar.gz # the same from a downloaded tarball (checked by the .sha256 beside it)
#   ... -OnlyAreas                       # an existing VM: ask only which areas (question 4); nothing else changes
#   ... -Videos linux,automation         # after the install, download these areas' lesson videos (all, none); in a
#                                        # console, without it, question 5 asks once the VM is ready, showing each size
# localhost:8080 (the UI) and *.localhost:8081 (lab web pages) reach the VM through vm\localhost.ps1, a
# loopback-only relay started at sign-in (no administrator rights), so addresses match macOS and Linux.
# Run it again to update: it pulls the latest PYITE into the VM and reruns the installer.
# A size that would leave Windows less than a quarter of its memory is refused.
# Plain Windows PowerShell 5.1: nothing to install but Multipass. Keep this file ASCII (5.1 reads it as ANSI).
param(
  [string]$Size = "",
  [string]$Name = "pyite",
  [string]$Source = "https://github.com/Meetostikku/pyite.git",
  [string]$Areas = "",
  [string]$AddAreas = "",
  [string]$DropAreas = "",
  [string]$Release = "",
  [string]$Videos = "",
  [switch]$OnlyAreas,
  [switch]$NoSrLinux,
  [switch]$WithSrLinux,
  [switch]$VsCode,
  [switch]$NoVsCode,
  [switch]$Yes,
  [switch]$DryRun,
  [switch]$NoLocalhost
)

$ErrorActionPreference = "Continue"   # native tools (multipass) are checked by exit code
$ProgressPreference = "SilentlyContinue"

function Say([string]$msg) { Write-Host $msg }
function Step([string]$msg) { Write-Host ""; Write-Host "==> $msg" -ForegroundColor Cyan }
function Fail([string]$msg, [int]$code = 1) { Write-Host $msg; exit $code }

if (-not $PSBoundParameters.ContainsKey("Name") -and $env:PYITE_VM) { $Name = $env:PYITE_VM }   # as up.sh and pyite.ps1 (#2928)
if (-not $Size -and $env:PYITE_SIZE) { $Size = $env:PYITE_SIZE }
if (-not $Videos -and $env:PYITE_VIDEOS) { $Videos = $env:PYITE_VIDEOS }
$Releases = if ($env:PYITE_RELEASES) { $env:PYITE_RELEASES } else { "https://github.com/Meetostikku/pyite/releases" }
if ($Release -and $Release -notmatch '^(latest|v?[0-9][0-9A-Za-z.+-]*)$') { Fail "-Release takes latest or a version such as 0.3.2, not '$Release'." 2 }
$Srl = ""
if ($NoSrLinux -or $env:PYITE_NO_SRLINUX) { $Srl = "off" }
if ($WithSrLinux) { $Srl = "on" }
$Vsc = ""
if ($VsCode) { $Vsc = "yes" }
if ($NoVsCode) { $Vsc = "no" }

# name, VM memory (GB), VM CPUs: the same table as labctl/pyite/resources.py SIZES (a test checks it)
$Sizes = 'S:8:4 M:16:8 L:24:12 XL:48:24 XXL:64:32'
$Table = @()
foreach ($s in $Sizes.Split(' ')) {
  $f = $s.Split(':')
  $Table += New-Object PSObject -Property @{ Name = $f[0]; GB = [int]$f[1]; CPUs = [int]$f[2] }
}
function SizeRow([string]$n) { $Table | Where-Object { $_.Name -eq $n } | Select-Object -First 1 }

# ------------------------------------------------------------------ Windows checks
$build = [Environment]::OSVersion.Version.Build
if ($build -lt 22000) {
  Fail "PYITE needs Windows 11 (Home or Pro); this is Windows build $build. Update to Windows 11, then run this again."
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)

# #2918: a normal user's console may be refused the WMI query (Access denied). Then the Host Compute Service, which
# Windows has only with the feature on, tells; if that can't either, say so and carry on (Multipass says if it isn't).
$vmpOn = $null
try {
  $vmp = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'" -ErrorAction Stop
  $vmpOn = [bool]($vmp -and $vmp.InstallState -eq 1)
} catch {
  if (Get-Service vmcompute -ErrorAction SilentlyContinue) { $vmpOn = $true }
}
if ($null -eq $vmpOn) {
  Say "Can't tell whether the Windows feature 'Virtual Machine Platform' is on (Windows refused the query); carrying on."
  Say "  If Multipass can't start the VM, turn it on in PowerShell as Administrator, then restart Windows:"
  Say "  Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All"
} elseif (-not $vmpOn) {
  Say "PYITE's VM runs on Windows' own hypervisor, which needs the Windows feature 'Virtual Machine Platform'."
  Say "It is off on this computer. Turning it on changes no security setting."
  if ($DryRun) { Fail "Dry run: nothing changed. Turn it on first (this script offers to), then try the dry run again." 0 }
  if (-not $isAdmin) {
    Say "Open PowerShell as Administrator (right-click it, 'Run as administrator') and run this again,"
    Say "or turn it on yourself there and restart Windows:"
    Fail "  Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All"
  }
  $answer = Read-Host "Turn on Virtual Machine Platform now? [Y/n]"
  if ($answer -and $answer -notmatch '^[Yy]') { Fail "Nothing changed. PYITE can't run until it is on." }
  Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart | Out-Null
  if (-not $?) { Fail "Windows could not turn it on (see the error above)." }
  Fail "Virtual Machine Platform is on. Restart Windows, then run this again."
}

$mp = (Get-Command multipass -ErrorAction SilentlyContinue).Source
if (-not $mp -and (Test-Path "$env:ProgramFiles\Multipass\bin\multipass.exe")) {
  $mp = "$env:ProgramFiles\Multipass\bin\multipass.exe"   # installed, but this window predates its PATH entry
}
if (-not $mp) {
  Say "PYITE's VM is made by Multipass, which isn't installed. Download and install it for Windows from"
  Say "  https://canonical.com/multipass/install"
  Fail "then open a new PowerShell window and run this again."
}

# #1502: Windows restarted with the VM running, so Windows saved its memory to a file, and Multipass 1.17.2 can't
# create the VM again while that file is there: its service stops at every start. Deleting the file lets the VM
# cold-boot (as after a power cut; its disk is kept). Prevent it: multipass stop pyite before restarting Windows.
$svc = Get-Service Multipass -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -ne "Running" -and -not $DryRun) {
  $saved = @(Get-ChildItem -Path "$env:ProgramData\Multipass\data\hcs\vault\instances\$($Name.ToLower())" -Filter "*.SavedState.vmrs" -ErrorAction SilentlyContinue)
  if ($saved.Count) {
    Say "Windows restarted while $Name was running, and Multipass can't start it from the state Windows saved (#1502)."
    Say "Deleting that saved state; $Name starts fresh, with its files kept."
    $saved | Remove-Item -Force -ErrorAction SilentlyContinue
    if (Get-ChildItem -Path $saved[0].DirectoryName -Filter "*.SavedState.vmrs" -ErrorAction SilentlyContinue) {
      Say "That needs an Administrator. In a PowerShell window opened with 'Run as administrator', run:"
      Say "  Remove-Item '$($saved[0].FullName)'; Start-Service Multipass"
      Fail "then run this again."
    }
  }
  Start-Service Multipass -ErrorAction SilentlyContinue
  for ($i = 0; $i -lt 30 -and -not ((& $mp version 2>$null | Out-String) -match "multipassd"); $i++) { Start-Sleep -Seconds 2 }
}

$driver = (& $mp get local.driver 2>$null | Out-String).Trim()
if ($driver -ne "hcs" -and $DryRun) {
  Say "Dry run: Multipass uses driver '$driver'; up.ps1 would switch it to hcs (Windows' own hypervisor). Nothing changed."
  exit 0
}
if ($driver -ne "hcs") {
  Say "Telling Multipass to use Windows' own hypervisor (driver hcs; it was '$driver')."
  if ($driver) { Say "  VMs Multipass made with '$driver' are hidden until you set it back: multipass set local.driver=$driver" }
  & $mp set local.driver=hcs
  if ($LASTEXITCODE -ne 0) { Fail "Multipass refused (see above). Run PowerShell as Administrator and try again." }
  Start-Sleep -Seconds 5   # the Multipass service restarts on a driver change
}

# ------------------------------------------------------------------ size
if ($env:PYITE_HOST_GB) {          # tests: pretend to be another machine
  $hostGB = [int]$env:PYITE_HOST_GB
  $hostCPUs = if ($env:PYITE_HOST_CPUS) { [int]$env:PYITE_HOST_CPUS } else { 8 }
} else {
  # #2918: WMI can refuse a normal user's console; memory and CPUs then come from .NET and the environment
  $mem = 0; $hostCPUs = 0
  try {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    $mem = [double]$cs.TotalPhysicalMemory; $hostCPUs = [int]$cs.NumberOfLogicalProcessors
  } catch { }
  if (-not $mem) {
    try { Add-Type -AssemblyName Microsoft.VisualBasic; $mem = [double](New-Object Microsoft.VisualBasic.Devices.ComputerInfo).TotalPhysicalMemory } catch { }
  }
  if (-not $hostCPUs) { $hostCPUs = [int]$env:NUMBER_OF_PROCESSORS }
  if (-not $mem) { Fail "Can't read how much memory this computer has (Windows refused the query). Run this again in a normal PowerShell window, or as Administrator." }
  $hostGB = [int][math]::Floor($mem / 1GB)
}
# the largest size that leaves the host a third of its memory (suggested), or a quarter (allowed)
function Largest([int]$num, [int]$den) {
  $best = ""
  foreach ($r in $Table) { if ($r.GB * $num -le $hostGB * $den) { $best = $r.Name } }
  return $best
}
$suggest = Largest 3 2
$maxOk = Largest 4 3

$Size = $Size.ToUpper()
if ($Size) {
  $row = SizeRow $Size
  if (-not $row) { Fail "unknown size '$Size': use S, M, L, XL or XXL" 2 }
  if ($row.GB * 4 -gt $hostGB * 3) {
    Say "Size $Size gives the VM $($row.GB) GB, and this computer has $hostGB GB:"
    $largestMsg = if ($maxOk) { $maxOk } else { "none" }
    if ($suggest) { $largestMsg += " (suggested: $suggest)" }
    Fail "that leaves too little for Windows. The largest size it takes is $largestMsg."
  }
}
if (-not $maxOk) {
  Fail "This computer has $hostGB GB; PYITE's smallest VM (size S, 8 GB) needs at least 11 GB so Windows keeps a quarter. See docs/MACHINE_SIZES.md."
}
$defaultSize = "M"
if ($suggest -eq "S" -or -not $suggest) { $defaultSize = "S" }

# ------------------------------------------------------------------ what is there now
# VS Code's `code` command: on PATH, or where VS Code's installers put it. PYITE_CODE: tests ("none": no VS Code).
$codeCmd = $env:PYITE_CODE
if (-not $codeCmd) {
  $codeCmd = (Get-Command code -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  foreach ($c in @("$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd", "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd")) {
    if (-not $codeCmd -and (Test-Path -LiteralPath $c)) { $codeCmd = $c }
  }
}
if ($codeCmd -eq "none") { $codeCmd = $null }

$exists = $false; $state = ""; $curSize = ""; $curDesc = ""; $curSrl = ""
$info = & $mp info $Name --format json 2>$null | Out-String
if ($LASTEXITCODE -eq 0 -and $info.Trim()) {
  $exists = $true
  $state = (($info | ConvertFrom-Json).info.$Name).state
  if ($state -eq "Deleted") {
    Fail "$Name was deleted but not purged. Bring it back with 'multipass recover $Name', or remove it for good with 'multipass purge', then run this again."
  }
  $curMem = [double](((& $mp get "local.$Name.memory" 2>$null | Out-String).Trim()) -replace '[^0-9.]', '')
  $curCpus = [int]((& $mp get "local.$Name.cpus" 2>$null | Out-String).Trim())
  $row = $Table | Where-Object { $_.GB -eq [math]::Round($curMem) } | Select-Object -First 1
  if ($row) { $curSize = $row.Name }
  $curDesc = "$([math]::Round($curMem)) GB, $curCpus CPUs"
}

function Vm { & $mp exec $Name -- @args }
function StartVm {
  Step "Starting $Name"
  & $mp start $Name
  if ($LASTEXITCODE -ne 0) { Fail "Multipass could not start $Name (see above)." }
  $script:state = "Running"
}

# the Node.js image that builds the VS Code extension
$nodeImage = "node:22-alpine"

$interactive = ($env:PYITE_ASSUME_TTY -or -not [Console]::IsInputRedirected)
# -OnlyAreas (pyite areas): question 4 alone, on an existing VM; nothing else changes
if ($OnlyAreas) {
  if (-not $exists) { Fail "There is no PYITE VM ($Name) yet: set it up first (pyite up, or this script without -OnlyAreas)." }
  if (-not $interactive -and -not $Areas) { Fail "-OnlyAreas asks in a console; elsewhere give the areas: -Areas, -AddAreas or -DropAreas" 2 }
  $Vsc = "no"
}
# -AddAreas / -DropAreas on their own change only the image sets: no questions
$ask = (-not $Yes) -and (-not ($AddAreas -or $DropAreas)) -and $interactive -and ((-not $Size) -or (-not $Srl) -or ((-not $Vsc) -and $codeCmd) -or (-not $Areas))

# SR Linux in the existing VM (on/off, from /etc/pyite/settings.yaml), when a question needs it
$curOff = @(); $curOn = @()   # the image sets the existing VM leaves out (sets_off, and kinds_off vm), and puts in of the default-off ones (sets_on)
if ($ask -and (-not $Srl -or -not $Areas) -and $exists) {
  if ($state -ne "Running" -and -not $DryRun) { StartVm }
  if ($state -eq "Running") {
    $settings = Vm cat /etc/pyite/settings.yaml 2>$null | Out-String
    if ($LASTEXITCODE -eq 0) {
      $curSrl = if ($settings -match '(?m)^- srl\s*$|^kinds_off:.*[\[ ,]srl[\],]') { "off" } else { "on" }
      $key = ""
      foreach ($l in ($settings -split "`n")) {
        if ($l -match '^([a-z_]+):') { $key = $Matches[1] }
        elseif ($l -match '^- (\S+)') {
          if ($key -eq "sets_off") { $curOff += $Matches[1] }
          if ($key -eq "sets_on") { $curOn += $Matches[1] }
          if ($key -eq "kinds_off" -and $Matches[1] -eq "vm") { $curOff += "vmguest" }
        }
      }
    }
  }
}

# The optional image sets (images.yaml sets:, Gitea #1487) for question 4, but networking (always) and srlinux
# (question 2). up.ps1 runs alone on Windows, without the repo, so they are copied here; a test checks they match.
$AreaSets = @(
  @{Name = "linux"; GB = "1.6"; Title = "Debian and AlmaLinux hosts (the Linux area, and the Linux nodes other areas use)"},
  @{Name = "automation"; GB = "1.6"; Title = "Automation tools and NetBox (the Automation area)"},
  @{Name = "cybersecurity"; GB = "0.3"; Title = "The web security labs' target application (the Cybersecurity area)"},
  @{Name = "telephony"; GB = "0.1"; Title = "SIP phones and servers (the Telephony area)"},
  @{Name = "containers"; GB = "0.7"; Title = "Docker Engine and Kubernetes (k3s) nodes"},
  @{Name = "vmguest"; GB = "1.4"; Title = "Guest-VM nodes, a full AlmaLinux VM in a node (ADR-0019; its build downloads 0.5 GB)"},
  @{Name = "observability"; GB = "0.4"; Title = "FRR with SNMP and the OpenTelemetry tracing tools (the Observability area)"},
  @{Name = "sase"; GB = "0.5"; Title = "Squid, ClamAV, OpenZiti and Pomerium at a point of presence (the SD-WAN and SASE area's SSE labs)"},
  @{Name = "opensearch"; GB = "3.4"; Title = "OpenSearch and its Dashboards (the hands-on OpenSearch log lab)"; Off = $true}
  @{Name = "identity"; GB = "0.9"; Title = "Directory, Kerberos and single sign-on servers (the Identity area)"}
)
# A default-off set (Off = $true) is left out unless asked for: Enter doesn't add it.
$offNote = @()
foreach ($r in $AreaSets) {
  if ($r.Off) {
    $offNote += "$($r.Name) ($($r.GB) GB, add with -Areas/-AddAreas $($r.Name))"
    if ($curOn -notcontains $r.Name -and $curOff -notcontains $r.Name) { $curOff += $r.Name }
  }
}
# ------------------------------------------------------------------ the questions
$sizeText = ""; $srlText = ""; $changedSize = $false; $areasAsked = $false
if ($ask) {
  Write-Host ""
  Say "PYITE setup"
  Write-Host ""
  if (-not $Size -and -not $OnlyAreas) {
    $allowed = @(); $line = ""
    foreach ($r in $Table) {
      if ($r.GB * 4 -gt $hostGB * 3 -and $allowed.Count) { break }
      $allowed += $r.Name; $line += "$($r.Name) ($($r.GB) GB)  "
    }
    $def = if ($curSize) { $curSize } else { $defaultSize }
    if ($exists) {
      $now = if ($curSize) { $curSize } else { "not a PYITE size" }
      Say "1. Machine size  [detected: $hostGB GB, $hostCPUs CPUs; $Name now: $now ($curDesc)]"
      if (-not $curSize) { $def = "keep" }
      Say "     A new size: this prints the multipass commands that resize the VM (running labs stop)."
    } else {
      Say "1. Machine size  [detected: $hostGB GB, $hostCPUs CPUs]"
    }
    while ($true) {
      $a = (Read-Host "     $line  (Enter = $def)").Trim().ToUpper()
      if (-not $a) { $a = $def.ToUpper() }
      if ($a -eq "KEEP" -or $allowed -contains $a) { break }
      Say "     Type one of: $($allowed -join ' ')"
    }
    if ($exists -and ($a -eq "KEEP" -or $a -eq $curSize)) {
      $sizeText = if ($curSize) { "size $curSize (no change)" } else { "size as it is (no change)" }
    } else {
      $Size = $a
      if ($exists) { $changedSize = $true }
    }
    Write-Host ""
  }
  if (-not $Srl -and -not $OnlyAreas) {
    $def = if ($curSrl -eq "off") { "2" } else { "1" }
    $now = ""
    if ($curSrl) { $now = if ($curSrl -eq "off") { "  [$Name now: FRR only]" } else { "  [$Name now: Mixed]" } }
    Say "2. Lab versions$now"
    Say "     1) Mixed: FRR + Nokia SR Linux   (downloads about 0.7 GB, 2.3 GB on disk)"
    Say "     2) FRR only: smaller. Labs run in their FRR versions; the one lab without one is hidden"
    while ($true) {
      $a = (Read-Host "   Choose [$def]").Trim()
      if (-not $a) { $a = $def }
      if ($a -eq "1" -or $a -eq "2") { break }
      Say "     Type 1 or 2"
    }
    $want = if ($a -eq "2") { "off" } else { "on" }
    if ($want -ne $curSrl) { $Srl = $want }   # the same as now: leave the settings alone
    $srlText = if ($want -eq "off") { "FRR only" } else { "Mixed" }
    Write-Host ""
  }
  if (-not $Vsc) {
    Say "3. VS Code extension"
    if ($codeCmd) {
      $have = (& $codeCmd --list-extensions 2>$null | Out-String) -match '(?mi)^pyite\.pyite\s*$'
      $q = "   VS Code found. Install the PYITE extension? [Y/n]"
      if ($have) { $q = "   VS Code found, with the PYITE extension. Update it from this copy of PYITE? [Y/n]" }
      $a = Read-Host $q
      $Vsc = if (-not $a -or $a -match '^[Yy]') { "yes" } else { "no" }
    } else {
      Say "   VS Code not found: skipped. To add the extension later, install VS Code"
      Say "   (https://code.visualstudio.com), then run this again with -VsCode"
      $Vsc = "no"
    }
    Write-Host ""
  }
  if (-not $Areas) {
    # 4. image sets (Gitea #1487): Enter keeps what there is (a new VM: everything); SR Linux is question 2
    $now = if ($exists -and $curOff.Count) { "  [$Name now leaves out: $($curOff -join ' ')]" } else { "" }
    Say "4. Areas: which lab images to install$now"
    Say ("         {0,-14} {1,4} GB  {2}" -f "networking", "2.0", "FRR routers and Linux hosts (always)")
    for ($i = 0; $i -lt $AreaSets.Count; $i++) {
      $r = $AreaSets[$i]
      $mark = if ($curOff -contains $r.Name) { " " } else { "*" }
      Say ("   {0} {1,2}) {2,-14} {3,4} GB  {4}" -f $mark, ($i + 1), $r.Name, $r.GB, $r.Title)
    }
    $keep = if ($exists) { "keep the ones marked *" } elseif ($offNote.Count) { "everything except $($offNote -join ', ')" } else { "everything" }
    while ($true) {
      $a = (Read-Host "   Numbers to install, e.g. 1,3 (all = everything; Enter = $keep)").Trim() -replace '\s', ''
      if (-not $a) { break }
      if ($a -eq "all") { $Areas = "all"; break }
      $pick = @(); $ok = $true
      foreach ($x in ($a -split ',')) {
        $n = 0
        if ([int]::TryParse($x, [ref]$n) -and $n -ge 1 -and $n -le $AreaSets.Count) { $pick += $AreaSets[$n - 1].Name } else { $ok = $false }
      }
      if ($ok) { $Areas = if ($pick.Count) { $pick -join ',' } else { "networking" }; $areasAsked = $true; break }
      Say "     Type numbers from 1 to $($AreaSets.Count), separated by commas, or all"
    }
    Write-Host ""
  }
}
if (-not $Vsc -and $Yes -and $codeCmd) { $Vsc = "yes" }
if (-not $Vsc) { $Vsc = "no" }

# ------------------------------------------------------------------ the plan
$userSize = $Size   # asked for (flag or answer), not the default
$pick = if ($Size) { $Size } else { $defaultSize }
$memGB = (SizeRow $pick).GB
$cpus = (SizeRow $pick).CPUs
# never more CPUs than three quarters of the host's
if ($cpus * 4 -gt $hostCPUs * 3) { $cpus = [math]::Max(2, [math]::Floor($hostCPUs * 3 / 4)) }

if (-not $sizeText) {
  if ($exists -and $Size) { $sizeText = "size $Size"; if ($curSize) { $sizeText += " (was $curSize)" } }
  elseif ($exists) { $sizeText = if ($curSize) { "size $curSize (no change)" } else { "size as it is (no change)" } }
  else { $sizeText = "size $pick" }
}
if (-not $srlText) {
  $srlText = switch ($Srl) { "off" { "FRR only" } "on" { "Mixed" } default { if ($exists) { "lab versions as they are" } else { "Mixed" } } }
}
$vscText = if ($Vsc -eq "yes") { "VS Code extension" } else { "no VS Code extension" }

$installArgs = @()
if ($Srl -eq "off") { $installArgs += "--no-srlinux" }
if ($Srl -eq "on") { $installArgs += "--with-srlinux" }
# image sets (images.yaml sets:, Gitea #1487): only when asked; a plain re-run keeps the install's choice
if (-not $Areas -and $env:PYITE_AREAS) { $Areas = $env:PYITE_AREAS }
# -Areas linux,automation reaches here as "linux automation": one comma-separated word for install.sh
function AreaList([string]$a) { (($a -split '[,\s]+') | Where-Object { $_ }) -join ',' }
# areas picked at question 4 leave SR Linux as question 2 has it (Mixed adds srlinux; FRR only leaves it out)
if ($areasAsked) { $srlNow = if ($Srl) { $Srl } elseif ($curSrl) { $curSrl } else { "on" }; if ($srlNow -eq "on") { $Areas += ",srlinux" } }
if ($Areas) { $installArgs += @("--areas", (AreaList $Areas)) }
if ($AddAreas) { $installArgs += @("--add-areas", (AreaList $AddAreas)) }
if ($DropAreas) { $installArgs += @("--drop-areas", (AreaList $DropAreas)) }
if ($exists -and $Size) { $installArgs += @("--size", $Size) }
if (-not $exists) { $installArgs += @("--size", $pick) }
# what the web UI and labctl name as the way back to Mixed on an FRR-only install
$self = if ($PSCommandPath) { $PSCommandPath } else { ".\up.ps1" }
$rerun = "powershell -ExecutionPolicy Bypass -File '$self'"
if ($Name -ne "pyite") { $rerun += " -Name $Name" }

if ($ask) {
  $areasText = if ($Areas) { $Areas } elseif ($exists) { "as they are" } else { "all" }
  Say "Summary: $sizeText, $srlText, $vscText, areas: $areasText"
  if ($changedSize) { Say "  (a new size needs the VM stopped: this prints the commands)" }
  $a = Read-Host "Continue? [Y/n]"
  if ($a -and $a -notmatch '^[Yy]') { Say "Nothing changed."; exit 0 }
}

if ($DryRun) {
  Write-Host ""
  Say "Dry run: nothing changed. Without -DryRun, up.ps1 would:"
  if (-not $exists) { Say "  create $Name`: size $pick ($memGB GB, $cpus CPUs, 60 GB disk)" }
  elseif ($Size) { Say "  start $Name and check it is size $Size ($memGB GB, $cpus CPUs), or print the commands that resize it" }
  else { Say "  start $Name (no resize)" }
  $how = if ($Release) { "release $Release (tarball)" } elseif ($Source -match '\.tar\.gz$') { "the tarball $Source" } else { "git" }
  Say "  update PYITE in $Name from $how and run: sudo bash /pyite/scripts/install.sh $($installArgs -join ' ')"
  if ($Videos -and $Videos -ne "none") { Say "  download the lesson videos of: $Videos (labctl videos get)" }
  if (-not $NoLocalhost) { Say "  make http://localhost:8080 and *.localhost:8081 reach $Name (vm\localhost.ps1, at every sign-in)" }
  if ($Vsc -eq "yes" -and $codeCmd) { Say "  build pyite.vsix in $Name (a Node.js container) and install it: code --install-extension" }
  elseif ($Vsc -eq "yes") { Say "  skip the VS Code extension: VS Code not found" }
  exit 0
}

# ------------------------------------------------------------------ the VM
$bundle = $null
if ($Source -match '\.bundle$') {
  if (-not (Test-Path -LiteralPath $Source)) { Fail "No such file: $Source" }
  $bundle = (Resolve-Path -LiteralPath $Source).Path
}
$sourceGiven = $PSBoundParameters.ContainsKey("Source")
$uiHost = "$($Name.ToLower()).mshome.net"

if ($exists) {
  if ($state -ne "Running") { StartVm }
  if ($Size) {
    if ([math]::Round($curMem) -ne $memGB -or $curCpus -ne $cpus) {
      Say "$Name has $curMem GB and $curCpus CPUs; size $Size is $memGB GB and $cpus CPUs. To resize it (running labs stop):"
      Say "  multipass stop $Name"
      Say "  multipass set local.$Name.memory=${memGB}G"
      Say "  multipass set local.$Name.cpus=$cpus"
      Say "and run this again with -Size $Size."
      Fail "Nothing changed."
    }
  }
  $new = $false
} else {
  Step "Creating $Name`: size $pick ($memGB GB, $cpus CPUs, 60 GB disk)"
  if (-not $userSize -and $suggest -and $suggest -ne $pick) {
    Say "  This computer ($hostGB GB) could take size $suggest`: add -Size $suggest (docs/MACHINE_SIZES.md)."
  }
  & $mp launch 24.04 --name $Name --cpus $cpus --memory "${memGB}G" --disk 60G --timeout 1800
  if ($LASTEXITCODE -ne 0) { Fail "Multipass could not create $Name (see above)." }
  $new = $true
}

# Windows keeps the hardware clock in local time and HCS VMs boot reading it as UTC, so the VM's clock is
# off by the time zone until NTP fixes it; apt refuses package lists "not valid yet" until then.
Step "Setting $Name's clock (NTP)"
Vm sudo timedatectl set-ntp true
$synced = $false
for ($i = 0; $i -lt 30; $i++) {
  if (((Vm timedatectl show -p NTPSynchronized --value 2>$null) | Out-String).Trim() -eq "yes") { $synced = $true; break }
  Start-Sleep -Seconds 2
}
if (-not $synced) { Say "  The clock hasn't synced yet (no internet?); carrying on." }

# ------------------------------------------------------------------ PYITE itself
# Run a bash script in the VM, passed as base64 so PowerShell's quoting never touches it.
function VmBash([string]$script) {
  $b = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($script -replace "`r", "") + "`n"))
  Vm bash -c "echo $b | base64 -d > /var/tmp/pyite-step.sh && bash /var/tmp/pyite-step.sh; r=`$?; rm -f /var/tmp/pyite-step.sh; exit `$r"
}
# A release tarball (roadmap: one-step installers): -Release latest|<version> downloads it in the VM from the
# GitHub release, -Source <file>.tar.gz copies one in; either is checked by its sha256 and put in /pyite by
# packaging/pyite-sync.sh, which keeps progress, packs and downloaded videos and backs up changed course files.
$tarball = $null
if ($Source -match '\.tar\.gz$') {
  if (-not (Test-Path -LiteralPath $Source)) { Fail "No such file: $Source" }
  $tarball = (Resolve-Path -LiteralPath $Source).Path
}
if ($Release -or $tarball) {
  Vm test -d /pyite/.git
  if ($LASTEXITCODE -eq 0) { Fail "PYITE in $Name is a git checkout: update it with this script without -Release (git pull), or make a new VM with -Name." }
  if ($tarball) {
    Step "Copying $tarball into $Name"
    & $mp transfer $tarball "${Name}:/var/tmp/pyite-release.tar.gz"
    if ($LASTEXITCODE -ne 0) { Fail "Multipass could not copy the tarball into $Name (see above)." }
    $sha = "$tarball.sha256"
    if (Test-Path -LiteralPath $sha) {
      $want = ((Get-Content -LiteralPath $sha -Raw) -split '\s+')[0]
    } else {
      Say "  No $([IO.Path]::GetFileName($sha)) beside it: its checksum isn't checked."
      $want = ""
    }
    $get = "want='$want'; f=/var/tmp/pyite-release.tar.gz"
  } else {
    $get = @"
R='$Releases'; v='$($Release -replace '^v', '')'
if [ "`$v" = latest ]; then u=`$(curl -fsSLI -o /dev/null -w '%{url_effective}' "`$R/latest") || { echo "Can't reach `$R (no internet?)"; exit 1; }; v=`${u##*/}; v=`${v#v}; fi
if [ "`$(cat /pyite/VERSION 2>/dev/null)" = "`$v" ]; then echo "PYITE `$v is already in /pyite."; exit 0; fi
f=/var/tmp/pyite-release.tar.gz
echo "Downloading PYITE `$v."
curl -fsSL -o "`$f" "`$R/download/v`$v/pyite-`$v.tar.gz" && want=`$(curl -fsSL "`$R/download/v`$v/pyite-`$v.tar.gz.sha256" | cut -d' ' -f1) || { echo "The download failed (see above)."; exit 1; }
"@
  }
  $put = @'
if [ -n "$want" ] && ! echo "$want  $f" | sha256sum -c --quiet -; then echo "The tarball's checksum is wrong, so nothing was changed."; rm -f "$f"; exit 1; fi
t=$(mktemp -d); tar -xzf "$f" -C "$t"; rm -f "$f"
d=$(ls -d "$t"/pyite-*/ | head -1)
sudo bash "$d/packaging/pyite-sync.sh" "$d" /pyite
rm -rf "$t"
'@
  Step "Putting the PYITE release into $Name (/pyite)"
  VmBash ("set -eu`n" + $get + "`n" + $put)
  if ($LASTEXITCODE -ne 0) { Fail "PYITE could not be put into $Name (see above). Nothing in /pyite was changed." }
} else {
  $repoSrc = $Source
  if ($bundle) {
    Step "Copying $bundle into $Name"
    & $mp transfer $bundle "${Name}:/var/tmp/pyite.bundle"
    if ($LASTEXITCODE -ne 0) { Fail "Multipass could not copy the bundle into $Name (see above)." }
    $repoSrc = "/var/tmp/pyite.bundle"
  }
  Vm test -d /pyite/.git
  if ($LASTEXITCODE -eq 0) {
    Step "Updating PYITE in $Name (git pull)"
    if ($sourceGiven) { Vm sudo git -C /pyite remote set-url origin $repoSrc }
    Vm sudo git -C /pyite pull --ff-only
    if ($LASTEXITCODE -ne 0) { Fail "git pull failed in $Name (see above). Your files in /pyite are as they were." }
  } else {
    Step "Getting PYITE into $Name (/pyite)"
    Vm sudo git clone $repoSrc /pyite
    if ($LASTEXITCODE -ne 0) { Fail "git clone failed in $Name (see above)." }
  }
}

Step "Installing PYITE in $Name (the first time downloads a few GB: 10-20 minutes)"
# PYITE_RERUN: the command the web UI names for putting SR Linux back on an FRR-only install
Vm sudo env "PYITE_RERUN=$rerun" bash /pyite/scripts/install.sh @installArgs
if ($LASTEXITCODE -ne 0) { Fail "The installer failed in $Name (see above). Fix what it says and run this again." }

# The web UI as a service, so it is up whenever the VM is. Only this computer can reach the VM's network.
Step "Starting the web UI in $Name (service pyite-ui)"
$unit = @"
[Unit]
Description=PYITE web UI
After=network-online.target docker.service
Wants=network-online.target

[Service]
WorkingDirectory=/pyite
Environment=PYITE_UI_HOSTS=${uiHost}:8080
ExecStart=/usr/local/bin/labctl ui --host 0.0.0.0
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
"@
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($unit -replace "`r", "") + "`n"))
Vm sudo bash -c "echo $b64 | base64 -d > /etc/systemd/system/pyite-ui.service && systemctl daemon-reload && systemctl enable pyite-ui >/dev/null 2>&1 && systemctl restart pyite-ui"
if ($LASTEXITCODE -ne 0) { Fail "Could not start the UI service in $Name (see above)." }

$url = "http://${uiHost}:8080"
$up = $false
for ($i = 0; $i -lt 30; $i++) {
  try {
    $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5
    if ($r.StatusCode -eq 200) { $up = $true; break }
  } catch { }
  Start-Sleep -Seconds 2
}

# The same addresses as on macOS and Linux (Gitea #1485): browsers send *.localhost to this computer, so a
# loopback-only relay (vm\localhost.ps1, from the VM's copy of PYITE) carries ports 8080 and 8081 to the VM.
# Lab web pages then keep one address, <lab>--<node>--<port>.localhost:8081, which sign-in labs need.
if (-not $NoLocalhost) {
  Step "Making localhost reach $Name (the UI and lab web pages at the same address as on macOS)"
  $lh = Join-Path $env:TEMP "pyite-localhost.ps1"
  & $mp transfer "${Name}:/pyite/vm/localhost.ps1" $lh
  if ($LASTEXITCODE -eq 0) { & powershell -NoProfile -ExecutionPolicy Bypass -File $lh -Install -Name $Name }
  if ($LASTEXITCODE -eq 0 -and $up) {
    for ($i = 0; $i -lt 15; $i++) {
      try {
        $r = Invoke-WebRequest -Uri "http://localhost:8080" -UseBasicParsing -TimeoutSec 5
        if ($r.StatusCode -eq 200) { $url = "http://localhost:8080"; break }
      } catch { }
      Start-Sleep -Seconds 1
    }
  }
  if ($url -ne "http://localhost:8080") {
    Say "  localhost doesn't reach $Name (another program on port 8080 or 8081? see $env:LOCALAPPDATA\PYITE\localhost.log)."
    Say "  PYITE works at http://${uiHost}:8080; lab web pages there get page ports 8101-8999 instead."
  }
}

if ($Srl -eq "off" -and $curSrl -eq "on") {
  Write-Host ""
  $srlImage = (Vm sh -c 'awk ''/^  srl:/ {f=1} f && /^    image:/ {print $2; exit}'' /pyite/images.yaml' | Out-String).Trim()
  Say "FRR only: the SR Linux image stays in $Name (2.3 GB on disk). To free that space:"
  Say "  multipass exec $Name -- sudo docker image rm $srlImage"
}

# VS Code: the PYITE extension, built in the VM from its copy of PYITE (/pyite/vscode) with a Node.js container,
# so Windows needs no Node.js. Install time only: the extension needs nothing from the internet later.
if ($Vsc -eq "yes") {
  if (-not $codeCmd) {
    Say "VS Code not found, so the PYITE extension was not installed. Install VS Code"
    Say "(https://code.visualstudio.com), then run this again with -VsCode."
  } else {
    Step "Building the PYITE extension for VS Code (in $Name)"
    Vm sudo bash -c "rm -rf /var/tmp/pyite-vscode && cp -r /pyite/vscode /var/tmp/pyite-vscode && docker run --rm -v /var/tmp/pyite-vscode:/src -w /src $nodeImage sh -c 'npm ci --no-audit --no-fund --loglevel=error >/dev/null && npm run -s compile && npm run -s package >/dev/null'"
    $vsix = Join-Path $env:TEMP "pyite.vsix"
    if ($LASTEXITCODE -eq 0) { & $mp transfer "${Name}:/var/tmp/pyite-vscode/pyite.vsix" $vsix }
    if ($LASTEXITCODE -ne 0) {
      Say "Building the extension failed (see above); the VM is ready without it. Try again with -VsCode."
    } else {
      & $codeCmd --install-extension $vsix --force | Out-Null
      if ($LASTEXITCODE -eq 0) { Say "Installed the PYITE extension in VS Code: open the PYITE view (its icon in the activity bar)." }
      else { Say "VS Code didn't install $vsix (see above). Install it from VS Code: Extensions, ..., Install from VSIX." }
    }
  }
}

# 5. Lesson videos for offline use (they stream without it), as vm/up.sh asks: once the VM is ready, since the list
# by area comes from labctl in the VM. -Videos LIST|all|none answers it; -Yes or no console: none. Nothing is asked
# while videos.yaml lists no videos.
if ($Videos -ne "none" -and ($Videos -or ($ask -and -not $OnlyAreas))) {
  $tsv = (Vm labctl videos list --tsv 2>$null | Out-String).Trim()
  if ($LASTEXITCODE -eq 0 -and $tsv) {
    $list = @()
    if ($Videos) { $list = @($Videos -split '[,\s]+' | Where-Object { $_ }) }
    else {
      Write-Host ""
      Say "5. Lesson videos: download them for offline use? (Without a download they stream from the internet.)"
      $rows = @($tsv -split "`n" | ForEach-Object { , ($_.TrimEnd("`r") -split "`t") })
      for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]; $b = [double]$r[3]
        $sz = if ($b -ge 1e8) { "{0:N1} GB" -f ($b / 1e9) } else { "{0:N0} MB" -f ($b / 1e6) }
        $done = if ($r[4] -eq $r[3]) { " (downloaded)" } else { "" }
        Say ("   {0,2}) {1,-14} {2,7}  {3} lessons, {4}{5}" -f ($i + 1), $r[0], $sz, $r[2], $r[1], $done)
      }
      while ($true) {
        $a = (Read-Host "   Numbers to download, e.g. 1,3 (all = every area; Enter = none; later: pyite videos)").Trim() -replace '\s', ''
        if (-not $a) { break }
        if ($a -eq "all") { $list = @("all"); break }
        $list = @(); $ok = $true
        foreach ($x in ($a -split ',')) {
          $n = 0
          if ([int]::TryParse($x, [ref]$n) -and $n -ge 1 -and $n -le $rows.Count) { $list += $rows[$n - 1][0] } else { $ok = $false }
        }
        if ($ok -and $list.Count) { break }
        Say "     Type numbers from 1 to $($rows.Count), separated by commas, or all"
      }
    }
    if ($list.Count) {
      Write-Host ""
      Vm labctl videos get @list
      if ($LASTEXITCODE -ne 0) { Say "Some videos did not download; try again later: pyite videos" }
    }
  }
}

Write-Host ""
Say "PYITE VM is ready."
if ($up) {
  Say "  Open the web UI:    $url"
  if ($url -ne "http://${uiHost}:8080") { Say "                      (also http://${uiHost}:8080)" }
} else {
  Say "  The web UI should be at $url but doesn't answer yet. Check it in the VM with:"
  Say "    multipass exec $Name -- systemctl status pyite-ui"
}
Say "  Shell into the VM:  multipass shell $Name"
Say "  List labs:          multipass exec $Name -- labctl list"
Say "  Stop it (frees its memory):  multipass stop $Name     start again:  multipass start $Name"
Say "  Update PYITE:       run this script again$(if ($Release -or $tarball) { ' with -Release latest' })"

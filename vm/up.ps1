# Create (or start) the PYITE VM on Windows 11 (Home or Pro) and provision it: the Windows twin of vm/up.sh.
# The VM is an Ubuntu 24.04 VM made by Multipass on Windows' own hypervisor (Multipass's "hcs" driver).
# It needs the Virtual Machine Platform feature on, and no security setting changed.
#   powershell -ExecutionPolicy Bypass -File up.ps1              # new VM: size M (16 GB, 8 CPUs), or S on a smaller machine
#   powershell -ExecutionPolicy Bypass -File up.ps1 -Size L      # S M L XL XXL (docs/MACHINE_SIZES.md)
#   powershell -ExecutionPolicy Bypass -File up.ps1 -NoSrLinux   # FRR only
#   ... -Name pyite2                     # another VM (default pyite); its UI is at http://pyite2.mshome.net:8080
#   ... -Source C:\path\pyite.bundle     # install from a git bundle (or another git URL) instead of GitHub
# Run it again to update: it pulls the latest PYITE into the VM and reruns the installer.
# A size that would leave Windows less than a quarter of its memory is refused.
# Plain Windows PowerShell 5.1: nothing to install but Multipass. Keep this file ASCII (5.1 reads it as ANSI).
param(
  [string]$Size = "",
  [string]$Name = "pyite",
  [string]$Source = "https://github.com/Meetostikku/pyite.git",
  [switch]$NoSrLinux
)

$ErrorActionPreference = "Continue"   # native tools (multipass) are checked by exit code
$ProgressPreference = "SilentlyContinue"

function Say([string]$msg) { Write-Host $msg }
function Step([string]$msg) { Write-Host ""; Write-Host "==> $msg" -ForegroundColor Cyan }
function Fail([string]$msg, [int]$code = 1) { Write-Host $msg; exit $code }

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

$vmp = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'" -ErrorAction SilentlyContinue
if (-not $vmp -or $vmp.InstallState -ne 1) {
  Say "PYITE's VM runs on Windows' own hypervisor, which needs the Windows feature 'Virtual Machine Platform'."
  Say "It is off on this computer. Turning it on changes no security setting."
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

$driver = (& $mp get local.driver 2>$null | Out-String).Trim()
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
  $cs = Get-CimInstance -ClassName Win32_ComputerSystem
  $hostGB = [int][math]::Floor($cs.TotalPhysicalMemory / 1GB)
  $hostCPUs = [int]$cs.NumberOfLogicalProcessors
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
$pick = if ($Size) { $Size } else { "M" }
if (-not $Size -and ($suggest -eq "S" -or -not $suggest)) { $pick = "S" }
$memGB = (SizeRow $pick).GB
$cpus = (SizeRow $pick).CPUs
# never more CPUs than three quarters of the host's
if ($cpus * 4 -gt $hostCPUs * 3) { $cpus = [math]::Max(2, [math]::Floor($hostCPUs * 3 / 4)) }

# ------------------------------------------------------------------ the VM
$bundle = $null
if ($Source -match '\.bundle$') {
  if (-not (Test-Path -LiteralPath $Source)) { Fail "No such file: $Source" }
  $bundle = (Resolve-Path -LiteralPath $Source).Path
}
$sourceGiven = $PSBoundParameters.ContainsKey("Source")
$uiHost = "$($Name.ToLower()).mshome.net"
$installArgs = @()
if ($NoSrLinux) { $installArgs += "--no-srlinux" }

function Vm { & $mp exec $Name -- @args }

$info = & $mp info $Name --format json 2>$null | Out-String
if ($LASTEXITCODE -eq 0 -and $info.Trim()) {
  $state = (($info | ConvertFrom-Json).info.$Name).state
  if ($state -eq "Deleted") {
    Fail "$Name was deleted but not purged. Bring it back with 'multipass recover $Name', or remove it for good with 'multipass purge', then run this again."
  }
  if ($state -ne "Running") {
    Step "Starting $Name"
    & $mp start $Name
    if ($LASTEXITCODE -ne 0) { Fail "Multipass could not start $Name (see above)." }
  }
  if ($Size) {
    $curMem = [double](((& $mp get "local.$Name.memory" 2>$null | Out-String).Trim()) -replace '[^0-9.]', '')
    $curCpus = [int]((& $mp get "local.$Name.cpus" 2>$null | Out-String).Trim())
    if ([math]::Round($curMem) -ne $memGB -or $curCpus -ne $cpus) {
      Say "$Name has $curMem GB and $curCpus CPUs; size $Size is $memGB GB and $cpus CPUs. To resize it (running labs stop):"
      Say "  multipass stop $Name"
      Say "  multipass set local.$Name.memory=${memGB}G"
      Say "  multipass set local.$Name.cpus=$cpus"
      Say "and run this again with -Size $Size."
      Fail "Nothing changed."
    }
    $installArgs += @("--size", $Size)
  }
  $new = $false
} else {
  Step "Creating $Name`: size $pick ($memGB GB, $cpus CPUs, 60 GB disk)"
  if (-not $Size -and $suggest -and $suggest -ne $pick) {
    Say "  This computer ($hostGB GB) could take size $suggest`: add -Size $suggest (docs/MACHINE_SIZES.md)."
  }
  & $mp launch 24.04 --name $Name --cpus $cpus --memory "${memGB}G" --disk 60G --timeout 1800
  if ($LASTEXITCODE -ne 0) { Fail "Multipass could not create $Name (see above)." }
  $installArgs += @("--size", $pick)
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

Step "Installing PYITE in $Name (the first time downloads a few GB: 10-20 minutes)"
Vm sudo bash /pyite/scripts/install.sh @installArgs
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

Write-Host ""
Say "PYITE VM is ready."
if ($up) {
  Say "  Open the web UI:    $url"
} else {
  Say "  The web UI should be at $url but doesn't answer yet. Check it in the VM with:"
  Say "    multipass exec $Name -- systemctl status pyite-ui"
}
Say "  Shell into the VM:  multipass shell $Name"
Say "  List labs:          multipass exec $Name -- labctl list"
Say "  Stop it (frees its memory):  multipass stop $Name     start again:  multipass start $Name"
Say "  Update PYITE:       run this script again"

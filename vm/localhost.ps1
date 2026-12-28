# PYITE on Windows: the same addresses as on macOS and Linux (Gitea #1485).
# Browsers send every *.localhost name to this computer's own loopback address, which can't reach the
# Multipass VM at <vm>.mshome.net. This relays 127.0.0.1 (and [::1]) ports 8080 and 8081 to the VM, so the
# UI is at http://localhost:8080 and each lab page at http://<lab>--<node>--<port>.localhost:8081/, the
# same address on every OS (an OpenID Connect issuer URL stays fixed).
# It listens on the loopback address only (nothing else on the network can reach it), runs as you, and
# needs no administrator rights and no setting changed: vm\up.ps1 installs it.
#   powershell -ExecutionPolicy Bypass -File localhost.ps1 -Install [-Name pyite]   # start it now and at every sign-in
#   powershell -ExecutionPolicy Bypass -File localhost.ps1 -Uninstall               # stop it and remove it
#   powershell -ExecutionPolicy Bypass -File localhost.ps1 [-Name pyite]            # run it here (what sign-in runs)
#   powershell -ExecutionPolicy Bypass -File localhost.ps1 -Status                  # which VM localhost reaches
# One at a time: localhost reaches the VM it was last installed for. Plain Windows PowerShell 5.1; the
# relay is a few lines of C# that Windows' own .NET compiler builds when it starts. Keep this file ASCII.
param(
  [string]$Name = "pyite",
  [switch]$Install,
  [switch]$Uninstall,
  [switch]$Status
)

$ErrorActionPreference = "Stop"
$Ports = @(8080, 8081)
$Dir = Join-Path $env:LOCALAPPDATA "PYITE"
$Self = Join-Path $Dir "localhost.ps1"
$Startup = [Environment]::GetFolderPath("Startup")
$Link = Join-Path $Startup "PYITE localhost.lnk"
$Log = Join-Path $Dir "localhost.log"

function Running {
  Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine -like "*PYITE\localhost.ps1*" -and $_.ProcessId -ne $PID }
}

function StopAll { Running | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }

if ($Status) {
  $p = @(Running)
  if ($p.Count -eq 0) { Write-Host "Not running: localhost:8080 doesn't reach a PYITE VM."; exit 1 }
  $vm = if ($p[0].CommandLine -match '-Name\s+"?([A-Za-z0-9-]+)') { $Matches[1] } else { "pyite" }
  Write-Host "Running: http://localhost:8080 and *.localhost:8081 reach $vm.mshome.net"
  exit 0
}

if ($Uninstall) {
  StopAll
  Remove-Item -LiteralPath $Link -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction SilentlyContinue   # the script and its log
  Write-Host "Stopped and removed. Open PYITE at http://<vm>.mshome.net:8080 instead."
  exit 0
}

if ($Install) {
  if ($Name -notmatch '^[A-Za-z0-9-]+$') { Write-Host "Not a VM name: $Name"; exit 1 }
  New-Item -ItemType Directory -Force -Path $Dir | Out-Null
  if ((Resolve-Path -LiteralPath $PSCommandPath).Path -ne $Self) { Copy-Item -LiteralPath $PSCommandPath -Destination $Self -Force }
  StopAll   # localhost reaches one VM: the one installed last
  $args1 = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Self`" -Name $Name"
  $ws = New-Object -ComObject WScript.Shell
  $sc = $ws.CreateShortcut($Link)
  $sc.TargetPath = Join-Path $PSHOME "powershell.exe"
  $sc.Arguments = $args1
  $sc.WorkingDirectory = $Dir
  $sc.WindowStyle = 7   # minimized: the -WindowStyle Hidden above hides it at once
  $sc.Description = "PYITE: localhost:8080 and *.localhost:8081 to the $Name VM"
  $sc.Save()
  # started by WMI, so it isn't in this shell's job: an SSH session ends every process it started
  $exe = Join-Path $PSHOME "powershell.exe"
  $r = $null
  try {
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -ErrorAction Stop `
      -Arguments @{ CommandLine = "`"$exe`" $args1"; CurrentDirectory = $Dir }
  } catch { }
  if (-not $r -or $r.ReturnValue -ne 0) { Start-Process -FilePath $exe -ArgumentList $args1 -WindowStyle Hidden }
  Write-Host "localhost:8080 and *.localhost:8081 now reach $Name.mshome.net (and will after every sign-in)."
  exit 0
}

# ---------------------------------------------------------------- the relay
$mutex = New-Object System.Threading.Mutex($false, "Local\PYITE-localhost")
if (-not $mutex.WaitOne(0)) { exit 0 }   # one is running already

Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

public static class PyiteLocalhost {
    public static string Remote;
    public static string LogFile;

    static void Note(string s) {
        try { File.AppendAllText(LogFile, DateTime.Now.ToString("s") + " " + s + Environment.NewLine); } catch { }
    }

    public static int Listen(int port) {
        int n = 0;
        foreach (IPAddress a in new IPAddress[] { IPAddress.Loopback, IPAddress.IPv6Loopback }) {
            TcpListener l;
            try { l = new TcpListener(a, port); l.ExclusiveAddressUse = true; l.Start(); }
            catch (Exception e) { Note("not listening on " + a + " port " + port + ": " + e.Message); continue; }
            n++;
            TcpListener lc = l; int pc = port;
            Thread t = new Thread(delegate () { Accept(lc, pc); });
            t.IsBackground = true;
            t.Start();
        }
        return n;
    }

    static void Accept(TcpListener l, int port) {
        while (true) {
            TcpClient c;
            try { c = l.AcceptTcpClient(); } catch (Exception e) { Note("accept: " + e.Message); Thread.Sleep(1000); continue; }
            TcpClient cc = c;
            Thread t = new Thread(delegate () { Serve(cc, port); });
            t.IsBackground = true;
            t.Start();
        }
    }

    static IPAddress Vm() {
        IPAddress six = null;
        foreach (IPAddress a in Dns.GetHostAddresses(Remote)) {
            if (a.AddressFamily == AddressFamily.InterNetwork) return a;
            if (six == null) six = a;
        }
        if (six == null) throw new Exception("no address for " + Remote);
        return six;
    }

    static void Serve(TcpClient c, int port) {
        TcpClient up = null;
        try {
            IPAddress ip = Vm();   // looked up for every connection: the VM's address can change
            up = new TcpClient(ip.AddressFamily);
            up.Connect(ip, port);
            c.NoDelay = true; up.NoDelay = true;
            NetworkStream a = c.GetStream(), b = up.GetStream();
            Task toVm = a.CopyToAsync(b, 65536), toBrowser = b.CopyToAsync(a, 65536);
            if (Task.WaitAny(toVm, toBrowser) == 0) {
                try { up.Client.Shutdown(SocketShutdown.Send); } catch { }   // the browser is done sending
                toBrowser.Wait(TimeSpan.FromMinutes(10));
            }
        } catch (Exception e) {
            if (up == null || !up.Connected) Note("port " + port + ": can't reach " + Remote + ": " + e.Message);
        } finally {
            try { c.Close(); } catch { }
            try { if (up != null) up.Close(); } catch { }
        }
    }
}
"@

New-Item -ItemType Directory -Force -Path $Dir | Out-Null
[PyiteLocalhost]::Remote = "$($Name.ToLower()).mshome.net"
[PyiteLocalhost]::LogFile = $Log
$up = 0
foreach ($p in $Ports) { $up += [PyiteLocalhost]::Listen($p) }
if ($up -eq 0) { exit 1 }   # every port taken: the reasons are in the log
while ($true) { Start-Sleep -Seconds 3600 }

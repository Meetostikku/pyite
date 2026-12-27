"""vm/localhost.ps1, the Windows relay that gives the UI and lab pages the same addresses as on macOS and
Linux (Gitea #1485). No PowerShell here, so these read the scripts: Windows PowerShell 5.1 reads them as
ANSI, the relay listens on loopback only, changes no security setting, and up.ps1 installs it."""
import re
from pathlib import Path

VM = Path(__file__).resolve().parents[2] / "vm"
RELAY = (VM / "localhost.ps1").read_bytes()
UP = (VM / "up.ps1").read_text()


def test_ascii_for_powershell_5_1():
    assert all(b < 128 for b in RELAY)


def test_loopback_only_and_both_ports():
    text = RELAY.decode()
    assert "IPAddress.Loopback" in text and "IPAddress.IPv6Loopback" in text
    assert not re.search(r"IPAddress\.(Any|IPv6Any)|0\.0\.0\.0", text)
    assert "$Ports = @(8080, 8081)" in text


def test_no_admin_and_no_security_change():
    text = RELAY.decode().lower()
    for word in ("netsh", "new-netfirewallrule", "set-mppreference", "set-executionpolicy", "runas",
                 "register-scheduledtask", "hklm:"):
        assert word not in text, word
    assert "startup" in text   # started at sign-in from the user's own Startup folder


def test_up_installs_it_unless_told_not_to():
    assert "[switch]$NoLocalhost" in UP
    assert '"${Name}:/pyite/vm/localhost.ps1"' in UP and "-Install -Name $Name" in UP
    assert '$url = "http://localhost:8080"' in UP          # printed only once it answers

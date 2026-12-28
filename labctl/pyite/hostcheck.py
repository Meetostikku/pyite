"""Does this VM have the kernel and AppArmor settings PYITE needs? (Gitea #250, #867)

scripts/install.sh installs scripts/host/90-pyite.conf (sysctls) and scripts/host/pyite-modules.conf
(kernel modules), and scripts/host/apparmor-unix-chkpwd as the VM's AppArmor local include for unix_chkpwd
(#867). An existing VM only gets a newer list when install.sh is run again, so a setting added
later (#130's net.core.fb_tunnels_only_for_init_net) can be missing and labs then behave differently.
`labctl start` reads the same two files and warns, with the command that fixes it. It never changes a
setting itself.
"""
from __future__ import annotations

import os
from pathlib import Path

from . import core

HOST_DIR = core.REPO / "scripts" / "host"
SYSCTL_FILE = HOST_DIR / "90-pyite.conf"
MODULES_FILE = HOST_DIR / "pyite-modules.conf"
APPARMOR_FILE = HOST_DIR / "apparmor-unix-chkpwd"
APPARMOR_PROFILE = Path("/etc/apparmor.d/unix-chkpwd")
APPARMOR_LOCAL = Path("/etc/apparmor.d/local/unix-chkpwd")


def _lines(path: Path) -> list[str]:
    try:
        text = path.read_text()
    except OSError:
        return []
    return [ln.strip() for ln in text.splitlines() if ln.strip() and not ln.lstrip().startswith(("#", ";"))]


def wanted_sysctls(path: Path = SYSCTL_FILE) -> dict[str, str]:
    """key -> value, as sysctl.d(5) reads the file."""
    out = {}
    for ln in _lines(path):
        if "=" in ln:
            k, v = ln.split("=", 1)
            out[k.strip().lstrip("-")] = " ".join(v.split())
    return out


def wanted_modules(path: Path = MODULES_FILE) -> list[str]:
    return [ln.split()[0] for ln in _lines(path)]


def _ok(have: str, want: str) -> bool:
    if have == want:
        return True
    try:   # a limit someone raised further is fine (gc_thresh, inotify); a 0/1 switch must match
        h, w = int(have), int(want)
    except ValueError:
        return False
    return w > 1 and h >= w


def missing_sysctls(want: dict[str, str] | None = None, proc: Path = Path("/proc/sys")) -> list[tuple[str, str, str | None]]:
    """(key, wanted, current or None when the kernel doesn't have it) for each setting that differs."""
    out = []
    for k, w in (wanted_sysctls() if want is None else want).items():
        try:
            have = " ".join((proc / k.replace(".", "/")).read_text().split())
        except OSError:
            have = None
        if have is None or not _ok(have, w):
            out.append((k, w, have))
    return out


def _builtin(mod: str) -> bool:
    try:
        text = Path(f"/lib/modules/{os.uname().release}/modules.builtin").read_text()
    except OSError:
        return False
    return any(Path(ln).name.split(".")[0].replace("-", "_") == mod for ln in text.split())


def missing_modules(want: list[str] | None = None, sys_module: Path = Path("/sys/module")) -> list[str]:
    return [m for m in (wanted_modules() if want is None else want)
            if not (sys_module / m).exists() and not _builtin(m)]


def missing_apparmor(want: Path = APPARMOR_FILE, profile: Path = APPARMOR_PROFILE,
                     local: Path = APPARMOR_LOCAL) -> list[str]:
    """The rules of scripts/host/apparmor-unix-chkpwd that the VM's local include lacks; [] when the VM has
    no unix-chkpwd profile at all (nothing then confines the program)."""
    if not profile.exists():
        return []
    have = set(_lines(local))
    return [r for r in _lines(want) if r not in have]


def warnings(sysctls: list | None = None, modules: list | None = None, apparmor: list | None = None) -> list[str]:
    """The lines `labctl start` prints, or [] when this VM has everything."""
    sysctls = missing_sysctls() if sysctls is None else sysctls
    modules = missing_modules() if modules is None else modules
    apparmor = missing_apparmor() if apparmor is None else apparmor
    if not sysctls and not modules and not apparmor:
        return []
    out = ["warning: this VM is missing kernel or AppArmor settings PYITE needs (a newer scripts/install.sh added them);",
           "         labs still start, but may behave differently from the workbook:"]
    for k, w, have in sysctls:
        out.append(f"           {k} = {w}  (now {'not available' if have is None else have})")
    if modules:
        out.append(f"           kernel modules not loaded: {', '.join(modules)}")
    if apparmor:
        out.append(f"           AppArmor unix-chkpwd profile without: {' '.join(apparmor)}"
                   "  (non-root logins on Red Hat family nodes fail)")
    out.append("         fix it (as root in the VM), then restart the lab:")
    if modules:
        out.append(f"           sudo install -m 644 {MODULES_FILE} /etc/modules-load.d/pyite.conf"
                   f" && sudo modprobe -a {' '.join(modules)}")
    if sysctls:   # after the modules: net.mpls.* exists only once mpls_router is loaded
        out.append(f"           sudo install -m 644 {SYSCTL_FILE} /etc/sysctl.d/90-pyite.conf && sudo sysctl -q --system")
    if apparmor:
        out.append(f"           sudo install -m 644 {APPARMOR_FILE} {APPARMOR_LOCAL}"
                   f" && sudo apparmor_parser -r {APPARMOR_PROFILE}")
    out.append(f"         (or run the whole installer again: sudo {core.REPO / 'scripts' / 'install.sh'})")
    return out

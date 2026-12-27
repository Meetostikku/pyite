"""VM integration check for simulated Wi-Fi radios (ADR-0018); not a unit test (pytest doesn't collect it).

Run in the VM as root, under the heavy-lab lock, from the repository:
    flock -w 3600 /tmp/pyite-linux-heavy.lock timeout 600 sudo python3 labctl/tests/vm_radios_check.py

Starts two copies of the fixture lab (labctl/tests/fixtures/radios-lab) under two lab prefixes, both on
channel 6 with the same SSID, and checks: each node has its declared interface and type; no radio is left in
the VM's own namespace; each station sees only its own copy's AP and joins it; the sensor's monitor radio in
another node captures the 4-way handshake (EAPOL); after stop no radio of either copy is left. Exit 0 when
every check passes. Every command has a time limit.
"""
import contextlib
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from pyite import core, radios  # noqa: E402

FIXTURE = HERE / "fixtures" / "radios-lab"
PREFIXES = ["radiochk1", "radiochk2"]   # two copies of one lab, as a learner's and a test agent's
results = []


@contextlib.contextmanager
def prefix(p):
    old = os.environ.get(core.PREFIX_ENV)
    os.environ[core.PREFIX_ENV] = p
    try:
        yield
    finally:
        if old is None:
            os.environ.pop(core.PREFIX_ENV, None)
        else:
            os.environ[core.PREFIX_ENV] = old


def check(name, ok, detail=""):
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'} {name}{f': {detail}' if detail and not ok else ''}", flush=True)


def ex(lab, node, cmd, t=20):
    r = subprocess.run(["timeout", str(t), "docker", "exec", lab.container(node), "sh", "-c", cmd],
                       capture_output=True, text=True, timeout=t + 10)
    return r.stdout.strip()


def main():
    lab = core.load_lab(FIXTURE)
    init_before = len(list(Path("/sys/class/ieee80211").glob("*")))
    up = []
    try:
        for p in PREFIXES:
            with prefix(p):
                t0 = time.time()
                core.deploy(lab)
                up.append(p)
                print(f"deployed {lab.clab_name} in {time.time() - t0:.0f} s", flush=True)
        check("no radio in the VM's own namespace", len(list(Path("/sys/class/ieee80211").glob("*"))) == init_before)
        macs = {}
        for p in PREFIXES:
            with prefix(p):
                types = {n: ex(lab, n, "iw dev 2>/dev/null | grep -E 'Interface|type' | tr -s '\\t\\n' '  '") for n in lab.nodes}
                check(f"{p}: interfaces", "wlan0 type managed" in types["sta1"] and "mon0 type monitor" in types["sensor"]
                      and "wlan0" in types["ap1"], str(types))
                macs[p] = ex(lab, "ap1", "cat /sys/class/net/wlan0/address")
        check("the two copies' APs have different addresses", len(set(macs.values())) == 2, str(macs))
        time.sleep(6)
        for p in PREFIXES:
            with prefix(p):
                scan = ex(lab, "sta1", "timeout 5 wpa_cli -p /run/wpa scan >/dev/null; sleep 4; "
                          "timeout 5 wpa_cli -p /run/wpa scan_results | grep -oE '^([0-9a-f]{2}:){5}[0-9a-f]{2}'", 30)
                check(f"{p}: station sees only its own AP", scan.split() == [macs[p]], f"scan={scan!r} own={macs[p]}")
                st = ex(lab, "sta1", "timeout 5 wpa_cli -p /run/wpa status | grep wpa_state")
                check(f"{p}: station joined", st == "wpa_state=COMPLETED", st)
        with prefix(PREFIXES[0]):   # the sensor's monitor radio, another node, sees the handshake
            ex(lab, "sensor", "(timeout 20 tcpdump -i mon0 -U -w /tmp/cap.pcap >/dev/null 2>&1 &)")
            time.sleep(2)
            ex(lab, "sta1", "timeout 5 wpa_cli -p /run/wpa disconnect >/dev/null; sleep 1; timeout 5 wpa_cli -p /run/wpa reconnect >/dev/null")
            time.sleep(8)
            n = ex(lab, "sensor", "pkill tcpdump; sleep 1; timeout 10 tcpdump -nn -r /tmp/cap.pcap 2>/dev/null | grep -c EAPOL", 30)
            check("sensor mon0 captures the 4-way handshake", n.isdigit() and int(n) >= 4, f"EAPOL frames: {n}")
            argv = core.tcpdump_argv(lab, "sensor", "mon0", "", pcap=True, count=5)   # what `labctl capture` and the UI run
            r = subprocess.run(["timeout", "15", *argv], capture_output=True, timeout=30)
            check("labctl capture on sensor:mon0", r.stdout[:4] in (b"\xd4\xc3\xb2\xa1", b"\xa1\xb2\xc3\xd4") and len(r.stdout) > 100,
                  r.stderr.decode()[-200:])
    finally:
        for p in up:
            with prefix(p):
                out = core.destroy(lab)
                left = [x for x in radios.leftover(f"{core.PREFIX}-{lab.clab_name}-")]
                check(f"{p}: no radio left after stop", not left and "radios still" not in out, f"{left} {out[-200:]}")
    check("VM's own namespace unchanged", len(list(Path("/sys/class/ieee80211").glob("*"))) == init_before)
    print(f"{sum(results)}/{len(results)} checks passed")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())

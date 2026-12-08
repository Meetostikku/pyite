"""P02: machine sizes (docs/MACHINE_SIZES.md): a lab's computed size, the VM's size, and vm/up.sh --size."""
import os
import re
import subprocess
import sys
from pathlib import Path

import pytest

from pyite import core, resources

REPO = Path(__file__).resolve().parents[2]


def test_size_thresholds():
    # the VM keeps 1.5 GB for itself and 0.5 GB spare
    assert resources.size_for(0) == "S"
    assert resources.size_for(8 * 1024 - 2048) == "S"
    assert resources.size_for(8 * 1024 - 2047) == "M"
    assert resources.size_for(20 * 1024) == "L"
    assert resources.size_for(40 * 1024) == "XL"
    assert resources.size_for(100 * 1024) == "XXL"


class _Lab:
    def __init__(self, **kinds):
        self.nodes = {f"{k}{i}": {"kind": k} for k, n in kinds.items() for i in range(n)}


def test_few_nodes_count_at_the_largest_many_at_the_average_with_headroom():
    fp = {"frr": 168, "host": 80, "avg": {"frr": 58, "host": 15}}
    assert resources.estimate_mb(_Lab(frr=3, host=2), fp) == 3 * 168 + 2 * 80
    assert resources.estimate_mb(_Lab(frr=90), fp) == round(90 * 58 * resources.AVG_HEADROOM)
    assert resources.estimate_mb(_Lab(frr=90), {"frr": 168}) == 90 * 168     # no average measured yet


def test_every_lab_has_a_size_and_none_is_above_m():
    fp = {"frr": 168, "host": 80, "srl": 2585,    # measured, 2026-11-24
          "avg": {"frr": 58, "host": 15}}         # averages over the big lab's 52 routers, 14 hosts (2026-12-01)
    sizes = {l.id: resources.lab_size(l, fp)["size"] for l in core.all_labs(include_off=True) if l.nodes}
    assert sizes and set(sizes.values()) <= {"S", "M"}, "decision 2: today's labs are all M or smaller"


def test_vm_size_recorded_or_read_from_memory(tmp_path, monkeypatch):
    f = tmp_path / "settings.yaml"
    monkeypatch.setattr(core, "SETTINGS", f)
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))
    assert resources.vm_size(15990) == "M"     # a 16 GiB VM, less what the kernel keeps
    assert resources.vm_size(7800) == "S"
    assert resources.vm_size(4000) == "S"
    assert resources.vm_size(None) is None
    f.write_text("size: L\n")
    assert resources.vm_size(15990) == "L"


def test_up_scripts_table_matches_resources():
    m = re.search(r'^SIZES="([^"]+)"', (REPO / "vm/up.sh").read_text(), re.M)
    table = [tuple(s.split(":")) for s in m.group(1).split()]
    assert [(n, int(g), int(c)) for n, g, c in table] == resources.SIZES
    m = re.search(r"^\$Sizes = '([^']+)'", (REPO / "vm/up.ps1").read_text(), re.M)   # the Windows twin
    assert m, "vm/up.ps1 lost its $Sizes table"
    table = [tuple(s.split(":")) for s in m.group(1).split()]
    assert [(n, int(g), int(c)) for n, g, c in table] == resources.SIZES
    from importlib.util import module_from_spec, spec_from_file_location
    spec = spec_from_file_location("ps", REPO / "scripts/pyite-settings.py")
    ps = module_from_spec(spec); spec.loader.exec_module(ps)
    assert ps.SIZES == {n: g for n, g, _ in resources.SIZES}


WRITABLE = ("labs", "packs", "reviews", ".run")


def up(tmp_path, *args, host_gb=36, cpus=14, exists=False, writable=WRITABLE):
    """Run vm/up.sh against a stand-in limactl that only logs its calls. `writable`: the folders the
    existing VM already mounts writable."""
    bin_ = tmp_path / "bin"; bin_.mkdir(exist_ok=True)
    log = tmp_path / "calls"
    mounts = ",".join(f'{{"location":"{REPO}/{d}","writable":true}}' for d in writable)
    (tmp_path / "mounts.json").write_text(f'[{{"location":"{REPO}","writable":false}},{mounts}]')
    (bin_ / "limactl").write_text(f"""#!/bin/sh
echo "$@" >> {log}
case "$1 $2 $4" in
  "list -q"*) {"echo pyite" if exists else "true"} ;;
  *Mounts*) cat {tmp_path / "mounts.json"} ;;
  "list pyite"*) echo "8 17179869184" ;;
esac
""")
    (bin_ / "limactl").chmod(0o755)
    env = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "PYITE_HOST_GB": str(host_gb), "PYITE_HOST_CPUS": str(cpus)}
    env.pop("PYITE_SIZE", None); env.pop("PYITE_MEMORY", None); env.pop("PYITE_CPUS", None)
    r = subprocess.run(["bash", str(REPO / "vm/up.sh"), *args], capture_output=True, text=True, env=env)
    return r, (log.read_text() if log.exists() else "")


def test_up_new_vm_defaults_to_m_and_suggests_bigger(tmp_path):
    r, calls = up(tmp_path)
    assert r.returncode == 0, r.stderr
    assert '.cpus=8 | .memory="16GiB"' in calls and "--size M" in calls
    assert "could take size L" in r.stdout


def test_up_small_host_gets_s(tmp_path):
    r, calls = up(tmp_path, host_gb=16, cpus=8)
    assert '.cpus=4 | .memory="8GiB"' in calls and "--size S" in calls


def test_up_refuses_a_size_too_big(tmp_path):
    r, calls = up(tmp_path, "--size", "XL")
    assert r.returncode == 1 and "leaves too little" in r.stdout and "start" not in calls


def test_up_resizes_an_existing_vm(tmp_path):
    r, calls = up(tmp_path, "--size", "l", exists=True)
    assert r.returncode == 0, r.stderr
    assert "stop pyite" in calls and "edit pyite --tty=false --start=false --cpus 10 --memory 24" in calls
    assert "--size L" in calls            # CPUs capped at 3/4 of a 14-core host


def test_up_existing_vm_same_size_no_restart(tmp_path):
    r, calls = up(tmp_path, "--size", "M", exists=True)
    assert "stop" not in calls and "edit" not in calls and "--size M" in calls


def test_up_gives_an_older_vm_a_writable_packs_folder(tmp_path):
    r, calls = up(tmp_path, exists=True, writable=("labs", "reviews", ".run"))
    assert r.returncode == 0, r.stderr
    assert "writable: packs/" in r.stdout
    assert "stop pyite" in calls and f'"location":"{REPO}/packs","mountPoint":"/pyite/packs","writable":true' in calls


def test_up_leaves_a_current_vm_alone(tmp_path):
    r, calls = up(tmp_path, exists=True)
    assert "stop" not in calls and "edit" not in calls


def test_settings_script_records_size(tmp_path):
    f = tmp_path / "s.yaml"
    run = lambda *a: subprocess.run([sys.executable, str(REPO / "scripts/pyite-settings.py"), str(f), *a],
                                    capture_output=True, text=True)
    assert run("size", "m").returncode == 0 and "size: M" in f.read_text()
    assert run("size", "Q").returncode == 2
    assert "Size: M" in run().stdout

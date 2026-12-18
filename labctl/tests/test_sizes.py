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


def up(tmp_path, *args, host_gb=36, cpus=14, exists=False, writable=WRITABLE, answers=None, settings="",
       env_extra=None):
    """Run vm/up.sh against a stand-in limactl that only logs its calls. `writable`: the folders the
    existing VM already mounts writable; `settings`: its /etc/pyite/settings.yaml. `answers`: lines typed
    at the questions (the script then acts as if in a terminal); without them stdin isn't a terminal.
    VS Code is absent unless env_extra sets PYITE_CODE."""
    bin_ = tmp_path / "bin"; bin_.mkdir(exist_ok=True)
    log = tmp_path / "calls"
    mounts = ",".join(f'{{"location":"{REPO}/{d}","writable":true}}' for d in writable)
    (tmp_path / "mounts.json").write_text(f'[{{"location":"{REPO}","writable":false}},{mounts}]')
    (tmp_path / "settings.yaml").write_text(settings)
    (bin_ / "limactl").write_text(f"""#!/bin/sh
echo "$@" >> {log}
case "$1 $2 $4" in
  "list -q"*) {"echo pyite" if exists else "true"} ;;
  *Mounts*) cat {tmp_path / "mounts.json"} ;;
  *Status*) echo Running ;;
  "list pyite"*) echo "8 17179869184" ;;
  "shell pyite /etc/pyite/settings.yaml") cat {tmp_path / "settings.yaml"} ;;
esac
""")
    (bin_ / "limactl").chmod(0o755)
    env = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "PYITE_HOST_GB": str(host_gb), "PYITE_HOST_CPUS": str(cpus),
           "PYITE_CODE": "none"}
    for k in ("PYITE_SIZE", "PYITE_MEMORY", "PYITE_CPUS", "PYITE_NO_SRLINUX", "PYITE_ASSUME_TTY"):
        env.pop(k, None)
    if answers is not None:
        env["PYITE_ASSUME_TTY"] = "1"
    env.update(env_extra or {})
    r = subprocess.run(["bash", str(REPO / "vm/up.sh"), *args], capture_output=True, text=True, env=env,
                       input="".join(a + "\n" for a in answers) if answers is not None else "")
    return r, (log.read_text() if log.exists() else "")


def fake_code(tmp_path, extensions=""):
    """A stand-in VS Code `code` command that logs its calls and lists `extensions`."""
    f = tmp_path / "code"
    f.write_text(f"""#!/bin/sh
echo "code $@" >> {tmp_path / "calls"}
[ "$1" = --list-extensions ] && printf '{extensions}'
exit 0
""")
    f.chmod(0o755)
    return str(f)


def install_call(calls):
    """The install.sh line up.sh ran in the VM (the arguments after install.sh)."""
    line = next(l for l in calls.splitlines() if "scripts/install.sh" in l)
    return line.split("scripts/install.sh", 1)[1].split()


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


# ---------------------------------------------------------------- the interactive installer (0.2.0)

def test_up_no_terminal_asks_nothing(tmp_path):
    r, calls = up(tmp_path, exists=True)
    assert r.returncode == 0, r.stderr
    assert "PYITE setup" not in r.stdout and "Summary" not in r.stdout
    assert install_call(calls) == []                 # settings stay as they are


def test_up_dry_run_changes_nothing(tmp_path):
    r, calls = up(tmp_path, "--dry-run", "--no-srlinux")
    assert r.returncode == 0, r.stderr
    assert "Dry run: nothing changed" in r.stdout
    assert "create pyite: size M (16 GB, 8 CPUs)" in r.stdout
    assert "install.sh --no-srlinux --size M" in r.stdout
    assert all(c.split()[0] == "list" for c in calls.splitlines())   # only looked


def test_up_new_vm_questions_and_answers(tmp_path):
    code = fake_code(tmp_path)
    r, calls = up(tmp_path, "--dry-run", answers=["l", "2", "", ""], env_extra={"PYITE_CODE": code})
    assert r.returncode == 0, r.stderr
    out = r.stdout + r.stderr
    assert "1. Machine size  [detected: 36 GB, 14 CPUs]" in out and "(Enter = M)" in out
    assert "XL" not in out.split("2. Lab versions")[0]        # 48 GB leaves a 36 GB host too little
    assert "VS Code found. Install the PYITE extension? [Y/n]" in out
    assert "Summary: size L, FRR only, VS Code extension" in out
    assert "install.sh --no-srlinux --size L" in out and "pyite.vsix" in out


def test_up_existing_vm_defaults_are_its_current_choices(tmp_path):
    code = fake_code(tmp_path, extensions="pyite.pyite\\n")
    r, calls = up(tmp_path, exists=True, answers=["", "", "n", ""], settings="kinds_off:\n- srl\nsize: M\n",
                  env_extra={"PYITE_CODE": code})
    assert r.returncode == 0, r.stderr
    out = r.stdout + r.stderr
    assert "pyite now: M (16 GB, 8 CPUs)" in out and "(Enter = M)" in out
    assert "[pyite now: FRR only]" in out and "Choose [2]" in out
    assert "with the PYITE extension. Update it" in out
    assert "Summary: size M (no change), FRR only, no VS Code extension" in out
    assert install_call(calls) == []                 # nothing to change: no --size, no SR Linux flag
    assert "edit" not in calls and "stop" not in calls and "--install-extension" not in calls


def test_up_existing_frr_only_vm_back_to_mixed(tmp_path):
    r, calls = up(tmp_path, exists=True, answers=["", "1", ""], settings="kinds_off: [srl]\n")
    assert r.returncode == 0, r.stderr
    assert "VS Code not found: skipped" in r.stdout and "./vm/up.sh --vscode" in r.stdout
    assert install_call(calls) == ["--with-srlinux"]


def test_up_existing_vm_new_size_resizes(tmp_path):
    r, calls = up(tmp_path, exists=True, answers=["L", "", ""])
    assert r.returncode == 0, r.stderr
    assert "Summary: size L (was M), Mixed" in r.stdout + r.stderr
    assert "edit pyite --tty=false --start=false --cpus 10 --memory 24" in calls
    assert install_call(calls) == ["--size", "L"]


def test_up_bad_answers_ask_again(tmp_path):
    r, calls = up(tmp_path, "--dry-run", answers=["Q", "XL", "s", "3", "2", ""])
    assert r.returncode == 0, r.stderr
    assert r.stdout.count("Type one of: S M L") == 2 and "Type 1 or 2" in r.stdout
    assert "install.sh --no-srlinux --size S" in r.stdout


def test_up_no_at_the_summary_changes_nothing(tmp_path):
    r, calls = up(tmp_path, answers=["", "", "n"])
    assert r.returncode == 0 and "Nothing changed." in r.stdout
    assert all(c.split()[0] == "list" for c in calls.splitlines())


def test_up_flags_for_every_answer_ask_nothing(tmp_path):
    code = fake_code(tmp_path)
    r, calls = up(tmp_path, "--dry-run", "--size", "S", "--with-srlinux", "--no-vscode", answers=[],
                  env_extra={"PYITE_CODE": code})
    assert r.returncode == 0, r.stderr
    assert "PYITE setup" not in r.stdout and "install.sh --with-srlinux --size S" in r.stdout
    assert "pyite.vsix" not in r.stdout


def test_up_yes_takes_every_default(tmp_path):
    code = fake_code(tmp_path)
    r, calls = up(tmp_path, "--dry-run", "--yes", answers=[], env_extra={"PYITE_CODE": code})
    assert r.returncode == 0, r.stderr
    assert "PYITE setup" not in r.stdout
    assert "create pyite: size M" in r.stdout and "pyite.vsix" in r.stdout


def test_up_env_no_srlinux_still_works(tmp_path):
    r, calls = up(tmp_path, env_extra={"PYITE_NO_SRLINUX": "1"})
    assert r.returncode == 0, r.stderr
    assert install_call(calls) == ["--no-srlinux", "--size", "M"]
    assert "PYITE_RERUN=cd" in calls and "./vm/up.sh" in calls   # the UI's way back to Mixed


def test_up_vscode_without_node_says_what_is_missing(tmp_path):
    code = fake_code(tmp_path)
    bin_ = tmp_path / "bin"; bin_.mkdir(exist_ok=True)
    (bin_ / "node").write_text("#!/bin/sh\necho 18\n"); (bin_ / "node").chmod(0o755)
    (bin_ / "npm").write_text("#!/bin/sh\nexit 0\n"); (bin_ / "npm").chmod(0o755)
    r, calls = up(tmp_path, "--vscode", env_extra={"PYITE_CODE": code})
    assert r.returncode == 0, r.stderr
    assert "building it needs Node.js 20 or newer" in r.stdout and "./vm/up.sh --vscode" in r.stdout
    assert "--install-extension" not in calls


def test_settings_script_records_rerun(tmp_path):
    f = tmp_path / "s.yaml"
    run = lambda *a: subprocess.run([sys.executable, str(REPO / "scripts/pyite-settings.py"), str(f), *a],
                                    capture_output=True, text=True)
    assert run("srl", "off").returncode == 0
    assert run("rerun", 'cd "/Users/x/my pyite" && ./vm/up.sh').returncode == 0
    import yaml
    s = yaml.safe_load(f.read_text())
    assert s == {"kinds_off": ["srl"], "rerun": 'cd "/Users/x/my pyite" && ./vm/up.sh'}

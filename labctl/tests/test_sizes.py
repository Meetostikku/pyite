"""P02: machine sizes (docs/MACHINE_SIZES.md): a lab's computed size, the VM's size, and vm/up.sh --size."""
import json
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
    def __init__(self, id=None, image=None, **kinds):
        self.id = id
        self.nodes = {f"{k}{i}": {"kind": k, **({"image": image} if image and k == "host" else {})}
                      for k, n in kinds.items() for i in range(n)}


HOST, FRR, LINUX, KUBE = "pyite/host:latest", "pyite/frr:latest", "pyite/linux:latest", "pyite/kube:latest"


def test_few_nodes_count_at_the_largest_many_at_the_average_with_headroom():
    fp = {"image": {FRR: 168, HOST: 80}, "image_avg": {FRR: 58, HOST: 15}}
    assert resources.estimate_mb(_Lab(frr=3, host=2), fp) == 3 * 168 + 2 * 80
    assert resources.estimate_mb(_Lab(frr=90), fp) == round(90 * 58 * resources.AVG_HEADROOM)
    assert resources.estimate_mb(_Lab(frr=90), {"image": {FRR: 168}}) == 90 * 168     # no average measured yet


def test_footprints_are_per_image_not_per_kind():
    """#1488: kind host runs many images; each counts at its own image's number, and the old per-kind host
    number (7392 MB, the heaviest image a host node ever ran) is not used."""
    old = {"frr": 168, "host": 7392, "avg": {"frr": 61, "host": 637}}       # footprint.json before #1488
    assert resources.estimate_mb(_Lab(frr=2, host=2), old) == 2 * 168 + 2 * resources.DEFAULT_MB["host"]
    fp = {**old, "image": {HOST: 20, LINUX: 90, KUBE: 700}}
    assert resources.estimate_mb(_Lab(host=2, image=LINUX), fp) == 2 * 90
    assert resources.estimate_mb(_Lab(host=3, image=KUBE), fp) == 3 * 700
    assert resources.estimate_mb(_Lab(host=1), fp) == 20
    assert resources.estimate_mb(_Lab(host=1, image="pyite/new:latest"), {}) == resources.DEFAULT_MB["host"]
    assert resources.node_image({"kind": "frr"}) == FRR and resources.node_image({"kind": "host", "image": LINUX}) == LINUX


@pytest.fixture
def sizes_dir(tmp_path, monkeypatch):
    d = tmp_path / "_sizes"
    monkeypatch.setattr(resources, "SIZES_DIR", d)
    monkeypatch.setattr(resources, "_SIZES", (None, {}))
    return d


def test_measured_peak_wins_and_is_rewritten_only_when_it_moves(sizes_dir):
    lab = _Lab(id="x-lab", host=2, image=LINUX)
    assert resources.lab_size(lab, {})["measured"] is False
    assert resources.record("x-lab", 1000.4, 2, "S")
    assert json.loads((sizes_dir / "x-lab.json").read_text())["peak_mb"] == 1000
    assert resources.estimate_mb(lab, {}) == 1000
    assert resources.lab_size(lab, {}) == {"size": "S", "need_mb": 1000, "measured": True}
    assert not resources.record("x-lab", 1090, 2)        # within 10%: the file stays as it is
    assert resources.estimate_mb(lab, {}) == 1000
    assert resources.record("x-lab", 800, 2)             # 20% less: rewritten
    assert resources.estimate_mb(lab, {}) == 800
    assert not list(sizes_dir.glob(".*"))                # no temporary file left


def test_committed_size_files_are_well_formed():
    labs = {l.id for l in core.all_labs(include_off=True)}
    for f in sorted(resources.SIZES_DIR.glob("*.json")):
        d = json.loads(f.read_text())
        assert isinstance(d.get("peak_mb"), int) and d["peak_mb"] > 0, f
        assert f.stem in labs, f"{f.name}: no lab has this id (renamed? move the file)"


def test_validate_warns_above_size_s(sizes_dir):
    assert resources.size_lint(_Lab(id="a", frr=3), {}) == []
    resources.record("b", 9000, 4)
    w = resources.size_lint(_Lab(id="b", frr=4), {})
    assert len(w) == 1 and "needs size M" in w[0] and "measured" in w[0]
    assert "estimated" in resources.size_lint(_Lab(id="c", srl=4), {})[0]


def test_learn_keys_footprints_by_image(tmp_path, monkeypatch):
    monkeypatch.setattr(resources, "FOOTPRINT", tmp_path / "footprint.json")
    node = lambda name, img, mb: {name: {"node": name, "kind": "host", "image": img, "mem_mb": mb}}
    resources.learn({"l": {"nodes": {**node("a", LINUX, 90.4), **node("b", KUBE, 650), **node("c", "", 5)}}})
    fp = json.loads((tmp_path / "footprint.json").read_text())
    assert fp["image"] == {LINUX: 90, KUBE: 650} and "host" not in fp
    many = {f"h{i}": {"node": f"h{i}", "kind": "host", "image": HOST, "mem_mb": 10 + i} for i in range(resources.MANY)}
    resources.learn({"big": {"nodes": many}})
    fp = json.loads((tmp_path / "footprint.json").read_text())
    assert fp["image"][HOST] == 10 + resources.MANY - 1 and fp["image_avg"][HOST] == round(10 + (resources.MANY - 1) / 2)


def test_sizes_from_ci_reads_the_size_lines():
    from importlib.util import module_from_spec, spec_from_file_location
    spec = spec_from_file_location("sfc", REPO / "scripts/dev/sizes-from-ci.py")
    m = module_from_spec(spec); spec.loader.exec_module(m)
    log = ("=================== a\nSIZE a 300 MB peak, 3 nodes, size S (recorded)\nOK  a\n"
           "SIZE b 9000 MB peak, 12 nodes, size M\nSIZE a 320 MB peak, 3 nodes, size S\n")
    assert m.parse(log) == {"a": (320, 3), "b": (9000, 12)}


def test_every_lab_has_a_size_and_none_is_above_m():
    fp = {"frr": 168, "srl": 2585,                # measured, 2026-11-24 (per kind, before #1488)
          "avg": {"frr": 58},                     # averages over the big lab's 52 routers (2026-12-01)
          "image": {HOST: 80}, "image_avg": {HOST: 15}}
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
       env_extra=None, nested="false", videos_tsv=""):
    """Run vm/up.sh against a stand-in limactl that only logs its calls. `writable`: the folders the
    existing VM already mounts writable; `settings`: its /etc/pyite/settings.yaml; `videos_tsv`: what
    `labctl videos list --tsv` prints in the VM. `answers`: lines typed
    at the questions (the script then acts as if in a terminal); without them stdin isn't a terminal.
    VS Code is absent unless env_extra sets PYITE_CODE."""
    bin_ = tmp_path / "bin"; bin_.mkdir(exist_ok=True)
    log = tmp_path / "calls"
    mounts = ",".join(f'{{"location":"{REPO}/{d}","writable":true}}' for d in writable)
    (tmp_path / "mounts.json").write_text(f'[{{"location":"{REPO}","writable":false}},{mounts}]')
    (tmp_path / "settings.yaml").write_text(settings)
    (tmp_path / "videos.tsv").write_text(videos_tsv)
    (bin_ / "limactl").write_text(f"""#!/bin/sh
echo "$@" >> {log}
case "$1 $2 $4" in
  "list -q"*) {"echo pyite" if exists else "true"} ;;
  *Mounts*) cat {tmp_path / "mounts.json"} ;;
  *NestedVirtualization*) echo {nested} ;;
  *Status*) echo Running ;;
  "list pyite"*) echo "8 17179869184" ;;
  "shell pyite /etc/pyite/settings.yaml") cat {tmp_path / "settings.yaml"} ;;
  "shell pyite videos") [ "$5" = list ] && cat {tmp_path / "videos.tsv"} ;;
esac
""")
    (bin_ / "limactl").chmod(0o755)
    env = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "PYITE_HOST_GB": str(host_gb), "PYITE_HOST_CPUS": str(cpus),
           "PYITE_CODE": "none",
           # a Mac without nested virtualization, unless a test says otherwise (the nested tests below)
           "PYITE_CPU_BRAND": "Apple M1", "PYITE_MACOS_VERSION": "26.0", "PYITE_LIMA_VERSION": "2.3.0"}
    for k in ("PYITE_SIZE", "PYITE_MEMORY", "PYITE_CPUS", "PYITE_NO_SRLINUX", "PYITE_ASSUME_TTY", "PYITE_NO_NESTED",
              "PYITE_HOST_OS", "PYITE_VMGUEST"):
        env.pop(k, None)
    env["PYITE_HOST_OS"] = "Darwin"   # the Mac path on every runner, never this host's own /dev/kvm (#1598)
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
    r, calls = up(tmp_path, answers=["", "", "", "n"])   # size, lab versions, areas (#1487), then no
    assert r.returncode == 0 and "Nothing changed." in r.stdout
    assert all(c.split()[0] == "list" for c in calls.splitlines())


def test_up_flags_for_every_answer_ask_nothing(tmp_path):
    code = fake_code(tmp_path)
    r, calls = up(tmp_path, "--dry-run", "--size", "S", "--with-srlinux", "--no-vscode", "--areas", "all", answers=[],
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


# ---------------------------------------------------------------- nested virtualization (guest-VM nodes, ADR-0019)
M3 = {"PYITE_HOST_OS": "Darwin", "PYITE_CPU_BRAND": "Apple M3 Max", "PYITE_MACOS_VERSION": "15.4", "PYITE_VMGUEST": "1"}


def test_up_new_vm_on_m3_gets_nested_virtualization(tmp_path):
    r, calls = up(tmp_path, env_extra=M3)
    assert r.returncode == 0, r.stderr
    assert ".nestedVirtualization=true" in calls


def test_up_guest_vms_are_on_by_default(tmp_path):
    """No flag: nested virtualization on an M3 (ADR-0019), and the install keeps its own choice (no option)."""
    env = {k: v for k, v in M3.items() if k != "PYITE_VMGUEST"}
    r, calls = up(tmp_path, env_extra=env)
    assert r.returncode == 0, r.stderr
    assert ".nestedVirtualization=true" in calls and "vmguest" not in install_call(calls)


def test_up_no_vmguest_changes_nothing_for_guest_vms(tmp_path):
    """--no-vmguest: no nested setting, no restart, and the install leaves the guest-VM nodes out."""
    env = {k: v for k, v in M3.items() if k != "PYITE_VMGUEST"}
    r, calls = up(tmp_path, "--no-vmguest", exists=True, env_extra=env)
    assert "stop" not in calls and "nestedVirtualization" not in calls.replace("NestedVirtualization", "")
    assert "--no-vmguest" in install_call(calls)


def test_up_vmguest_flag_puts_them_back(tmp_path):
    env = {k: v for k, v in M3.items() if k != "PYITE_VMGUEST"}
    r, calls = up(tmp_path, "--vmguest", env_extra=env)
    assert ".nestedVirtualization=true" in calls and "--with-vmguest" in install_call(calls)


@pytest.mark.parametrize("extra", [
    {"PYITE_CPU_BRAND": "Apple M2 Pro"},          # Lima's vz driver needs M3 or later
    {"PYITE_MACOS_VERSION": "14.7"},              # and macOS 15 or later
    {"PYITE_LIMA_VERSION": "1.0.7"},              # and Lima 1.1 or later
    {"PYITE_CPU_BRAND": "Intel(R) Core(TM) i9"},
    {"PYITE_HOST_OS": "Linux"},                   # nothing to set on Linux hosts
    {"PYITE_NO_NESTED": "1"},
])
def test_up_no_nested_virtualization_where_lima_cannot(tmp_path, extra):
    r, calls = up(tmp_path, "--dry-run", env_extra={**M3, **extra}) if extra.get("PYITE_HOST_OS") == "Linux" \
        else up(tmp_path, env_extra={**M3, **extra})
    assert "nestedVirtualization" not in calls.replace("NestedVirtualization", "")
    assert "nested virtualization" not in r.stdout


def test_up_no_nested_flag(tmp_path):
    r, calls = up(tmp_path, "--no-nested", env_extra=M3)
    assert r.returncode == 0, r.stderr and ".nestedVirtualization" not in calls


def test_up_existing_vm_on_m3_turns_nested_on_with_a_restart(tmp_path):
    r, calls = up(tmp_path, exists=True, env_extra=M3)
    assert r.returncode == 0, r.stderr
    assert "Turning on guest VMs (nested virtualization)" in r.stdout and "running labs stop" in r.stdout
    assert "stop pyite" in calls and "--set .nestedVirtualization = true" in calls


def test_up_existing_vm_with_nested_is_left_alone(tmp_path):
    r, calls = up(tmp_path, exists=True, env_extra=M3, nested="true")
    assert "stop" not in calls and "edit" not in calls


def test_up_summary_and_dry_run_name_the_nested_restart(tmp_path):
    r, calls = up(tmp_path, "--dry-run", exists=True, env_extra=M3, answers=["", "", ""])
    assert "turns on guest VMs with KVM" in r.stdout and "turn on nested virtualization in pyite" in r.stdout
    assert "edit" not in calls and "stop" not in calls

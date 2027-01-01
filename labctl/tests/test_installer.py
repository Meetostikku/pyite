"""One-step installers (roadmap): vm/up.sh's --only-areas (pyite areas) and question 5, lesson videos by area;
the pyite command; pyite-sync.sh, which updates a release folder and keeps the learner's own work."""
import argparse
import hashlib
import os
import re
import subprocess
from pathlib import Path

import pytest

from pyite import videos
from test_sizes import install_call, up

REPO = Path(__file__).resolve().parents[2]
TSV = "networking\tNetworking\t12\t1300000000\t0\ninfrastructure\tLinux\t3\t40000000\t40000000\n"
SETTINGS = "sets_off:\n- telephony\n"


def test_only_areas_asks_question_4_alone(tmp_path):
    r, calls = up(tmp_path, "--only-areas", exists=True, settings=SETTINGS, answers=["1", ""])
    assert r.returncode == 0, r.stderr
    assert "4. Areas" in r.stdout and "1. Machine size" not in r.stdout and "2. Lab versions" not in r.stdout
    assert "3. VS Code" not in r.stdout
    args = install_call(calls)
    assert "--size" not in args and args[args.index("--areas") + 1] == "linux,srlinux"


def test_only_areas_needs_a_vm_and_a_terminal(tmp_path):
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir()
    r, _ = up(tmp_path / "a", "--only-areas", answers=[""])
    assert r.returncode == 1 and "no PYITE VM" in r.stdout
    r, _ = up(tmp_path / "b", "--only-areas", exists=True)
    assert r.returncode == 2 and "--areas LIST" in r.stdout


def test_question_5_downloads_the_chosen_areas_videos(tmp_path):
    # a new VM: size, versions, areas, Continue, then videos once it is ready
    r, calls = up(tmp_path, answers=["", "", "", "", "x", "1"], videos_tsv=TSV)
    assert r.returncode == 0, r.stderr
    assert "5. Lesson videos" in r.stdout and "1.3 GB" in r.stdout and "(downloaded)" in r.stdout
    assert "Type numbers from 1 to 2" in r.stdout   # "x" asked again
    assert "shell pyite labctl videos get networking" in calls


def test_question_5_enter_downloads_nothing_and_no_list_asks_nothing(tmp_path):
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir()
    r, calls = up(tmp_path / "a", answers=["", "", "", "", ""], videos_tsv=TSV)
    assert "5. Lesson videos" in r.stdout and "videos get" not in calls
    r, calls = up(tmp_path / "b", answers=["", "", "", ""], videos_tsv="")
    assert r.returncode == 0 and "5. Lesson videos" not in r.stdout


def test_videos_flag_and_yes(tmp_path):
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir(); (tmp_path / "c").mkdir()
    r, calls = up(tmp_path / "a", "--videos", "networking,linux", videos_tsv=TSV)   # no terminal: the flag counts
    assert r.returncode == 0 and "labctl videos get networking linux" in calls and "5. Lesson" not in r.stdout
    r, calls = up(tmp_path / "b", "--yes", videos_tsv=TSV)
    assert "videos" not in calls   # --yes: no videos, not even the list
    r, _ = up(tmp_path / "c", "--dry-run", "--yes", "--videos", "all")
    assert "download the lesson videos of: all" in r.stdout


# ------------------------------------------------------------------ labctl videos, by area
def _manifest(tmp_path):
    parts = {}
    for lab, n in (("ospf-reading-areas", 100), ("linux-reading-users", 30), ("gone-lesson", 5)):
        data = bytes(n)
        parts[lab] = f"  {lab}:\n    - part: 1\n      video: {{key: {lab}-aaaaaaaaaaaa.mp4, bytes: {n}, sha256: \"{hashlib.sha256(data).hexdigest()}\"}}\n"
    f = tmp_path / "videos.yaml"
    f.write_text("base: http://127.0.0.1:9\nlessons:\n" + "".join(parts.values()))
    return videos.load(f)


def area_of(lab):
    return {"ospf-reading-areas": "networking", "linux-reading-users": "infrastructure"}.get(lab, "")


def test_by_area_groups_in_areas_order_with_sizes(tmp_path):
    m = _manifest(tmp_path)
    store = tmp_path / "store"
    (store).mkdir()
    (store / "linux-reading-users-aaaaaaaaaaaa.mp4").write_bytes(bytes(30))
    g = videos.by_area(m, store, area_of)
    assert [x["id"] for x in g] == ["networking", "infrastructure", "other"]
    assert g[0]["bytes"] == 100 and g[1]["bytes_here"] == 30 and g[2]["lessons"] == ["gone-lesson"]
    assert videos.pick_areas(g, ["linux"]) == [g[1]]   # the first word of the title works too
    assert videos.pick_areas(g, ["all"]) == g
    with pytest.raises(ValueError, match="no lesson videos for area 'cloud'"):
        videos.pick_areas(g, ["cloud"])


def test_labctl_videos_list_tsv_and_empty(tmp_path, monkeypatch, capsys):
    m = _manifest(tmp_path)
    monkeypatch.setattr(videos, "by_area", lambda: BY_AREA(m, tmp_path, area_of))
    assert videos.cmd_videos(argparse.Namespace(action="list", areas=[], tsv=True)) == 0
    assert capsys.readouterr().out.splitlines()[0] == "networking\tNetworking\t1\t100\t0"
    assert videos.cmd_videos(argparse.Namespace(action=None, areas=[], tsv=False)) == 0
    assert "networking" in capsys.readouterr().out
    monkeypatch.setattr(videos, "by_area", lambda: [])
    assert videos.cmd_videos(argparse.Namespace(action=None, areas=[], tsv=False)) == 0
    assert "No lesson videos are listed yet" in capsys.readouterr().out
    assert videos.cmd_videos(argparse.Namespace(action="get", areas=["linux"], tsv=False)) == 2
    # all, with nothing listed: says so and succeeds, rather than "Name the areas ... (or all)" (#2938)
    for action in ("rm", "get"):
        assert videos.cmd_videos(argparse.Namespace(action=action, areas=["all"], tsv=False)) == 0
        assert "nothing to" in capsys.readouterr().out


BY_AREA = videos.by_area


# ------------------------------------------------------------------ pyite-sync.sh
SYNC = REPO / "packaging/pyite-sync.sh"


def release(d: Path, version: str, files: dict) -> Path:
    for p, t in {"VERSION": version + "\n", "vm/up.sh": "#!/bin/sh\n", **files}.items():
        (d / p).parent.mkdir(parents=True, exist_ok=True)
        (d / p).write_text(t)
    return d


def sync(src, dest, **env):
    return subprocess.run(["bash", str(SYNC), str(src), str(dest)], capture_output=True, text=True,
                          env={**os.environ, **env})


def test_sync_updates_and_keeps_the_learners_work(tmp_path):
    v1 = release(tmp_path / "v1", "1.0", {"labs/a.yaml": "a1", "labs/b.yaml": "b1", "docs/old.md": "o", "packs/README.md": "r1"})
    v2 = release(tmp_path / "v2", "2.0", {"labs/a.yaml": "a2", "labs/b.yaml": "b2", "labs/new.yaml": "n", "packs/README.md": "r2"})
    home = tmp_path / "home"
    assert sync(v1, home).returncode == 0
    (home / "labs/b.yaml").write_text("my edit")
    (home / ".run").mkdir()
    (home / ".run/progress.json").write_text("{}")
    (home / "packs/mine").mkdir()
    (home / "packs/mine/lab.yaml").write_text("mine")
    dry = sync(v2, home, PYITE_SYNC_DRY="1")
    assert "save labs/b.yaml" in dry.stdout and (home / "VERSION").read_text() == "1.0\n"
    r = sync(v2, home)
    assert r.returncode == 0, r.stderr
    assert (home / "VERSION").read_text() == "2.0\n" and (home / "labs/a.yaml").read_text() == "a2"
    assert (home / "labs/b.yaml").read_text() == "b2"
    assert (home / ".run/update-backup/1.0/labs/b.yaml").read_text() == "my edit"
    assert not (home / "docs/old.md").exists() and (home / "labs/new.yaml").exists()
    assert (home / ".run/progress.json").exists() and (home / "packs/mine/lab.yaml").read_text() == "mine"
    assert (home / "packs/README.md").read_text() == "r2"
    assert "0 files written" in sync(v2, home).stdout   # nothing new: nothing written


def test_sync_refuses_a_git_checkout_and_a_non_release(tmp_path):
    v1 = release(tmp_path / "v1", "1.0", {})
    (tmp_path / "co/.git").mkdir(parents=True)
    assert sync(v1, tmp_path / "co").returncode == 2
    (tmp_path / "junk").mkdir()
    assert sync(tmp_path / "junk", tmp_path / "x").returncode == 2


# ------------------------------------------------------------------ the pyite command
def bundle(tmp_path, version="1.0"):
    """A release tree with the real packaging/ folder and a vm/up.sh that prints its arguments."""
    b = tmp_path / "bundle"
    release(b, version, {"vm/up.sh": '#!/bin/sh\necho "up.sh $*"\n'})
    (b / "vm/up.sh").chmod(0o755)
    (b / "packaging").mkdir(exist_ok=True)
    for f in ("pyite", "pyite-sync.sh"):
        (b / "packaging" / f).write_bytes((REPO / "packaging" / f).read_bytes())
        (b / "packaging" / f).chmod(0o755)
    bin_ = tmp_path / "bin"
    bin_.mkdir(exist_ok=True)
    (bin_ / "limactl").write_text(f'#!/bin/sh\necho "limactl $*" >> {tmp_path / "calls"}\n'
                                  '[ "$1 $2" = "list -q" ] && echo pyite\nexit 0\n')
    (bin_ / "limactl").chmod(0o755)
    return b


def pyite(tmp_path, *args):
    env = {**os.environ, "PYITE_HOME": str(tmp_path / "home"), "PATH": f"{tmp_path / 'bin'}:{os.environ['PATH']}"}
    env.pop("PYITE_VM", None)
    return subprocess.run(["bash", str(tmp_path / "bundle/packaging/pyite"), *args], capture_output=True, text=True,
                          env=env, input="")


def test_pyite_up_fills_the_home_folder_then_runs_up_sh(tmp_path):
    b = bundle(tmp_path)
    r = pyite(tmp_path, "up", "--size", "L")
    assert r.returncode == 0, r.stderr
    assert "PYITE 1.0 is in" in r.stdout and "up.sh --size L" in r.stdout
    assert (tmp_path / "home/vm/up.sh").exists() and (tmp_path / "home/.pyite-files").exists()
    assert "is in" not in pyite(tmp_path, "up").stdout   # the same version: no sync
    (b / "VERSION").write_text("1.1\n")
    assert "PYITE 1.1 is in" in pyite(tmp_path, "up").stdout   # Homebrew's copy got newer: synced first
    (b / "VERSION").write_text("1.0\n")
    assert "is in" not in pyite(tmp_path, "up").stdout   # an older copy never goes back over a newer folder


def test_pyite_areas_videos_stop(tmp_path):
    bundle(tmp_path)
    assert "up.sh --only-areas" in pyite(tmp_path, "areas").stdout
    assert "up.sh --add-areas linux,automation" in pyite(tmp_path, "areas", "add", "linux,automation").stdout
    assert "up.sh --drop-areas telephony" in pyite(tmp_path, "areas", "drop", "telephony").stdout
    assert pyite(tmp_path, "areas", "add").returncode == 1
    assert pyite(tmp_path, "videos", "get", "linux").returncode == 0
    assert pyite(tmp_path, "stop").returncode == 0
    calls = (tmp_path / "calls").read_text()
    assert "limactl shell pyite labctl videos get linux" in calls and "limactl stop pyite" in calls
    assert pyite(tmp_path, "videos", "get").returncode == 1
    assert "pyite up" in pyite(tmp_path, "help").stdout and pyite(tmp_path, "version").stdout.strip() == "pyite 1.0"
    assert pyite(tmp_path, "bogus").returncode == 1


# ------------------------------------------------------------------ Windows (no PowerShell here: the files' shape)
def test_windows_scripts_are_ascii_and_know_the_new_options():
    for f in ("vm/up.ps1", "packaging/windows/pyite.ps1"):
        (REPO / f).read_text(encoding="ascii")   # Windows PowerShell 5.1 reads them as ANSI
    up_ps1 = (REPO / "vm/up.ps1").read_text()
    for opt in ("[string]$Release", "[string]$Videos", "[switch]$OnlyAreas", "labctl videos list --tsv", "pyite-sync.sh"):
        assert opt in up_ps1
    pyite = (REPO / "packaging/windows/pyite.ps1").read_text()
    for cmd in ('"up"', '"update"', '"start"', '"stop"', '"areas"', '"videos"', '"open"', '"-OnlyAreas"'):
        assert cmd in pyite
    assert "pyite.ps1" in (REPO / "packaging/windows/pyite.cmd").read_text()
    # pyite.ps1's commands and up.ps1 work on the same VM: both read PYITE_VM (#2928)
    # Refresh: transfer into %TEMP% with its exit code ignored, checked by size, bytes written into our file; never
    # exec + cat (hangs over ~8 KB) nor Move-Item of the transferred file (#2939)
    refresh = pyite[pyite.index("function Refresh"):pyite.index("$cmd = ")]
    assert "$env:TEMP" in refresh and "stat -c %s" in refresh and "WriteAllBytes" in refresh
    assert "-- cat" not in refresh and "Move-Item" not in refresh and "LASTEXITCODE" not in refresh
    assert "$env:PYITE_VM" in pyite and '$env:PYITE_VM) { $Name = $env:PYITE_VM }' in up_ps1


# Windows PowerShell 5.1's built-in aliases: they win over a function of the same name (#2930: mp)
PS_ALIASES = set("""ac asnp cat cd cfs chdir clc clear clhy cli clp cls clv cnsn compare copy cp cpi cpp curl cvpa dbp
del diff dir dnsn ebp echo epal epcsv epsn erase etsn exsn fc fhx fl foreach ft fw gal gbp gc gcb gci gcm gcs gdr ghy
gi gin gjb gl gm gmo gp gps gpv group gsn gsnp gsv gtz gu gv gwmi h history icm iex ihy ii ipal ipcsv ipmo ipsn irm ise
iwmi iwr kill lp ls man md measure mi mount move mp mv nal ndr ni nmo npssc nsn nv ogv oh popd ps pushd pwd r rbp rcjb
rcsn rd rdr ren ri rjb rm rmdir rmo rni rnp rp rsn rsnp rujb rv rvpa rwmi sajb sal saps sasv sbp sc scb select set shcm
si sl sleep sls sort sp spjb spps spsv start stz sujb sv swmi tee trcm type wget where wjb write""".split())


def test_no_powershell_function_is_named_like_a_builtin_alias():
    for f in ("vm/up.ps1", "packaging/windows/pyite.ps1"):
        names = re.findall(r"(?mi)^\s*function\s+([\w-]+)", (REPO / f).read_text())
        assert names and not {n.lower() for n in names} & PS_ALIASES, f


def test_the_nsis_script_installs_what_build_sh_stages():
    import re
    nsi = (REPO / "packaging/windows/pyite.nsi").read_text()
    files = re.findall(r'File "\$\{STAGE\}\\([^"]+)"', nsi)
    staged = (REPO / "packaging/windows/build.sh").read_text()
    assert files and all(f in staged or f == "LICENSE.txt" for f in ["up.ps1", "pyite.ps1", "pyite.cmd", "VERSION"])
    assert "LICENSE.txt" in staged and set(files) == {"up.ps1", "pyite.ps1", "pyite.cmd", "VERSION", "LICENSE.txt"}
    assert "RequestExecutionLevel user" in nsi   # no administrator rights


def test_winget_manifests_agree():
    import yaml
    d = REPO / "packaging/winget"
    docs = [yaml.safe_load(f.read_text()) for f in sorted(d.glob("Meetostikku.PYITE*.yaml"))]
    assert len(docs) == 3
    assert {x["PackageIdentifier"] for x in docs} == {"Meetostikku.PYITE"}
    assert len({x["PackageVersion"] for x in docs}) == 1
    inst = next(x for x in docs if x["ManifestType"] == "installer")
    assert inst["InstallerType"] == "nullsoft" and inst["Scope"] == "user"
    assert inst["Dependencies"]["PackageDependencies"][0]["PackageIdentifier"] == "Canonical.Multipass"

"""Prebuilt lab images (roadmap: one-step installers): context hashes, prebuilt.yaml, the install plan, and the
release script that pushes the tested images (scripts/release-images.py, run here with a stand-in docker)."""
import json
import os
import subprocess
import sys
from pathlib import Path

import yaml

from pyite import imagesets

REPO = Path(__file__).resolve().parents[2]
SETTINGS_PY = REPO / "scripts/pyite-settings.py"
PUSH = REPO / "scripts/release-images.py"
D = "sha256:" + "ab" * 32


def tree(tmp_path):
    for name, text in (("base", "FROM debian@sha256:1\n"), ("child", "FROM pyite/base:latest\nRUN true\n")):
        (tmp_path / "images" / name).mkdir(parents=True)
        (tmp_path / "images" / name / "Dockerfile").write_text(text)
    (tmp_path / "images" / "pins").mkdir()
    (tmp_path / "images" / "pins" / "pyite-lockcheck").write_text("x\n")
    return tmp_path


def test_context_hash_follows_the_files_and_the_bases(tmp_path):
    r = tree(tmp_path)
    base, child = imagesets.context_hash(r, "base"), imagesets.context_hash(r, "child")
    assert len(base) == 64 and base != child
    (r / "images/base/.DS_Store").write_text("finder")
    assert imagesets.context_hash(r, "base") == base   # the Mac's junk files don't count
    (r / "images/base/extra.txt").write_text("new")
    assert imagesets.context_hash(r, "base") != base
    assert imagesets.context_hash(r, "child") != child   # a base's change reaches the images built FROM it
    (r / "images/pins/pyite-lockcheck").write_text("y\n")
    assert imagesets.context_hash(r, "child") != child


def test_prebuilt_ref_only_for_the_same_context(tmp_path):
    f = tmp_path / "prebuilt.yaml"
    f.write_text(yaml.safe_dump({"registry": "ghcr.io/x/pyite/", "release": "v1",
                                 "images": {"frr": {"digest": D, "context": "c" * 64},
                                            "bad": {"digest": "latest", "context": "c" * 64}}}))
    pre = imagesets.load_prebuilt(f)
    assert set(pre["images"]) == {"frr"}   # a digest that isn't one is ignored
    assert imagesets.prebuilt_ref(pre, "frr", "c" * 64) == f"ghcr.io/x/pyite/frr@{D}"
    assert imagesets.prebuilt_ref(pre, "frr", "d" * 64) == ""   # a newer checkout builds it
    assert imagesets.prebuilt_ref(pre, "host", "c" * 64) == ""
    assert imagesets.load_prebuilt(tmp_path / "none.yaml")["images"] == {}


def test_the_committed_prebuilt_file_reads():
    pre = imagesets.load_prebuilt(REPO / "prebuilt.yaml")
    assert pre["registry"].startswith("ghcr.io/")
    assert set(pre["images"]) <= set(imagesets.load()["builds"])


def test_plan_names_the_prebuilt_image_when_the_context_matches(tmp_path):
    ctx = imagesets.context_hash(REPO, "frr")
    pre = tmp_path / "prebuilt.yaml"
    pre.write_text(yaml.safe_dump({"registry": "ghcr.io/x/pyite", "images": {"frr": {"digest": D, "context": ctx},
                                                                             "host": {"digest": D, "context": "0" * 64}}}))
    s = tmp_path / "settings.yaml"
    s.write_text("{}\n")
    r = subprocess.run([sys.executable, str(SETTINGS_PY), str(s), "plan"], capture_output=True, text=True,
                       env={**os.environ, "PYITE_PREBUILT": str(pre)})
    lines = {ln.split()[1]: ln.split() for ln in r.stdout.splitlines() if ln.startswith("build ")}
    assert lines["frr"] == ["build", "frr", ctx, f"ghcr.io/x/pyite/frr@{D}"]
    assert lines["host"][3] == "-"   # another context: built here


def test_install_pulls_prebuilt_and_falls_back_to_building():
    text = (REPO / "scripts/install.sh").read_text()
    assert "prebuilt_pull" in text and "PYITE_BUILD_IMAGES" in text
    assert f'CONTEXT_LABEL={imagesets.CONTEXT_LABEL}' in text
    assert '--label "$CONTEXT_LABEL=$hash"' in text   # every build carries its context, so a push can check it


def test_installers_and_update_pull_prebuilt_by_default():
    """User, 2026-12-31: a tagged release's learners pull the prebuilt images; building is only the fallback.
    So nothing on the install or update path may set PYITE_BUILD_IMAGES (which always builds)."""
    paths = ["vm/up.sh", "vm/up.ps1", "packaging/get-pyite.sh", "packaging/pyite", "packaging/pyite-sync.sh",
             "packaging/windows/pyite.ps1", "packaging/windows/pyite.nsi", "packaging/homebrew/pyite.rb"]
    for rel in paths:
        assert "PYITE_BUILD_IMAGES" not in (REPO / rel).read_text(), rel


def fake_docker(tmp_path, labels, arch="aarch64"):
    """A docker that answers inspect from `labels`, records every call, and gives pushed tags a digest."""
    log = tmp_path / "calls.log"
    script = tmp_path / "docker"
    script.write_text(f"""#!/usr/bin/env python3
import json, sys
a = sys.argv[1:]
open({str(log)!r}, "a").write(json.dumps(a) + "\\n")
labels = {json.dumps(labels)}
if a[:1] == ["version"]:
    print({arch!r}); sys.exit(0)
if a[:2] == ["image", "inspect"]:
    ref = a[-1]
    if "RepoDigests" in a[3]:
        name = ref.rsplit(":", 1)[0]
        print(json.dumps([name + "@sha256:" + ("%064x" % (abs(hash(ref)) % 10**12))])); sys.exit(0)
    if ref in labels:
        print(labels[ref]); sys.exit(0)
    sys.exit(1)
if a[:3] == ["buildx", "imagetools", "inspect"]:
    print(json.dumps({{"digest": "sha256:" + "f" * 64}})); sys.exit(0)
sys.exit(0)
""")
    script.chmod(0o755)
    return script, log


def push(tmp_path, docker, *args):
    return subprocess.run([sys.executable, str(PUSH), *args], capture_output=True, text=True,
                          env={**os.environ, "PYITE_DOCKER": str(docker)})


def test_push_refuses_images_that_are_not_this_trees_builds(tmp_path):
    docker, log = fake_docker(tmp_path, {"pyite/frr:latest": "old"})
    r = push(tmp_path, docker, "arch", "--release", "v9", "--out", str(tmp_path / "a.json"))
    assert r.returncode != 0 and "pyite/frr:latest: built from context old" in r.stderr
    assert "pyite/host:latest: not here" in r.stderr
    assert not any('"push"' in ln for ln in log.read_text().splitlines())   # nothing pushed


def test_push_then_index_writes_prebuilt(tmp_path):
    memo = {}
    labels = {f"pyite/{n}:latest": imagesets.context_hash(REPO, n, memo) for n in imagesets.load()["builds"]}
    files = []
    for arch in ("aarch64", "x86_64"):
        docker, log = fake_docker(tmp_path, labels, arch)
        out = tmp_path / f"{arch}.json"
        r = push(tmp_path, docker, "arch", "--release", "v9", "--registry", "ghcr.io/x/pyite", "--out", str(out))
        assert r.returncode == 0, r.stderr
        d = json.loads(out.read_text())
        assert d["arch"] in ("arm64", "amd64") and d["images"]["frr"]["context"] == labels["pyite/frr:latest"]
        files.append(str(out))
    calls = [json.loads(ln) for ln in log.read_text().splitlines()]
    assert ["push", "-q", "ghcr.io/x/pyite/frr:v9-amd64"] in calls
    pre = tmp_path / "prebuilt.yaml"
    pre.write_text("# header kept\nregistry: x\nimages: {}\n")
    r = push(tmp_path, docker, "index", "--release", "v9", *files, "--write", str(pre))
    assert r.returncode == 0, r.stderr
    assert pre.read_text().startswith("# header kept\n")
    got = imagesets.load_prebuilt(pre)
    assert got["release"] == "v9" and got["registry"] == "ghcr.io/x/pyite"
    assert got["images"]["frr"] == {"digest": "sha256:" + "f" * 64, "context": labels["pyite/frr:latest"]}
    assert set(got["images"]) == set(imagesets.load()["builds"])


def test_index_leaves_out_an_image_built_from_two_contexts(tmp_path):
    a = {"release": "v9", "registry": "r", "arch": "arm64", "images": {"frr": {"context": "a" * 64, "digest": D},
                                                                     "host": {"context": "b" * 64, "digest": D}}}
    b = {**a, "arch": "amd64", "images": {"frr": {"context": "c" * 64, "digest": D}}}
    fa, fb = tmp_path / "a.json", tmp_path / "b.json"
    fa.write_text(json.dumps(a)), fb.write_text(json.dumps(b))
    docker, log = fake_docker(tmp_path, {})
    r = push(tmp_path, docker, "index", "--release", "v9", str(fa), str(fb), "--dry-run")
    assert r.returncode == 0, r.stderr
    assert "frr: the architectures were built from different contexts" in r.stdout
    assert "host: not pushed for amd64" in r.stdout
    assert not log.exists()   # a dry run with nothing to index runs no docker at all

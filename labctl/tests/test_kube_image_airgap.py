"""images/kube: the airgap images k3s imports at start must all be in the image (#2949).

The Dockerfile's fetch loop is run here as shell, with a stand-in skopeo, so a failed copy is seen to fail the build.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
DOCKERFILE = ROOT / "images" / "kube" / "Dockerfile"

pytestmark = pytest.mark.skipif(not shutil.which("bash"), reason="needs bash")


def fetch_loop(out: Path) -> str:
    """The `images` stage's RUN, from its first loop to the manifests' curl, as one shell command on `out`."""
    text = DOCKERFILE.read_text()
    run = text[text.index("RUN apk add --no-cache skopeo curl"):]
    run = run[:run.index("curl -fsSL -o /manifests/metallb-native.yaml")]
    lines = [l for l in run.splitlines() if not l.lstrip().startswith("#")]
    cmd = " ".join(l.rstrip().rstrip("\\") for l in lines)
    cmd = cmd.replace("RUN apk add --no-cache skopeo curl && mkdir -p /out /manifests && ", "")
    cmd = re.sub(r"&&\s*$", "", cmd.strip())
    return cmd.replace("/out/", f"{out}/")


def run_loop(tmp_path: Path, fail: str = "") -> subprocess.CompletedProcess:
    out = tmp_path / "out"; out.mkdir()
    bin_ = tmp_path / "bin"; bin_.mkdir()
    (bin_ / "skopeo").write_text(f"""#!/bin/sh
case "$*" in *{fail or "NOTHING-FAILS"}*) echo "stand-in: copy failed" >&2; exit 1 ;; esac
eval "dest=\\$$#"; f=${{dest#docker-archive:}}; f=${{f%%.tar:*}}.tar; echo x > "$f"
""")
    (bin_ / "skopeo").chmod(0o755)
    env = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "TARGETARCH": "amd64"}
    return subprocess.run(["bash", "-c", fetch_loop(out)], capture_output=True, text=True, env=env, timeout=60)


def test_all_six_airgap_images_are_fetched(tmp_path):
    r = run_loop(tmp_path)
    assert r.returncode == 0, r.stderr
    names = sorted(p.name for p in (tmp_path / "out").iterdir())
    assert "rancher_mirrored-pause_3.10.2.tar" in names and len(names) == 6, names


def test_a_failed_copy_fails_the_build(tmp_path):
    """#2949: the first copy (pause) failed on the Windows VM's build and the loop carried on."""
    r = run_loop(tmp_path, fail="mirrored-pause")
    assert r.returncode != 0, "a missing pause image must fail the build"
    assert not (tmp_path / "out" / "rancher_mirrored-pause_3.10.2.tar").exists()

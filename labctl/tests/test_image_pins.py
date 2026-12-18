"""Every input of the PYITE lab images is pinned (user, Dec 16: nothing upgrades between releases), and every
image build ends by checking its packages against its lock file (images/pins/pyite-lockcheck)."""
import re
import subprocess
import textwrap
from pathlib import Path

import pytest
import yaml

REPO = Path(__file__).resolve().parents[2]
IMAGES = ["frr", "host", "docker", "kube", "voip", "linux", "linux-el"]
LOCAL = re.compile(r"^pyite/[a-z-]+:latest$")


def dockerfile(name):
    return (REPO / "images" / name / "Dockerfile").read_text()


def test_install_builds_every_image_with_the_pins_context():
    install = (REPO / "scripts/install.sh").read_text()
    assert re.search(r"for img in (.*); do", install).group(1).split() == IMAGES
    assert '--build-context pins="$REPO/images/pins"' in install


@pytest.mark.parametrize("name", IMAGES)
def test_every_from_is_a_digest_or_a_local_image(name):
    text = dockerfile(name)
    args = dict(re.findall(r"^ARG (\w+)=(\S+)", text, re.M))
    for ref in re.findall(r"^FROM (\S+)", text, re.M):
        ref = re.sub(r"\$\{(\w+)\}", lambda m: args.get(m.group(1), m.group(0)), ref)
        assert LOCAL.match(ref) or re.search(r"@sha256:[0-9a-f]{64}$", ref), f"{name}: FROM {ref} isn't pinned"


@pytest.mark.parametrize("name", IMAGES)
def test_every_build_ends_with_the_lock_check(name):
    text = dockerfile(name)
    runs = re.findall(r"^RUN .*?(?<!\\)\n", text, re.M | re.S)
    assert "pyite-lockcheck /tmp/lock.txt" in runs[-1], f"{name}: the last RUN must be the lock check"
    lock = (REPO / "images" / name / "lock.txt").read_text()
    assert re.search(r"^# arch: \S+$", lock, re.M)
    assert len([ln for ln in lock.splitlines() if ln and not ln.startswith("#")]) > 50


@pytest.mark.parametrize("name", IMAGES)
def test_downloads_are_checked(name):
    """A file fetched with curl is checked by its sha256 in the same RUN, and pip installs only with hashes."""
    for run in re.findall(r"^RUN .*?(?<!\\)\n", dockerfile(name), re.M | re.S):
        if re.search(r"curl -fsSL", run):
            assert "sha256sum -c" in run, f"{name}: {run[:80]}"
        if "pip install" in run:
            assert "--require-hashes" in run, f"{name}: {run[:80]}"
        assert "edge/" not in run, f"{name}: Alpine's edge repositories change every day"


def test_pulled_kinds_have_a_digest():
    kinds = yaml.safe_load((REPO / "images.yaml").read_text())["kinds"]
    for k, v in kinds.items():
        if v.get("pull", True):
            assert re.fullmatch(r"sha256:[0-9a-f]{64}", v.get("digest", "")), f"kind {k}: no digest"


def lockcheck(tmp_path, lock, installed, arch="aarch64"):
    """Run pyite-lockcheck with a stand-in rpm and uname (it picks rpm when there's no apk or dpkg-query)."""
    bin_ = tmp_path / "bin"
    bin_.mkdir(exist_ok=True)
    (bin_ / "rpm").write_text("#!/bin/sh\nprintf '%s\\n' " + " ".join(installed) + "\n")
    (bin_ / "uname").write_text(f"#!/bin/sh\necho {arch}\n")
    for tool in ("awk", "sed", "sort", "grep", "mktemp", "rm", "cat", "sh"):
        path = subprocess.run(["sh", "-c", f"command -v {tool}"], capture_output=True, text=True).stdout.strip()
        if not (bin_ / tool).exists():
            (bin_ / tool).symlink_to(path)
    (bin_ / "rpm").chmod(0o755)
    (bin_ / "uname").chmod(0o755)
    (tmp_path / "lock.txt").write_text(textwrap.dedent(lock))
    return subprocess.run(["/bin/sh", str(REPO / "images/pins/pyite-lockcheck"), str(tmp_path / "lock.txt")],
                          capture_output=True, text=True, env={"PATH": str(bin_)})


LOCK = """\
    # arch: aarch64
    bash-5.2.26-4.el10
    python3-dnf-plugins-core-4.7.0-12.el10
    """


def test_lockcheck_reads_debian_lines_and_ignores_binary_rebuilds_on_another_arch(tmp_path):
    lock = "# arch: aarch64\nacl=2.3.2-2+b1\nbash=5.2.37-2\n"
    r = lockcheck(tmp_path, lock, ["acl=2.3.2-2+b2", "bash=5.2.37-2"], arch="x86_64")
    assert r.returncode == 0, r.stderr
    r = lockcheck(tmp_path, lock, ["acl=2.3.2-2+b2", "bash=5.2.37-2"])
    assert r.returncode == 1 and "drift acl" in r.stderr
    r = lockcheck(tmp_path, lock, ["acl=2.3.2-3", "bash=5.2.37-2"], arch="x86_64")
    assert r.returncode == 1 and "drift acl" in r.stderr


def test_lockcheck_passes_when_everything_matches(tmp_path):
    r = lockcheck(tmp_path, LOCK, ["python3-dnf-plugins-core-4.7.0-12.el10", "bash-5.2.26-4.el10"])
    assert r.returncode == 0, r.stderr
    assert "every package matches" in r.stdout


def test_lockcheck_fails_on_a_newer_version(tmp_path):
    r = lockcheck(tmp_path, LOCK, ["bash-5.2.26-5.el10", "python3-dnf-plugins-core-4.7.0-12.el10"], arch="x86_64")
    assert r.returncode == 1
    assert "drift bash: lock 5.2.26-4.el10, built 5.2.26-5.el10" in r.stderr


def test_lockcheck_extra_package_fails_on_the_lock_arch_and_warns_on_another(tmp_path):
    have = ["bash-5.2.26-4.el10", "python3-dnf-plugins-core-4.7.0-12.el10", "grub2-tools-2.12-1.el10"]
    r = lockcheck(tmp_path, LOCK, have)
    assert r.returncode == 1 and "extra grub2-tools 2.12-1.el10" in r.stderr
    r = lockcheck(tmp_path, LOCK, have, arch="x86_64")
    assert r.returncode == 0 and "WARNING" in r.stderr

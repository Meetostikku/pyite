"""Every input of the PYITE lab images is pinned (user, Dec 16: nothing upgrades between releases), and every
image build ends by checking its packages against its lock file (images/pins/pyite-lockcheck)."""
import re
import subprocess
import textwrap
from pathlib import Path

import pytest
import yaml

REPO = Path(__file__).resolve().parents[2]
IMAGES = ["frr", "host", "docker", "kube", "voip", "linux", "auto", "linux-el"]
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


# The lock's own sections (# pip, # galaxy, # tofu): each test has its own stand-in pip, ansible-galaxy and mirror.
OS = "# arch: aarch64\nbash=5.2.37-2\n"


def venv(tmp_path, freeze):
    """A stand-in venv whose python answers `-m pip list --local --format=freeze` with FREEZE."""
    bin_ = tmp_path / "venv" / "bin"
    bin_.mkdir(parents=True)
    (bin_ / "python").write_text("#!/bin/sh\nprintf '%s\\n' " + " ".join(freeze) + "\n")
    (bin_ / "python").chmod(0o755)
    return tmp_path / "venv"


def dpkg_lockcheck(tmp_path, lock, extra_tools=()):
    """pyite-lockcheck with a stand-in dpkg-query that lists only bash=5.2.37-2."""
    bin_ = tmp_path / "bin"
    bin_.mkdir(exist_ok=True)
    (bin_ / "dpkg-query").write_text("#!/bin/sh\necho bash=5.2.37-2\n")
    (bin_ / "dpkg-query").chmod(0o755)
    for name, body in extra_tools:
        (bin_ / name).write_text(body)
        (bin_ / name).chmod(0o755)
    return lockcheck(tmp_path, lock, [])


def test_lockcheck_without_sections_checks_only_the_packages(tmp_path):
    r = dpkg_lockcheck(tmp_path, OS)
    assert r.returncode == 0 and "every package matches" in r.stdout and "pip" not in r.stdout


@pytest.mark.parametrize("freeze, ok, message", [
    (["nornir==3.6.1", "Nornir_Utils==0.3.0", "pip==25.1.1"], True, ""),
    (["nornir==3.6.2", "nornir_utils==0.3.0", "pip==25.1.1"], False, "pip drift nornir: lock 3.6.1, built 3.6.2"),
    (["nornir==3.6.1", "pip==25.1.1"], False, "pip missing nornir-utils 0.3.0"),
    (["nornir==3.6.1", "nornir-utils==0.3.0", "pip==25.1.1", "rich==14.0.0"], False, "pip extra rich 14.0.0"),
])
def test_lockcheck_pip_section(tmp_path, freeze, ok, message):
    v = venv(tmp_path, freeze)
    lock = OS + f"# pip: {v}\nnornir==3.6.1\nnornir.utils==0.3.0\npip==25.1.1\n"
    r = dpkg_lockcheck(tmp_path, lock)
    assert (r.returncode == 0) == ok, r.stderr
    assert message in r.stderr
    if ok:
        assert "(packages, pip)" in r.stdout


def test_lockcheck_pip_section_fails_on_another_arch_too(tmp_path):
    """A missing pip package isn't excused on another architecture, as a missing distribution package is."""
    v = venv(tmp_path, ["pip==25.1.1"])
    lock = "# arch: x86_64\nbash=5.2.37-2\n" + f"# pip: {v}\nnornir==3.6.1\npip==25.1.1\n"
    r = dpkg_lockcheck(tmp_path, lock)
    assert r.returncode == 1 and "pip missing nornir 3.6.1" in r.stderr


def test_lockcheck_pip_section_with_no_venv_fails(tmp_path):
    lock = OS + f"# pip: {tmp_path}/nowhere\nnornir==3.6.1\n"
    r = dpkg_lockcheck(tmp_path, lock)
    assert r.returncode == 1 and "pip missing nornir 3.6.1" in r.stderr


GALAXY_LIST = """\

# /usr/share/ansible/collections/ansible_collections
Collection        Version
----------------- -------
ansible.netcommon 8.1.0
ansible.utils     6.0.0
"""


@pytest.mark.parametrize("lock_lines, ok, message", [
    ("ansible.netcommon 8.1.0\nansible.utils 6.0.0\n", True, ""),
    ("ansible.netcommon 8.0.0\nansible.utils 6.0.0\n", False, "galaxy drift ansible.netcommon: lock 8.0.0, built 8.1.0"),
    ("ansible.netcommon 8.1.0\nansible.utils 6.0.0\nnokia.srlinux 1.0.0\n", False, "galaxy missing nokia.srlinux 1.0.0"),
    ("ansible.netcommon 8.1.0\n", False, "galaxy extra ansible.utils 6.0.0"),
])
def test_lockcheck_galaxy_section(tmp_path, lock_lines, ok, message):
    galaxy = "#!/bin/sh\ncat <<'X'\n" + GALAXY_LIST + "X\n"
    r = dpkg_lockcheck(tmp_path, OS + "# galaxy\n" + lock_lines, [("ansible-galaxy", galaxy)])
    assert (r.returncode == 0) == ok, r.stderr
    assert message in r.stderr


def test_lockcheck_galaxy_section_without_ansible_fails(tmp_path):
    r = dpkg_lockcheck(tmp_path, OS + "# galaxy\nansible.utils 6.0.0\n")
    assert r.returncode == 1 and "galaxy missing ansible.utils 6.0.0" in r.stderr


TOFU_LOCK = """\
# This file is maintained automatically by "tofu init".
provider "registry.opentofu.org/hashicorp/dns" {
  version     = "3.6.2"
  constraints = "3.6.2"
  hashes = [
    "h1:aaa=",
    "zh:bbb",
  ]
}

provider "registry.opentofu.org/hashicorp/local" {
  version = "2.5.3"
  hashes = [
    "h1:ccc=",
  ]
}
"""


def mirror(tmp_path, versions=(("hashicorp/dns", "3.6.2"), ("hashicorp/local", "2.5.3")), lock=TOFU_LOCK):
    m = tmp_path / "mirror"
    m.mkdir()
    (m / ".terraform.lock.hcl").write_text(lock)
    for addr, ver in versions:
        d = m / "registry.opentofu.org" / addr
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{ver}.json").write_text("{}")
    return m


TOFU_LINES = ("registry.opentofu.org/hashicorp/dns 3.6.2 h1:aaa= zh:bbb\n"
              "registry.opentofu.org/hashicorp/local 2.5.3 h1:ccc=\n")


def test_lockcheck_tofu_section_matches(tmp_path):
    m = mirror(tmp_path)
    r = dpkg_lockcheck(tmp_path, OS + f"# tofu: {m}\n" + TOFU_LINES)
    assert r.returncode == 0, r.stderr
    assert "(packages, tofu)" in r.stdout


def test_lockcheck_tofu_section_drift_in_a_hash(tmp_path):
    m = mirror(tmp_path, lock=TOFU_LOCK.replace("h1:ccc=", "h1:ddd="))
    r = dpkg_lockcheck(tmp_path, OS + f"# tofu: {m}\n" + TOFU_LINES)
    assert r.returncode == 1
    assert "tofu drift registry.opentofu.org/hashicorp/local: lock 2.5.3 h1:ccc=, built 2.5.3 h1:ddd=" in r.stderr


def test_lockcheck_tofu_section_provider_missing_from_the_mirror(tmp_path):
    m = mirror(tmp_path, versions=(("hashicorp/dns", "3.6.2"), ("hashicorp/local", "2.5.2")))
    r = dpkg_lockcheck(tmp_path, OS + f"# tofu: {m}\n" + TOFU_LINES)
    assert r.returncode == 1 and "tofu missing registry.opentofu.org/hashicorp/local 2.5.3" in r.stderr


def test_lockcheck_tofu_section_extra_provider(tmp_path):
    m = mirror(tmp_path)
    r = dpkg_lockcheck(tmp_path, OS + f"# tofu: {m}\n" + TOFU_LINES.splitlines(True)[0])
    assert r.returncode == 1 and "tofu extra registry.opentofu.org/hashicorp/local 2.5.3 h1:ccc=" in r.stderr


def test_lockcheck_sections_all_together(tmp_path):
    v = venv(tmp_path, ["pip==25.1.1"])
    m = mirror(tmp_path)
    galaxy = "#!/bin/sh\ncat <<'X'\n" + GALAXY_LIST + "X\n"
    lock = (OS + f"# pip: {v}\npip==25.1.1\n# galaxy\nansible.netcommon 8.1.0\nansible.utils 6.0.0\n"
            f"# tofu: {m}\n" + TOFU_LINES)
    r = dpkg_lockcheck(tmp_path, lock, [("ansible-galaxy", galaxy)])
    assert r.returncode == 0, r.stderr
    assert "(packages, pip, galaxy, tofu)" in r.stdout

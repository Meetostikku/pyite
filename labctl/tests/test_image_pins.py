"""Every input of the PYITE lab images is pinned (user, Dec 16: nothing upgrades between releases), and every
image build ends by checking its packages against its lock file (images/pins/pyite-lockcheck)."""
import hashlib
import re
import subprocess
import textwrap
from pathlib import Path

import pytest
import yaml

REPO = Path(__file__).resolve().parents[2]
# the images install.sh builds: images.yaml builds: (Gitea #1487), every folder under images/ but pins
IMAGES = list((yaml.safe_load((REPO / "images.yaml").read_text()).get("builds") or {}))
LOCAL = re.compile(r"^pyite/[a-z-]+:latest$")
# Builds with no package lock (Gitea #1625), by name, each with its reason. Only an image whose every FROM is an
# upstream digest and whose build installs no packages may be here; test_no_lock_only_for_pinned_and_installs_nothing
# keeps it so.
NO_LOCK = {
    "keycloak": "upstream Keycloak pinned by sha256 digest; ubi9-micro has no package manager; the build installs no packages",
}
INSTALLS = re.compile(r"\b(apt-get|apt|dnf|microdnf|yum|apk|pip3?|rpm)\s+(install|add|-i)\b|\bpip3? .*\binstall\b")


def dockerfile(name):
    return (REPO / "images" / name / "Dockerfile").read_text()


def test_install_builds_every_image_with_the_pins_context():
    install = (REPO / "scripts/install.sh").read_text()
    assert sorted(IMAGES) == sorted(p.parent.name for p in (REPO / "images").glob("*/Dockerfile"))
    assert '"$SETTINGS" plan' in install and 'docker build -q --build-context' in install
    assert '--build-context pins="$REPO/images/pins"' in install


@pytest.mark.parametrize("name", IMAGES)
def test_every_from_is_a_digest_or_a_local_image(name):
    text = dockerfile(name)
    args = dict(re.findall(r"^ARG (\w+)=(\S+)", text, re.M))
    for ref in re.findall(r"^FROM (\S+)", text, re.M):
        ref = re.sub(r"\$\{(\w+)\}", lambda m: args.get(m.group(1), m.group(0)), ref)
        if ref == "scratch":   # Docker's empty image, nothing pulled (pyite/auto's default galaxy stage, #2015)
            continue
        assert LOCAL.match(ref) or re.search(r"@sha256:[0-9a-f]{64}$", ref), f"{name}: FROM {ref} isn't pinned"


@pytest.mark.parametrize("name", IMAGES)
def test_every_build_ends_with_the_lock_check(name):
    if name in NO_LOCK:
        pytest.skip(f"{name}: {NO_LOCK[name]} (#1625)")
    text = dockerfile(name)
    runs = re.findall(r"^RUN .*?(?<!\\)\n", text, re.M | re.S)
    assert "pyite-lockcheck /tmp/lock.txt" in runs[-1], f"{name}: the last RUN must be the lock check"
    lock = (REPO / "images" / name / "lock.txt").read_text()
    assert re.search(r"^# arch: \S+$", lock, re.M)
    # a real lock lists the image's packages; kube-images and kube-ovn-images are the bare registry image, 17 Alpine
    # packages (#1462)
    least = 10 if name in ("kube-images", "kube-ovn-images") else 50
    assert len([ln for ln in lock.splitlines() if ln and not ln.startswith("#")]) > least


@pytest.mark.parametrize("name", IMAGES)
def test_downloads_are_checked(name):
    """A file fetched with curl is checked by its sha256 in the same RUN, and pip installs only with hashes."""
    for run in re.findall(r"^RUN .*?(?<!\\)\n", dockerfile(name), re.M | re.S):
        if re.search(r"curl -fsSL", run):
            # sha256sum -c, or for pyite/auto's collections collection-check.sh (either of two hashes, #2015)
            assert "sha256sum -c" in run or "collection-check.sh" in run, f"{name}: {run[:80]}"
        if "pip install" in run:
            assert "--require-hashes" in run, f"{name}: {run[:80]}"
        assert "edge/" not in run, f"{name}: Alpine's edge repositories change every day"


def test_frr_snmp_builds_its_modules_from_the_frr_image():
    """pyite/frr-snmp's module build stage must start from the same FRR image as pyite/frr (#1456): modules
    compiled against another FRR build may not load into pyite/frr's daemons."""
    arg = re.compile(r"^ARG FRR_IMAGE=(\S+)$", re.M)
    assert arg.search(dockerfile("frr-snmp")).group(1) == arg.search(dockerfile("frr")).group(1)
    assert re.search(r"^FROM pyite/frr:latest$", dockerfile("frr-snmp"), re.M)


def test_pulled_kinds_have_a_digest():
    kinds = yaml.safe_load((REPO / "images.yaml").read_text())["kinds"]
    for k, v in kinds.items():
        if v.get("pull", True):
            assert re.fullmatch(r"sha256:[0-9a-f]{64}", v.get("digest", "")), f"kind {k}: no digest"


def _lock_section(name, want):
    """The lines of images/NAME/lock.txt in section WANT: "os" (the packages before the first # pip/galaxy/tofu/bin/
    only line) or "bin" (the # bin: section, its header line included)."""
    out, cur = set(), "os"
    for line in (REPO / "images" / name / "lock.txt").read_text().splitlines():
        m = re.match(r"# (pip|galaxy|tofu|bin|only)(:|$)", line)
        if m:
            cur = m.group(1)
        if cur == want and line and (want == "bin" or not line.startswith("#")):
            out.add(line)
    return out


@pytest.mark.parametrize("name", IMAGES)
def test_lock_has_every_package_of_the_image_it_builds_from(name):
    """#1680: a package or /opt/pyite binary added to a base image (pyite/host, pyite/linux, pyite/frr) is in every
    image built FROM it, so its lock needs it too; kube and voip missed host's, and only a rebuild found it."""
    dockerfile, lock = REPO / "images" / name / "Dockerfile", REPO / "images" / name / "lock.txt"
    if not (dockerfile.exists() and lock.exists()):
        pytest.skip("no Dockerfile or lock")
    bases = re.findall(r"^FROM pyite/([a-z0-9-]+)", dockerfile.read_text(), re.M)
    if not bases or not (REPO / "images" / bases[-1] / "lock.txt").exists():
        pytest.skip("not built from a locked pyite image")
    for section in ("os", "bin"):
        missing = sorted(_lock_section(bases[-1], section) - _lock_section(name, section))
        assert not missing, f"images/{name}/lock.txt lacks pyite/{bases[-1]}'s {section} lines {missing}"


def lockcheck(tmp_path, lock, installed, arch="aarch64"):
    """Run pyite-lockcheck with a stand-in rpm and uname (it picks rpm when there's no apk or dpkg-query)."""
    bin_ = tmp_path / "bin"
    bin_.mkdir(exist_ok=True)
    (bin_ / "rpm").write_text("#!/bin/sh\nprintf '%s\\n' " + " ".join(installed) + "\n")
    (bin_ / "uname").write_text(f"#!/bin/sh\necho {arch}\n")
    for tool in ("awk", "sed", "sort", "grep", "mktemp", "rm", "cat", "sh", "sha256sum", "cut"):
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


def test_lockcheck_ignores_an_alpine_virtual_package_version_on_another_arch(tmp_path):
    """An apk virtual package's version is when that architecture's image was built (#1273)."""
    lock = "# arch: aarch64\n.postgresql-rundeps-20261208.012506\nbash-5.2.26-4.el10\n"
    have = [".postgresql-rundeps-20261208.012152", "bash-5.2.26-4.el10"]
    r = lockcheck(tmp_path, lock, have, arch="x86_64")
    assert r.returncode == 0, r.stderr
    r = lockcheck(tmp_path, lock, have)
    assert r.returncode == 1 and "drift .postgresql" in r.stderr


def test_lockcheck_passes_when_everything_matches(tmp_path):
    r = lockcheck(tmp_path, LOCK, ["python3-dnf-plugins-core-4.7.0-12.el10", "bash-5.2.26-4.el10"])
    assert r.returncode == 0, r.stderr
    assert "every package matches" in r.stdout


def test_lockcheck_fails_on_a_newer_version(tmp_path):
    r = lockcheck(tmp_path, LOCK, ["bash-5.2.26-5.el10", "python3-dnf-plugins-core-4.7.0-12.el10"], arch="x86_64")
    assert r.returncode == 1
    assert "drift bash: lock 5.2.26-4.el10, built 5.2.26-5.el10" in r.stderr


def test_lockcheck_reads_amazon_linux_rpm_lines(tmp_path):
    """pyite/opensearch and opensearch-dashboards (Amazon Linux 2023): amzn2023 releases, a dashed name, and the
    signing key dnf imports, which rpm lists as package gpg-pubkey (its version the key id)."""
    lock = ("# arch: x86_64\ngpg-pubkey-d832c631-6515c85e\niproute-6.10.0-319.amzn2023.0.1\n"
            "amazon-linux-repo-cdn-2023.12.20261112-0.amzn2023\n")
    have = ["amazon-linux-repo-cdn-2023.12.20261112-0.amzn2023", "iproute-6.10.0-319.amzn2023.0.1",
            "gpg-pubkey-d832c631-6515c85e"]
    r = lockcheck(tmp_path, lock, have, arch="x86_64")
    assert r.returncode == 0, r.stderr
    r = lockcheck(tmp_path, lock, [have[0], "iproute-6.10.0-320.amzn2023.0.1", have[2]], arch="x86_64")
    assert r.returncode == 1 and "drift iproute: lock 6.10.0-319.amzn2023.0.1, built 6.10.0-320.amzn2023.0.1" in r.stderr
    r = lockcheck(tmp_path, lock, have[:2], arch="x86_64")          # the key not imported: the build changed
    assert r.returncode == 1 and "missing gpg-pubkey" in r.stderr


def test_lockcheck_extra_package_fails_on_the_lock_arch_and_warns_on_another(tmp_path):
    have = ["bash-5.2.26-4.el10", "python3-dnf-plugins-core-4.7.0-12.el10", "grub2-tools-2.12-1.el10"]
    r = lockcheck(tmp_path, LOCK, have)
    assert r.returncode == 1 and "extra grub2-tools 2.12-1.el10" in r.stderr
    r = lockcheck(tmp_path, LOCK, have, arch="x86_64")
    assert r.returncode == 0 and "WARNING" in r.stderr


# The lock's own sections (# pip, # galaxy, # tofu, # bin): each test has its own stand-in pip, ansible-galaxy, mirror
# and binaries.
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
    lst = binaries(tmp_path)
    lock = (OS + f"# pip: {v}\npip==25.1.1\n# galaxy\nansible.netcommon 8.1.0\nansible.utils 6.0.0\n"
            f"# tofu: {m}\n" + TOFU_LINES + f"# bin: {lst}\n" + bin_lines(tmp_path))
    r = dpkg_lockcheck(tmp_path, lock, [("ansible-galaxy", galaxy)])
    assert r.returncode == 0, r.stderr
    assert "(packages, pip, galaxy, tofu, bin)" in r.stdout


def binaries(tmp_path, tamper=None):
    """Two stand-in release binaries and the "path version sha256" list the image build writes for them."""
    import hashlib
    d = tmp_path / "usr-local-bin"
    d.mkdir(exist_ok=True)
    lines = []
    for name, ver in (("tofu", "1.13.12"), ("gitea", "28.5.0")):
        f = d / name
        f.write_bytes(f"{name} {ver}\n".encode())
        lines.append(f"{f} {ver} {hashlib.sha256(f.read_bytes()).hexdigest()}")
    if tamper:
        (d / tamper).write_bytes(b"something else\n")
    lst = tmp_path / "binaries.txt"
    lst.write_text("\n".join(lines) + "\n")
    return lst


def bin_lines(tmp_path):
    d = tmp_path / "usr-local-bin"
    return f"{d}/gitea 28.5.0\n{d}/tofu 1.13.12\n"


def test_lockcheck_bin_section_matches(tmp_path):
    lst = binaries(tmp_path)
    r = dpkg_lockcheck(tmp_path, OS + f"# bin: {lst}\n" + bin_lines(tmp_path))
    assert r.returncode == 0, r.stderr
    assert "(packages, bin)" in r.stdout


def test_lockcheck_bin_section_new_version(tmp_path):
    lst = binaries(tmp_path)
    r = dpkg_lockcheck(tmp_path, OS + f"# bin: {lst}\n" + bin_lines(tmp_path).replace("28.5.0", "28.4.0"))
    assert r.returncode == 1
    assert f"bin drift {tmp_path}/usr-local-bin/gitea: lock 28.4.0, built 28.5.0" in r.stderr


def test_lockcheck_bin_section_changed_file(tmp_path):
    lst = binaries(tmp_path, tamper="tofu")
    r = dpkg_lockcheck(tmp_path, OS + f"# bin: {lst}\n" + bin_lines(tmp_path))
    assert r.returncode == 1
    assert f"bin drift {tmp_path}/usr-local-bin/tofu: lock 1.13.12, built changed" in r.stderr


def test_lockcheck_bin_section_without_the_list_fails(tmp_path):
    r = dpkg_lockcheck(tmp_path, OS + f"# bin: {tmp_path}/none.txt\n" + bin_lines(tmp_path))
    assert r.returncode == 1 and "bin missing" in r.stderr


def test_lockcheck_print_has_the_bin_section(tmp_path):
    """--print reads /opt/pyite/binaries.txt only; here the stand-in list is absent, so no bin header is printed."""
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    (bin_ / "dpkg-query").write_text("#!/bin/sh\necho bash=5.2.37-2\n")
    (bin_ / "dpkg-query").chmod(0o755)
    lockcheck(tmp_path, OS, [])  # links the tools into bin_
    r = subprocess.run(["/bin/sh", str(REPO / "images/pins/pyite-lockcheck"), "--print"],
                       capture_output=True, text=True, env={"PATH": str(bin_)})
    assert r.returncode == 0, r.stderr
    assert "bash=5.2.37-2" in r.stdout
    if not Path("/opt/pyite/binaries.txt").exists():
        assert "# bin" not in r.stdout


def test_auto_image_pins_its_release_binaries_per_arch():
    """pyite/auto's OpenTofu, Gitea and runner downloads: a sha256 for amd64 and arm64 each, checked in the RUN."""
    text = dockerfile("auto")
    run = next(r for r in re.findall(r"^RUN .*?(?<!\\)\n", text, re.M | re.S) if "opentofu/releases" in r)
    for arch in ("amd64", "arm64"):
        block = re.search(rf"{arch}\) a={arch};(.*?);;", run, re.S).group(1)
        assert len(re.findall(r"=[0-9a-f]{64}", block)) == 3, arch
    assert "sha256sum -c" in run and "/opt/pyite/binaries.txt" in run


def collection_lines():
    """images/auto/collections.txt as (FILE, GALAXY_SHA256, SECOND_SHA256 or None, comment) tuples."""
    out = []
    for ln in (REPO / "images/auto/collections.txt").read_text().splitlines():
        if not ln or ln.startswith("#"):
            continue
        fields, _, comment = ln.partition(" # ")
        f, galaxy, *second = fields.split()
        out.append((f, galaxy, second[0] if second else None, comment, len(second)))
    return out


def test_auto_collections_list_hashes_every_tarball():
    lines = collection_lines()
    hexsum = re.compile(r"[0-9a-f]{64}")
    assert lines and all(f.endswith(".tar.gz") and hexsum.fullmatch(g) for f, g, *_ in lines)
    for f, galaxy, second, comment, extra in lines:
        assert extra <= 1, f"{f}: at most two hashes"
        if second:   # the GitHub-tag build (#2015): its own hash, and where it came from: repository, tag, commit
            assert hexsum.fullmatch(second) and second != galaxy, f
            assert re.fullmatch(r"https://github\.com/[\w.-]+/[\w.-]+ \S+ [0-9a-f]{40}", comment), f
    names = {re.sub(r"-[0-9][^-]*\.tar\.gz$", "", f).replace("-", ".", 1) for f, *_ in lines}
    lock = (REPO / "images/auto/lock.txt").read_text()
    if "# galaxy" in lock:
        galaxy = lock.split("# galaxy", 1)[1].split("\n# ", 1)[0]
        locked = {ln.split()[0] for ln in galaxy.splitlines()[1:] if ln.strip()}
        assert names <= locked, names - locked


COLLECTION_CHECK = REPO / "images/auto/collection-check.sh"


@pytest.mark.parametrize("args, ok", [
    (["GOOD", "OTHER"], True),          # Galaxy's hash
    (["OTHER", "GOOD"], True),          # the second hash (the GitHub-tag build)
    (["GOOD"], True),                   # a line with one hash
    (["OTHER", "OTHER2"], False),       # neither: a changed or wrong file
    (["OTHER"], False),
    (["OTHER", "#"], False),            # a comment where the second hash would be is skipped
    (["OTHER", ""], False),
    (["GOOD_UPPER", "OTHER"], False),   # only 64 lowercase hex digits count
])
def test_collection_check_accepts_either_hash_and_nothing_else(tmp_path, args, ok):
    f = tmp_path / "x-y-1.0.0.tar.gz"
    f.write_bytes(b"a collection tarball")
    good = hashlib.sha256(f.read_bytes()).hexdigest()
    sums = {"GOOD": good, "GOOD_UPPER": good.upper(), "OTHER": "0" * 64, "OTHER2": "1" * 64}
    r = subprocess.run(["sh", str(COLLECTION_CHECK), str(f), *[sums.get(a, a) for a in args]])
    assert (r.returncode == 0) is ok


def test_collection_check_refuses_a_missing_file(tmp_path):
    r = subprocess.run(["sh", str(COLLECTION_CHECK), str(tmp_path / "none.tar.gz"), "0" * 64])
    assert r.returncode == 1


def test_auto_build_and_installer_check_with_collection_check():
    """The image build and install.sh's cache pass both hashes of each line to collection-check.sh (#2015)."""
    run = next(r for r in re.findall(r"^RUN .*?(?<!\\)\n", dockerfile("auto"), re.M | re.S) if "collections.txt" in r)
    assert 'read -r f sum alt _' in run and 'collection-check.sh "$f" "$sum" "$alt"' in run
    assert "sha256sum -c" not in run
    install = (REPO / "scripts/install.sh").read_text()
    body = install.split("galaxy_cache() {", 1)[1].split("\n}\n", 1)[0]
    assert "read -r f sum alt rest" in body and body.count('"$sum" "$alt"') == 2


def test_auto_tofu_lock_covers_both_architectures():
    lock = (REPO / "images/auto/tofu-check/.terraform.lock.hcl").read_text()
    tf = (REPO / "images/auto/tofu-check/versions.tf").read_text()
    for src, ver in re.findall(r'source\s*=\s*"([^"]+)"\s*\n\s*version\s*=\s*"([^"]+)"', tf):
        block = re.search(rf'provider "registry.opentofu.org/{re.escape(src)}" {{(.*?)\n}}', lock, re.S)
        assert block, src
        assert f'version     = "{ver}"' in block.group(1)
        assert len(re.findall(r'"zh:[0-9a-f]{64}"', block.group(1))) >= 2


@pytest.mark.parametrize("name", sorted(NO_LOCK))
def test_no_lock_only_for_pinned_and_installs_nothing(name):
    """An image without a lock (#1625) starts only FROM upstream digests and installs no packages."""
    assert name in IMAGES, f"{name}: in NO_LOCK but not in images.yaml builds:"
    text = dockerfile(name)
    froms = re.findall(r"^FROM (\S+)", text, re.M)
    assert froms and all(re.search(r"@sha256:[0-9a-f]{64}$", f) for f in froms), f"{name}: every FROM must be a digest"
    runs = re.findall(r"^RUN .*?(?<!\\)\n", text, re.M | re.S)
    bad = [r.splitlines()[0] for r in runs if INSTALLS.search(r)]
    assert not bad, f"{name}: installs packages, so it needs a lock.txt and pyite-lockcheck: {bad}"


def test_no_lock_guard_catches_an_install():
    for line in ("RUN microdnf install -y curl", "RUN apt-get install -y jq", "RUN pip install x", "RUN apk add git"):
        assert INSTALLS.search(line), line
    assert not INSTALLS.search("RUN /opt/keycloak/bin/kc.sh build")

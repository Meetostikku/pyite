"""infra/laptop-runner: the Windows laptop's lab-test runner (pyite-test).

The VM half (pyite-test.sh) runs here against a throwaway repo, with stand-ins for docker, flock and
scripts/test-labs.py; the Windows half is checked as text (it only runs on Windows).
"""
from __future__ import annotations

import os
import shutil
import stat
import subprocess
import time
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "infra" / "laptop-runner"
SH = RUNNER / "pyite-test.sh"

def sh(*a, **kw) -> subprocess.CompletedProcess:
    """subprocess.run with no stdin and a time limit (Gitea #1757): a stuck git, bundle or runner step is a failure
    with its output, never a test file that sits at its dots until the CI job is killed.
    The command runs in its own session, and a timeout kills the whole group (Gitea #1878): the runner's background
    stand-ins inherit the output pipes, so killing only the direct child left communicate() waiting forever."""
    timeout = kw.pop("timeout", 180)
    kw.setdefault("stdin", subprocess.DEVNULL)
    check = kw.pop("check", False)
    if kw.pop("capture_output", False):
        kw["stdout"] = kw["stderr"] = subprocess.PIPE
    if kw.pop("text", False) or kw.pop("universal_newlines", False):
        kw["text"] = True
    p = subprocess.Popen(*a, start_new_session=True, **kw)
    try:
        out, err = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try: os.killpg(p.pid, 9)
        except ProcessLookupError: pass
        try: out, err = p.communicate(timeout=10)
        except subprocess.TimeoutExpired: out, err = None, None
        raise subprocess.TimeoutExpired(p.args, timeout, output=out, stderr=err)
    r = subprocess.CompletedProcess(p.args, p.returncode, out, err)
    if check: r.check_returncode()
    return r


pytestmark = pytest.mark.skipif(not shutil.which("git") or not shutil.which("bash"), reason="needs git and bash")

TEST_LABS = """import glob, os, sys
print("TEST-LABS", " ".join(sys.argv[1:]))
for f in sorted(glob.glob("labs/**/*.clab.yml", recursive=True)):
    for line in open(f):
        if "image:" in line: print("IMAGE", f, line.strip())
if os.environ.get("FAKE_DEPLOY"):   # a slow deploy, as labctl runs it: containerlab deploy -t <topology in the job>
    import subprocess
    subprocess.run(["containerlab", "deploy", "-t", os.path.abspath("labs/net/net.clab.yml"), "--reconfigure"])
    print("OK   net  before=fails after=pass")
print("LABCTL-FIRST", os.environ["PATH"].split(":")[0])
print("SETTLE", os.environ.get("SETTLE"))
print("LABPREFIX", os.environ.get("PYITE_LAB_PREFIX", "-"))
print("TAGMAP", os.environ.get("PYITE_IMAGE_TAG_MAP", "-"))
print("CI", *(os.environ.get(k, "-") for k in ("CI_BRANCH", "CI_HEAD", "CI_NODE", "CI_TRY")))
if os.environ.get("FAKE_KILL_GROUP"):   # the job's group dies without its traps (Gitea #1757)
    import signal
    os.kill(os.getppid(), signal.SIGKILL)
    import time
    time.sleep(2)
sys.exit(int(os.environ.get("FAKE_RC", "0")))
"""


def git(repo: Path, *args: str) -> str:
    return sh(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True).stdout.strip()


def tool(bin_dir: Path, name: str, body: str) -> None:
    p = bin_dir / name
    p.write_text("#!/bin/sh\n" + body + "\n")
    p.chmod(p.stat().st_mode | stat.S_IXUSR)


# docker build records its -t and --label pyite.key=…; docker image inspect answers with that label. Each build or
# tag is numbered in @IMGS@/.created (docker images answers "<number>|<tag>", newest highest: its CreatedAt), and
# each build's FROM lines go to @FROMS@. docker ps -a answers @IMGS@/.ps. Other calls are logged in @CALLS@
# (inspect, images and ps aren't: they only read).
FAKE_DOCKER = r"""
enc() { echo "$1" | tr '/:' '__'; }
case "$1" in
  image)
    [ "$2" = inspect ] || exit 0
    for t; do :; done
    f="@IMGS@/$(enc "$t")"
    [ -f "$f" ] || exit 1
    cat "$f"; echo; exit 0;;
  build)
    echo "$*" >> "@CALLS@"
    echo S >> "@IMGS@/.spans"
    sleep "${FAKE_BUILD_SLEEP:-0}"
    if [ -n "${FAKE_BUILD_FAIL:-}" ]; then   # as offline-check.sh fails inside a build
      echo "#12 3.4 FAIL  pip-offline                  No module named ansible.cli"; echo "#12 ERROR: exit 1"
      echo E >> "@IMGS@/.spans"; exit 1
    fi
    echo E >> "@IMGS@/.spans"
    key=""; tags=""; ctx=""
    while [ $# -gt 0 ]; do
      case "$1" in --label) key="${2#pyite.key=}"; shift;; -t) tags="$tags $2"; shift;; --build-context) shift;;
        *) ctx="$1";; esac
      shift
    done
    n=$(( $(cat "@IMGS@/.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "@IMGS@/.n"
    for tag in $tags; do
      printf '%s' "$key" > "@IMGS@/$(enc "$tag")"; echo "$n|$tag" >> "@IMGS@/.created"
      grep '^FROM' "$ctx/Dockerfile" | sed "s|^|$tag |" >> "@FROMS@"
    done
    exit 0;;
  tag)   # docker tag <src> <dst>: copy the label; the same image, so the same CreatedAt
    echo "$*" >> "@CALLS@"
    s="@IMGS@/$(enc "$2")"   # a pulled image has no label file: nothing to copy
    [ -f "$s" ] || exit 0
    cp "$s" "@IMGS@/$(enc "$3")"
    n=$(grep "|$2\$" "@IMGS@/.created" | tail -n 1 | cut -d'|' -f1)
    [ -n "$n" ] && echo "$n|$3" >> "@IMGS@/.created"; exit 0;;
  images)
    if [ "$2" = --format ]; then   # every repository
      for f in "@IMGS@"/pyite_*; do [ -f "$f" ] && basename "$f" | sed 's/^pyite_\(.*\)_[^_]*$/pyite\/\1/'; done; exit 0
    fi
    sort -t'|' -k1,1n "@IMGS@/.created" 2>/dev/null | while IFS='|' read -r n t; do
      case "$t" in "$2":*) [ -f "@IMGS@/$(enc "$t")" ] && printf '%05d|%s\n' "$n" "${t#*:}";; esac
    done | sort -u; exit 0;;
  rmi) echo "$*" >> "@CALLS@"; rm -f "@IMGS@/$(enc "$2")"; exit 0;;
  pull)   # the pulled image: by digest, it knows that digest (docker tag copies it to the kind's tag)
    echo "$*" >> "@CALLS@"
    for r; do :; done
    case "$r" in *@*) printf '%s' "$r" > "@IMGS@/$(enc "$r")";; *) printf 'pulled' > "@IMGS@/$(enc "$r")";; esac
    exit 0;;
  ps) cat "@IMGS@/.ps" 2>/dev/null; exit 0;;
  info) [ "$2" = -f ] && exit 1; exit 0;;   # pyite-ktag's DockerRootDir: none, so it uses df on /
  *) echo "$*" >> "@CALLS@";;
esac
"""


@pytest.fixture
def env(tmp_path: Path):
    """A repo with two images and a fake test-labs.py, cloned as the VM's /pyite (BASE)."""
    src = tmp_path / "src"
    (src / "images" / "frr").mkdir(parents=True)
    (src / "images" / "host").mkdir()
    (src / "images" / "docker").mkdir()
    (src / "images" / "docker" / "Dockerfile").write_text("FROM pyite/host:latest\n")
    (src / "images" / "pins").mkdir()
    (src / "images" / "frr" / "Dockerfile").write_text("FROM scratch\n")
    (src / "images" / "host" / "Dockerfile").write_text("FROM scratch\n")
    (src / "images" / "pins" / "pyite-lockcheck").write_text("#!/bin/sh\n")
    (src / "images.yaml").write_text("kinds:\n  srl:\n    image: ghcr.io/nokia/srlinux:25.3.1\n    digest: sha256:abc\n")
    (src / "scripts").mkdir()
    (src / "scripts" / "install.sh").write_text("for img in frr host docker; do\n  :\ndone\n")
    (src / "scripts" / "test-labs.py").write_text(TEST_LABS)
    (src / "labs" / "net").mkdir(parents=True)
    (src / "labs" / "net" / "net.clab.yml").write_text(
        "name: net\ntopology:\n  nodes:\n    r1: {kind: linux, image: pyite/frr:latest}\n"
        "    h1:\n      image: pyite/docker:latest\n    s1: {image: \"pyite/frr-snmp:latest\"}\n")
    (src / "labctl").mkdir()
    (src / "labctl" / "labctl").write_text("#!/bin/sh\n")
    (src / "labctl" / "pyite").mkdir()
    (src / "labctl" / "pyite" / "clabsrc.py").write_text('IMAGE_MAP_ENV = "PYITE_IMAGE_TAG_MAP"\n')   # a labctl that maps
    tool(src / "labctl", "containerlab", 'sleep "${FAKE_DEPLOY:-0}"')   # test-labs.py runs with labctl/ first on PATH
    sh(["git", "init", "-q", "-b", "main", str(src)], check=True)
    git(src, "-c", "user.email=t@t", "-c", "user.name=t", "add", "-A")
    git(src, "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "base")
    base = tmp_path / "pyite"
    sh(["git", "clone", "-q", str(src), str(base)], check=True)
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    calls = tmp_path / "docker.calls"
    imgs = tmp_path / "docker-images"   # the fake Docker's images: pyite_<name>_latest holds its pyite.key label
    imgs.mkdir()
    froms = tmp_path / "docker.froms"
    tool(bin_dir, "docker", FAKE_DOCKER.replace("@CALLS@", str(calls)).replace("@IMGS@", str(imgs))
         .replace("@FROMS@", str(froms)))
    tool(bin_dir, "python3", f'exec "{sys.executable}" "$@"')   # the VM's python3 has PyYAML; this one does too
    tool(bin_dir, "flock", f'echo "$*" >> "{tmp_path / "flock.calls"}"')   # macOS has none; the VM has util-linux's
    e = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", PYITE_TEST_ANY_USER="1",
             PYITE_TEST_STATE=str(tmp_path / "state"), PYITE_TEST_LOGS=str(tmp_path / "logs"),
             PYITE_TEST_WORK=str(tmp_path / "work"), PYITE_TEST_LOCK=str(tmp_path / "lock"),
             PYITE_TEST_BASE=str(base), HOME=str(tmp_path), PYITE_TEST_KTAG=str(RUNNER / "pyite-ktag.sh"),
             PYITE_KTAG_FREE_PCT="90",   # plenty of disk: no prune unless a test says so
             PYITE_KTAG_INUSE=str(tmp_path / "inuse"))   # the machine's in-use lists (#1678), not /var/tmp
    env = {"src": src, "e": e, "tmp": tmp_path, "calls": calls, "flock": tmp_path / "flock.calls", "imgs": imgs,
           "froms": froms}
    r = run(env, str(bundle(env, "installed.bundle", "main")), "main", "x")   # the images main builds, installed
    assert r.returncode == 0, r.stdout + r.stderr
    calls.unlink()
    froms.unlink(missing_ok=True)
    (tmp_path / "flock.calls").unlink(missing_ok=True)
    shutil.rmtree(tmp_path / "logs")
    return env


def bundle(env, name: str, *refs: str) -> Path:
    b = env["tmp"] / name
    git(env["src"], "bundle", "create", "-q", str(b), *refs)
    return b


def commit(env, path: str, text: str, branch: str = "topic") -> None:
    src = env["src"]
    if git(src, "branch", "--show-current") != branch:
        git(src, "checkout", "-q", "-B", branch)
    (src / path).write_text(text)
    git(src, "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-am", f"change {path}")


def run(env, *args: str, **extra: str) -> subprocess.CompletedProcess:
    # a hang is a failure with output, not a stuck unit job (Gitea #1757); no stdin: nothing in it may wait on one
    return sh(["bash", str(SH), *args], env=dict(env["e"], **extra), capture_output=True, text=True)


def builds(env) -> list[str]:
    return env["calls"].read_text().splitlines() if env["calls"].exists() else []


def test_a_job_group_that_dies_without_its_traps_does_not_hang_the_runner(env):
    """Gitea #1757: the deploy beat watched only the top shell, which waits on the group's pipe to tee; a group that
    died without running its EXIT trap left the beat alive, holding that pipe open, and the runner never returned."""
    t = time.monotonic()
    r = run(env, str(bundle(env, "main.bundle", "main")), "main", "x", FAKE_KILL_GROUP="1", PYITE_TEST_BEAT="1")
    assert time.monotonic() - t < 60, "the runner hung on a dead group's beat"
    assert r.returncode != 0


def test_a_branch_with_unchanged_images_runs_its_own_test_labs(env):
    b = bundle(env, "main.bundle", "main")
    r = run(env, str(b), "main", "ospf-adjacencies", "--prefix", SETTLE="5", CI_BRANCH="topic", CI_HEAD="abc123",
            CI_NODE="yoga", CI_TRY="2")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "TEST-LABS ospf-adjacencies --prefix" in r.stdout
    assert "LABCTL-FIRST " in r.stdout and r.stdout.split("LABCTL-FIRST ")[1].split("\n")[0].endswith("/labctl")
    assert "SETTLE 5" in r.stdout
    assert "CI topic abc123 yoga 2" in r.stdout   # the dispatcher's CI_* reach test-labs.py (#2992)
    assert builds(env) == []   # the branch's images are the installed ones
    assert not list((env["tmp"] / "work").glob("job-*")), "the checkout is removed afterwards"


def test_a_changed_image_is_rebuilt_once_and_then_remembered(env):
    latest = (env["imgs"] / "pyite_frr_latest").read_text()
    commit(env, "images/frr/Dockerfile", "FROM scratch\nLABEL x=1\n")
    b = bundle(env, "topic.bundle", "topic")
    r = run(env, str(b), "topic", "bgp-ebgp")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "building pyite/frr:k-" in r.stdout and "building pyite/host" not in r.stdout
    assert [c.split()[0] for c in builds(env)] == ["build"]
    assert "-t pyite/frr:k-" in builds(env)[0] and ":latest" not in builds(env)[0] and "pins=" in builds(env)[0]
    r = run(env, str(bundle(env, "again.bundle", "topic")), "topic", "bgp-ebgp")
    assert r.returncode == 0 and len(builds(env)) == 1, "the same tree again builds nothing"
    r = run(env, str(bundle(env, "main.bundle", "main")), "main", "bgp-ebgp")
    assert r.returncode == 0 and len(builds(env)) == 1, "back on main, main's own tag is still there"
    assert (env["imgs"] / "pyite_frr_latest").read_text() == latest, "the branch never moved :latest"


def tag_of(r, img: str) -> str:
    """The tag a run used for pyite/<img>, from its "pyite-test: image pyite/<img>:k-… (built|cached)" line."""
    return r.stdout.split(f"pyite-test: image pyite/{img}:")[1].split()[0]


def test_a_branch_job_runs_on_its_own_tags_and_never_moves_latest(env):
    """Gitea #1626: jobs with different images/ trees run side by side, each on its own images."""
    before = {f.name: f.read_text() for f in env["imgs"].glob("*_latest")}
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# side by side\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "net")
    assert r.returncode == 0, r.stdout + r.stderr
    assert {f.name: f.read_text() for f in env["imgs"].glob("*_latest")} == before
    assert not [c for c in builds(env) if c.startswith("tag") and c.endswith(":latest")]
    frr, docker = tag_of(r, "frr"), tag_of(r, "docker")
    assert frr.startswith("k-") and docker.startswith("k-")
    # labctl's own copy names the tags (PYITE_IMAGE_TAG_MAP); the committed files stay as labctl writes them (#1643)
    assert "IMAGE labs/net/net.clab.yml r1: {kind: linux, image: pyite/frr:latest}" in r.stdout
    assert "IMAGE labs/net/net.clab.yml image: pyite/docker:latest" in r.stdout
    assert "pyite-test: image tags via labctl map" in r.stdout
    tagmap = dict(x.split("=") for x in r.stdout.split("TAGMAP ")[1].split()[0].split(","))
    assert tagmap["pyite/frr"] == frr and tagmap["pyite/docker"] == docker
    assert "pyite/frr-snmp" not in tagmap, "an image with no Dockerfile here stays as it is"
    assert "pyite/host" in r.stdout and "pyite/linux" not in r.stdout, "only the lab's images and their bases"


def test_only_mains_own_job_moves_latest(env):
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# main moved on\n", branch="main")
    r = run(env, str(bundle(env, "m.bundle", "main")), "main", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    frr = tag_of(r, "frr")
    assert f"pyite/frr:latest is main's {frr}" in r.stdout and "pyite/host:latest is main" not in r.stdout
    assert (env["imgs"] / "pyite_frr_latest").read_text() == (env["imgs"] / f"pyite_frr_{frr}").read_text()


def test_old_tags_are_pruned_only_when_the_disk_is_low(env):
    tags = []
    for n in range(3):
        commit(env, "images/frr/Dockerfile", f"FROM scratch\n# {n}\n")
        if n == 2:
            (env["imgs"] / ".ps").write_text(f"pyite/frr:{tags[0]}\n")   # a container still names the oldest
        r = run(env, str(bundle(env, f"t{n}.bundle", "topic")), "topic", "x", PYITE_KTAG_FREE_PCT="10")
        assert r.returncode == 0, r.stdout + r.stderr
        tags.append(tag_of(r, "frr"))
    have = sorted(f.name.split("_")[-1] for f in env["imgs"].glob("pyite_frr_k-*"))
    main_tag = next(f.name.split("_")[-1] for f in env["imgs"].glob("pyite_frr_k-*")
                    if f.read_text() == (env["imgs"] / "pyite_frr_latest").read_text())
    assert have == sorted(tags + [main_tag]), "the newest 2, the one a container names, and :latest's own (#1678)"
    assert (env["imgs"] / "pyite_frr_latest").exists(), ":latest is never pruned"
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# 3\n")
    run(env, str(bundle(env, "t3.bundle", "topic")), "topic", "x")   # plenty of disk: nothing removed
    assert len(list(env["imgs"].glob("pyite_frr_k-*"))) == 5


def test_ktag_on_its_own(env, tmp_path):
    """pyite-ktag.sh as the Yoga's and the Mac VM's runners call it: a plain copy of the tree (no .git), and a
    docker command of more than one word (sudo docker)."""
    d = tmp_path / "plain"
    shutil.copytree(env["src"], d, ignore=shutil.ignore_patterns(".git"))
    e = dict(env["e"], PYITE_KTAG_STATE=str(tmp_path / "ks"))
    def ktag():
        return sh(["bash", str(RUNNER / "pyite-ktag.sh"), str(d), "env docker", "docker"], env=e,
                              capture_output=True, text=True)
    r = ktag()
    assert r.returncode == 0, r.stdout + r.stderr
    lines = [line.split() for line in r.stdout.splitlines()]
    assert [x[0] for x in lines] == ["host", "docker"] and all(x[1].startswith("k-") for x in lines)
    assert [x[2] for x in lines] == ["cached", "cached"], "the same content as the runner's job: the same tags"
    # nothing in the checkout changes (#1643): the build copy's FROM names the base's tag
    assert "FROM pyite/host:latest" in (d / "images" / "docker" / "Dockerfile").read_text()
    assert "pyite/docker:latest" in (d / "labs" / "net" / "net.clab.yml").read_text()
    assert not list(d.rglob("*.k-tmp")) and not list((tmp_path / "ks").glob(".ctx-*")), "no copies left behind"
    # imgkeys.sh's key (the Yoga's): the files of images/<name> and images/pins, hashed the same way
    sums = sh("find images/host images/pins -type f -print0 | sort -z | xargs -0 shasum -a 256 "
                          "| shasum -a 256 | cut -c1-16", shell=True, cwd=d, capture_output=True, text=True).stdout.strip()
    assert (env["imgs"] / f"pyite_host_{lines[0][1]}").read_text() == sums
    again = ktag()
    assert again.returncode == 0 and [line.split() for line in again.stdout.splitlines()] == \
        [[x[0], x[1], "cached"] for x in lines], "the second run reuses"


@pytest.mark.parametrize("cache", [True, False])
def test_an_image_with_collections_gets_the_machines_galaxy_cache(env, tmp_path, cache):
    """pyite/auto's collections (Gitea #2015): an image with a collections.txt is built with the machine's Ansible
    collection cache as its "galaxy" context, as scripts/install.sh gives it; other images, and a machine with no
    cache, build as before."""
    d = tmp_path / "plain"
    shutil.copytree(env["src"], d, ignore=shutil.ignore_patterns(".git"))
    (d / "images" / "docker" / "collections.txt").write_text("x-y-1.0.0.tar.gz " + "0" * 64 + "\n")
    galaxy = tmp_path / "galaxy"
    if cache:
        galaxy.mkdir()
    e = dict(env["e"], PYITE_KTAG_STATE=str(tmp_path / "ks"), PYITE_KTAG_GALAXY=str(galaxy))
    r = sh(["bash", str(RUNNER / "pyite-ktag.sh"), str(d), "docker", "docker"], env=e, capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    built = {c.split("-t pyite/")[1].split(":")[0]: c for c in builds(env) if c.startswith("build")}
    assert list(built) == ["docker"], "only the image whose files changed"
    assert (f"--build-context galaxy={galaxy}" in built["docker"]) is cache


def test_a_base_image_change_rebuilds_what_builds_on_it(env):
    commit(env, "images/host/Dockerfile", "FROM scratch\n# host changed\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    built = [c for c in builds(env) if c.startswith("build")]
    assert [b.split("-t pyite/")[1].split(":")[0] for b in built] == ["host", "docker"], "base first, then FROM pyite/host"
    assert "building pyite/frr" not in r.stdout
    host = tag_of(r, "host")
    assert f"pyite/docker:{tag_of(r, 'docker')} FROM pyite/host:{host}" in env["froms"].read_text(), \
        "docker is built FROM the branch's own host"


def test_tests_share_the_lock_and_builds_take_a_lock_of_their_own(env):
    run(env, str(bundle(env, "m.bundle", "main")), "main", "x")
    assert env["flock"].read_text().splitlines() == ["-n -s 9"], "no build: the shared test lock only"
    env["flock"].unlink()
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# x\n")
    run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert env["flock"].read_text().splitlines() == ["-n -s 9", "-n 7", "-n 8"], "a build never waits for tests"


def test_a_run_waiting_to_build_goes_on_when_another_run_built_them(env):
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# y\n")
    b = bundle(env, "t.bundle", "topic")
    r = run(env, str(b), "topic", "x")              # learn the tag and key the branch's frr has
    state = env["imgs"] / f"pyite_frr_{tag_of(r, 'frr')}"
    keep = env["tmp"] / "built-key"
    keep.write_text(state.read_text())
    state.unlink()                               # as if this run came first and found frr missing
    env["calls"].unlink()
    # the build lock is busy; while this run waits, "another run" finishes building frr
    tool(Path(env["e"]["PATH"].split(":")[0]), "flock",
         f'case "$*" in "-n 8") exit 1;; "8") cp "{keep}" "{state}";; esac; exit 0')
    r = run(env, str(b), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "waiting for the build lock" in r.stdout and "got the test lock" in r.stdout
    assert f"pyite/frr:{state.name.split('_')[-1]} (cached)" in r.stdout
    assert builds(env) == [], "only one run builds"


def test_a_run_prefix_goes_to_test_labs(env):
    b = bundle(env, "m.bundle", "main")
    r = run(env, "--prefix", "ws1", str(b), "main", "x", "--prefix")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "LABPREFIX ws1" in r.stdout and "TEST-LABS x --prefix" in r.stdout and "(as ws1--<lab>)" in r.stdout
    assert "LABPREFIX -" in run(env, str(b), "main", "x").stdout
    assert run(env, "--prefix", "Bad_1", str(b), "main", "x").returncode == 2


def test_a_new_image_only_in_images_yaml_builds_is_built(env):
    """Gitea #1549: pyite/kube-images was in images.yaml builds: but in no fixed list, so it was never built."""
    (env["src"] / "images" / "kube-images").mkdir()
    (env["src"] / "images" / "kube-images" / "Dockerfile").write_text("FROM pyite/docker:latest\n")
    (env["src"] / "images.yaml").write_text((env["src"] / "images.yaml").read_text()
                                            + "builds:\n  kube-images: containers\n  frr: networking\n")
    git(env["src"], "checkout", "-q", "-B", "topic")
    git(env["src"], "-c", "user.email=t@t", "-c", "user.name=t", "add", "-A")
    git(env["src"], "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "kube-images")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    built = [c.split("pyite/")[1].split(":")[0] for c in builds(env) if c.startswith("build")]
    assert built == ["kube-images"], built   # its bases (host, docker) are unchanged, so only it builds
    assert "pulling the kinds" not in r.stdout   # only builds: changed; its pins are on the machine (#1708)


def test_a_pins_change_rebuilds_every_image(env):
    commit(env, "images/pins/pyite-lockcheck", "#!/bin/sh\n# new\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert all(f"building pyite/{i}" in r.stdout for i in ("frr", "host", "docker"))


def test_an_images_yaml_change_pulls_the_pinned_digest(env):
    commit(env, "images.yaml", "kinds:\n  srl:\n    image: ghcr.io/nokia/srlinux:25.3.2\n    digest: sha256:def\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "pull -q ghcr.io/nokia/srlinux@sha256:def" in builds(env)
    assert "tag ghcr.io/nokia/srlinux@sha256:def ghcr.io/nokia/srlinux:25.3.2" in builds(env)


def test_a_branch_with_main_s_pins_takes_no_test_lock_alone(env):
    """Gitea #1708: the pins are already on this machine (main's job pulled them), so a branch carrying the same
    images.yaml, or one that changes only its builds: entries, pulls nothing and never takes the test lock alone."""
    commit(env, "images.yaml", (env["src"] / "images.yaml").read_text() + "builds:\n  frr: networking\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "pulling the kinds" not in r.stdout and "test lock alone" not in r.stdout, r.stdout
    assert not any(c.startswith("pull") for c in builds(env))


def test_only_the_missing_pin_is_pulled_and_a_second_branch_reuses_it(env):
    """Gitea #1708: one new pin pulls that kind alone; a second branch with the same pins pulls nothing."""
    text = "kinds:\n  srl:\n    image: ghcr.io/nokia/srlinux:25.3.1\n    digest: sha256:abc\n" \
           "  ceos:\n    image: ceos:4.33\n    digest: sha256:c0\n"
    commit(env, "images.yaml", text)
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    pulls = [c for c in builds(env) if c.startswith("pull")]
    assert pulls == ["pull -q ceos@sha256:c0"], pulls
    env["calls"].unlink()
    git(env["src"], "checkout", "-q", "main")
    commit(env, "images.yaml", text, branch="other")
    r = run(env, str(bundle(env, "o.bundle", "other")), "other", "y")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "test lock alone" not in r.stdout and not any(c.startswith("pull") for c in builds(env))


def test_a_failed_build_stops_the_job_before_any_lab(env):
    tool(Path(env["e"]["PATH"].split(":")[0]), "docker", "exit 1")
    commit(env, "images/host/Dockerfile", "FROM broken\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "x")
    assert r.returncode == 1 and "IMAGE-FAIL pyite/host" in r.stdout and "TEST-LABS" not in r.stdout


def test_the_lab_result_is_the_exit_status_and_the_log_is_kept(env):
    r = run(env, str(bundle(env, "main.bundle", "main")), "main", "x", FAKE_RC="1")
    assert r.returncode == 1
    logs = list((env["tmp"] / "logs").iterdir())
    assert len(logs) == 1 and "TEST-LABS x" in logs[0].read_text() and "pyite-test: exit 1" in logs[0].read_text()
    assert run(env, "--logs").stdout.strip() == logs[0].name
    assert "TEST-LABS x" in run(env, "--log").stdout


def test_a_thin_bundle_on_the_installed_base_works(env):
    commit(env, "scripts/test-labs.py", TEST_LABS + "# thin\n")
    b = bundle(env, "thin.bundle", "main..topic")
    r = run(env, str(b), "topic", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "change scripts/test-labs.py" in r.stdout


def test_the_branch_is_picked_from_the_bundle_by_name(env):
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# t\n")
    b = bundle(env, "two.bundle", "main", "topic")
    r = run(env, str(b), "topic", "x")
    assert r.returncode == 0 and "building pyite/frr" in r.stdout
    assert "pyite-test: topic " in r.stdout
    r = run(env, str(b), "nosuch", "x")
    assert r.returncode == 2 and "no ref nosuch" in r.stderr


def test_the_last_line_is_the_yoga_runners_result_line(env):
    b = bundle(env, "main.bundle", "main")
    tl = env["src"] / "scripts" / "test-labs.py"
    r = run(env, str(b), "main", "x")
    assert "\nRESULT main " in r.stdout and ": 0 pass, 0 fail" in r.stdout
    tl.write_text('print("OK   a  before=fails after=pass")\nprint("BAD  b  before=fails after=FAIL(1)")\nraise SystemExit(1)\n')
    git(env["src"], "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-am", "two")
    r = run(env, str(bundle(env, "m2.bundle", "HEAD")), "HEAD", "x")
    assert r.returncode == 1 and ": 1 pass, 1 fail: b" in r.stdout


def test_probe_says_what_this_node_runs(env, tmp_path):
    mem = tmp_path / "meminfo"
    mem.write_text("MemTotal:       16364892 kB\n")   # a size-M VM
    env["e"]["PYITE_TEST_MEMINFO"] = str(mem)
    r = run(env, "--probe")
    assert r.returncode == 0, r.stderr
    import json
    d = json.loads(r.stdout)
    assert d["node"] == "win" and d["images_rebuilt"] is True and d["size"] == "M"
    assert d["image_cache"] is True and d["slots"] == 3
    mem.write_text("MemTotal:       24607288 kB\n")   # size L
    d = json.loads(run(env, "--probe").stdout)
    assert d["size"] == "L" and d["slots"] == 5
    assert isinstance(d["srlinux"], bool)
    tool(Path(env["e"]["PATH"].split(":")[0]), "docker", "exit 1")
    assert run(env, "--probe").returncode == 2, "no Docker: not ready"


def test_it_refuses_what_it_cant_run(env):
    assert run(env, str(env["tmp"] / "none.bundle"), "main", "x").returncode == 2
    assert "name the labs" in run(env, str(bundle(env, "m.bundle", "main")), "main").stderr
    e = dict(env["e"])
    e.pop("PYITE_TEST_ANY_USER")
    if os.geteuid() != 0:
        r = sh(["bash", str(SH), str(env["tmp"] / "m.bundle"), "main", "x"], env=e, capture_output=True, text=True)
        assert r.returncode == 2 and "root" in r.stderr


def test_the_lock_is_shared_for_tests_and_exclusive_for_builds():
    s = SH.read_text()
    assert 'exec 9>"$LOCK"' in s and "flock -n -s 9" in s and "flock -u 9" in s and "if flock -n 9; then alone=1" in s


def test_the_windows_half_stays_user_level_and_offline():
    for f in ("pyite-test.ps1", "install.ps1", "pyite-test.cmd"):
        text = (RUNNER / f).read_text()
        assert text.isascii(), f"{f}: PowerShell 5.1 reads a BOM-less file as ANSI"
        low = text.lower()
        for bad in ("netsh", "new-netfirewallrule", "set-mppreference", "set-executionpolicy", "register-scheduledtask",
                    "new-service", "hklm:", "runas", "powercfg", "invoke-webrequest", "start-bitstransfer"):
            assert bad not in low, f"{f} must not use {bad}"
    ps1 = (RUNNER / "pyite-test.ps1").read_text()
    assert "SetThreadExecutionState" in ps1, "a job keeps Windows awake by a per-process request"
    assert "& $mp stop $vm" in ps1 and "PYITE_TEST_KEEP_VM" in ps1, "an idle VM is stopped: it then survives a restart (#1502)"
    assert "--idle-stop" in ps1 and "Win32_Process" in ps1 and "$idleMinutes = 15" in ps1, \
        "after 15 idle minutes, by a one-off check that outlives the SSH session (no scheduled task)"
    assert '@pre $dest @rest' in ps1, "a leading --prefix P reaches the VM half"
    assert '"--probe"' in ps1 and "probe.json" in ps1, "--probe answers without starting a stopped VM"
    # #2912: the idle check stopped the VM under a probe just before a job; a probe of the running VM is a use, and
    # the VM is never stopped while a multipass exec (at most 60 minutes old) is running
    probe = ps1[ps1.index('if ($first -eq "--probe")'):ps1.index('if ($first -eq "--logs")')]
    assert "Touch" not in probe, "a routine probe is not a use of the VM: it mustn't reset the idle timer (#2933)"
    assert "function ExecOpen" in ps1 and "if (ExecOpen) { Touch; continue }" in ps1, "an open exec keeps the VM up (#2912)"
    assert "AddMinutes(-60)" in ps1, "a hung exec doesn't keep the VM up for good (#2912)"
    assert "idle-stop.pid" in ps1, "only the newest idle check acts (#2912)"
    assert "SavedState.vmrs" in ps1 and "SavedState.vmrs" in (ROOT / "vm" / "up.ps1").read_text(), "#1502 recovery"
    assert '"User")' in (RUNNER / "install.ps1").read_text(), "PATH is the user's, not the machine's"
    assert "/usr/local/bin/pyite-ktag" in (RUNNER / "install.ps1").read_text(), "the runner calls pyite-ktag (#1626)"


def test_the_readme_documents_the_usage():
    readme = (RUNNER / "README.md").read_text()
    for must in ("scp ", "pyite-test b.bundle mybranch", "--probe", "--logs", "install.ps1", "-Uninstall", "#1502"):
        assert must in readme


def test_an_image_built_without_the_branchs_key_is_rebuilt(env):
    """Gitea #1588: a tag that install.sh built from an older tree, or a tag by hand, has no pyite.key (or another
    one): it is stale, whatever was remembered before."""
    for f in env["imgs"].glob("pyite_host_*"):
        f.unlink()                                   # tagged by hand: no label
    for f in env["imgs"].glob("pyite_frr_*"):
        f.write_text("older tree")                   # built from an older tree
    r = run(env, str(bundle(env, "m.bundle", "main")), "main", "x")
    assert r.returncode == 0, r.stdout + r.stderr
    built = [c.split("-t pyite/")[1].split(":")[0] for c in builds(env) if c.startswith("build")]
    assert sorted(built) == ["frr", "host"], built   # docker's key didn't change
    assert all("--label pyite.key=" in c for c in builds(env) if c.startswith("build"))
    env["calls"].unlink()
    assert run(env, str(bundle(env, "m2.bundle", "main")), "main", "x").returncode == 0 and builds(env) == []


def test_a_slow_deploy_and_a_slow_build_say_they_are_alive(env):
    """Heartbeats (Gitea #1626): a line every PYITE_TEST_BEAT s while the step's own process runs, and none after."""
    (env["imgs"] / ".ps").write_text("c1\nc2\n")   # docker ps -q --filter label=containerlab=net: 2 of the 3 nodes
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# slow\n")
    r = run(env, str(bundle(env, "t.bundle", "topic")), "topic", "net", PYITE_TEST_BEAT="1", FAKE_DEPLOY="7",
            FAKE_BUILD_SLEEP="2.5")
    assert r.returncode == 0, r.stdout + r.stderr
    lines = r.stdout.splitlines()
    assert any(x.startswith("pyite-test: building pyite/frr:k-") and x.endswith(" (1 s)") for x in lines), r.stdout
    beats = [i for i, x in enumerate(lines) if x == "pyite-test: deploying net: 2/3 containers up"]
    # a 7 s deploy and a beat each 1 s by the clock: at least 2 even when a loaded host's turn takes 3 s (#1664);
    # a deploy that says nothing still fails here
    assert len(beats) >= 2, r.stdout
    assert beats[-1] < lines.index("OK   net  before=fails after=pass"), "no heartbeat once the deploy ended"
    for x in lines:
        if "(1 s)" in x or "containers up" in x:
            assert x.startswith(("pyite-test: building", "pyite-test: deploying")), x
    assert "RESULT topic" in lines[-2] and ": 1 pass, 0 fail" in lines[-2]


def test_a_draining_machine_refuses_new_runs_with_75_but_still_probes(env):
    b = bundle(env, "main.bundle", "main")
    drain = env["tmp"] / "drain"
    drain.write_text("VM resize")
    r = run(env, str(b), "main", "ospf-adjacencies", PYITE_TEST_DRAIN=str(drain))
    assert r.returncode == 75, r.stdout + r.stderr
    assert "draining (VM resize)" in r.stdout and "TEST-LABS" not in r.stdout
    assert run(env, "--logs", PYITE_TEST_DRAIN=str(drain)).returncode == 0
    drain.unlink()
    assert run(env, str(b), "main", "ospf-adjacencies", PYITE_TEST_DRAIN=str(drain)).returncode == 0


def _ktag_run(env, tmp_path, name, imgs, **extra):
    d = tmp_path / name
    shutil.copytree(env["src"], d, ignore=shutil.ignore_patterns(".git"))
    e = dict(env["e"], PYITE_KTAG_STATE=str(tmp_path / "ks"), PYITE_KTAG_POLL="0.2", **extra)
    return subprocess.Popen(["bash", str(RUNNER / "pyite-ktag.sh"), str(d), "docker", *imgs], env=e, stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


REAL_FLOCK = r"""#!/usr/bin/env python3
import fcntl, sys
a = sys.argv[1:]
op = fcntl.LOCK_UN if "-u" in a else (fcntl.LOCK_SH if "-s" in a else fcntl.LOCK_EX)
if "-n" in a and op != fcntl.LOCK_UN:
    op |= fcntl.LOCK_NB
try:
    fcntl.flock(int(a[-1]), op)
except BlockingIOError:
    sys.exit(1)
"""


def test_builds_take_one_of_two_slots_and_a_tag_builds_once(env, tmp_path):
    """Three jobs at once build at most two images at a time (three failed pyite/auto's offline-check), and two
    jobs wanting the same tag build it once."""
    f = Path(env["e"]["PATH"].split(":")[0]) / "flock"
    f.write_text(REAL_FLOCK); f.chmod(0o755)   # flock(2) on the fd the script holds, as util-linux's flock does
    commit(env, "images/host/Dockerfile", "FROM scratch\n# slots\n")
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# slots\n")
    (env["src"] / "images" / "linux").mkdir()
    (env["src"] / "images" / "linux" / "Dockerfile").write_text("FROM scratch\n")   # a copy of the tree, no commit needed
    (env["imgs"] / ".spans").unlink(missing_ok=True)
    ps = [_ktag_run(env, tmp_path, f"j{i}", imgs, FAKE_BUILD_SLEEP="2")   # three builds want to run at once
          for i, imgs in enumerate([["frr"], ["host"], ["linux"], ["frr"]])]
    outs = [p.communicate(timeout=120) for p in ps]
    assert all(p.returncode == 0 for p in ps), outs
    live = top = 0
    for line in (env["imgs"] / ".spans").read_text().split():
        live += 1 if line == "S" else -1
        top = max(top, live)
    assert top == 2, f"at most 2 builds at once, and 2 did run together ({top})"
    frr_builds = [c for c in builds(env) if c.startswith("build") and "-t pyite/frr:" in c]
    assert len(frr_builds) == 1, "the same frr tag, wanted by two jobs, is built once"


def test_a_failed_build_shows_its_fail_lines(env, tmp_path):
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# fails\n")
    p = _ktag_run(env, tmp_path, "jf", ["frr"], FAKE_BUILD_FAIL="1")
    out, err = p.communicate(timeout=60)
    assert p.returncode == 1
    assert "pyite-ktag: FAIL pip-offline  No module named ansible.cli" in err
    assert "IMAGE-FAIL pyite/frr" in err and "#12 ERROR: exit 1" in err, "and the end of the build's output"


def test_a_tree_whose_labctl_has_no_map_runs_on_latest_as_before(env):
    """A branch from before #1643: its labctl would ignore the map and test main's :latest, a pass for the wrong
    reason. So its tags become :latest, under the test lock alone, and it gets no map."""
    (env["src"] / "labctl" / "pyite" / "clabsrc.py").write_text("# an older labctl\n")
    commit(env, "images/frr/Dockerfile", "FROM scratch\n# old tree\n")
    r = run(env, str(bundle(env, "old.bundle", "topic")), "topic", "net")
    assert r.returncode == 0, r.stdout + r.stderr
    frr = tag_of(r, "frr")
    assert "pyite-test: image tags via :latest (labctl too old for the map)" in r.stdout and "TAGMAP -" in r.stdout
    assert f"pyite-test: pyite/frr:latest is {frr} now" in r.stdout
    assert (env["imgs"] / "pyite_frr_latest").read_text() == (env["imgs"] / f"pyite_frr_{frr}").read_text()
    calls = env["flock"].read_text().splitlines()
    assert calls[calls.index("-u 9") + 1] == "9" and "-s 9" in calls, "alone for the retag, then shared again"


def test_a_tag_that_is_latests_image_survives_a_prune(env, tmp_path):
    """#1678: an unchanged image's k- tag is :latest's image (no disk to win) and what its jobs deploy on."""
    r = run(env, str(bundle(env, "u.bundle", "main")), "main", "x")
    voip_like = tag_of(r, "frr")
    for n in range(3):   # newer frr tags, a low disk: the prune runs over frr's tags
        commit(env, "images/frr/Dockerfile", f"FROM scratch\n# {n}\n")
        r = run(env, str(bundle(env, f"p{n}.bundle", "topic")), "topic", "x", PYITE_KTAG_FREE_PCT="10")
        assert r.returncode == 0, r.stdout + r.stderr
    assert (env["imgs"] / f"pyite_frr_{voip_like}").exists(), r.stderr


def test_another_state_dir_sees_a_jobs_in_use_list(env, tmp_path):
    """#1678: a pyite-ktag run with its own PYITE_KTAG_STATE still keeps the tags a job lists."""
    d = tmp_path / "job"
    shutil.copytree(env["src"], d, ignore=shutil.ignore_patterns(".git"))
    (d / "images" / "frr" / "Dockerfile").write_text("FROM scratch\n# the job's\n")
    e = dict(env["e"], PYITE_KTAG_STATE=str(tmp_path / "job-state"))
    r = sh(["bash", str(RUNNER / "pyite-ktag.sh"), str(d), "docker", "frr"], env=e, capture_output=True,
                       text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    held = r.stdout.split()[1]
    other = tmp_path / "other"
    for n in range(3):
        shutil.rmtree(other, ignore_errors=True)
        shutil.copytree(env["src"], other, ignore=shutil.ignore_patterns(".git"))
        (other / "images" / "frr" / "Dockerfile").write_text(f"FROM scratch\n# other {n}\n")
        r = sh(["bash", str(RUNNER / "pyite-ktag.sh"), str(other), "docker", "frr"],
                           env=dict(env["e"], PYITE_KTAG_STATE=str(tmp_path / "by-hand"), PYITE_KTAG_FREE_PCT="10"),
                           capture_output=True, text=True)
        assert r.returncode == 0, r.stdout + r.stderr
    assert (env["imgs"] / f"pyite_frr_{held}").exists(), "the job's tag stays: its list is the machine's"


def test_a_tag_gone_before_deploy_is_made_again(env, tmp_path):
    """#1678: a mapped tag removed while the job waited is made again before any lab deploys."""
    mark = tmp_path / "removed-once"
    wrap = tmp_path / "ktag-wrap.sh"
    wrap.write_text(f'''out=$(bash "{RUNNER / "pyite-ktag.sh"}" "$@") || exit 1
echo "$out"
if [ ! -e "{mark}" ]; then
  touch "{mark}"
  t=$(echo "$out" | awk '$1 == "frr" {{print $2}}')
  rm -f "{env["imgs"]}/pyite_frr_$t"
fi
''')
    wrap.chmod(0o755)
    r = run(env, str(bundle(env, "g.bundle", "main")), "main", "x", PYITE_TEST_KTAG=str(wrap))
    assert r.returncode == 0, r.stdout + r.stderr
    assert "gone before deploy, making again: pyite/frr:" in r.stdout
    assert (env["imgs"] / f"pyite_frr_{tag_of(r, 'frr')}").exists()


# #2985: the Windows half run for real (PowerShell) against a stand-in multipass. It names a VM that doesn't exist
# (pyite-stubtest) and refuses to run unless `multipass` resolves to the stand-in, so it can never touch a real VM.
# CI has no PowerShell, so these skip there; they run on the Windows laptop and wherever pwsh is installed.
PROBE_HARNESS = r'''param([string]$Script, [string]$Case)
$ErrorActionPreference = "Stop"
$d = Join-Path ([IO.Path]::GetTempPath()) ("pyite-probe-" + [guid]::NewGuid().ToString("N"))
$bin = Join-Path $d "bin"; $app = Join-Path $d "app"
New-Item -ItemType Directory -Force -Path $bin, (Join-Path $app "PYITE\runner") | Out-Null
Set-Content -LiteralPath (Join-Path $bin "multipass.ps1") -Value @'
$d = $env:STUB_DIR
Add-Content -LiteralPath (Join-Path $d "calls.log") -Value ($args -join " ")
$sf = Join-Path $d "state"; $state = "$(Get-Content -LiteralPath $sf)".Trim()
switch ("$($args[0])") {
  "list"    { $flip = Join-Path $d "flip"   # the idle stop begins right after this read
              if (Test-Path -LiteralPath $flip) { Remove-Item -LiteralPath $flip; Set-Content -LiteralPath $sf -Value "Stopped" }
              "Name,State,IPv4,Image"; "$env:PYITE_VM,$state,10.0.0.2,Ubuntu 24.04 LTS" }
  "start"   { Set-Content -LiteralPath $sf -Value "Running" }
  "stop"    { Set-Content -LiteralPath $sf -Value "Stopped" }
  "exec"    { if ($state -eq "Running") { '{"slots":8,"node":"win","fresh":true}' } }
  "version" { "multipassd 1.17.2" }
}
'@
$env:STUB_DIR = $d; $env:LOCALAPPDATA = $app; $env:PYITE_VM = "pyite-stubtest"
$env:PATH = $bin + [IO.Path]::PathSeparator + $env:PATH
if ((Get-Command multipass).Source -ne (Join-Path $bin "multipass.ps1")) { Write-Output "ABORT: multipass isn't the stand-in"; exit 3 }
$probe = Join-Path $app "PYITE\runner\probe.json"
switch ($Case) {
  "race" { Set-Content -LiteralPath (Join-Path $d "state") -Value "Running"; Set-Content -LiteralPath (Join-Path $d "flip") -Value 1
           Set-Content -LiteralPath $probe -Value '{"slots":8,"node":"win"}' }
  "cold" { Set-Content -LiteralPath (Join-Path $d "state") -Value "Stopped" }
}
$ErrorActionPreference = "Continue"   # 5.1 makes the child's stderr notes errors under Stop
$out = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $Script --probe 2>&1 | Out-String
Write-Output "EXIT $LASTEXITCODE"
Write-Output "OUT $($out.Trim())"
Get-Content -LiteralPath (Join-Path $d "calls.log") | ForEach-Object { Write-Output "CALL $_" }
Write-Output "STATE $("$(Get-Content -LiteralPath (Join-Path $d 'state'))".Trim())"
Remove-Item -Recurse -Force -LiteralPath $d
'''

PWSH = shutil.which("pwsh") or shutil.which("powershell")


def probe_case(tmp_path, case):
    h = tmp_path / "probe-harness.ps1"
    h.write_text(PROBE_HARNESS)
    r = sh([PWSH, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(h), str(RUNNER / "pyite-test.ps1"), case],
           capture_output=True, text=True, timeout=120)
    assert "ABORT" not in r.stdout, r.stdout
    calls = [l[5:] for l in r.stdout.splitlines() if l.startswith("CALL ")]
    state = next(l[6:] for l in r.stdout.splitlines() if l.startswith("STATE "))
    return r, calls, state


@pytest.mark.skipif(not PWSH, reason="needs PowerShell")
def test_probe_does_not_undo_an_idle_stop(tmp_path):
    """#2985: the probe read Running, the idle stop began, and the probe's StartVm started the VM again."""
    r, calls, state = probe_case(tmp_path, "race")
    assert not any(c.startswith("start") for c in calls), calls
    assert state == "Stopped", "the idle stop stands"
    assert '"slots":8' in r.stdout and "EXIT 0" in r.stdout, "the probe still answers, from its saved probe.json"


@pytest.mark.skipif(not PWSH, reason="needs PowerShell")
def test_a_first_probe_starts_a_stopped_vm_and_stops_it_again(tmp_path):
    r, calls, state = probe_case(tmp_path, "cold")
    assert [c.split()[0] for c in calls if c.split()[0] in ("start", "stop")] == ["start", "stop"], calls
    assert state == "Stopped" and '"fresh":true' in r.stdout and "EXIT 0" in r.stdout, r.stdout


def test_the_probe_starts_only_a_vm_it_found_stopped():
    ps1 = (RUNNER / "pyite-test.ps1").read_text()
    probe = ps1[ps1.index('if ($first -eq "--probe")'):ps1.index('if ($first -eq "--logs")')]
    assert 'if ($state -eq "Running") { SaveProbe }' in probe, "#2985: a Running VM may be mid idle stop: don't start it"
    assert probe.index("StartVm; SaveProbe") > probe.index("elseif (-not (Test-Path -LiteralPath $probeFile))"), \
        "StartVm only on the branch where the first read found the VM stopped"

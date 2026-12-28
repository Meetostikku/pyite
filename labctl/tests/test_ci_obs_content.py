"""The CI observability content metrics (infra/ci-obs/exporter/content_metrics.py, plan §8): areas, weeks, and the
rule that no series carries a name (branch, lab, host, session) the public summary must not show."""
import importlib.util
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("ci_obs_content", ROOT / "infra" / "ci-obs" / "exporter" / "content_metrics.py")
cm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cm)

NOW = 1798300000                   # Dec 26, 2026 (a Saturday): ISO week 2026-W52
DAY = 86400
ALLOWED_LABELS = {"area", "kind", "week", "verdict", "state", "check", "result", "quantile"}


def git(repo, *a, t=None):
    env = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid", "GIT_COMMITTER_NAME": "t",
           "GIT_COMMITTER_EMAIL": "t@example.invalid", "PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"}
    if t: env.update(GIT_AUTHOR_DATE=f"@{t} +0000", GIT_COMMITTER_DATE=f"@{t} +0000")
    subprocess.run(["git", "-C", str(repo), *a], check=True, capture_output=True, env=env)


def write(repo, path, text):
    p = repo / path; p.parent.mkdir(parents=True, exist_ok=True); p.write_text(text)


def make(tmp_path):
    repo, ci = tmp_path / "repo", tmp_path / "ci"
    repo.mkdir(); (ci / "history").mkdir(parents=True)
    git(repo, "init", "-q", "-b", "main")
    write(repo, "labs/areas.yaml", "areas:\n  - id: networking\n    title: Networking\n    modules: [basics]\n"
                                   "  - id: identity\n    title: Identity   # a comment\n    modules: [id-ldap]\n")
    write(repo, "labs/basics/module.yaml", "title: Basics\nlabs: [dhcp]\n")
    write(repo, "labs/basics/dhcp/lab.yaml", "title: DHCP\n")
    write(repo, "labs/basics/dhcp/basics-dhcp.clab.yml", "name: x\n")
    write(repo, "labs/basics-frr/module.yaml", "title: Basics (FRR)\ntrack: basics\nid_suffix: frr\n")
    write(repo, "labs/basics-frr/dhcp/lab.yaml", "title: DHCP (FRR)\n")
    write(repo, "videos.yaml", "lessons:\n  basics-reading:\n    - part: 1\n      video: {key: basics/reading/x.mp4, bytes: 1}\n")
    git(repo, "add", "-A"); git(repo, "commit", "-qm", "first", t=NOW - 30 * DAY)
    write(repo, "labs/id-ldap/module.yaml", "title: LDAP\ntrack: id-ldap\n")
    write(repo, "labs/id-ldap/old-name/lab.yaml", "type: reading\ntitle: Directories\n")
    write(repo, "labs/id-ldap/bind/lab.yaml", "title: Bind\n")
    git(repo, "add", "-A"); git(repo, "commit", "-qm", "identity", t=NOW - 2 * DAY)
    git(repo, "mv", "labs/id-ldap/old-name", "labs/id-ldap/reading-directories")
    git(repo, "commit", "-qm", "rename", t=NOW - DAY)
    git(repo, "update-ref", "refs/remotes/local/main", "HEAD")
    def jl(name, recs): (ci / "history" / name).write_text("".join(json.dumps(r) + "\n" for r in recs))
    jl("labs.jsonl", [
        {"at": NOW - DAY, "branch": "build-id-ldap", "lab": "id-ldap-bind", "node": "mac", "verdict": "OK", "run_secs": 100},
        {"at": NOW - DAY, "branch": "build-id-ldap", "lab": "id-ldap-bind", "node": "win", "verdict": "BAD", "run_secs": 90},
        {"at": NOW - DAY, "branch": "fix-x", "lab": "basics-dhcp-frr", "node": "yoga", "verdict": "OK", "run_secs": 50},
        {"at": NOW - DAY, "kind": "cleanup", "branch": "x", "node": "mac"}])
    jl("verify.jsonl", [
        {"at": NOW - DAY, "branch": "a", "head": "1", "check": "precheck", "result": "fail", "secs": 60},
        {"at": NOW - DAY, "branch": "a", "head": "1", "check": "prehandover", "result": "fail", "secs": 70},
        {"at": NOW - DAY + 9, "branch": "a", "head": "2", "check": "prehandover", "result": "pass", "secs": 80}])
    jl("captures.jsonl", [{"at": NOW - DAY, "branch": "b", "lab": "basics-dhcp", "node": "mac", "verdict": "OK"}])
    (ci / "areas-map.json").write_text(json.dumps({"_note": "x", "build-id": "Identity", "fix-": "Platform"}))
    (ci / "pipeline.json").write_text(json.dumps({"branches": {
        "build-id-ldap": {"state": "landed", "labs": [], "added": NOW - DAY - 3600, "landed": {"at": NOW - DAY}},
        "fix-x": {"state": "landed", "labs": ["basics-dhcp"], "added": NOW - DAY - 600, "landed": {"at": NOW - DAY}},
        "docs-y": {"state": "ready", "labs": [], "added": NOW - 100}}}))
    return {"CI_DIR": str(ci), "REPO_DIR": str(repo)}


def series(o, name):
    return {tuple(sorted(dict(k).items())): v for k, v in o.series.get(name, {}).items()}


def test_lessons_per_area_and_kind(tmp_path):
    o = cm.collect(make(tmp_path), now=NOW)
    items = series(o, "pyite_content_items")
    assert items[(("area", "networking"), ("kind", "lab"))] == 1
    assert items[(("area", "networking"), ("kind", "variant"))] == 1      # the FRR version, apart from labs
    assert items[(("area", "identity"), ("kind", "reading"))] == 1
    assert items[(("area", "networking"), ("kind", "video"))] == 1


def test_a_renamed_lesson_keeps_the_week_it_first_landed(tmp_path):
    added = series(cm.collect(make(tmp_path), now=NOW), "pyite_content_items_added")
    assert added[(("area", "identity"), ("kind", "reading"), ("week", "2026-W52"))] == 1
    assert added[(("area", "networking"), ("kind", "lab"), ("week", cm.week_of(NOW - 30 * DAY)))] == 1


def test_runs_map_lab_ids_to_areas_including_frr_versions(tmp_path):
    o = cm.collect(make(tmp_path), now=NOW)
    runs = series(o, "pyite_test_runs")
    assert runs[(("area", "identity"), ("verdict", "pass"), ("week", "2026-W52"))] == 1
    assert runs[(("area", "identity"), ("verdict", "fail"), ("week", "2026-W52"))] == 1
    assert runs[(("area", "networking"), ("verdict", "pass"), ("week", "2026-W52"))] == 1
    assert o.series["pyite_content_unmapped_test_runs"][()] == 0


def test_branches_get_their_labs_area_then_the_prefix_map(tmp_path):
    o = cm.collect(make(tmp_path), now=NOW)
    landed = series(o, "pyite_content_branches_landed")
    assert landed[(("area", "identity"), ("week", "2026-W52"))] == 1       # prefix build-id -> Identity
    assert landed[(("area", "networking"), ("week", "2026-W52"))] == 1     # its lab basics-dhcp
    states = series(o, "pyite_content_branches")
    assert states[(("area", "platform"), ("state", "ready"))] == 1          # no labs, no prefix
    assert series(o, "pyite_content_time_to_land_seconds")[(("area", "identity"), ("quantile", "0.5"))] == 3600


def test_first_try_counts_a_branch_once_by_its_first_run(tmp_path):
    o = cm.collect(make(tmp_path), now=NOW)
    assert series(o, "pyite_verify_first_try") == {(("result", "fail"), ("week", "2026-W52")): 1}
    assert series(o, "pyite_verify_runs")[(("check", "prehandover"), ("result", "pass"), ("week", "2026-W52"))] == 1


def test_no_series_names_a_branch_lab_host_or_session(tmp_path):
    text = cm.collect(make(tmp_path), now=NOW).text()
    labels = set(re.findall(r'[{,](\w+)="', text))
    assert labels <= ALLOWED_LABELS, labels - ALLOWED_LABELS
    for name in ("build-id-ldap", "fix-x", "basics-dhcp", "id-ldap-bind", "mac", "yoga", "win"):
        assert f'"{name}"' not in text

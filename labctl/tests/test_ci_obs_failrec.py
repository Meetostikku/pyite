"""The ci-failrec/1 writers (#2989): infra/ci-obs/failrec/failrec.py and its JavaScript twin failrec.mjs."""
import importlib.util
import json
import os
import shutil
import signal
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest

DIR = Path(__file__).resolve().parents[2] / "infra/ci-obs/failrec"
spec = importlib.util.spec_from_file_location("failrec", DIR / "failrec.py")
failrec = importlib.util.module_from_spec(spec); spec.loader.exec_module(failrec)

VECTORS = [
    ("test-labs", "R1 sees R2 as FULL", "neighbor 10.0.0.2 state INIT after 40s",
     "test-labs: R1 sees R2 as FULL: neighbor A state INIT after Ns"),
    ("ui", "ospf: Run checks passes", "timeout 120000ms waiting for #state at 2027-01-01T03:58:12Z in /tmp/pw-abc123/x",
     "ui: ospf: Run checks passes: timeout Nms waiting for #state at T in P"),
    ("pytest", "test_x", "assert 0xdeadbeef01 == 3", "pytest: test_x: assert 0xH == N"),
]
PASS_KEYS = {"schema", "project", "runner", "run_id", "ts", "try", "branch", "head", "node", "case_kind", "case", "step",
             "phase", "outcome", "raw", "check", "duration_s", "signature"}
FAIL_KEYS = PASS_KEYS | {"message", "stdout", "stderr", "context", "artifacts"}


@pytest.fixture(autouse=True)
def env(monkeypatch, tmp_path):
    for k in ("CI_PROJECT", "CI_BRANCH", "CI_HEAD", "CI_NODE", "CI_TRY", "CI_IMAGES", "XDG_STATE_HOME"):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv("CI_FAILREC_DIR", str(tmp_path))
    monkeypatch.setenv("CI_BRANCH", "some-branch"); monkeypatch.setenv("CI_HEAD", "abc1234")
    monkeypatch.setenv("CI_NODE", "n1"); monkeypatch.setenv("CI_TRY", "2")
    monkeypatch.setenv("CI_IMAGES", '{"frr:10.4": "sha256:00"}')


@pytest.mark.parametrize("runner,name,message,text", VECTORS)
def test_the_signature_vectors(runner, name, message, text):
    sig = failrec.signature(runner, name, message)
    assert sig["text"] == text
    import hashlib
    assert sig["id"] == hashlib.sha1(text.encode()).hexdigest()[:12]


def test_a_pass_signature_is_runner_and_name_only():
    assert failrec.signature("ui", "x passes", "ignored", "pass")["text"] == "ui: x passes"


def test_norm_collapses_whitespace_and_cuts_at_200():
    assert failrec.norm("  a \n\t b  ") == "a b"
    assert len(failrec.norm("word " * 100)) == 200


def test_secrets_are_masked_key_word_kept():
    pk = "OPENSSH " + "PRIVATE KEY-----"      # split so the public-tree credential scan does not see a key block
    key = f"-----BEGIN {pk}\nAAAA\nBBBB\n-----END {pk}"
    s = f"shared_key = s3cr3t\nPassword: hunter2\nTOKEN abc.def\napi-key=k1\n{'ab' * 32}\n{key}\nkeep 10.0.0.1"
    m = failrec.mask(s)
    assert m == "shared_key = ***\nPassword: ***\nTOKEN ***\napi-key=***\n***\n***\nkeep 10.0.0.1"


def test_every_text_field_of_a_failure_is_masked(tmp_path):
    run = failrec.Run("test-labs")
    r = run.record("fail", name="n", command="curl -H token:T0K", expected="password=a", actual="password=b",
                   stdout="secret: x", stderr="passwd y")
    assert (r["check"]["command"], r["check"]["expected"], r["check"]["actual"]) == ("curl -H token:***", "password=***", "password=***")
    assert (r["message"], r["stdout"], r["stderr"]) == ("password=***", "secret: ***", "passwd ***")


def test_output_keeps_the_last_200_lines_with_a_marker():
    s = "".join(f"line {i}\n" for i in range(500))
    t = failrec.tail(s)
    assert t.startswith("[... 300 lines cut ...]\nline 300\n") and t.endswith("line 499\n")
    assert failrec.tail("short\n") == "short\n"


def test_output_is_at_most_64_kib():
    t = failrec.tail("y" * 1000 + "\n" + "\n".join("x" * 1000 for _ in range(100)))
    assert len(t.encode()) <= 64 * 1024 and t.startswith("[... 36 lines cut ...]\n")
    huge = failrec.tail("é" * 100000)
    assert len(huge.encode()) <= 64 * 1024 and huge.startswith("[... 0 lines cut ...]\n")


def test_diff_is_unified_with_three_lines_of_context():
    exp = "\n".join(f"l{i}" for i in range(10)); act = exp.replace("l5", "L5")
    d = failrec.diff(exp, act)
    assert d.splitlines() == ["--- expected", "+++ actual", "@@ -3,7 +3,7 @@", " l2", " l3", " l4", "-l5", "+L5", " l6", " l7", " l8"]
    assert failrec.diff("FULL", "INIT") == "--- expected\n+++ actual\n@@ -1 +1 @@\n-FULL\n+INIT"
    assert failrec.diff("same", "same") is None and failrec.diff(3, "3") is None


def test_a_failure_record_has_every_field(tmp_path):
    with failrec.Run("test-labs", case_kind="lab", run_id="r1") as run:
        r = run.record("fail", case="ospf-basics", step="Part 2 / check 3", name="R1 sees R2 as FULL",
                       command="vtysh -c 'show ip ospf neighbor'", expected="FULL", actual="INIT\nmore",
                       duration_s=4.2, artifacts=[{"kind": "pcap", "path": "/x/r1.pcap"}])
    line = json.loads((tmp_path / "test-labs-r1.jsonl").read_text())
    assert line == r and set(r) == FAIL_KEYS
    assert (r["schema"], r["project"], r["branch"], r["head"], r["node"], r["try"]) == ("ci-failrec/1", "pyite", "some-branch", "abc1234", "n1", 2)
    assert r["message"] == "INIT" and r["check"]["diff"].startswith("--- expected")
    assert r["context"]["images"] == {"frr:10.4": "sha256:00"} and set(r["context"]) == {"load1", "uptime_s", "images"}
    assert r["ts"].endswith("Z") and r["signature"] == failrec.signature("test-labs", "R1 sees R2 as FULL", "INIT")


def test_a_pass_record_is_short(tmp_path):
    run = failrec.Run("ui", run_id="r2")
    r = run.record("pass", case="c", step="s", name="n", duration_s=0.8, stdout="not kept")
    assert set(r) == PASS_KEYS and r["check"] == {"name": "n"} and r["signature"]["text"] == "ui: n"
    assert (r["phase"], r["raw"]) == (None, None)


def test_phase_and_raw_sit_next_to_outcome_and_stay_out_of_the_signature(tmp_path):
    with failrec.Run("test-labs", run_id="r5") as run:
        p = run.record("pass", case="c", step="s", name="n", phase="before", raw="fail")
        f = run.record("fail", case="c", step="s", name="n", actual="x", phase="after", raw="fail")
    assert list(p)[11:15] == ["step", "phase", "outcome", "raw"] and (p["phase"], p["raw"]) == ("before", "fail")
    assert p["signature"] == failrec.signature("test-labs", "n", None, "pass")
    assert f["signature"] == failrec.signature("test-labs", "n", "x") and f["phase"] == "after"
    props = [{q.get("name"): q.get("value") for q in c.iter("property")}
             for c in ET.parse(tmp_path / "test-labs-r5.xml").getroot().findall("testcase")]
    assert (props[0]["phase"], props[0]["raw"], props[1]["phase"]) == ("before", "fail", "after")


def test_images_may_come_from_a_file(tmp_path, monkeypatch):
    (tmp_path / "img.json").write_text('{"a": "b"}'); monkeypatch.setenv("CI_IMAGES", str(tmp_path / "img.json"))
    assert failrec.Run("x").images == {"a": "b"}


def test_the_junit_twin_parses(tmp_path):
    with failrec.Run("test-labs", run_id="r3") as run:
        run.record("pass", case="c1", step="s1", name="ok", duration_s=1)
        run.record("fail", case="c1", step="s2", name="bad", expected="a", actual="b", stdout="out\x1b[0m <&>",
                   artifacts=[{"kind": "pcap", "path": "/x.pcap"}])
        run.record("error", case="c2", name="broke", message="runner died", duration_s=0.5)
        run.record("skip", case="c2", name="later")
    s = ET.parse(tmp_path / "test-labs-r3.xml").getroot()
    assert s.tag == "testsuite" and (s.get("name"), s.get("tests"), s.get("failures"), s.get("errors"), s.get("skipped")) == \
        ("test-labs", "4", "1", "1", "1")
    assert s.get("time") == "1.500"
    cases = s.findall("testcase")
    assert [c.get("name") for c in cases] == ["s1: ok", "s2: bad", "broke", "later"]
    f = cases[1].find("failure")
    assert f.get("message") == "b" and "-a\n+b" in f.text and cases[1].find("system-out").text == "out[0m <&>"
    props = {p.get("name"): p.get("value") for p in cases[1].iter("property")}
    assert props == {"signature_id": failrec.signature("test-labs", "bad", "b")["id"], "artifact.pcap": "/x.pcap"}
    assert cases[2].find("error") is not None and cases[3].find("skipped") is not None


def test_record_survives_an_unwritable_folder(tmp_path, capsys):
    blocker = tmp_path / "file"; blocker.write_text("")
    run = failrec.Run("x", dir=blocker / "sub")
    assert run.record("fail", name="n", actual="a")["outcome"] == "fail"
    run.record("pass", name="n", duration_s="not a number")      # a bad argument is not raised either
    run.close()
    err = capsys.readouterr().err
    assert err.count("failrec:") == 3 and "bad record" in err


def test_prune_removes_old_record_files_only(tmp_path):
    old, new, other = tmp_path / "a-1.jsonl", tmp_path / "a-2.xml", tmp_path / "keep.txt"
    for p in (old, new, other): p.write_text("")
    t = time.time() - 31 * 86400
    os.utime(old, (t, t)); os.utime(other, (t, t))
    assert failrec.prune(30) == [str(old)]
    assert not old.exists() and new.exists() and other.exists()


JS = r"""
import {Run, signature, prune} from %s;
const v = JSON.parse(process.argv[2]);
const sigs = v.map(([r, n, m]) => signature(r, n, m));
const run = new Run("test-labs", {caseKind: "lab", runId: "js"});
const recs = [
  run.record("fail", {case: "c", step: "s", name: "R1 sees R2 as FULL", command: "token=x", expected: "l1\nFULL\nl3",
    actual: "l1\nINIT\nl3", stdout: "%s", stderr: "secret: y", durationS: 4.2, artifacts: [{kind: "pcap", path: "/p"}]}),
  run.record("pass", {case: "c", step: "s2", name: "ok", durationS: 0.8, phase: "before", raw: "fail"}),
  run.record("error", {case: "c", name: "broke", message: "died <&> \"q\"\nx"}),
  run.record("skip", {case: "c", name: "later"}),
];
run.close();
console.log(JSON.stringify({sigs, recs, pruned: prune(30)}));
"""


@pytest.mark.skipif(not shutil.which("node"), reason="node is not installed")
def test_the_javascript_writer_agrees(tmp_path):
    many = "\\n".join(f"o{i}" for i in range(300))
    script = tmp_path / "t.mjs"; script.write_text(JS % (json.dumps((DIR / "failrec.mjs").as_uri()), many))
    p = subprocess.run(["node", str(script), json.dumps([v[:3] for v in VECTORS])], capture_output=True, text=True,
                       timeout=60, env=os.environ.copy())
    assert p.returncode == 0, p.stderr
    out = json.loads(p.stdout)
    assert [s["text"] for s in out["sigs"]] == [v[3] for v in VECTORS]
    assert out["sigs"] == [failrec.signature(*v[:3]) for v in VECTORS]
    run = failrec.Run("test-labs", case_kind="lab", run_id="py")
    py = [run.record("fail", case="c", step="s", name="R1 sees R2 as FULL", command="token=x", expected="l1\nFULL\nl3",
                     actual="l1\nINIT\nl3", stdout="\n".join(f"o{i}" for i in range(300)), stderr="secret: y",
                     duration_s=4.2, artifacts=[{"kind": "pcap", "path": "/p"}]),
          run.record("pass", case="c", step="s2", name="ok", duration_s=0.8, phase="before", raw="fail"),
          run.record("error", case="c", name="broke", message="died <&> \"q\"\nx"),
          run.record("skip", case="c", name="later")]
    run.close()
    drop = lambda r: {k: v for k, v in r.items() if k not in ("ts", "run_id", "context")}
    for j, q in zip(out["recs"], py):
        assert list(j) == list(q)
        assert drop(j) == drop(q)
        if "context" in q: assert set(j["context"]) == set(q["context"]) and j["context"]["images"] == q["context"]["images"]
    assert [json.loads(l) for l in (tmp_path / "test-labs-js.jsonl").read_text().splitlines()] == out["recs"]
    js, pyx = ET.parse(tmp_path / "test-labs-js.xml").getroot(), ET.parse(tmp_path / "test-labs-py.xml").getroot()
    shape = lambda e: [(el.tag, dict(el.attrib), (el.text or "").strip()) for el in e.iter()]
    assert shape(js) == shape(pyx)


PY_CHILD = r"""
import sys, time
sys.path.insert(0, %r); import failrec
run = failrec.Run("t", run_id="sig", dir=sys.argv[1])
run.record("pass", name="before")
try:
    print("ready", flush=True); time.sleep(30)
finally:
    run.record("fail", name="teardown", actual="gone")      # the teardown a cancel sets off
"""
JS_CHILD = r"""
import {Run} from %s;
const run = new Run("t", {runId: "sig", dir: process.argv[2]});
run.record("pass", {name: "before"});
if (process.argv[3] === "chained")
  process.on("SIGTERM", () => setTimeout(() => { run.record("fail", {name: "teardown", actual: "gone"}); process.exit(0); }, 50));
else process.on("exit", () => run.record("fail", {name: "teardown", actual: "gone"}));
console.log("ready"); setTimeout(() => {}, 30000);
"""


def cancelled(cmd, tmp_path):
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert p.stdout.readline().strip() == "ready"
    p.send_signal(signal.SIGTERM)
    code = p.wait(30)
    recs = [json.loads(line) for line in (tmp_path / "t-sig.jsonl").read_text().splitlines()]
    assert [(r["outcome"], r["check"]["name"]) for r in recs] == [("pass", "before"), ("skip", "run cancelled"), ("skip", "teardown")]
    marker, late = recs[1], recs[2]
    assert (marker["step"], marker["message"], marker["raw"]) == ("run", "cancelled (signal 15)", None)
    assert (late["raw"], late["message"]) == ("fail", "cancelled")
    assert late["signature"] == failrec.signature("t", "teardown", "gone", "fail")
    return code


def test_a_sigterm_marks_the_run_cancelled_and_exits_143(tmp_path):
    script = tmp_path / "child.py"; script.write_text(PY_CHILD % str(DIR))
    assert cancelled([sys.executable, str(script), str(tmp_path)], tmp_path) == 143
    s = ET.parse(tmp_path / "t-sig.xml").getroot()
    assert (s.get("tests"), s.get("skipped")) == ("2", "1")


def test_a_signal_chains_to_the_previous_handler(tmp_path):
    got = []
    old = signal.signal(signal.SIGTERM, lambda n, f: got.append(n))
    try:
        run = failrec.Run("t", run_id="chain")
        os.kill(os.getpid(), signal.SIGTERM); time.sleep(0.1)
        r = run.record("error", name="late", message="boom")
        run.close()
        assert got == [signal.SIGTERM] and (r["outcome"], r["raw"], r["message"]) == ("skip", "error", "cancelled")
        assert r["signature"] == failrec.signature("t", "late", "boom", "error")
        assert signal.getsignal(signal.SIGTERM) is not run.on_signal      # handed back at close
    finally:
        signal.signal(signal.SIGTERM, old)


def test_on_signal_false_installs_nothing():
    before = signal.getsignal(signal.SIGTERM)
    failrec.Run("t", on_signal=False)
    assert signal.getsignal(signal.SIGTERM) is before


@pytest.mark.skipif(not shutil.which("node"), reason="node is not installed")
def test_the_javascript_writer_handles_sigterm_the_same(tmp_path):
    script = tmp_path / "child.mjs"; script.write_text(JS_CHILD % json.dumps((DIR / "failrec.mjs").as_uri()))
    assert cancelled(["node", str(script), str(tmp_path)], tmp_path) == 143
    assert ET.parse(tmp_path / "t-sig.xml").getroot().get("skipped") == "1"


@pytest.mark.skipif(not shutil.which("node"), reason="node is not installed")
def test_the_javascript_writer_leaves_the_exit_to_another_listener(tmp_path):
    script = tmp_path / "child.mjs"; script.write_text(JS_CHILD % json.dumps((DIR / "failrec.mjs").as_uri()))
    assert cancelled(["node", str(script), str(tmp_path), "chained"], tmp_path) == 0

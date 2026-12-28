"""#1948: a node setup script that fails during containerlab's deploy (which still exits 0) is recorded,
reported by labctl start/status, shown in the UI's lab payload and fails the strict lab test before its checks."""
import json
import subprocess
from types import SimpleNamespace

import pytest

from pyite import cli, core

CLAB_OUT = """22:59:10 INFO Containerlab started version=0.83.0
22:59:12 \x1b[31mERRO\x1b[0m Failed to execute command command="bash /pyite-init.sh" node=git rc=1
  stdout=
  │ gitea: waiting for the API
  │ gave up after 120 s
  stderr=
  │ curl: (7) Failed to connect
22:59:12 INFO Executed command node=ws1 command="bash /pyite-init.sh"
  stdout=
  │ fine
22:59:12 ERRO Failed to execute command command="sh -c 'echo \\"x\\"; exit 2'" node=r1 rc=2
  stdout=
  │
22:59:13 INFO Adding host entries path=/etc/hosts
"""


def test_parse_finds_each_failed_node_with_its_exit_and_lines():
    f = core.parse_setup_failures(CLAB_OUT)
    assert set(f) == {"git", "r1"}   # ws1 succeeded: nothing of it is kept
    assert f["git"] == {"command": "bash /pyite-init.sh", "rc": 1,
                        "tail": ["gitea: waiting for the API", "gave up after 120 s", "curl: (7) Failed to connect"]}
    assert f["r1"]["rc"] == 2 and f["r1"]["command"] == "sh -c 'echo \"x\"; exit 2'"


def test_parse_a_clean_deploy_finds_nothing():
    assert core.parse_setup_failures(CLAB_OUT.replace("Failed to execute", "Executed")) == {}
    assert core.parse_setup_failures("") == {}


def test_parse_keeps_only_the_tail():
    out = 'x ERRO Failed to execute command command="bash /pyite-init.sh" node=n rc=1\n  stdout=\n' + \
        "".join(f"  │ line {i}\n" for i in range(40))
    assert core.parse_setup_failures(out)["n"]["tail"] == [f"line {i}" for i in range(25, 40)]


GONE = "  stderr=\n  \u2502 RTNETLINK answers: No such process\n"


@pytest.mark.parametrize("cmd", ["ip route del default dev eth0", "ip -6 route del default dev eth0",
                                 "ip route del default", "sh -c 'ip route del default dev eth0'"])
def test_deleting_a_default_route_that_is_already_gone_is_not_a_failure(cmd):
    # #2729: labctl's MGMT_CUT removed eth0's defaults first, so a lab's own delete finds nothing (exit 2)
    out = f'x ERRO Failed to execute command command="{cmd}" node=r1 rc=2\n' + GONE
    assert core.parse_setup_failures(out) == {}


def test_only_that_answer_and_that_command_are_let_through():
    other = 'x ERRO Failed to execute command command="ip route del default dev eth0" node=r1 rc=2\n' \
        "  stderr=\n  \u2502 Cannot find device \"eth0\"\n"
    assert set(core.parse_setup_failures(other)) == {"r1"}   # a different error stays fatal
    script = 'x ERRO Failed to execute command command="sh /pyite-init.sh" node=r1 rc=2\n' + GONE
    assert set(core.parse_setup_failures(script)) == {"r1"}  # a script with the line in it stays fatal
    chained = 'x ERRO Failed to execute command command="sh -c \'ip route del default; ip link set eth1 up\'" ' \
        'node=r1 rc=2\n' + GONE
    assert set(core.parse_setup_failures(chained)) == {"r1"}  # more than the delete: stays fatal
    silent = 'x ERRO Failed to execute command command="ip route del default dev eth0" node=r1 rc=2\n'
    assert set(core.parse_setup_failures(silent)) == {"r1"}  # no answer at all: not known to be gone


def test_a_gone_route_beside_a_real_failure_keeps_the_real_one():
    out = 'x ERRO Failed to execute command command="ip route del default dev eth0" node=r1 rc=2\n' + GONE + \
        'x ERRO Failed to execute command command="bash /pyite-init.sh" node=r1 rc=1\n  stdout=\n  \u2502 boom\n'
    assert core.parse_setup_failures(out) == {"r1": {"command": "bash /pyite-init.sh", "rc": 1, "tail": ["boom"]}}


@pytest.fixture
def lab(tmp_path):
    l = SimpleNamespace(id="x-lab", run_dir=tmp_path)
    (tmp_path / "started").write_text("1000")
    return l


def test_record_and_read_back(lab):
    assert core.record_setup(lab, CLAB_OUT).keys() == {"git", "r1"}
    assert core.setup_failed(lab)["git"]["rc"] == 1
    assert json.loads((lab.run_dir / core.SETUP_FILE).read_text())["started"] == "1000"


def test_a_clean_deploy_leaves_no_record(lab):
    core.record_setup(lab, CLAB_OUT)
    core.record_setup(lab, "INFO Executed command node=git\n")
    assert not (lab.run_dir / core.SETUP_FILE).exists() and core.setup_failed(lab) == {}


def test_a_record_from_an_earlier_deploy_is_ignored(lab):
    core.record_setup(lab, CLAB_OUT)
    (lab.run_dir / "started").write_text("2000")   # redeployed since, e.g. from VS Code (labctl saw no output)
    assert core.setup_failed(lab) == {}


def test_setup_text():
    f = core.parse_setup_failures(CLAB_OUT)
    assert core.setup_text(f, tail=False) == "setup failed on git (exit 1), r1 (exit 2)"
    full = core.setup_text(f)
    assert "  git: bash /pyite-init.sh\n    | gitea: waiting for the API" in full and "(no output)" not in full.split("r1")[0]


def _fake_deploy(monkeypatch, lab_obj, out):
    monkeypatch.setattr(core, "_clab_deploy", lambda lab: subprocess.CompletedProcess([], 0, out, ""))
    monkeypatch.setattr(core, "post_deploy", lambda lab, force=False: (lab.run_dir / "started").write_text("1000"))
    for f in ("kernel_preflight", "image_preflight", "render"):
        monkeypatch.setattr(core, f, lambda lab: None)
    monkeypatch.setattr(core, "sets_missing", lambda lab: [])


def test_deploy_records_a_failure_and_a_good_redeploy_clears_it(monkeypatch, tmp_path):
    lab_obj = SimpleNamespace(id="x-lab", run_dir=tmp_path, reading=False)
    _fake_deploy(monkeypatch, lab_obj, CLAB_OUT)
    core.deploy(lab_obj)
    assert set(core.setup_failed(lab_obj)) == {"git", "r1"}
    _fake_deploy(monkeypatch, lab_obj, "INFO Executed command node=git\n")
    out = core.deploy(lab_obj)
    assert core.setup_failed(lab_obj) == {} and out == "INFO Executed command node=git\n"   # output unchanged


def test_start_exits_3_and_says_which_node(monkeypatch, capsys, lab):
    core.record_setup(lab, CLAB_OUT)
    monkeypatch.setattr(cli, "_start", lambda a: (lab, None))
    assert cli.cmd_start(SimpleNamespace(json=False)) == cli.SETUP_FAILED_EXIT == 3
    err = capsys.readouterr().err
    assert "setup failed on git (exit 1), r1 (exit 2)" in err and "| gave up after 120 s" in err
    assert "labctl reset x-lab" in err


def test_start_json_carries_the_failure(monkeypatch, capsys, lab):
    core.record_setup(lab, CLAB_OUT)
    lab.clab_name, lab.containers = "x", lambda: []
    monkeypatch.setattr(cli, "_start", lambda a: (lab, None))
    assert cli.cmd_start(SimpleNamespace(json=True, lab="x-lab")) == 3
    j = json.loads(capsys.readouterr().out.strip().splitlines()[-1])
    assert j["ready"] and j["setup_failed"]["git"]["rc"] == 1


def test_a_good_start_is_unchanged(monkeypatch, capsys, lab):
    monkeypatch.setattr(cli, "_start", lambda a: (lab, None))
    assert cli.cmd_start(SimpleNamespace(json=False)) == 0
    assert capsys.readouterr().err == ""


def test_reset_and_next_pass_the_exit_on(monkeypatch, lab):
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "destroy", lambda lab: "")
    monkeypatch.setattr(cli, "cmd_start", lambda a: 3)
    assert cli.cmd_reset(SimpleNamespace(lab="x-lab")) == 3


def _test_labs():
    import importlib.util
    spec = importlib.util.spec_from_file_location("test_labs_script_1948", core.REPO / "scripts" / "test-labs.py")
    tl = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tl)
    return tl


def test_test_labs_fails_a_lab_whose_setup_failed_before_its_checks(monkeypatch, capsys, tmp_path):
    tl = _test_labs()
    lab = SimpleNamespace(id="x-lab", run_dir=tmp_path, data={"checks": [{"name": "c"}]})
    (tmp_path / "started").write_text("1000")
    core.record_setup(lab, CLAB_OUT)
    monkeypatch.setattr(tl, "labctl", lambda *a, quiet=False: 3)
    monkeypatch.setattr(tl.core, "run_checks", lambda *a, **k: pytest.fail("no check may run on a half-built lab"))
    monkeypatch.setattr(tl.core, "exposed", lambda lab: [])
    monkeypatch.setattr(tl.time, "sleep", lambda s: None)
    line = tl._test_one("x-lab", lab, None, 0)
    assert line == "BAD  x-lab  setup failed on git (exit 1), r1 (exit 2)"
    out = capsys.readouterr().out
    assert "  SETUP-FAIL  git: bash /pyite-init.sh exited 1\n    | gitea: waiting for the API" in out


def test_test_labs_still_calls_a_failed_start_a_deploy_failure(monkeypatch, tmp_path):
    tl = _test_labs()
    lab = SimpleNamespace(id="x-lab", run_dir=tmp_path, data={})
    monkeypatch.setattr(tl, "labctl", lambda *a, quiet=False: 1)
    assert tl._test_one("x-lab", lab, None, 0) == "DEPLOY-FAIL x-lab"


def _review_labs():
    import importlib.util
    spec = importlib.util.spec_from_file_location("review_labs_1948", core.REPO / "scripts" / "review-labs.py")
    rl = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rl)
    return rl


def test_setup_print_lint_finds_what_a_failed_setup_would_show(tmp_path):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "solution" / "task1").mkdir(parents=True)
    (tmp_path / "solution" / "task1" / "r1.sh").write_text("ip link set eth1 mtu 1500\nip route add 10.77.0.0/16 via 10.0.0.2\n")
    (tmp_path / "configs" / "r1.sh").write_text(
        "ip link set eth1 mtu 1400\n"
        "sysctl -w net.ipv4.ip_forward=0\n"                       # 2: prints the value it set
        "sysctl -qw net.ipv4.conf.all.rp_filter=2\n"               # quiet: fine
        "echo 'route to 10.77.0.0/16 removed'\n"                   # 4: names a fault token
        "echo 'r1 ready' > /tmp/ready\n"                           # to a file: fine
        "cat > /etc/motd <<'M'\nset -x\necho 10.77.0.0/16\nM\n"    # a heredoc's text is written, not run
        "set -x\n")                                                # 10: traces every command
    (tmp_path / "configs" / "r2.sh").write_text("echo 10.77.0.0/16\n")   # not a setup script of this lab
    clab = tmp_path / "x.clab.yml"
    clab.write_text("    r1:\n      binds:\n      - configs/r1.sh:/pyite-init.sh:ro\n")
    lab = SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab)
    [w] = rl.setup_print_lint(lab)
    assert "r1.sh:2 sysctl -w prints what it sets" in w and "r1.sh:4 prints 10.77.0.0/16" in w
    assert "r1.sh:10 traces its commands" in w
    assert "r1.sh:3 " not in w and "r1.sh:5 " not in w and "r1.sh:7 " not in w and "r1.sh:8 " not in w
    assert "r2.sh" not in w


def test_setup_print_lint_quiet_scripts_pass(tmp_path):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "configs" / "r1.sh").write_text("ip link set eth1 mtu 1400\nsysctl -qw net.ipv4.ip_forward=0\n")
    clab = tmp_path / "x.clab.yml"
    clab.write_text("      - configs/r1.sh:/pyite-init.sh:ro\n")
    assert rl.setup_print_lint(SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab)) == []


def test_setup_print_lint_leak_ok_clears_a_checked_line(tmp_path):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "solution" / "task1").mkdir(parents=True)
    (tmp_path / "solution" / "task1" / "r1.sh").write_text("useradd helpdesk-web\ntofu apply -lock-timeout=300\n")
    (tmp_path / "configs" / "r1.sh").write_text(
        "echo 'creating helpdesk-web'   # leak-ok: helpdesk-web\n"       # 1: that token cleared
        "echo 'helpdesk-web ready'\n"                                    # 2: still flagged
        "echo 'helpdesk-web waits 300 s'   # leak-ok: 300\n"             # 3: only 300 cleared
        "sysctl -w net.ipv4.ip_forward=1   # leak-ok\n"                  # 4: a bare marker clears the line
        "sysctl -w net.ipv4.conf.all.rp_filter=0\n")                      # 5: still flagged
    clab = tmp_path / "x.clab.yml"
    clab.write_text("      - configs/r1.sh:/pyite-init.sh:ro\n")
    [w] = rl.setup_print_lint(SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab))
    assert "r1.sh:2 prints helpdesk-web" in w and "r1.sh:3 prints helpdesk-web" in w and "r1.sh:5 sysctl" in w
    assert "r1.sh:1 " not in w and "r1.sh:4 " not in w and "300" not in w


@pytest.mark.parametrize("script, printed", [
    ("echo 'route 10.77.0.0/16' > /tmp/note\n", False),                      # > file
    ("echo 'route 10.77.0.0/16' >> /var/log/setup.log\n", False),            # >> file
    ("printf 'route %s\\n' 10.77.0.0/16 &> /tmp/x\n", False),                 # &> file
    ("{\n  echo 'dn: cn=x'\n  echo 'route 10.77.0.0/16'\n} > /root/x.ldif\n", False),   # a brace group to a file
    ("(\n  echo 'route 10.77.0.0/16'\n) >> /tmp/x\n", False),                 # a subshell to a file
    ("echo 'route 10.77.0.0/16' | sha256sum >/dev/null\n", False),           # piped into a command sent to /dev/null
    ("printf '{\"r\": \"10.77.0.0/16\"}' \\\n  > /etc/agent.json\n", False),  # the redirect on a continuation line
    ("echo 'route 10.77.0.0/16'\n", True),                                    # unredirected
    ("echo 'route 10.77.0.0/16' | tee /tmp/x\n", True),                       # tee writes the file and prints
    ("echo 'route 10.77.0.0/16' 2>/dev/null\n", True),                        # only stderr goes away
    ("echo 'route 10.77.0.0/16' >&2\n", True),                                # stderr is setup output too
    ("{\n  echo 'route 10.77.0.0/16'\n}\n", True),                            # a group with no redirect
])
def test_setup_print_lint_output_to_a_file_is_not_printed(tmp_path, script, printed):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "solution" / "task1").mkdir(parents=True)
    (tmp_path / "solution" / "task1" / "r1.sh").write_text("ip route add 10.77.0.0/16 via 10.0.0.2\n")
    (tmp_path / "configs" / "r1.sh").write_text(script)
    clab = tmp_path / "x.clab.yml"
    clab.write_text("      - configs/r1.sh:/pyite-init.sh:ro\n")
    w = rl.setup_print_lint(SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab))
    assert bool(w) == printed, w


@pytest.mark.parametrize("script, flagged", [
    ("setsid nohup bash -c '\n  sleep 5\n  ip route del 10.77.0.0/16\n  touch /tmp/x' >/var/log/j.log 2>&1 &\n", True),   # long, backgrounded
    ("nohup sh -c 'ip route del 10.77.0.0/16' &\n", True),                    # short but names a fault token
    ("bash -c 'a\nb\nc' &\n", True),                                          # a trailing & alone
    ("bash -c 'a\nb\nc'\ndisown\n", True),                                    # disown on the next line
    ("bash -c 'a\nb\nc'\n", False),                                           # in the foreground: ends with the setup
    ("setsid bash -c 'sleep 30; touch /tmp/done' &\n", False),                # one short line, no fault token
    ("setsid bash /tmp/job.sh >/dev/null 2>&1 &\n", False),                   # a script file: not in ps
    ("nohup bash -c 'echo it'\\''s\nb\nc' &\n", True),                        # '\'' keeps the string going
    ("bash -c 'a\nb\nc' && echo ok\n", False),                                # && is not a background job
])
def test_inline_bg_lint(tmp_path, script, flagged):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "solution" / "task1").mkdir(parents=True)
    (tmp_path / "solution" / "task1" / "r1.sh").write_text("ip route add 10.77.0.0/16 via 10.0.0.2\n")
    (tmp_path / "configs" / "r1.sh").write_text(script)
    clab = tmp_path / "x.clab.yml"
    clab.write_text("      - configs/r1.sh:/pyite-init.sh:ro\n")
    w = rl.inline_bg_lint(SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab))
    assert bool(w) == flagged, w


@pytest.mark.parametrize("script, flagged", [
    ("setsid nohup bash -c '\n  a\n  b\n  c' >/dev/null 2>&1 </dev/null & # leak-ok\n", False),       # after the &, as K8s placed it
    ("setsid nohup bash -c '\n  a\n  b\n  c' \\\n    >/dev/null 2>&1 </dev/null & # leak-ok\n", False),  # on a \ line after the quote
    ("setsid nohup bash -c '   # leak-ok\n  a\n  b' &\n", False),                                     # inside the job
    ("nohup sh -c 'ip route del 10.77.0.0/16' & # leak-ok: 10.77.0.0/16\n", False),                 # that token cleared
    ("nohup sh -c 'ip route del 10.77.0.0/16 via 10.0.0.2' & # leak-ok: 10.77.0.0/16\n", True),     # another token remains
    ("setsid nohup bash -c '\n  a\n  b\n  c' >/dev/null 2>&1 &\n# leak-ok\n", True),                # a comment line after: not this command
])
def test_inline_bg_lint_honors_leak_ok(tmp_path, script, flagged):
    rl = _review_labs()
    (tmp_path / "configs").mkdir()
    (tmp_path / "solution" / "task1").mkdir(parents=True)
    (tmp_path / "solution" / "task1" / "r1.sh").write_text("ip route add 10.77.0.0/16 via 10.0.0.2\n")
    (tmp_path / "configs" / "r1.sh").write_text(script)
    clab = tmp_path / "x.clab.yml"
    clab.write_text("      - configs/r1.sh:/pyite-init.sh:ro\n")
    w = rl.inline_bg_lint(SimpleNamespace(id="x-troubleshooting", path=tmp_path, clab_source=clab))
    assert bool(w) == flagged, w


def test_review_labs_lint_only_runs_no_test_and_writes_nothing(monkeypatch, capsys, tmp_path):
    rl = _review_labs()
    for f in ("accept", "accept_series", "run"):
        monkeypatch.setattr(rl, f, lambda *a, **k: pytest.fail(f"--lint-only must not call {f}"))
    monkeypatch.setattr(rl, "REVIEWS", tmp_path / "reviews")
    monkeypatch.setattr(rl.sys, "argv", ["review-labs.py", "--lint-only", "calico-troubleshooting", "basics-ethernet-arp"])
    assert rl.main() == 0
    out = capsys.readouterr()
    assert all(l.startswith("calico-troubleshooting: ") for l in out.out.splitlines())   # not the non-tshoot lab
    assert "warning(s) in 2 lab(s)" in out.err
    assert not (tmp_path / "reviews").exists()


def test_review_labs_needs_a_module_without_lint_only(monkeypatch):
    rl = _review_labs()
    monkeypatch.setattr(rl.sys, "argv", ["review-labs.py", "calico-troubleshooting"])
    with pytest.raises(SystemExit):
        rl.main()

"""labctl exec takes --shell, --lines, --file, --stdin, --timeout and `--` after the node too (#37)."""
import io
import json
import types

import pytest

from pyite import cli, core


class _Lab:
    def __init__(self):
        self.calls = []


def _run(monkeypatch, command, **opts):
    lab = _Lab()
    monkeypatch.setattr(core, "find_lab", lambda name: lab)
    ok = types.SimpleNamespace(stdout="", stderr="", returncode=0)
    monkeypatch.setattr(core, "run", lambda l, node, cmd, via=None, **kw: (
        lab.calls.append(("run", cmd, via, kw.get("timeout"))), ok)[1])
    monkeypatch.setattr(core, "run_lines", lambda l, node, cmds, via=None, **kw: (
        lab.calls.append(("lines", list(cmds), via, kw.get("timeout"))), ok)[1])
    a = types.SimpleNamespace(lab="L", node="h1", command=list(command),
                              **{"shell": False, "lines": False, "file": None, "stdin": False, "timeout": None, **opts})
    assert cli.cmd_exec(a) == 0
    return lab.calls[0]


def test_shell_after_node(monkeypatch):
    assert _run(monkeypatch, ["--shell", "ip", "-br", "a"]) == ("run", "ip -br a", "sh", None)


def test_shell_before_node_still_works(monkeypatch):
    assert _run(monkeypatch, ["ip", "a"], shell=True) == ("run", "ip a", "sh", None)


def test_double_dash_separator(monkeypatch):
    assert _run(monkeypatch, ["--shell", "--", "ip", "--brief", "a"]) == ("run", "ip --brief a", "sh", None)
    assert _run(monkeypatch, ["--", "--shell"]) == ("run", "--shell", None, None)


def test_lines_after_node(monkeypatch):
    assert _run(monkeypatch, ["--lines", "configure terminal", "end"]) == \
        ("lines", ["configure terminal", "end"], None, None)


def test_plain_command(monkeypatch):
    assert _run(monkeypatch, ["show", "version"]) == ("run", "show version", None, None)


def test_timeout_after_node(monkeypatch):
    assert _run(monkeypatch, ["--timeout", "300", "show", "bgp"]) == ("run", "show bgp", None, 300)
    assert _run(monkeypatch, ["--timeout=5", "--shell", "sleep 1"]) == ("run", "sleep 1", "sh", 5)
    assert _run(monkeypatch, ["show"], timeout="7") == ("run", "show", None, 7)


@pytest.mark.parametrize("bad", [["--timeout", "x", "show"], ["--timeout", "0", "show"], ["--timeout"]])
def test_timeout_bad(monkeypatch, bad):
    with pytest.raises(core.LabError):
        _run(monkeypatch, bad)


def test_file_one_session(monkeypatch, tmp_path):
    f = tmp_path / "srl1.cfg"
    f.write_text("enter candidate\nset / system name host-name x\ncommit now\n")
    assert _run(monkeypatch, ["--file", str(f)]) == \
        ("lines", ["enter candidate", "set / system name host-name x", "commit now"], None, None)


def test_file_with_shell_is_a_script(monkeypatch, tmp_path):
    f = tmp_path / "x.sh"
    f.write_text("tc qdisc show\nip -br a")
    assert _run(monkeypatch, [], file=str(f), shell=True, timeout="200") == \
        ("lines", ["tc qdisc show", "ip -br a"], "sh", 200)


def test_stdin(monkeypatch):
    monkeypatch.setattr("sys.stdin", io.StringIO("configure terminal\nrouter bgp 1\nend\n"))
    assert _run(monkeypatch, ["--stdin"]) == ("lines", ["configure terminal", "router bgp 1", "end"], None, None)
    monkeypatch.setattr("sys.stdin", io.StringIO("end\n"))
    assert _run(monkeypatch, ["--file", "-"]) == ("lines", ["end"], None, None)


def test_file_and_command_refused(monkeypatch, tmp_path):
    f = tmp_path / "a"
    f.write_text("x")
    with pytest.raises(core.LabError, match="not both"):
        _run(monkeypatch, ["--file", str(f), "show", "version"])
    with pytest.raises(core.LabError, match="no command"):
        _run(monkeypatch, [])
    with pytest.raises(core.LabError, match="--file"):
        _run(monkeypatch, ["--file", str(tmp_path / "missing")])


def test_parser_takes_the_new_options():
    a = cli.build_parser().parse_args(["exec", "--timeout", "9", "--file", "x.cfg", "L", "r1"])
    assert (a.timeout, a.file, a.command) == ("9", "x.cfg", [])
    a = cli.build_parser().parse_args(["start", "--json", "L"])
    assert a.json


def _lab(kind="frr"):
    return core.Lab(path=core.REPO, data={"id": "x"}, nodes={"r1": {"kind": kind}, "srl1": {"kind": "srl"}})


def test_shell_argv_sh_on_frr():
    lab = _lab()
    assert core.shell_argv(lab, "r1") == ["sh", "-c"]
    assert core.shell_argv(lab, "srl1", script=True) == ["bash", "-s"]


def test_run_lines_shell_script(monkeypatch):
    seen = {}
    monkeypatch.setattr(core, "sh", lambda argv, timeout=600, input=None, **kw: (
        seen.update(argv=argv, input=input, timeout=timeout), types.SimpleNamespace(returncode=0))[1])
    core.run_lines(_lab(), "r1", ["tc qdisc show", "ip a"], via="sh", timeout=33)
    assert seen["argv"][-3:] == core.staged(["sh", "-s"]) and seen["argv"][:3] == ["docker", "exec", "-i"]
    assert seen["input"] == "tc qdisc show\nip a\n" and seen["timeout"] == 33


def test_containers_line(monkeypatch):
    monkeypatch.setenv(core.PREFIX_ENV, "qexec")
    lab = _lab()
    lab.series = {"id": "ser"}
    assert lab.containers() == ["nf-qexec--ser-r1", "nf-qexec--ser-srl1"]
    assert lab.containers_line() == "containers: nf-qexec--ser-{r1,srl1}"
    one = core.Lab(path=core.REPO, data={"id": "y"}, nodes={"r1": {"kind": "frr"}})
    assert one.containers_line() == "containers: nf-qexec--y-r1"


def test_start_json(monkeypatch, capsys):
    lab = _lab()
    monkeypatch.setattr(cli, "_start", lambda a: (print("deploying ..."), (lab, {"state": "converging", "up": 1,
                                                                                  "total": 2, "since": 3}))[1])
    a = types.SimpleNamespace(lab="x", json=True)
    assert cli.cmd_start(a) == 0
    out, err = capsys.readouterr()
    d = json.loads(out)
    assert d["ready"] is True and d["bgp_converging"] is True and d["containers"] == ["nf-x-r1", "nf-x-srl1"]
    assert "deploying" in err and "deploying" not in out


def test_start_json_failure(monkeypatch, capsys):
    def boom(a):
        raise core.LabError("containerlab deploy failed")
    monkeypatch.setattr(cli, "_start", boom)
    with pytest.raises(core.LabError):
        cli.cmd_start(types.SimpleNamespace(lab="x", json=True))
    d = json.loads(capsys.readouterr().out)
    assert d == {"lab": "x", "ready": False, "error": "containerlab deploy failed"}


def test_version_names_release_and_commit(monkeypatch, tmp_path, capsys):
    # the release from VERSION, and the commit when PYITE is a git checkout (docs review, Dec 23)
    (tmp_path / "VERSION").write_text("9.9.9\n")
    monkeypatch.setattr(core, "REPO", tmp_path)
    assert cli.version_line() == "PYITE 9.9.9"     # not a checkout: no commit
    import subprocess
    subprocess.run(["git", "init", "-q", str(tmp_path)], check=True)
    subprocess.run(["git", "-C", str(tmp_path), "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q",
                    "--allow-empty", "-m", "x"], check=True)
    assert cli.version_line().startswith("PYITE 9.9.9 (commit ")
    with pytest.raises(SystemExit):
        cli.build_parser().parse_args(["--version"])
    assert capsys.readouterr().out.startswith("PYITE 9.9.9 (commit ")

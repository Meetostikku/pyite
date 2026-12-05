"""labctl exec takes --shell, --lines and `--` after the node too (#37)."""
import types

from pyite import cli, core


class _Lab:
    def __init__(self):
        self.calls = []


def _run(monkeypatch, command, shell=False, lines=False):
    lab = _Lab()
    monkeypatch.setattr(core, "find_lab", lambda name: lab)
    monkeypatch.setattr(core, "run", lambda l, node, cmd, via=None: (lab.calls.append(("run", cmd, via)),
                        types.SimpleNamespace(stdout="", stderr="", returncode=0))[1])
    monkeypatch.setattr(core, "run_lines", lambda l, node, cmds: (lab.calls.append(("lines", list(cmds), None)),
                        types.SimpleNamespace(stdout="", stderr="", returncode=0))[1])
    a = types.SimpleNamespace(lab="L", node="h1", shell=shell, lines=lines, command=list(command))
    assert cli.cmd_exec(a) == 0
    return lab.calls[0]


def test_shell_after_node(monkeypatch):
    assert _run(monkeypatch, ["--shell", "ip", "-br", "a"]) == ("run", "ip -br a", "sh")


def test_shell_before_node_still_works(monkeypatch):
    assert _run(monkeypatch, ["ip", "a"], shell=True) == ("run", "ip a", "sh")


def test_double_dash_separator(monkeypatch):
    assert _run(monkeypatch, ["--shell", "--", "ip", "--brief", "a"]) == ("run", "ip --brief a", "sh")
    assert _run(monkeypatch, ["--", "--shell"]) == ("run", "--shell", None)


def test_lines_after_node(monkeypatch):
    assert _run(monkeypatch, ["--lines", "configure terminal", "end"]) == ("lines", ["configure terminal", "end"], None)


def test_plain_command(monkeypatch):
    assert _run(monkeypatch, ["show", "version"]) == ("run", "show version", None)

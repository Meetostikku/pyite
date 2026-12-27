"""#1890: a script fed to a node on stdin shares that stdin with its commands. One that reads stdin
(kubectl exec -i, crictl exec -i, ssh without -n) swallowed the rest, and the solve passed with steps
never run. labctl now stages the script in a file and runs it with stdin from /dev/null."""
import os
import subprocess

import pytest

from pyite import core

SCRIPT = "cat > /dev/null\necho second line ran\nexit 7\n"   # line 1 reads stdin, as `kubectl exec -i` does


@pytest.mark.parametrize("shell", ["sh", "bash"])
def test_the_old_way_lost_the_second_line(shell):
    r = subprocess.run([shell, "-s"], input=SCRIPT, capture_output=True, text=True)
    assert "second line ran" not in r.stdout and r.returncode == 0   # the bug, for the record


@pytest.mark.parametrize("shell", ["sh", "bash"])
def test_a_staged_script_runs_past_a_line_that_reads_stdin(shell, tmp_path, monkeypatch):
    argv = core.staged([shell, "-s"])
    argv[-1] = argv[-1].replace(core.STEP, str(tmp_path / "step.$$.sh"))
    r = subprocess.run(argv, input=SCRIPT, capture_output=True, text=True)
    assert r.stdout == "second line ran\n" and r.returncode == 7   # output and exit code are the script's
    assert not list(tmp_path.iterdir())   # the staged file is gone


def test_the_staged_file_is_private_and_lives_in_tmp(tmp_path):
    argv = core.staged(["sh", "-s"])
    assert argv[:2] == ["sh", "-c"] and core.STEP.startswith("/tmp/.pyite-step.")
    argv[-1] = argv[-1].replace(core.STEP, str(tmp_path / "step.sh"))
    r = subprocess.run(argv, input=f'stat -c %a "{tmp_path}/step.sh" 2>/dev/null || stat -f %Lp "{tmp_path}/step.sh"\n',
                       capture_output=True, text=True)
    assert r.stdout.strip() == "600"


def test_other_argvs_pass_through():
    for argv in (["sr_cli", "-ec"], ["vtysh"], ["pyite-vm", "root", "bash -s"],
                 ["sh", "-c", "cat > /tmp/apply.conf && vtysh -f /tmp/apply.conf"]):
        assert core.staged(argv) == argv


def test_solve_and_exec_feed_the_staged_argv(monkeypatch):
    seen = []
    monkeypatch.setattr(core, "sh", lambda argv, **k: seen.append(argv) or subprocess.CompletedProcess(argv, 0, "", ""))
    lab = core.Lab(path=core.REPO, data={"id": "x"}, nodes={"r1": {"kind": "frr"}, "h1": {"kind": "host"}})
    core.apply_config(lab, "r1", "ip link add gre1 type gre\n", shell=True)
    core.apply_config(lab, "h1", "kubectl exec -i x -- sh\n")
    core.run_lines(lab, "r1", ["ip a"], via="sh")
    assert seen[0][-3:] == core.staged(["sh", "-s"])
    assert seen[1][-3:] == core.staged(["bash", "-s"])
    assert seen[2][-3:] == core.staged(["sh", "-s"])


def test_the_script_keeps_the_nodes_umask(tmp_path):
    """The staged file is private, but what the script writes is not: sso-troubleshooting's solution
    rewrote app2's idp.xml as 0600 under an inherited umask 077, and Apache could no longer read it."""
    argv = core.staged(["sh", "-s"])
    argv[-1] = "umask 022; " + argv[-1].replace(core.STEP, str(tmp_path / "step.sh"))
    r = subprocess.run(argv, input="umask\n", capture_output=True, text=True)
    assert r.stdout.strip() in ("0022", "022")

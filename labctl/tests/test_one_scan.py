"""core.one_scan(): one check of the lab files per block, not one per lookup (Gitea #1349). No lab runs."""
import threading

from pyite import core


def _count(monkeypatch):
    calls = []
    def fp():
        calls.append(1)
        return ("same",)
    monkeypatch.setattr(core, "_fingerprint", fp)
    monkeypatch.setattr(core, "_LABS", {"key": ("same",), "labs": [], "broken": {}, "dups": {}})
    return calls


def test_outside_a_block_every_call_checks(monkeypatch):
    calls = _count(monkeypatch)
    for _ in range(3):
        core.all_labs(include_off=True)
    assert len(calls) == 3


def test_a_block_checks_once_and_nests(monkeypatch):
    calls = _count(monkeypatch)
    with core.one_scan():
        for _ in range(50):
            core.all_labs(include_off=True)
        with core.one_scan():
            core.all_labs(include_off=True)
        core.all_labs(include_off=True)
    assert len(calls) == 1
    core.all_labs(include_off=True)          # the block is over: edits are seen again
    assert len(calls) == 2


def test_blocks_are_per_thread(monkeypatch):
    calls = _count(monkeypatch)
    with core.one_scan():
        core.all_labs(include_off=True)
        t = threading.Thread(target=lambda: [core.all_labs(include_off=True) for _ in range(2)])
        t.start(); t.join()
    assert len(calls) == 3                   # the other thread wasn't in a block: it checked each time


def test_a_failed_request_ends_the_block(monkeypatch):
    calls = _count(monkeypatch)
    try:
        with core.one_scan():
            core.all_labs(include_off=True)
            raise RuntimeError("request failed")
    except RuntimeError:
        pass
    core.all_labs(include_off=True)
    assert len(calls) == 2


def test_validate_checks_the_lab_files_once(monkeypatch, capsys):
    # Gitea #2028: cmd_validate ran outside a block, so every lab lookup walked the whole tree again
    import argparse
    from pyite import cli
    calls = []
    real = core._fingerprint
    monkeypatch.setattr(core, "_fingerprint", lambda: calls.append(1) or real())
    lab = core.all_labs(include_off=True)[0]
    calls.clear()
    cli.cmd_validate(argparse.Namespace(labs=[lab.id, lab.id, lab.id], strict=False))
    assert len(calls) == 1

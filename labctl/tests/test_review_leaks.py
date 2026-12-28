"""scripts/review-labs.py: the fault-leak note for troubleshooting labs (Gitea #22) and which ids count (#15)."""
import importlib.util
from pathlib import Path
from types import SimpleNamespace

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/review-labs.py"


@pytest.fixture(scope="module")
def rl():
    spec = importlib.util.spec_from_file_location("review_labs", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def make_lab(tmp_path, configs, solution):
    for rel, text in {**{f"configs/{k}": v for k, v in configs.items()},
                      **{f"solution/{k}": v for k, v in solution.items()}}.items():
        f = tmp_path / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text)
    return SimpleNamespace(path=tmp_path)


README = """# Lab

## Scenario

| node | address |
|---|---|
| r1 | 10.0.45.1 |

## Concepts for this lab

{body}

## Reference

- distance 250 is fine here
"""


def test_fix_values_and_fault_values_are_tokens(rl, tmp_path):
    lab = make_lab(tmp_path, {"r1.conf": "ip route 10.0.56.0/31 10.0.45.3\nip route 192.168.2.0/24 192.168.1.3 100\n"},
                   {"task1/r1.conf": "no ip route 10.0.56.0/31 10.0.45.3\nip route 10.0.56.0/31 10.0.45.1\n",
                    "task2/r1.conf": "no ip route 192.168.2.0/24 192.168.1.3 100\nip route 192.168.2.0/24 192.168.1.3 250\n",
                    "task3/r4.sh": "sysctl -w net.ipv4.fib_multipath_hash_policy=1\nip link set eth1 mtu 1376\n"})
    toks = rl.fault_tokens(lab)
    assert {"10.0.45.3", "10.0.45.1", "100", "250", "1376", "net.ipv4.fib_multipath_hash_policy"} <= toks
    assert "192.168.2.0/24" not in toks and "eth1" not in toks   # unchanged prefixes and interfaces aren't faults


def test_leak_note_ignores_the_addressing_table_and_reference(rl, tmp_path):
    lab = make_lab(tmp_path, {"r1.conf": "ip route 10.0.56.0/31 10.0.45.3\n"},
                   {"task1/r1.conf": "no ip route 10.0.56.0/31 10.0.45.3\nip route 10.0.56.0/31 10.0.45.1\nip route 10.9.0.0/16 10.0.45.1 250\n"})
    assert rl.leak_lint(lab, README.format(body="Read the routing table.")) == []
    hit = rl.leak_lint(lab, README.format(body='  Known via "static", distance 250, metric 0'))
    assert hit and "250" in hit[0]
    ok = README.format(body='<!-- leak-ok: 250 -->\n  Known via "static", distance 250')
    assert rl.leak_lint(lab, ok) == []


@pytest.mark.parametrize("lab_id,want", [("ospf-troubleshooting", True), ("ospf-troubleshooting-frr", True),
                                         ("inet-troubleshooting-2", True), ("ospf-adjacencies-hellos", False)])
def test_troubleshooting_ids(rl, lab_id, want):
    assert bool(rl.TSHOOT.search(lab_id)) is want

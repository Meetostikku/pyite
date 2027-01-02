"""ci-obs exporter: ci_node_held (#3049), a planned drain or reservation as queue-opt's held_on_purpose judges it (#3048).

Held while nodes/<node>.drain has an `until <ISO>` line in the future, nodes/<node>.reserve an "until" key in the
future, or either has no end and was written under 60 min ago. Past the end it reads 0, so SlotGap can fire again.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "infra" / "ci-obs" / "exporter"))
import ci_exporter  # noqa: E402

NOW = 1_800_000_000.0


def iso(t): return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))


def marker(d, name, text, age=0):
    p = d / name; p.write_text(text); os.utime(p, (NOW - age, NOW - age)); return p


def test_no_marker_is_not_held(tmp_path):
    assert ci_exporter.node_held(tmp_path, "yoga", NOW) == 0


def test_drain_until_in_the_future_is_held_and_past_it_is_not(tmp_path):
    marker(tmp_path, "yoga.drain", f"VM resize\nuntil {iso(NOW + 1800)}\n", age=5 * 3600)
    assert ci_exporter.node_held(tmp_path, "yoga", NOW) == 1
    assert ci_exporter.node_held(tmp_path, "yoga", NOW + 1860) == 0


def test_drain_with_no_end_holds_60_min_from_its_write(tmp_path):
    marker(tmp_path, "yoga.drain", "maintenance\n", age=59 * 60)
    assert ci_exporter.node_held(tmp_path, "yoga", NOW) == 1
    assert ci_exporter.node_held(tmp_path, "yoga", NOW + 120) == 0


def test_reserve_until_and_expired_reserve(tmp_path):
    marker(tmp_path, "win.reserve", json.dumps({"prefixes": ["cur-"], "until": iso(NOW + 600)}), age=3 * 3600)
    assert ci_exporter.node_held(tmp_path, "win", NOW) == 1
    marker(tmp_path, "win.reserve", json.dumps({"prefixes": ["cur-"], "until": iso(NOW - 60)}), age=0)
    assert ci_exporter.node_held(tmp_path, "win", NOW) == 0


def test_a_bad_until_falls_back_to_60_min_and_bad_json_is_not_held(tmp_path):
    marker(tmp_path, "mac.drain", "until soon\n", age=30 * 60)
    assert ci_exporter.node_held(tmp_path, "mac", NOW) == 1
    (tmp_path / "mac.drain").unlink()
    marker(tmp_path, "mac.reserve", "{not json", age=0)
    assert ci_exporter.node_held(tmp_path, "mac", NOW) == 0


def test_the_standing_browser_gates_reserve_is_held_with_no_end(tmp_path):
    """#3052: as queue-opt: prefixes exactly ["__browser-gates-only__"] (the user's Dec 30 decision) hold with no end."""
    marker(tmp_path, "mac.reserve", json.dumps({"prefixes": ["__browser-gates-only__"], "why": "user, Dec 30"}), age=3 * 86400)
    assert ci_exporter.node_held(tmp_path, "mac", NOW) == 1


def test_the_browser_gates_marker_with_another_prefix_follows_the_end_rule(tmp_path):
    marker(tmp_path, "mac.reserve", json.dumps({"prefixes": ["__browser-gates-only__", "cur-"]}), age=2 * 3600)
    assert ci_exporter.node_held(tmp_path, "mac", NOW) == 0
    marker(tmp_path, "mac.reserve", json.dumps({"prefixes": ["__browser-gates-only__", "cur-"]}), age=10 * 60)
    assert ci_exporter.node_held(tmp_path, "mac", NOW) == 1

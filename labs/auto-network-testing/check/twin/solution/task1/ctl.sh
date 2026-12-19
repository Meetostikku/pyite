# Task 1: build the twin from NetBox, prove it copies production, and run the intent suite on it
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
ntest-wait
cat > /root/ntest/tests/test_twin.py <<'PY'
"""test_twin.py: the twin is a copy of production: each twin router runs exactly its production router's
running configuration, apart from its hostname.

  pytest tests/test_twin.py
"""
import difflib
import subprocess

import pytest
import yaml

HOSTS = yaml.safe_load(open("/root/ntest/nornir/hosts.yaml"))
PAIRS = [(h, v["data"]["device"]) for h, v in HOSTS.items() if "twin" in v["groups"]]


def running(host):
    """A router's running configuration as FRR prints it, without the hostname line."""
    out = subprocess.run(["ssh", HOSTS[host]["hostname"], "vtysh -c 'show running-config'"],
                         stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30).stdout
    return [line for line in out.splitlines() if not line.startswith("hostname ")]


@pytest.mark.parametrize("twin,prod", PAIRS, ids=[f"{t}-copies-{p}" for t, p in PAIRS])
def test_twin_runs_production_config(twin, prod):
    t, p = running(twin), running(prod)
    assert p, f"could not read {prod}'s configuration"
    diff = "\n".join(difflib.unified_diff(p, t, prod, twin, lineterm="", n=0))
    assert t == p, f"{twin} differs from {prod}:\n{diff}"
PY
cd /root/ntest
python3 deploy/deploy.py --target twin
ntest-settle twin --up
pytest -q tests/test_twin.py --junitxml=reports/twin-copy.xml
pytest -q tests/test_intent.py --target twin --junitxml=reports/twin.xml
true
}
solution </dev/null

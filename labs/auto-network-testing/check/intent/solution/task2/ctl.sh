# Task 2: test_intent.py, one test per intent; green on production
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cat > /root/ntest/tests/test_intent.py <<'PY'
"""test_intent.py: one test per intent in intents.yaml. A test's name says which intent it checks.

  pytest tests/test_intent.py                  production
  pytest tests/test_intent.py --target twin    the twin
"""
from pathlib import Path

import pytest
import yaml
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

from state import collect

INTENTS = yaml.safe_load((Path(__file__).parent / "intents.yaml").read_text())


@pytest.fixture(scope="session")
def target(request):
    return request.config.getoption("--target")


@pytest.fixture(scope="session")
def state(target):
    """Every router's state, read once for the whole run."""
    return collect(target)


@pytest.fixture(scope="session")
def pings(target):
    """Ping every loopback intent from its router, all routers at once: {(router, address): answered}."""
    def ping_all(task):
        mine = [i for i in INTENTS["loopbacks"] if i["router"] == task.host["device"]]
        out = {}
        for i in mine:
            reply = task.run(task=netmiko_send_command,
                             command_string=f"ping -c 2 -W 1 -I {i['source']} {i['address']}")
            out[(i["router"], i["address"])] = " 0% packet loss" in reply.result
        return out
    nr = InitNornir(config_file="/root/ntest/nornir/config.yaml")
    results = nr.filter(filter_func=lambda h: h.has_parent_group(target)).run(task=ping_all)
    answered = {}
    for multi in results.values():
        answered.update(multi.result or {})
    return answered


@pytest.mark.parametrize("link", INTENTS["links"], ids=lambda l: f"{l['a']}:{l['a_if']}-{l['b']}:{l['b_if']}")
def test_link_up(state, link):
    for router, iface in ((link["a"], link["a_if"]), (link["b"], link["b_if"])):
        assert state[router]["interfaces"].get(iface) == "up", f"{router} {iface} is not up"


@pytest.mark.parametrize("n", INTENTS["ospf"], ids=lambda n: f"{n['router']}:{n['interface']}-{n['neighbor']}")
def test_ospf_neighbor(state, n):
    seen = state[n["router"]]["ospf"].get(n["neighbor_id"], "none")
    assert seen == f"Full {n['interface']}", f"{n['router']} sees {n['neighbor']} ({n['neighbor_id']}) as: {seen}"


@pytest.mark.parametrize("s", INTENTS["bgp"], ids=lambda s: f"{s['router']}-{s['peer']}")
def test_bgp_session(state, s):
    seen = state[s["router"]]["bgp"].get(s["address"], "no session")
    assert seen == "Established", f"{s['router']} to {s['peer']} ({s['address']}): {seen}"


@pytest.mark.parametrize("lb", INTENTS["loopbacks"], ids=lambda lb: f"{lb['router']}->{lb['target']}")
def test_loopback_reachable(pings, lb):
    assert pings.get((lb["router"], lb["address"])), f"{lb['router']} gets no answer from {lb['target']} ({lb['address']})"
PY
cd /root/ntest && ntest-settle prod --up && pytest -q tests/test_intent.py --junitxml=reports/prod.xml
}
solution </dev/null

"""cloudsync events (images/auto/cloudsync/cloudsync/events.py): what each reconcile pass decided and when each
node's agent fetched it, served at :5001/events for the viewer's API to data plane tab (ADR-0020)."""
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "images/auto/cloudsync"))

from cloudsync import __main__ as cs  # noqa: E402
from cloudsync import events  # noqa: E402
from cloudsync.items import Item, Plan  # noqa: E402


@pytest.fixture(autouse=True)
def clean():
    events.reset()
    yield
    events.reset()


def plan(*items):
    p = Plan()
    for node, item in items:
        p.add(node, item)
    return p


T = Item("table 101 rt-public", ["printf '101\\trt-public\\n' >> /etc/iproute2/rt_tables"], ["ip route flush table 101"],
         why="rtb-1 (rt-public)")
R = Item("route table 101 0.0.0.0/0", ["ip route replace 0.0.0.0/0 via 10.255.10.1 dev eth5 table 101"],
         ["ip route del 0.0.0.0/0 table 101"], why="rtb-1 (rt-public) route 0.0.0.0/0")


def test_a_pass_records_added_changed_removed_per_node():
    store = cs.Store()
    old = dict(store.docs)
    changed = store.update(plan(("vrouter", T)), [])
    ev = events.passed(10.0, old, store.docs, changed, now=10.4)
    assert ev["kind"] == "pass" and (ev["read"], ev["t"]) == (10.0, 10.4)
    assert ev["nodes"][0]["node"] == "vrouter" and ev["nodes"][0]["generation"] == 1
    assert [i["id"] for i in ev["nodes"][0]["added"]] == ["table 101 rt-public"]

    R2 = Item(R.id, ["ip route replace 0.0.0.0/0 blackhole table 101"], R.undo, why=R.why)
    old = dict(store.docs)
    store.update(plan(("vrouter", T), ("vrouter", R)), [])
    old2 = dict(store.docs)
    changed = store.update(plan(("vrouter", R2)), [])
    ev = events.passed(12.0, old2, store.docs, changed, now=12.2)
    n = ev["nodes"][0]
    assert n["generation"] == 3
    assert [i["id"] for i in n["changed"]] == [R.id] and n["changed"][0]["apply"] == R2.apply
    assert n["removed"] == [{"id": T.id, "why": T.why, "undo": T.undo}] and n["added"] == []
    assert old  # the first update's documents were kept apart from the store's


def test_a_pass_without_changes_is_not_kept():
    store = cs.Store()
    store.update(plan(("vrouter", T)), [])
    old = dict(store.docs)
    assert events.passed(1.0, old, store.docs, store.update(plan(("vrouter", T)), [])) is None
    assert events.get()[1]["events"] == []


def test_fetch_kept_once_per_generation_and_store_get_hooks_it():
    store = cs.Store()
    store.update(plan(("vrouter", T)), [])
    for _ in range(3):
        assert store.get("/state/vrouter.json")[1]["generation"] == 1
    evs = store.get("/events")[1]["events"]
    assert [(e["kind"], e["node"], e["generation"]) for e in evs] == [("fetch", "vrouter", 1)]
    store.update(plan(("vrouter", T), ("vrouter", R)), [])
    store.get("/state/vrouter.json")
    assert [e["generation"] for e in events.get()[1]["events"]] == [1, 2]


def test_long_commands_are_cut_and_the_ring_is_bounded():
    big = Item("nft table ip vpc", ["nft -f - <<'NFT'\n" + "x" * 5000 + "\nNFT"], ["nft delete table ip vpc"])
    store = cs.Store()
    ev = events.passed(0, {}, {"n": {"node": "n", "generation": 1, "items": [big.as_dict()]}}, ["n"])
    assert len(ev["nodes"][0]["added"][0]["apply"][0]) <= events.CMD_MAX + 2
    for g in range(events.MAX_EVENTS + 20):
        events.fetched("n", g)
    assert len(events.get()[1]["events"]) == events.MAX_EVENTS
    assert store.get("/health")[0] == 200

"""The generic Runs workload (probes.py, #1476) and the host-state sources (hoststate.py, #1477): reading
metrics out of command output, tiles, verdict rules, the declaration checks, a run end to end on a fake lab,
the Live endpoint, and the seven plans' needs written as declarations that must pass."""
import subprocess
import types

import pytest

from pyite import core, hoststate, levers, measure, probes
from test_levers import call

NODES = {n: {"kind": "host"} for n in ("client", "resolver", "ns1", "ws1", "dc1", "web1", "srv1", "edge1", "nms",
                                       "ctl", "pager", "cli1", "core", "branch", "k1")}
NODES["r1"] = {"kind": "frr"}


def lab_with(runs, lab_id="basics-dns"):
    return types.SimpleNamespace(id=lab_id, nodes=NODES, data={"views": [{"runs": runs}]})


DIG = """; <<>> DiG 9.18.33 <<>> www.pyite.lab @10.0.0.53
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1

;; ANSWER SECTION:
www.pyite.lab.\t\t300\tIN\tA\t10.0.0.80

;; Query time: 23 msec
"""


def dns(**kw):
    s = {"workload": "probes", "seconds": 10, "measured_on": "client's dig against resolver",
         "levers": [{"id": "delay", "label": "ns1's replies delayed", "node": "ns1", "range": [0, 200], "unit": "ms", "default": 0,
                     "cmd": "tc qdisc replace dev eth1 root netem delay {v}ms"}],
         "probes": [{"id": "ask", "label": "client asks resolver", "node": "client", "cmd": "dig www.pyite.lab @10.0.0.53",
                     "every": 1, "count": 5, "ok": {"match": "status: NOERROR"},
                     "metrics": {"query_ms": {"regex": r"Query time: (\d+) msec"}, "ttl": {"regex": r"^www\.pyite\.lab\.\s+(\d+)"}}}],
         "tiles": [{"id": "first", "label": "First answer", "probe": "ask", "metric": "query_ms", "value": "first", "unit": "ms"},
                   {"id": "cached", "label": "Answers after it", "probe": "ask", "metric": "query_ms", "value": "avg", "skip": 1, "unit": "ms"}],
         "chart": {"kind": "series", "title": "Each answer's time", "probe": "ask", "metrics": ["query_ms"], "unit": "ms"},
         "verdict": [{"if": "first > 20 and cached < 5", "say": "The first answer took {first}: the resolver walked down from the root.",
                      "why": ["The next ones came from its cache in {cached} on average, with {lever.delay} on ns1."]},
                     {"say": "Every answer took about as long."}]}
    s.update(kw)
    return s


# ---------------------------------------------------------------- reading output
def test_regex_count_and_json_metrics():
    assert probes.extract({"regex": r"Query time: (\d+) msec"}, DIG) == 23
    assert probes.extract({"regex": r"^www\.pyite\.lab\.\s+(\d+)"}, DIG) == 300
    assert probes.extract({"regex": r"time_total=(?P<t>[\d.]+)", "group": "t", "scale": 1000}, "time_total=0.0412") == 41.2
    assert probes.extract({"regex": "nothing (\\d+)"}, DIG) is None
    assert probes.extract({"count": r"^;;"}, DIG) == 4
    doc = {"nftables": [{"metainfo": {}}, {"counter": {"name": "voice_t1", "bytes": 1200}}, {"counter": {"name": "voice_t2", "bytes": 300}}],
           "DurationHistogram": {"Percentiles": [{"Percentile": 50, "Value": 0.0021}, {"Percentile": 99, "Value": 0.0187}]}}
    assert probes.extract({"json": "nftables[*].counter[name=voice_t1].bytes"}, "", doc) == 1200
    assert probes.extract({"json": "nftables[*].counter.bytes", "reduce": "sum"}, "", doc) == 1500
    assert probes.extract({"json": "nftables[*].counter", "reduce": "count"}, "", doc) == 2
    assert probes.extract({"json": "DurationHistogram.Percentiles[Percentile=99].Value", "reduce": "max", "scale": 1000}, "", doc) == 18.7
    assert probes.extract({"json": "DurationHistogram.Percentiles[1].Value"}, "", doc) == 0.0187
    assert probes.extract({"json": "no.such.path"}, "", doc) is None
    assert probes._first_json('noise before {"a": [1, 2]} after') == {"a": [1, 2]}
    with pytest.raises(ValueError):
        probes.json_path({}, "a.[")


def test_a_sample_has_ok_rc_and_elapsed():
    p = dns()["probes"][0]
    x = probes.sample(p, 1.5, 0, DIG, 31.24)
    assert x == {"t": 1.5, "ok": True, "v": {"query_ms": 23, "ttl": 300, "ok": 1, "rc": 0, "elapsed_ms": 31.2}}
    assert probes.sample(p, 2, 9, ";; connection timed out", 3000)["ok"] is False
    assert probes.ok_of(None, 0, "") and not probes.ok_of({"rc": 0}, 1, "") and probes.ok_of({"nomatch": "denied"}, 0, "ok")


# ---------------------------------------------------------------- tiles
def S(t, ok=True, **v):
    return {"t": t, "ok": ok, "v": {**v, "ok": int(ok)}}


def test_tile_values():
    xs = [S(0, q=40, c=1.0), S(1, q=1, c=1.5), S(2, q=3, c=2.5), S(3, ok=False, q=2, c=4.0)]
    tv = lambda how, **k: probes.tile_value({"value": how, "metric": k.pop("metric", "q"), **k}, xs, k.pop("since", 0))
    assert tv("first") == 40 and tv("last") == 2 and tv("min") == 1 and tv("max") == 40
    assert tv("avg", skip=1) == 2 and tv("sum") == 46 and tv("delta", metric="c") == 3.0 and tv("rate", metric="c") == 1.0
    assert tv("count") == 4 and tv("ok_count") == 3 and tv("fail_count") == 1 and tv("ok_share") == 75
    assert tv("first_fail") == 3 and tv("first_ok") == 0 and tv("elapsed") == 3
    assert probes.tile_value({"value": "first_fail"}, xs, 1.0) == 2.0       # since a step at 1 s
    assert probes.tile_value({"value": "first_fail"}, xs[:3]) is None       # never refused: missing
    assert probes.tile_value({"value": "avg", "metric": "nothing"}, xs) is None


def test_tiles_share_of_and_since():
    s = {"tiles": [{"id": "a", "label": "A", "probe": "p", "metric": "t1", "value": "delta", "share_of": ["a", "b"]},
                   {"id": "b", "label": "B", "probe": "p", "metric": "t2", "value": "delta"},
                   {"id": "off", "label": "Refused after", "probe": "p", "value": "first_fail", "since": "dis", "unit": "s"},
                   {"id": "cpu", "label": "CPU", "probe": "p", "metric": "c", "value": "rate", "scale": 100, "unit": "%"}]}
    pr = [{"id": "p", "samples": [S(0, t1=0, t2=0, c=0), S(1, t1=300, t2=100, c=0.5), S(2, ok=False, t1=600, t2=200, c=1.0)]}]
    out = {t["id"]: t["value"] for t in probes.tiles(s, pr, [{"id": "dis", "t": 0.5}])}
    assert out == {"a": 75.0, "b": 200, "off": 1.5, "cpu": 50.0}


# ---------------------------------------------------------------- verdict rules
def test_conditions_parse_and_hold():
    c = probes.parse_cond("first > 20 and cached < 5 or first is missing")
    assert c == [[("first", ">", "20"), ("cached", "<", "5")], [("first", "missing", None)]]
    assert probes.holds(c, {"first": 30, "cached": 1}, None)
    assert not probes.holds(c, {"first": 30, "cached": 9}, None)
    assert probes.holds(c, {"cached": 9}, None)
    f = probes.parse_cond("first > 2 * cached and 1.5 * pinned.first > first")
    assert probes.holds(f, {"first": 9, "cached": 3.5}, {"first": 7}) and not probes.holds(f, {"first": 9, "cached": 5}, {"first": 7})
    assert not probes.holds(f, {"first": 9, "cached": 3}, None)
    p = probes.parse_cond("first < pinned.first")
    assert not probes.holds(p, {"first": 3}, None)                # names pinned: holds only with a pinned run
    assert probes.holds(p, {"first": 3}, {"first": 40})
    for bad in ("first >", "first + 3 > 2", "import os", "first > 3; x", ""):
        with pytest.raises(ValueError):
            probes.parse_cond(bad)


def test_the_first_rule_that_holds_is_the_verdict():
    s = dns()
    assert probes.verdict_rule(s, {"first": 40, "cached": 1})["say"].startswith("The first answer took")
    assert probes.verdict_rule(s, {"first": 2, "cached": 1})["say"] == "Every answer took about as long."


# ---------------------------------------------------------------- declarations
def test_a_good_declaration_passes():
    assert levers.validate(lab_with(dns())) == []


def test_bad_declarations_are_named():
    s = dns(seconds=4000, classes=[{"id": "x"}],
            steps=[{"id": "go", "at": 9999, "node": "nobody", "cmd": "x {nolever}"}],
            probes=[{"id": "ask", "node": "client", "cmd": "dig", "every": 0.1, "until": "maybe", "ok": {"match": "("},
                     "metrics": {"ok": {"regex": "x"}, "q": {"regex": "(a)", "group": 3}, "j": {"json": "a.[", "reduce": "median"},
                                 "both": {"regex": "a", "count": "b"}}},
                    {"id": "ask", "node": "client", "cmd": "x", "state": {"units": ["a;reboot"]}}],
            tiles=[{"id": "first", "probe": "nope", "value": "median"},
                   {"id": "t2", "label": "T", "probe": "ask", "value": "avg", "metric": "missing", "since": "nostep", "unit": "furlongs",
                    "share_of": ["zz"]}],
            chart={"kind": "pie"},
            verdict=[{"if": "first >> 2", "say": "x"}, {"if": "nosuch > 1", "say": "{nosuch} and {lever.none}"}, {"why": "no say"}])
    errs = "\n".join(levers.validate(lab_with(s)))
    for want in ("seconds must be a whole number from 3 to 1800", "has no classes", "step 'go': needs node",
                 "uses {nolever}", "at is seconds into the window", "every is seconds between runs", "until is fail or ok",
                 "probe 'ask' metric 'ok'", "the regex has no group 3", "json is bad JSON path", "reduce is one of",
                 "one of regex, count or json", "needs a distinct id", "needs cmd or state", "tile 'first': needs a label",
                 "probe must name one of the probes", "value is one of", "has no metric 'missing'", "since must name a step",
                 "unit is one of", "share_of is a list of tile ids", "chart needs kind", "rule 1: 'first >> 2' is not",
                 "rule 2: if names 'nosuch'", "{nosuch} names no tile", "{lever.none} names no lever", "rule 3: needs say",
                 "ok: missing )"):
        assert want in errs, want


def test_the_classes_and_convergence_forms_are_unchanged():
    from test_levers import lab_with as qos_lab, runs_spec
    assert levers.validate(qos_lab([{"runs": runs_spec()}])) == []
    assert "workload must be convergence, probes, shift or method" in "\n".join(levers.validate(qos_lab([{"runs": runs_spec(workload="nope")}])))


def test_state_sources_are_checked():
    assert hoststate.validate({"units": ["cachesvc", "pyite-load.service"], "mounts": ["/var/log/shop"], "sockets": {"ports": [22]}, "load": True}, "w") == []
    errs = "\n".join(hoststate.validate({"units": ["$(reboot)"], "mounts": ["relative", "/a/../etc"], "sockets": {"ports": [0]}, "load": 1}, "w")
                     + hoststate.validate({"top": True}, "w"))
    for want in ("units is a list", "mounts is a list", "sockets is true", "load is true", "state is a mapping"):
        assert want in errs, want


# ---------------------------------------------------------------- host state (#1477)
SYSTEMCTL = """@@units
Id=cachesvc.service
ActiveState=active
SubState=running
Result=success
MemoryCurrent=41943040
CPUUsageNSec=2500000000
NRestarts=3
ControlGroup=/system.slice/cachesvc.service

Id=pyite-load.service
ActiveState=failed
SubState=failed
Result=oom-kill
MemoryCurrent=[not set]
CPUUsageNSec=[not set]
NRestarts=0
ControlGroup=
@cg cachesvc 52428800 2
@@mounts
Filesystem     1-blocks     Used Available Capacity Mounted on
shoplogs       41943040 39845888   2097152      95% /var/log/shop
@@tcp
LISTEN 0      4096   0.0.0.0:22   0.0.0.0:*
LISTEN 0      511    [::]:80      [::]:*
ESTAB  0      0      192.168.1.10:22 192.168.1.20:51000
TIME-WAIT 0   0      192.168.1.10:80 192.168.1.20:51002
@@udp
UNCONN 0      0      0.0.0.0:68   0.0.0.0:*
@@load
0.52 0.40 0.30 2/180 912
MemAvailable:    2048000 kB
4
"""


def test_host_state_is_read_into_metrics():
    st = {"units": ["cachesvc", "pyite-load"], "mounts": ["/var/log/shop"], "sockets": {"ports": [22, 443]}, "load": True}
    v = hoststate.parse(st, SYSTEMCTL)
    assert v["cachesvc.active"] == 1 and v["cachesvc.state"] == "active (running)" and v["cachesvc.mem_mib"] == 40.0
    assert v["cachesvc.cpu_s"] == 2.5 and v["cachesvc.restarts"] == 3 and v["cachesvc.mem_peak_mib"] == 50.0 and v["cachesvc.oom_kills"] == 2
    assert v["pyite-load.active"] == 0 and v["pyite-load.oom_ended"] == 1 and "pyite-load.mem_mib" not in v
    assert v["/var/log/shop.use_pct"] == 95.0 and v["/var/log/shop.size_mib"] == 40.0
    assert (v["tcp.listen"], v["tcp.established"], v["tcp.time_wait"], v["udp.sockets"]) == (2, 1, 1, 1)
    assert v["tcp.listen.22"] == 1 and v["tcp.listen.443"] == 0
    assert (v["load1"], v["mem_avail_mib"], v["cpus"]) == (0.52, 2000.0, 4)


def test_a_tile_on_a_state_metric_that_does_not_exist_is_named():
    s = dns(probes=[{"id": "h", "node": "srv1", "every": 1, "state": {"units": ["cachesvc"]}}],
            tiles=[{"id": "m", "label": "M", "probe": "h", "metric": "cachesvc.mem_mib", "value": "max"},
                   {"id": "x", "label": "X", "probe": "h", "metric": "cachesvc.memory", "value": "max"}], chart=None, verdict=[])
    errs = levers.validate(lab_with(s))
    assert errs == ["views: runs tile 'x': probe 'h' has no metric 'cachesvc.memory'"], errs


def test_the_host_state_command_uses_only_checked_names():
    cmd = hoststate.command({"units": ["cachesvc", "bad;name"], "mounts": ["/var/log/shop"], "sockets": True, "load": True})
    assert "systemctl show cachesvc -p" in cmd and "bad;name" not in cmd
    assert "df -P -B1 /var/log/shop" in cmd and "ss -Htan" in cmd and "/proc/loadavg" in cmd


# Block devices: lsblk -J and the md lines as a throwaway run printed them (pyite/linux, two 256 MiB loop disks
# named sdb and sdc in /run/pyite-disks/map, a RAID 1 mounted on /srv/data, then sdc marked failed; Dec 25, 2026).
LSBLK = """@@disks
@disk sdb loop0
{   "blockdevices": [      {         "name": "loop0",         "type": "loop",         "size": 268435456,         "fstype": null,         "mountpoint": null,         "children": [            {               "name": "md127",               "type": "raid1",               "size": 267386880,               "fstype": null,               "mountpoint": "/srv/data"            }         ]      }   ]}
@md sdb md127 1 in_sync none
@disk sdc loop1
{   "blockdevices": [      {         "name": "loop1",         "type": "loop",         "size": 268435456,         "fstype": null,         "mountpoint": null,         "children": [            {               "name": "md127",               "type": "raid1",               "size": 267386880,               "fstype": null,               "mountpoint": "/srv/data"            }         ]      }   ]}
@md sdc md127 1 faulty none
"""


def test_block_devices_are_read_into_a_tree_and_raid_state():
    v = hoststate.parse({"disks": ["sdb", "sdc"]}, LSBLK)
    assert v["sdb.tree"] == "sdb 256 MiB loop → md127 255 MiB raid1 /srv/data"
    assert v["sdb.size_mib"] == 256.0 and v["sdb.holders"] == 1 and v["sdb.mounted"] == 1
    assert (v["sdb.md_state"], v["sdb.md_degraded"]) == ("in_sync", 1) and v["sdc.md_state"] == "faulty"
    assert "sdb.md_sync_pct" not in v   # sync_completed "none": nothing to resync


def test_block_device_paths_follow_every_branch_and_a_resync():
    tree = ('{"blockdevices": [{"name": "loop2", "type": "loop", "size": 1073741824, "children": ['
            '{"name": "loop2p1", "type": "part", "size": 536870912, "fstype": "xfs", "mountpoints": ["/srv/a"]},'
            '{"name": "office-crypt", "type": "crypt", "size": 520093696, "children": ['
            '{"name": "vgsafe-docs", "type": "lvm", "size": 104857600, "fstype": "ext4", "mountpoint": null}]}]}]}')
    v = hoststate.parse({"disks": ["sdd"]}, f"@@disks\n@disk sdd loop2\n{tree}\n@md sdd md126 0 spare 2048/8192\n")
    assert v["sdd.tree"].split("\n") == ["sdd 1.0 GiB loop → sdd1 512 MiB part xfs /srv/a",
                                          "sdd 1.0 GiB loop → office-crypt 496 MiB crypt → vgsafe-docs 100 MiB lvm ext4"]
    assert v["sdd.holders"] == 2 and v["sdd.mounted"] == 1 and v["sdd.md_sync_pct"] == 25.0 and v["sdd.md_state"] == "spare"
    assert hoststate.parse({"disks": ["sdd"]}, "@@disks\n@disk sdd sdd\n\n") == {}   # a disk lsblk doesn't know


def test_block_device_names_are_checked_and_listed():
    assert hoststate.validate({"disks": ["sdb", "md127"]}, "w") == []
    assert "disks is a list" in "\n".join(hoststate.validate({"disks": ["/dev/sdb"]}, "w") + hoststate.validate({"disks": ["$(x)"]}, "w"))
    assert {"sdb.tree", "sdb.md_degraded", "sdb.mounted"} <= hoststate.names({"disks": ["sdb"]})
    cmd = hoststate.command({"disks": ["sdb", "bad;x"]})
    assert "lsblk -J -b" in cmd and "for d in sdb;" in cmd and "bad;x" not in cmd and "/run/pyite-disks/map" in cmd


# ---------------------------------------------------------------- a run, and the Live endpoint, on a fake lab
@pytest.fixture
def fake(monkeypatch, tmp_path):
    lab = lab_with(dns(seconds=3, steps=[{"id": "flush", "at": 0, "node": "resolver", "cmd": "echo flushed", "label": "cache emptied"}],
                       probes=dns()["probes"] + [{"id": "srv", "label": "resolver", "node": "resolver", "every": 1, "count": 2,
                                                  "state": {"units": ["cachesvc"], "load": True}},
                                                 {"id": "after", "node": "client", "at": "end", "cmd": "echo lines=7",
                                                  "metrics": {"lines": {"regex": "lines=(\\d+)"}}}]))
    ran = []
    times = iter([60, 2, 1, 1, 2])

    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd))
        if cmd.startswith("dig"):
            return subprocess.CompletedProcess([], 0, DIG.replace("23 msec", f"{next(times, 1)} msec"), "")
        if "systemctl show" in cmd:
            return subprocess.CompletedProcess([], 0, SYSTEMCTL, "")
        return subprocess.CompletedProcess([], 0, cmd.removeprefix("echo "), "")
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", run)
    lab.ran = ran
    return lab


def test_a_probes_run_end_to_end(fake):
    s = levers.spec(fake)
    job = {"state": "applying", "started": 0}
    measure._work(fake, s, {"delay": 50}, job)
    assert job["state"] == "done", job
    r = measure.results(fake)[-1]
    assert r["kind"] == "probes" and r["seconds"] == 3 and r["values"]["delay"] == 50
    assert ("ns1", "tc qdisc replace dev eth1 root netem delay 50ms") in fake.ran
    assert r["steps"][0]["id"] == "flush" and r["steps"][0]["t"] is not None and r["steps"][0]["out"] == "flushed"
    ask = next(p for p in r["probes"] if p["id"] == "ask")
    assert [x["v"]["query_ms"] for x in ask["samples"]][:2] == [60, 2] and 3 <= len(ask["samples"]) <= 4
    assert all(x["t"] <= 3.2 for x in ask["samples"])             # every run inside the window
    srv = next(p for p in r["probes"] if p["id"] == "srv")
    assert len(srv["samples"]) == 2 and srv["samples"][0]["v"]["cachesvc.mem_mib"] == 40.0
    after = next(p for p in r["probes"] if p["id"] == "after")
    assert after["samples"][0]["v"]["lines"] == 7 and after["samples"][0]["t"] >= 3
    tiles = {t["id"]: t["value"] for t in r["tiles"]}
    assert tiles["first"] == 60 and tiles["cached"] < 5
    assert r["verdict"][0]["say"].startswith("The first answer") and r["chart"]["kind"] == "series"


def test_the_live_endpoint_samples_the_state_probes(monkeypatch, fake):
    code, d = call(monkeypatch, "GET", "/api/labs/basics-dns/hoststate")
    assert code == 200 and [p["id"] for p in d["probes"]] == ["srv"]
    assert d["probes"][0]["v"]["cachesvc.state"] == "active (running)" and d["probes"][0]["v"]["cpus"] == 4
    assert all(not c.startswith("dig") for _, c in fake.ran)          # only host state, never the lab's own probes
    code, d = call(monkeypatch, "GET", "/api/labs/basics-dns/levers")
    assert code == 200 and d["live"] is True and d["measures"] is True and d["workload"] == "probes"
    monkeypatch.setattr(core, "topo_up", lambda lab: False)
    code, d = call(monkeypatch, "GET", "/api/labs/basics-dns/hoststate")
    assert code == 200 and d == {"probes": [], "up": False, "now": d["now"]}


# ---------------------------------------------------------------- the seven plans' needs (platform review item 1)
NEEDS = {
    # Identity P3: after alice is disabled, sign in to every system every few seconds until each refuses
    "identity-access-after-disable": {"seconds": 900, "levers": [
        {"id": "ticket", "label": "Kerberos ticket lifetime", "range": [1, 10], "unit": "min", "default": 10}],
        "steps": [{"id": "disable", "at": 5, "node": "dc1", "cmd": "samba-tool user disable alice", "label": "alice is disabled"}],
        "probes": [{"id": "ssh_krb", "label": "SSH with a ticket", "node": "ws1", "cmd": "ssh -o GSSAPIAuthentication=yes alice@web1 true",
                    "every": 5, "until": "fail", "timeout": 8},
                   {"id": "radius", "label": "RADIUS", "node": "ws1", "cmd": "radtest alice pw radius1 0 testing123",
                    "every": 5, "until": "fail", "ok": {"match": "Access-Accept"}}],
        "tiles": [{"id": "ssh_off", "label": "SSH refused after", "probe": "ssh_krb", "value": "first_fail", "since": "disable", "unit": "s"},
                  {"id": "radius_off", "label": "RADIUS refused after", "probe": "radius", "value": "first_fail", "since": "disable", "unit": "s"}],
        "chart": {"kind": "bars", "tiles": ["ssh_off", "radius_off"], "unit": "s"},
        "verdict": [{"if": "ssh_off is missing", "say": "Kerberos still let alice in when the run ended: her ticket was still valid."},
                    {"if": "ssh_off > radius_off", "say": "Kerberos let alice in for {ssh_off} more; RADIUS refused her after {radius_off}."}]},
    # IT ops "shift": a scripted fault sequence over the window, then the pager's counts
    "itops-shift": {"seconds": 900,
        "steps": [{"at": 30, "node": "r1", "cmd": "ip link set eth1 down"}, {"at": 40, "node": "r1", "cmd": "ip link set eth1 up"},
                  {"at": 300, "node": "web1", "cmd": "fallocate -l 400M /var/tmp/fill"}],
        "probes": [{"id": "pager", "label": "the pager's log", "node": "pager", "at": "end",
                    "cmd": "jq -c '{pages: length, dup: map(select(.dup)) | length, noact: map(select(.action == \"none\")) | length}' /var/log/pager.json",
                    "metrics": {"pages": {"json": "pages"}, "dup": {"json": "dup"}, "noact": {"json": "noact"}}}],
        "tiles": [{"id": "pages", "label": "Pages", "probe": "pager", "metric": "pages", "value": "last", "better": "lower"},
                  {"id": "dup", "label": "Duplicates", "probe": "pager", "metric": "dup", "value": "last"}],
        "verdict": [{"if": "pages < pinned.pages", "say": "{pinned.pages} pages before, {pages} after."}]},
    # IT ops "method": runbook by hand against the workflow; time taken, failures, probe loss
    "itops-method": {"seconds": 120, "levers": [{"id": "method", "label": "Method", "node": "ctl", "default": "hand",
        "choices": [{"value": "hand", "label": "Runbook by hand"}, {"value": "flow", "label": "Workflow"}]}],
        "probes": [{"id": "change", "label": "the change", "node": "ctl", "cmd": "/lab/change.sh {method}", "timeout": 110,
                    "metrics": {"steps": {"count": "^STEP "}, "failed": {"count": "^FAILED "}}},
                   {"id": "loss", "label": "probe", "node": "cli1", "cmd": "ping -q -i 0.01 -w 100 web1",
                    "metrics": {"lost_pct": {"regex": r"(\d+(?:\.\d+)?)% packet loss"}}}],
        "tiles": [{"id": "took", "label": "Time taken", "probe": "change", "metric": "elapsed_ms", "value": "last", "scale": 0.001, "unit": "s"},
                  {"id": "failed", "label": "Steps failed", "probe": "change", "metric": "failed", "value": "last"},
                  {"id": "lost", "label": "Probe loss", "probe": "loss", "metric": "lost_pct", "value": "last", "unit": "%"}]},
    # SD-WAN V2: share of each class's bytes per tunnel from nftables counters, and the path swimlane
    "sdwan-path-share": {"seconds": 30,
        "probes": [{"id": "nft", "label": "edge1's counters", "node": "edge1", "cmd": "nft -j list counters", "every": 1,
                    "metrics": {"voice_t1": {"json": "nftables[*].counter[name=voice_t1].bytes"},
                                "voice_t2": {"json": "nftables[*].counter[name=voice_t2].bytes"}}}],
        "tiles": [{"id": "t1", "label": "Voice on the private line", "probe": "nft", "metric": "voice_t1", "value": "delta", "share_of": ["t1", "t2"]},
                  {"id": "t2", "label": "Voice on broadband", "probe": "nft", "metric": "voice_t2", "value": "delta", "share_of": ["t1", "t2"]}],
        "chart": {"kind": "lanes", "title": "Which tunnel voice used, each second", "probe": "nft", "metrics": ["voice_t1", "voice_t2"],
                  "labels": ["private line", "broadband"]}},
    # SD-WAN V6: curl timing per request
    "sdwan-curl-timing": {"seconds": 20,
        "probes": [{"id": "web", "label": "branch → site via the PoP", "node": "branch", "every": 2,
                    "cmd": "curl -s -o /dev/null -w 'connect=%{time_connect} tls=%{time_appconnect} total=%{time_total}' https://site.lab/",
                    "metrics": {"connect_ms": {"regex": r"connect=([\d.]+)", "scale": 1000}, "total_ms": {"regex": r"total=([\d.]+)", "scale": 1000}}}],
        "tiles": [{"id": "total", "label": "Each request", "probe": "web", "metric": "total_ms", "value": "avg", "unit": "ms", "better": "lower"}],
        "chart": {"kind": "series", "probe": "web", "metrics": ["connect_ms", "total_ms"], "unit": "ms"}},
    # Observability: walk time, records per transfer and delay to the first record, time to page
    "obs-walk-records-page": {"seconds": 240, "levers": [{"id": "reps", "label": "max-repetitions", "range": [1, 50], "default": 10}],
        "steps": [{"id": "xfer", "at": 0, "node": "cli1", "cmd": "iperf3 -c web1 -t 180 >/dev/null"}],
        "probes": [{"id": "walk", "label": "snmpbulkwalk", "node": "nms", "cmd": "snmpbulkwalk -v2c -c lab -Cr{reps} core IF-MIB::ifTable",
                    "metrics": {"rows": {"count": "^IF-MIB::"}}},
                   {"id": "first_rec", "label": "collector", "node": "nms", "every": 1, "until": "ok",
                    "cmd": "nfdump -R /var/cache/nfdump -q -c 1 'proto tcp and port 5201'", "ok": {"match": "\\S"}},
                   {"id": "records", "label": "records", "node": "nms", "at": "end", "cmd": "nfdump -R /var/cache/nfdump -q 'port 5201' | wc -l",
                    "metrics": {"n": {"regex": r"(\d+)"}}},
                   {"id": "am", "label": "Alertmanager", "node": "nms", "every": 5, "until": "ok",
                    "cmd": "curl -s localhost:9093/api/v2/alerts", "ok": {"match": "FastBurn"}}],
        "tiles": [{"id": "walk_s", "label": "Walk time", "probe": "walk", "metric": "elapsed_ms", "value": "last", "scale": 0.001, "unit": "s"},
                  {"id": "first_record", "label": "First record after", "probe": "first_rec", "value": "first_ok", "since": "xfer", "unit": "s"},
                  {"id": "per_transfer", "label": "Records per transfer", "probe": "records", "metric": "n", "value": "last"},
                  {"id": "paged", "label": "Time to page", "probe": "am", "value": "first_ok", "unit": "s"}]},
    # Kubernetes: request latency from a load tool's JSON, and the node's memory from its cgroups (host state)
    "k8s-latency": {"seconds": 60, "levers": [{"id": "mode", "label": "Mesh", "node": "k1", "default": "sidecar",
        "choices": [{"value": "sidecar", "cmd": "true"}, {"value": "ambient", "cmd": "true"}]}],
        "probes": [{"id": "load", "label": "fortio", "node": "cli1", "cmd": "fortio load -json - -qps 100 -t 30s http://app.lab/",
                    "metrics": {"p50_ms": {"json": "DurationHistogram.Percentiles[Percentile=50].Value", "reduce": "max", "scale": 1000},
                                "p99_ms": {"json": "DurationHistogram.Percentiles[Percentile=99].Value", "reduce": "max", "scale": 1000}}},
                   {"id": "node", "label": "k1", "node": "k1", "every": 2, "state": {"units": ["k3s"], "load": True}}],
        "tiles": [{"id": "p99", "label": "99th percentile", "probe": "load", "metric": "p99_ms", "value": "last", "unit": "ms", "better": "lower"},
                  {"id": "mem", "label": "k3s memory, peak", "probe": "node", "metric": "k3s.mem_mib", "value": "max", "unit": "MiB"}],
        "verdict": [{"if": "p99 > pinned.p99", "say": "The 99th percentile went from {pinned.p99} to {p99} with {lever.mode}."}]},
}


@pytest.mark.parametrize("name", sorted(NEEDS))
def test_each_plans_need_is_expressible(name):
    assert levers.validate(lab_with({"workload": "probes", **NEEDS[name]})) == []

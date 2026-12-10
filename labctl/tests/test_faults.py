"""The viewer's fault probe: reading ping -D output into downtime and loss (faults.measure)."""
from pyite import faults


def lines(times_seqs, sent):
    out = [f"[{t:.6f}] 64 bytes from 10.2.10.12: icmp_seq={s} ttl=60 time=0.3 ms" for t, s in times_seqs]
    out.append(f"{sent} packets transmitted, {len(times_seqs)} received, x% packet loss, time 9000ms")
    return out


def ping(start, n, skip=()):
    """n pings 10 ms apart from `start`; those whose seq is in `skip` got no reply."""
    return [(start + i * 0.01, i + 1) for i in range(n) if i + 1 not in skip]


def test_reroute_gap_is_the_downtime():
    lost = set(range(101, 121))            # 20 probes lost right after the fault at t=1.0
    r = faults.measure(lines(ping(0.0, 300, lost), 300), t_fault=1.0, t_end=3.0)
    assert r["back"] and r["lost"] == 20 and r["first_lost"] == 101 and r["runs"] == [[101, 120]]
    assert r["down_s"] == 0.21                # the last answer before the gap (0.99) to the first after (1.20)
    assert r["stopped_at"] < 1.0 < r["back_at"]


def test_downtime_follows_the_pace_ping_kept():
    """Asked for 100 a second, ping manages about 92 in the lab: a 2 s outage is 184 lost probes, which
    times 10 ms would say 1.84 s (#88). The answers' own times on either side say 2 s."""
    step = 1 / 92
    pts = [(i * step, i + 1) for i in range(92 * 6) if not 92 <= i < 92 + 184]
    r = faults.measure(lines(pts, 92 * 6), t_fault=1.0, t_end=6.0)
    assert r["lost"] == 184
    assert abs(r["down_s"] - 185 * step) < 0.002 and r["down_s"] > 2.0


def test_gap_from_the_first_probe_is_counted_at_the_real_pace():
    """No answer before the gap to time it from: the lost probes count at the pace the answers show."""
    step = 1 / 92
    pts = [(i * step, i + 1) for i in range(92 * 3) if i >= 46]
    r = faults.measure(lines(pts, 92 * 3), t_fault=-1.0, t_end=3.0)
    assert r["stopped_at"] is None and r["down_s"] == round(46 * step, 3)
    assert faults.pace({}) == faults.INTERVAL


def test_probe_is_a_count_not_a_deadline(monkeypatch):
    """ping -w exits at the first ICMP error (a router's "Destination Net Unreachable" while it has no
    route), which would end the probe mid-outage (#87): the probe sends a count instead."""
    seen = []

    def popen(argv, **kw):
        seen.append(argv)
        raise OSError("no docker here")

    monkeypatch.setattr(faults.subprocess, "Popen", popen)
    lab = type("L", (), {"container": lambda self, n: f"clab-x-{n}"})()
    rec = {"node": "h1", "dst": "10.0.0.2"}
    faults._run_probe(lab, rec, lambda: None, 6.0)
    argv = seen[0]
    assert "-w" not in argv and argv[argv.index("-c") + 1] == str(faults.probes(faults.PRE + 6.0)) == "700"
    assert rec["state"] == "error"


def test_no_gap_means_no_downtime():
    r = faults.measure(lines(ping(0.0, 300), 300), t_fault=1.0, t_end=3.0)
    assert r["back"] and r["down_s"] == 0.0 and r["lost"] == 0


def test_never_back():
    r = faults.measure(lines(ping(0.0, 100), 700), t_fault=1.0, t_end=7.0)
    assert not r["back"] and r["down_s"] == 6.0 and r["lost"] == 600


def test_scattered_losses_are_counted_but_are_no_outage():
    r = faults.measure(lines(ping(0.0, 300, {150, 170, 190}), 300), t_fault=1.0, t_end=3.0)
    assert r["lost"] == 3 and r["down_s"] == 0.0 and len(r["runs"]) == 3
    assert r["brief"]["probes"] == 1 and r["brief"]["stopped_at"] < r["brief"]["back_at"]


def test_probes_in_flight_at_the_deadline_are_not_lost():
    r = faults.measure(lines(ping(0.0, 297), 300), t_fault=1.0, t_end=3.0)
    assert r["lost"] == 0 and r["sent"] == 297


def test_unreachable_errors_are_not_replies():
    """A router with no route answers "From x icmp_seq=N Destination Net Unreachable": that is no reply."""
    out = lines(ping(0.0, 100), 300)
    out[-1:-1] = [f"[{1.0 + i * 0.01:.6f}] From 192.168.1.1 icmp_seq={101 + i} Destination Net Unreachable" for i in range(200)]
    r = faults.measure(out, t_fault=1.0, t_end=3.0)
    assert not r["back"] and r["received"] == 100

"""TCP connections for the viewer's ladder (conversations.py), from hand-built frames."""
import struct
import types

from pyite import conversations as cv
from pyite import history

C, S = ("192.168.1.10", 51514), ("192.168.2.10", 80)
ISN_C, ISN_S = 3_000_000_000, 4_294_967_000      # the server's wraps past 2**32


def frame(src, dst, flags, seq, ack=0, win=64240, payload=0, opts=b"", ce=False):
    bits = {"FIN": 1, "SYN": 2, "RST": 4, "PSH": 8, "ACK": 16, "ECE": 64}
    fl = sum(bits[f] for f in flags)
    opts += b"\x00" * (-len(opts) % 4)
    tcp = struct.pack("!HHIIHHHH", src[1], dst[1], seq % 2 ** 32, ack % 2 ** 32, ((20 + len(opts)) // 4) << 12 | fl, win, 0, 0) + opts
    ip = struct.pack("!BBHHHBBH4s4s", 0x45, 3 if ce else 0, 20 + len(tcp) + payload, 0, 0, 64, 6, 0,
                     bytes(map(int, src[0].split("."))), bytes(map(int, dst[0].split("."))))
    return b"\xaa" * 6 + b"\xbb" * 6 + b"\x08\x00" + ip + tcp + b"x" * min(payload, 20)   # cut, as snaplen does


SYN_OPTS = b"\x02\x04\x05\xb4" + b"\x04\x02" + b"\x08\x0a" + struct.pack("!II", 1, 0) + b"\x01\x03\x03\x07"
SYNACK_OPTS = b"\x02\x04\x05\xb4" + b"\x04\x02" + b"\x01\x03\x03\x09"


def handshake_and_close():
    """SYN, SYN-ACK, ACK; a request; the reply's second segment lost and resent after a duplicate
    ACK; the client closes."""
    T = [
        (0.000, C, S, ["SYN"], ISN_C, 0, 64240, 0, SYN_OPTS),
        (0.041, S, C, ["SYN", "ACK"], ISN_S, ISN_C + 1, 65160, 0, SYNACK_OPTS),
        (0.042, C, S, ["ACK"], ISN_C + 1, ISN_S + 1, 502, 0, b""),
        (0.043, C, S, ["PSH", "ACK"], ISN_C + 1, ISN_S + 1, 502, 78, b""),
        (0.084, S, C, ["ACK"], ISN_S + 1, ISN_C + 79, 509, 1448, b""),
        (0.085, S, C, ["ACK"], ISN_S + 2897, ISN_C + 79, 509, 1448, b""),     # 1449..2896 was lost
        (0.086, C, S, ["ACK"], ISN_C + 79, ISN_S + 1449, 502, 0, b""),
        (0.087, C, S, ["ACK"], ISN_C + 79, ISN_S + 1449, 502, 0, b""),
        (0.300, S, C, ["PSH", "ACK"], ISN_S + 1449, ISN_C + 79, 509, 1448, b""),   # resent
        (0.301, C, S, ["ACK"], ISN_C + 79, ISN_S + 4345, 502, 0, b""),
        (0.400, C, S, ["FIN", "ACK"], ISN_C + 79, ISN_S + 4345, 502, 0, b""),
        (0.441, S, C, ["FIN", "ACK"], ISN_S + 4345, ISN_C + 80, 509, 0, b""),
        (0.442, C, S, ["ACK"], ISN_C + 80, ISN_S + 4346, 502, 0, b""),
    ]
    return [(100 + t, cv.tcp_segment(frame(a, b, f, sq, ak, w, pl, op))) for t, a, b, f, sq, ak, w, pl, op in T]


def test_tcp_segment_decodes_header_and_options():
    s = cv.tcp_segment(frame(C, S, ["SYN"], ISN_C, opts=SYN_OPTS))
    assert (s["src"], s["sport"], s["dst"], s["dport"]) == (*C, *S)
    assert s["flags"] == ["SYN"] and s["seq"] == ISN_C and s["len"] == 0
    assert s["opts"] == {"mss": 1460, "sack_ok": True, "ts": [1, 0], "wscale": 7}
    assert cv.tcp_segment(frame(C, S, ["ACK"], 1, payload=1448))["len"] == 1448    # from the IP header, not the cut frame
    assert cv.tcp_segment(b"\x00" * 14 + b"\x45") is None


def test_one_connection_end_to_end():
    [c] = cv.build({"client:eth1--r1:eth1": handshake_and_close()}, {"192.168.1.10": "client", "192.168.2.10": "server"})
    assert c["client"] == {"addr": C[0], "port": C[1], "node": "client"} and c["server"]["node"] == "server"
    assert c["state"] == "closed" and c["closed_by"] == "client" and c["handshake_seen"]
    assert c["isn"] == {"client": ISN_C, "server": ISN_S}
    assert c["wscale"] == [7, 9] and c["options"]["client"]["mss"] == 1460
    assert c["rtt_ms"] == 41.0
    assert c["retransmissions"] == 1 and c["duplicate_acks"] == 1      # the first ACK of 1449 is the normal one
    assert c["bytes"] == {"client": 78, "server": 4344}
    seg = c["segments"]
    assert [x["seq"] for x in seg[:3]] == [0, 0, 1] and seg[1]["ack"] == 1           # relative, across the wrap
    assert seg[1]["raw_seq"] == ISN_S
    assert seg[0]["win"] == 64240 and seg[2]["win"] == 502 << 7 and seg[4]["win"] == 509 << 9   # scaled after the SYNs
    assert seg[8]["notes"] == ["retransmission"] and seg[7]["notes"] == ["duplicate ACK 1"] and seg[6]["notes"] == []
    st = [(x["side"], x["state"]) for x in c["states"]]
    assert st == [("client", "SYN-SENT"), ("server", "SYN-RECEIVED"), ("client", "ESTABLISHED"), ("server", "ESTABLISHED"),
                  ("client", "FIN-WAIT-1"), ("server", "CLOSE-WAIT"), ("server", "LAST-ACK"), ("client", "FIN-WAIT-2"),
                  ("server", "CLOSED"), ("client", "TIME-WAIT")]
    assert c["final"] == {"client": "TIME-WAIT", "server": "CLOSED"}


def test_client_side_link_only_and_reset():
    segs = handshake_and_close()
    later = [(t + 0.01, s) for t, s in segs]           # the same segments, seen later on the server's link
    rst = [(200.0, cv.tcp_segment(frame(C, S, ["SYN"], 5))), (200.001, cv.tcp_segment(frame(S, C, ["RST", "ACK"], 0, 6)))]
    conns = cv.build({"client-link": segs + rst, "server-link": later})
    assert [c["link"] for c in conns] == ["client-link", "client-link"]
    assert conns[0]["segments_total"] == len(segs)                     # the reused ports start a new connection
    assert conns[1]["state"] == "reset" and conns[1]["reset_by"] == "server"


def test_joined_mid_connection():
    segs = handshake_and_close()[3:]
    [c] = cv.build({"l": segs})
    assert not c["handshake_seen"] and c["client"]["port"] == C[1]     # the higher port is the client
    assert c["segments"][0]["seq"] == 1


def test_parse_pcap_reads_the_recorders_ring(tmp_path):
    from pyite.recorder import Ring
    r = Ring(tmp_path / "conv.pcap", 1, 2, 128)
    fr = frame(C, S, ["SYN"], ISN_C, opts=SYN_OPTS)
    r.write(fr, 1700000000.25, len(fr))
    r.close()
    [(t, got)] = cv.parse_pcap((tmp_path / "conv.pcap0").read_bytes())
    assert abs(t - 1700000000.25) < 1e-6 and got == fr


def test_only_timeline_labs_record_connections():
    nodes = {"client": {"kind": "host"}, "r1": {"kind": "frr"}, "r2": {"kind": "frr"}}
    links = [types.SimpleNamespace(a="client", b="r1", id="c"), types.SimpleNamespace(a="r1", b="r2", id="w")]
    lab = types.SimpleNamespace(data={"views": [{"timeline": "tcp"}, "path"]}, nodes=nodes, links=links)
    assert history.view_kinds(lab) == {"timeline", "path"}
    assert [l.id for l in history.conv_links(lab)] == ["c"]
    lab.data = {}
    assert history.conv_links(lab) == []


def test_server_closes_with_data_in_its_fin():
    """An HTTP server sends its last bytes in the FIN (seen in tcp-connections-handshake)."""
    T = [(0.0, C, S, ["SYN"], ISN_C, 0, 0), (0.040, S, C, ["SYN", "ACK"], ISN_S, ISN_C + 1, 0),
         (0.041, C, S, ["ACK"], ISN_C + 1, ISN_S + 1, 0), (0.042, C, S, ["PSH", "ACK"], ISN_C + 1, ISN_S + 1, 76),
         (0.081, S, C, ["PSH", "ACK"], ISN_S + 1, ISN_C + 77, 186),
         (0.082, S, C, ["FIN", "PSH", "ACK"], ISN_S + 187, ISN_C + 77, 18),
         (0.120, C, S, ["FIN", "ACK"], ISN_C + 77, ISN_S + 206, 0), (0.160, S, C, ["ACK"], ISN_S + 206, ISN_C + 78, 0)]
    [c] = cv.build({"l": [(t, cv.tcp_segment(frame(a, b, f, sq, ak, payload=pl))) for t, a, b, f, sq, ak, pl in T]})
    assert c["closed_by"] == "server" and c["state"] == "closed" and c["bytes"] == {"client": 76, "server": 204}
    assert c["final"] == {"client": "CLOSED", "server": "TIME-WAIT"}
    assert [x["state"] for x in c["states"] if x["side"] == "server"][-3:] == ["FIN-WAIT-1", "FIN-WAIT-2", "TIME-WAIT"]


def test_sack_blocks_are_relative_to_the_other_side():
    sack = b"\x01\x01\x05\x0a" + struct.pack("!II", ISN_C + 1449, ISN_C + 2897)
    segs = handshake_and_close()[:3] + [(100.05, cv.tcp_segment(frame(S, C, ["ACK"], ISN_S + 1, ISN_C + 1, opts=sack)))]
    [c] = cv.build({"l": segs})
    o = c["segments"][-1]["opts"]
    assert o["sack"] == [[1449, 2897]] and o["raw_sack"] == [[ISN_C + 1449, ISN_C + 2897]]


def upload(rtt=0.040, n=40, lose=(), win=200):
    """A client upload on the client's link: segments every 2 ms, each ACKed one round trip later. A
    segment in `lose` never arrives: the server repeats its ACK until it is resent 3 ms after the last
    duplicate."""
    segs = handshake_and_close()[:3]
    t, ev, nxt = 100.1, [], 1
    pending = []
    for k in range(n):
        seq = 1 + 1448 * k
        ev.append((t, C, S, ["ACK"], ISN_C + seq, ISN_S + 1, 1448, 502))
        if k not in lose:
            pending.append((t + rtt, seq + 1448))
        t += 0.002
    acked = 1
    for ta, end in pending:
        missing = next((1 + 1448 * k for k in lose if 1 + 1448 * k >= acked and 1 + 1448 * k < end), None)
        ev.append((ta, S, C, ["ACK"], ISN_S + 1, ISN_C + (missing or end), 0, win))
        acked = missing or end
    for k in lose:
        ev.append((max(e[0] for e in ev) + 0.003, C, S, ["ACK"], ISN_C + 1 + 1448 * k, ISN_S + 1, 1448, 502))
    segs += [(ts, cv.tcp_segment(frame(a, b, f, sq, ak, w, pl))) for ts, a, b, f, sq, ak, pl, w in ev]
    return segs


def test_performance_of_an_upload():
    [c] = cv.build({"client-link": upload()})
    p = c["perf"]
    assert p["side"] == "client" and c["perf_link"] == "client-link"
    st = p["stats"]
    assert 39.5 < st["rtt_min_ms"] < 40.5 and st["rtt_max_ms"] < 41.5 and st["jitter_ms"] < 0.5   # 41 ms: the SYN's
    assert st["bytes_acked"] == 40 * 1448
    assert len(p["goodput_mbit"]) == len(p["in_flight"]) == len(p["rtt_ms"]) <= cv.MAX_BINS
    assert 20 * 1448 <= max(p["in_flight"]) <= 21 * 1448   # 40 ms of 2 ms sends outstanding at once
    assert p["rwnd"][-1] == 200 << 9                     # the server's window scale
    assert st["bdp_bytes"] > 0


def test_loss_shows_and_gives_no_round_trip():
    [c] = cv.build({"client-link": upload(lose=(10,))})
    p = c["perf"]
    assert len(p["retransmissions_ms"]) == 1 and len(p["duplicate_acks_ms"]) >= 3
    assert p["stats"]["rtt_max_ms"] < 41.5             # Karn: the resent segment's long wait is not a round trip


def windowed(window_segs, n=400, gap=0.002, prop=0.040):
    """A client upload that always keeps the server's whole window out, through a bottleneck that passes
    one segment per `gap`: each segment is ACKed `prop` after it leaves the bottleneck. A window under
    the pipe (prop / gap segments) sets the rate; one over it fills the bottleneck's queue instead."""
    segs = handshake_and_close()[:3]
    win = -(-window_segs * 1448 // 512)              # the server's window scale is 9
    sends, acks, ev, free = [], [], [], 100.1
    for k in range(n):
        t = 100.1 if k < window_segs else acks[k - window_segs]      # room again once a window-old one is ACKed
        sends.append(t)
        free = max(free, t) + gap                    # leaves the bottleneck
        acks.append(free + prop)
        ev.append((t, C, S, ISN_C + 1 + 1448 * k, ISN_S + 1, 1448, 502))
        ev.append((acks[k], S, C, ISN_S + 1, ISN_C + 1 + 1448 * (k + 1), 0, win))
    ev.sort(key=lambda e: e[0])
    return segs + [(t, cv.tcp_segment(frame(a, b, ["ACK"], sq, ak, w, pl))) for t, a, b, sq, ak, pl, w in ev]


def test_full_window_under_the_pipe_sets_the_rate():
    """#551: a window smaller than rate × round trip is what holds the sender back."""
    st = cv.build({"client-link": windowed(10)})[0]["perf"]["stats"]
    assert st["window_limited"] > 0.9
    assert 0.8 < st["rwnd_limited_avg"] / st["pipe_bytes"] < 1.3     # in flight = window = the pipe at this rate
    assert st["goodput_mbit"] < 3.5                                    # 10 segments per ~42 ms, not the 5.8 line rate


def test_full_window_over_the_pipe_only_fills_the_queue():
    """#551 (tcp-network-conditions Part 1): Linux calls it rwnd-limited, but the link runs at its rate and
    the rest of the window waits in the queue, so the round trip grows and the window is 3× the pipe."""
    st = cv.build({"client-link": windowed(60)})[0]["perf"]["stats"]
    assert st["window_limited"] > 0.8                                 # all but the last window draining
    assert st["rwnd_limited_avg"] > 1.5 * st["pipe_bytes"]
    assert 5.3 < st["goodput_mbit"] < 6.0   # 1448 B per 2 ms, the bottleneck's rate, less the first round trip (#627)
    assert st["rtt_max_ms"] > 100 and st["rtt_min_ms"] < 45


def test_window_limited_bursts_over_a_long_round_trip_count_the_waits():
    """#627 (tcp-network-conditions Part 6, Run A): a sender with a small window and a 400 ms round trip sends
    a burst, then waits for ACKs with nothing on the wire. Those quiet bins are part of the transfer, so the
    goodput is the window per round trip, not twice it."""
    p = cv.build({"client-link": windowed(10, n=200, gap=0.0005, prop=0.4)})[0]["perf"]
    want = 10 * 1448 * 8 / 0.405 / 1e6                                  # 10 segments per ~405 ms
    assert 0.8 * want < p["stats"]["goodput_mbit"] < 1.2 * want
    assert min(p["in_flight"][1:-2]) > 0                               # data stays outstanding between bursts


def test_performance_from_the_link_nearest_the_sender():
    """The ladder comes from the link that saw the connection first; the series from the link nearest the
    data's sender. Here the server's link (20 ms away) also recorded the upload: the series stay on the
    client's link, where the client's segments appear first."""
    up = upload()
    far = [(t + 0.020 if s["sport"] != 80 else t - 0.020, s) for t, s in up]
    [c] = cv.build({"server-link": far, "client-link": up})
    assert c["link"] == "client-link" and c["perf"]["side"] == "client" and c["perf_link"] == "client-link"
    assert 39.5 < c["perf"]["stats"]["rtt_min_ms"] < 40.5
    [fc] = cv.build({"server-link": far})             # measured far from the sender: the round trip shrinks
    assert fc["perf"]["stats"]["rtt_min_ms"] < 1

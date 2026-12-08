"""recorder.Ring: the pcap ring files the history reader (tshark) reads, named and rotated as tcpdump -C/-W."""
import struct

from pyite.recorder import Ring


def records(path):
    b = path.read_bytes()
    magic, _, _, _, _, snap, linktype = struct.unpack_from("IHHiIII", b)
    out, o = [], 24
    while o < len(b):
        sec, nsec, incl, orig = struct.unpack_from("IIII", b, o)
        out.append((sec + nsec / 1e9, b[o + 16:o + 16 + incl], orig))
        o += 16 + incl
    return magic, snap, linktype, out


def test_ring_writes_nanosecond_ethernet_pcap(tmp_path):
    r = Ring(tmp_path / "cp.pcap", 1, 4, 262144)
    r.write(b"\x01" * 60, 1796000000.123456789, 60)
    r.write(b"\x02" * 64, 1796000001.5, 1514)   # truncated to the snap length: full length kept
    r.close()
    magic, snap, linktype, recs = records(tmp_path / "cp.pcap0")
    assert (magic, snap, linktype) == (0xA1B23C4D, 262144, 1)
    assert [len(x[1]) for x in recs] == [60, 64] and recs[1][2] == 1514
    assert abs(recs[0][0] - 1796000000.123456789) < 1e-6


def test_ring_rotates_and_overwrites_the_oldest(tmp_path):
    r = Ring(tmp_path / "data.pcap", 1, 2, 128)
    r.limit = 200                      # small files for the test
    for i in range(12):
        r.write(bytes([i]) * 100, 1796000000 + i, 100)
    r.close()
    files = sorted(p.name for p in tmp_path.iterdir())
    assert files == ["data.pcap0", "data.pcap1"]
    newest = max(records(tmp_path / f)[3][-1][1][0] for f in files)
    assert newest == 11

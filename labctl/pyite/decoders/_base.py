"""What a protocol descriptor holds (decoders/__init__.py reads one per protocol module)."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable


@dataclass(frozen=True)
class Ladder:
    """A request/reply protocol's exchanges as a ladder (exchanges.py, `views: [timeline: <name>]`).

    name, how: the viewer's tab text and its hint for making traffic (viewer-ladder.js)
    fields:    tshark fields read from the rings, besides exchanges.COMMON
    filter:    tshark display filter: this protocol's packets in a ring that holds every control protocol
    gap:       seconds of quiet that start a new exchange
    parse:     one tshark row -> a list of messages (dicts: dkey, xkey, label, kind, fields, data)
    group:     (messages, Names) -> exchanges; words: plain words per message; pills: summary chips;
    title:     one exchange's title
    aggregator: what tshark puts between a field's occurrences (-E aggregator)
    """
    name: str
    how: str
    fields: list
    filter: str
    gap: float
    parse: Callable
    group: Callable
    words: Callable
    pills: Callable
    title: Callable
    aggregator: str = ","      # tshark -E aggregator: what joins a field's occurrences; "\x1e" where values hold commas (DNs)


@dataclass(frozen=True)
class Stream:
    """A one-way bulk stream (syslog, IPFIX): counters and charts instead of a ladder (streams.py).

    name:    the tab text
    fields:  tshark fields read from the bulk ring
    filter:  tshark display filter
    record:  one tshark row -> a list of records (dicts: sender, kind, size, plus the protocol's own keys)
    tiles:   (records, window) -> [{label, value, tip?}]: the counters
    series:  the record key a chart splits its lines by (sender by default)
    decode_as: tshark -d rules the stream's reads need
    columns: [(record key, heading)]: the newest-records table in the Streams pane (viewer-streams.js)
    how:     how a learner makes some of its traffic, for the pane's empty state (may hold <code>)
    """
    name: str
    fields: list
    filter: str
    record: Callable
    tiles: Callable
    series: str = "sender"
    decode_as: list = field(default_factory=list)
    aggregator: str = "\x1e"   # what joins a field's occurrences: syslog text and DNs hold commas
    columns: list = field(default_factory=list)
    how: str = ""


@dataclass(frozen=True)
class Descriptor:
    """One protocol, in one place.

    name:          the protocol's id (frame.protocols name where it has one), lower case
    title:         how the platform writes it (BGP, IS-IS)
    udp, tcp, ip:  {port or IP protocol number: (frame.protocols name, Protocol column)} for the live
                   header parser (pktparse.py); the names tshark gives the same packets
    capture:       BPF clauses the flow-history recorder records (history.CP_FILTER or BULK_FILTER)
    ring:          "cp": the small control-plane ring; "bulk": a ring of its own for one-way streams
    control:       frame.protocols names flows.classify counts as control plane
    control_ports: TCP/UDP ports flows.classify counts as control plane
    pdu_fields:    tshark fields the live show-card decoder reads (pdu.FIELDS)
    pdu:           [(frame.protocols name, summary function, rank)]: lowest rank wins when a packet has several
    ladder:        a Ladder, for request/reply protocols
    stream:        a Stream, for one-way bulk protocols
    presets:       the capture presets of labctl/ui/protocols.yaml for it (checked by the tests)
    secrets:       tshark fields that hold secrets: never read, never shown (a test checks no field list has them)
    redact:        regular expressions for lines of a full decode (tshark -V) that show a secret; History's packet
                   decode prints their first group, then "(not shown)"
    decode_as:     tshark -d rules for ports tshark names otherwise (core.DECODE_AS)
    """
    name: str
    title: str
    udp: dict = field(default_factory=dict)
    tcp: dict = field(default_factory=dict)
    ip: dict = field(default_factory=dict)
    capture: list = field(default_factory=list)
    ring: str = "cp"
    control: list = field(default_factory=list)
    control_ports: list = field(default_factory=list)
    pdu_fields: list = field(default_factory=list)
    pdu: list = field(default_factory=list)
    ladder: Ladder | None = None
    stream: Stream | None = None
    presets: list = field(default_factory=list)
    secrets: list = field(default_factory=list)
    redact: list = field(default_factory=list)
    decode_as: list = field(default_factory=list)

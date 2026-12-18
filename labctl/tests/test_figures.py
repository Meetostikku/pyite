"""```figure lint (ICD §6.6): labctl validate makes the same checks labctl/ui/figure.js does."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite.core import figure_errors, figure_lint

UI = Path(__file__).resolve().parents[1] / "ui" / "figure.js"

IPV4 = """type: header
title: IPv4 header
fields:
  - {name: Version, bits: 4, value: 4}
  - {name: IHL, bits: 4}
  - {name: DSCP, bits: 6}
  - {name: ECN, bits: 2}
  - {name: Total Length, bits: 16}
  - {name: Options, bits: var}
"""
STACK = """type: stack
title: Router on a stick
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4, bytes: 20, group: packet}
hops:
  - {at: "pc1 → sw1", values: {IPv4: TTL 64}, drop: [802.1Q tag]}
  - {at: "sw1 → r1", values: {802.1Q tag: VID 10, IPv4: TTL 64}}
"""


def test_good_figures_pass():
    assert figure_errors(IPV4) == []
    assert figure_errors(STACK) == []


@pytest.mark.parametrize("src, want", [
    ("type: pie\ntitle: x\n", "not one of header, stack, labels, address"),
    ("type: header\nfields: [{name: A, bits: 8}]\n", "needs a title"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 7}]\n", "7 bits, not whole bytes"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 8, bytes: 1}]\n", "bits or bytes"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: lots}]\n", "must be a whole number"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 8, colour: red}]\n", "unknown key 'colour'"),
    ("type: header\ntitle: t\nfields: [{name: TPID, bits: 16, value: 0x8100}]\n", "hex value must be quoted"),
    ("type: header\ntitle: t\nwidth: 24\nfields: [{name: A, bits: 8}]\n", "width is 8, 16 or 32"),
    ("type: stack\ntitle: t\nlayers: [{name: A}]\nhops: [{at: x, values: {B: 1}}]\n", "'B', which is not a layer"),
    ("type: stack\ntitle: t\nlayers: [{name: A}, {name: A}]\n", "share a name"),
    ("type: header\ntitle: [unclosed\n", "not valid YAML"),
])
def test_bad_figures_fail(src, want):
    assert any(want in e for e in figure_errors(src)), figure_errors(src)


def test_lint_finds_blocks_in_a_readme():
    text = f"# T\n\n```figure\n{IPV4}```\n\nprose\n\n```figure\ntype: header\ntitle: t\nfields: [{{name: A, bits: 3}}]\n```\n"
    errs = figure_lint(text)
    assert len(errs) == 1 and errs[0].startswith("README: figure 2:")


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_renderer_draws_what_the_lint_passes():
    import yaml
    js = f"""const F=require({json.dumps(str(UI))});
for (const s of {json.dumps([yaml.safe_load(IPV4), yaml.safe_load(STACK)])}) {{
  const svg=F.svg(s); if(!svg.startsWith("<svg")) throw new Error("no svg"); }}
try {{ F.svg({{type:"header",title:"t",fields:[{{name:"A",bits:3}}]}}); process.exit(3); }} catch(e) {{}}
console.log("ok")"""
    r = subprocess.run(["node", "-e", js], capture_output=True, text=True)
    assert r.returncode == 0 and r.stdout.strip() == "ok", r.stderr


def test_note_key_passes_the_lint():
    assert figure_errors('type: header\ntitle: A DHCP message\nnote: "Layout from RFC 2131 §2."\nfields: [{name: A, bits: 8}]\n') == []
    assert figure_errors('type: stack\ntitle: t\nnote: "Encapsulation from RFC 2784."\nlayers: [{name: A}]\n') == []


def _node(js: str) -> str:
    r = subprocess.run(["node", "-e", f"const F=require({json.dumps(str(UI))});\n{js}"], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_long_fields_are_drawn_short_and_later_rows_stay_aligned():
    # 4 bytes, then a 64-byte field (16 whole rows), then a 4-byte field: the big one is drawn 2 rows
    # high with break marks and its size, so the last field sits on row 3 (rows 0, 1-2, 3)
    out = json.loads(_node("""
const spec = {type: "header", title: "t", fields: [
  {name: "First", bits: 32}, {name: "Server Host Name", short: "sname", bytes: 64}, {name: "After", bits: 32}]};
const svg = F.svg(spec);
const rects = [...svg.matchAll(/<rect class="fig-f" x="([\\d.]+)" y="([\\d.]+)" width="([\\d.]+)" height="([\\d.]+)"/g)].map(m => m.slice(1).map(Number));
const cut = [...svg.matchAll(/<path class="fig-f" d="(M[^"]*Z)"/g)].map(m => m[1]);
console.log(JSON.stringify({svg, rects, cut}));"""))
    svg, rects, cut = out["svg"], out["rects"], out["cut"]
    assert len(rects) == 2 and len(cut) == 1, svg
    (x0, y0, _, h0), (_, y2, _, h2) = rects
    assert h0 == h2 == 40                            # one row each
    ys = [float(v) for v in __import__("re").findall(r"[ML][\d.]+,([\d.]+)", cut[0])]
    assert min(ys) == y0 + 40 and max(ys) == y0 + 120  # the big field: rows 1 and 2 only
    assert y2 == y0 + 120                            # the next field starts on row 3, not row 17
    assert ">64 bytes<" in svg                       # its real size, under its name
    assert "512 bits (64 bytes), drawn shorter than to scale" in svg   # and in the tooltip
    assert ">72 bytes<" in svg                       # the total is still the true total


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_only_the_whole_rows_of_an_unaligned_long_field_are_shortened():
    # a 16-bit field, then 18 bytes: 2 bytes finish row 0, 16 bytes (4 whole rows) are cut to 2, nothing after
    out = json.loads(_node("""
const svg = F.svg({type: "header", title: "t", fields: [{name: "A", bits: 16}, {name: "Big", bytes: 18}, {name: "Z", bits: 16}, {name: "End", bits: 16}]});
const rects = [...svg.matchAll(/<rect class="fig-f" x="([\\d.]+)" y="([\\d.]+)" width="([\\d.]+)" height="([\\d.]+)"/g)].map(m => m.slice(1).map(Number));
console.log(JSON.stringify({svg, rects, cuts: (svg.match(/Z"\\/>/g) || []).length}));"""))
    rects, svg = out["rects"], out["svg"]
    assert out["cuts"] == 1, svg
    a, big_head, z, end = rects                      # A and Big's first part share row 0; Z and End share row 3
    assert a[1] == big_head[1] and big_head[0] > a[0]
    assert z[1] == end[1] == a[1] + 3 * 40
    # a field of exactly 2 whole rows is not shortened
    assert "Z\"/>" not in _node('console.log(F.svg({type: "header", title: "t", fields: [{name: "A", bytes: 8}]}))')


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_note_is_drawn_small_under_the_title():
    for kind in ("header", "stack"):
        svg = _node(f"""const s = {{type: "{kind}", title: "A DHCP message", note: "Layout from RFC 2131 §2.",
  fields: [{{name: "A", bits: 32}}], layers: [{{name: "A"}}]}};
console.log(F.svg(s))""")
        t = svg.index(">A DHCP message<")
        n = svg.index('class="fig-m"', t)
        assert svg.index(">Layout from RFC 2131 §2.<") > n > t, svg
    # without a note, nothing changes
    plain = _node('console.log(F.svg({type: "header", title: "t", fields: [{name: "A", bits: 32}]}))')
    assert 'y="50"' in plain                         # the row starts where it always did (title 22 + ruler 28)


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_every_field_shows_its_size():
    svg = _node("""console.log(F.svg({type: "header", title: "t", fields: [
  {name: "Version", bits: 4, value: 6, about: "IP version"}, {name: "Traffic Class", bits: 8}, {name: "Flow Label", bits: 20},
  {name: "Source Address", bytes: 4, value: "10.0.0.1"},
  {name: "Hops", bits: 8}, {name: "Broadcast", short: "B", bits: 1, about: "reply by broadcast"}, {name: "Rest", bits: 23},
  {name: "Options", bytes: "var"}]}))""")
    assert ">8 bits<" in svg and ">20 bits<" in svg and ">23 bits<" in svg        # bits for every field up to 32 bits
    assert ">10.0.0.1 · 32 bits<" in svg                                           # value · size
    assert "byte<" not in svg                                                      # no field up to 32 bits says bytes
    assert ">variable<" in svg
    # Version's box (4 bits, 64 px) is too narrow for "6 · 4 bits": the value stays, the size goes in the key
    assert ">6<" in svg and ">4 bits: IP version (6)<" in svg
    # a 1-bit flag gets a short label and its size in the key, never in the box
    assert ">Broadcast, 1 bit: reply by broadcast<" in svg and ">1 bit<" not in svg


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_sizes_in_bits_up_to_32_then_bytes():
    svg = _node("""console.log(F.svg({type: "header", title: "t", fields: [
  {name: "Destination MAC", bytes: 6}, {name: "EtherType", bits: 16, value: "0x0800"}, {name: "Sequence Number", bytes: 4}]}))""")
    assert ">0x0800 · 16 bits<" in svg and ">32 bits<" in svg                      # 16 and 32 bits: in bits
    assert ">6 bytes<" in svg                                                       # over 32 bits: in bytes


# ---- Dec 11 (Q62/Q66/Q67/Q70): bytes 0, label stacks, address brackets, hex dumps, YAML error locations

KEEPALIVE = """type: header
title: A keepalive probe
fields:
  - {name: Sequence Number, bits: 32}
  - {name: Options, bytes: var}
  - {name: Data, bytes: 0, value: no data}
"""
LABELS = """type: labels
title: Three labels
payload: IPv4
entries:
  - {label: 16005, tc: 0, ttl: 64, name: P-node}
  - 15001
  - {label: 16003, s: 1}
"""
LABEL_HOPS = """type: labels
title: Hop by hop
payload: IPv4
hops:
  - {at: "r1 → r6", labels: [16005, 15001, 16003], payload: "dst 10.255.0.3"}
  - {at: "r6 → r5", labels: [15001, 16003]}
  - {at: "r4 → r3", labels: []}
"""
SRV6 = """type: address
title: An SRv6 SID
address: "fc00:0:2:1::"
parts:
  - {name: Block, bits: 32, group: Locator}
  - {name: Node, bits: 16, group: Locator, highlight: true}
  - {name: Function, bits: 16}
"""
V4 = """type: address
title: A /26
address: 192.168.30.70
binary: true
parts: [{name: Network prefix, bits: 26}, {name: Host, bits: 6}]
"""
HEX = """type: header
title: Prefix-SID
hex: "03 06 40 00 00 00 00 05"
fields:
  - {name: Type, bits: 8, value: 3}
  - {name: Length, bits: 8, value: 6}
  - {name: Flags, bits: 8, value: "0x40", highlight: true}
  - {name: Algorithm, bits: 8}
  - {name: Index, bits: 32, value: 5}
"""
NEW = [KEEPALIVE, LABELS, LABEL_HOPS, SRV6, V4, HEX]


def test_new_figure_types_pass():
    for src in NEW:
        assert figure_errors(src) == [], src


@pytest.mark.parametrize("src, want", [
    ("type: header\ntitle: t\nfields: [{name: A, bits: 8}, {name: Z, bytes: 0}, {name: B, bits: 24}]\n", "a 0-byte field starts a row"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: -1}]\n", "must be a whole number"),
    ("type: labels\ntitle: t\nentries: [{label: 1, s: 1}, 2]\n", "s is 0 here"),
    ("type: labels\ntitle: t\nentries: [1048576]\n", "label is a whole number from 0 to 1048575"),
    ("type: labels\ntitle: t\nentries: [{label: 1, tc: 9}]\n", "tc is a whole number from 0 to 7"),
    ("type: labels\ntitle: t\nentries: [{label: 1, exp: 0}]\n", "unknown key 'exp'"),
    ("type: labels\ntitle: t\nentries: [1]\nhops: [{at: x, labels: [1]}]\n", "not both"),
    ("type: labels\ntitle: t\nhops: [{labels: [1]}]\n", "needs at:"),
    ("type: address\ntitle: t\naddress: 1.2.3\nparts: [{name: a, bits: 1}]\n", "not an IPv4 or IPv6 address"),
    ("type: address\ntitle: t\naddress: 10.0.0.1\nparts: [{name: a, bits: 24}, {name: b, bits: 16}]\n", "add up to 40 bits"),
    ("type: address\ntitle: t\naddress: \"2001:db8::1\"\nbinary: true\nparts: [{name: a, bits: 64}]\n", "binary: true is for IPv4"),
    ("type: address\ntitle: t\naddress: 10.0.0.1\nparts: [{name: a}]\n", "bits is a whole number"),
    ("type: header\ntitle: t\nhex: \"00\"\nfields: [{name: A, bits: 16}]\n", "1 bytes, but the fields add up to 2"),
    ("type: header\ntitle: t\nhex: \"0g\"\nfields: [{name: A, bits: 8}]\n", "whole bytes in hex"),
    ("type: header\ntitle: t\nhex: 1234\nfields: [{name: A, bits: 16}]\n", "quote the bytes"),
])
def test_new_figure_mistakes_fail(src, want):
    assert any(want in e for e in figure_errors(src)), figure_errors(src)


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_renderer_draws_the_new_types_and_rejects_the_same_mistakes():
    import yaml
    out = json.loads(_node(f"""const ok = {json.dumps([yaml.safe_load(s) for s in NEW])}.map(s => F.svg(s));
const bad = [{{type: "header", title: "t", fields: [{{name: "A", bits: 8}}, {{name: "Z", bytes: 0}}, {{name: "B", bits: 24}}]}},
  {{type: "labels", title: "t", entries: [{{label: 1, s: 1}}, 2]}}, {{type: "address", title: "t", address: "1.2.3", parts: [{{name: "a", bits: 1}}]}},
  {{type: "header", title: "t", hex: "00", fields: [{{name: "A", bits: 16}}]}}].map(s => {{ try {{ F.svg(s); return null; }} catch (e) {{ return e.message; }} }});
console.log(JSON.stringify({{ok, bad}}));"""))
    keep, labels, hops, srv6, v4, hexf = out["ok"]
    assert all(s.startswith("<svg") for s in out["ok"])
    assert all(out["bad"]), out["bad"]
    # bytes: 0 is drawn: a dashed empty row with its value and size
    assert ">no data · 0 bytes<" in keep and "fig-gone" in keep
    # labels: S worked out (0, 0, 1), the payload under the stack, the total
    assert ">3 entries · 12 bytes<" in labels and ">IPv4<" in labels and ">16005 · 20 bits<" in labels
    assert labels.count(">S<") == 4 and ">1<" in labels          # one per entry, and the key
    # hops: a pop leaves a dashed slot, the bytes of labels per hop
    assert ">+12 bytes<" in hops and ">+8 bytes<" in hops and ">no labels<" in hops and "fig-gone" in hops
    # address: written in full, a bracket per part and the group's bracket
    assert ">fc00:0:2:1::, written out in full:<" in srv6
    for t in (">Block<", ">Node<", ">Function<", ">Locator<", ">32 bits · /32<", ">/48<", ">48 bits · /48<", ">/64<"):
        assert t in srv6, t
    assert "fig-hl" in srv6
    # IPv4 binary: the /26 boundary is a tick inside the last octet
    assert ">01000110<" not in v4 and v4.count('class="fig-m fig-mono"') == 32 and "fig-cut" in v4
    # hex dump: offset, bytes, the highlighted field's byte highlighted, byte tooltips name their field
    assert ">0000<" in hexf and ">40<" in hexf and "byte 2: 0x40\nFlags" in hexf
    assert hexf.count("fig-f fig-hl") >= 3        # the Flags field, and its hex and text cells


def test_yaml_errors_say_where_and_hint_at_quoting():
    readme = "# T\n\nprose\n\n```figure\ntype: address\ntitle: The prefix 2001:db8:: is for docs\naddress: \"2001:db8::\"\n```\n"
    errs = figure_lint(readme)
    assert len(errs) == 1, errs
    e = errs[0]
    assert "README.md line 7, in the block at line 5" in e
    assert "`title: The prefix 2001:db8:: is for docs`" in e
    assert "Hint: quote the title" in e and "'::'" in e


def test_show_block_yaml_errors_say_where():
    from pyite.core import show_lint
    readme = "# T\n\n```show\ntitle: x\nstage:\n  nodes: {r1: {at: [1, 2]}}\nsteps:\n  - caption: r1 owns fc00:0:1:: and more\n```\n"
    errs = show_lint(readme, set(), {}, set(), reading=True)
    assert any("README.md line 8, in the block at line 3" in e and "Hint: quote the caption" in e for e in errs), errs

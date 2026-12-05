#!/usr/bin/env python3
"""Turn `<!-- figure: header … -->` markers into ```figure blocks (ICD §6.6), copying only what the
marker says: field names, sizes, values in parentheses. Nothing is invented. Each block it writes
starts with a `# T2:` comment so the figure agent finds it and checks it against the RFC, adds
`about`/`highlight` and splits packed fields. Markers it can't read fully are left for that agent.

  scripts/figure-markers.py                       # list what would change, every module
  scripts/figure-markers.py labs/02-switching --apply
  scripts/figure-markers.py --count               # markers left, by type and module
"""
import argparse
import json
import pathlib
import re
import sys
from collections import Counter

REPO = pathlib.Path(__file__).resolve().parents[1]
MARKER = re.compile(r"<!-- figure: header (.+?) -->")
T2_NOTE = "# T2: copied from a marker; check against the RFC, add about/highlight, split packed fields"
ACRONYMS = {"id", "ip", "ipv4", "ipv6", "mac", "rd", "rt", "esi", "mpls", "tc", "ttl", "afi", "safi", "nh",
            "nlri", "ls", "lsa", "lsp", "gw", "vrid", "vni", "tlv", "pdu", "as", "asn", "dscp", "ecn", "crc",
            "fcs", "tos", "vid", "pcp", "dei", "tpid", "sid", "spi", "icv", "ack", "seq", "lsn", "bgp", "evpn",
            "ospf", "srh", "vlan", "rmac", "udp", "tcp", "lldp", "lacp", "arp", "dns", "id"}
SIZE = re.compile(r"^(?P<name>.+?)\s+(?:(?P<val>0x[0-9a-fA-F]+)\s+)?"
                  r"(?P<size>\d+\s*(?:-|–|\.\.)\s*\d+|\d+|var|variable)\s*(?P<unit>bytes?|bits?)?$")


def q(s) -> str:
    return json.dumps(str(s), ensure_ascii=False)


def tidy(name: str) -> str:
    """snake_case → words (known acronyms in capitals); first letter capitalised."""
    words = [w for w in name.replace("_", " ").split(" ") if w]
    snake = "_" in name
    words = [w.upper() if w.islower() and w in ACRONYMS else (w.capitalize() if snake and w.islower() else w) for w in words]
    name = " ".join(words)
    return name[:1].upper() + name[1:]


def split_items(body: str) -> list[str]:
    items, depth, cur = [], 0, ""
    for ch in body:
        depth += ch == "("
        depth -= ch == ")"
        if ch == "," and depth == 0:
            items.append(cur.strip())
            cur = ""
        else:
            cur += ch
    return [i for i in items + [cur.strip()] if i]


def field(item: str) -> dict | None:
    """'TPID 16 (0x8100)' → {name, bits, value}; None when the item has no size."""
    parens = re.findall(r"\(([^()]*)\)", item)
    bare = re.sub(r"\s*\([^()]*\)", "", item).strip()
    m = SIZE.match(bare)
    if not m:
        return None
    name, size, unit = m["name"].strip(), m["size"], (m["unit"] or "bits")
    f = {"name": tidy(name)}
    tm = re.fullmatch(r"(Type|Length|Len)\s+(\d+)", name)       # "Type 240 8": the type's value, 8 bits
    if tm:
        f = {"name": tm[1], "value": tm[2]}
    if m["val"]:
        f["value"] = m["val"]
    key = "bytes" if unit.startswith("byte") else "bits"
    if re.fullmatch(r"\d+", size):
        f[key] = int(size)
    elif size in ("var", "variable"):
        f[key] = "var"
    else:
        lo, hi = re.split(r"\s*(?:-|–|\.\.)\s*", size)
        f[key] = f"{lo}-{hi}"
    for p in parens:
        p = p.strip()
        if re.fullmatch(r"0x[0-9a-fA-F]+|\d+", p) and "value" not in f:
            f["value"] = p
        elif re.fullmatch(r"[A-Z][A-Za-z0-9-]{0,5}", p) and "short" not in f:
            f["short"] = p
        else:
            f["about"] = (f.get("about", "") + "; " if f.get("about") else "") + p
    return f


def convert(marker: str) -> str | None:
    """The ```figure block for one marker body, or None if it can't be read fully."""
    if ": " not in marker:
        return None
    title, body = marker.split(": ", 1)
    fields = [field(i) for i in split_items(body)]
    if not fields or any(f is None for f in fields):
        return None
    bits = sum((f.get("bits") if isinstance(f.get("bits"), int) else 0) +
               (f["bytes"] * 8 if isinstance(f.get("bytes"), int) else 0) for f in fields)
    var = any(isinstance(f.get("bits", f.get("bytes")), str) for f in fields)
    if not var and (bits == 0 or bits % 8):
        return None
    lines = ["```figure", T2_NOTE, "type: header", f"title: {q(title.strip())}"]
    if not var and bits <= 16:
        lines.append(f"width: {8 if bits <= 8 else 16}")
    lines.append("fields:")
    for f in fields:
        parts = [f"name: {q(f['name'])}"]
        for k in ("short", "bits", "bytes", "value", "about"):
            if k in f:
                parts.append(f"{k}: {f[k] if isinstance(f[k], int) else q(f[k])}")
        lines.append("  - {" + ", ".join(parts) + "}")
    return "\n".join(lines + ["```"])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="*", default=["labs"])
    ap.add_argument("--apply", action="store_true", help="write the changes (default: list them)")
    ap.add_argument("--count", action="store_true", help="count the markers left and the T2 notes")
    a = ap.parse_args()
    files = sorted({f for p in a.paths for f in ((REPO / p).rglob("README.md") if (REPO / p).is_dir() else [REPO / p])})
    if a.count:
        kinds, mods, notes = Counter(), Counter(), Counter()
        for f in files:
            t = f.read_text()
            mod = f.relative_to(REPO).parts[1]
            for k in re.findall(r"<!-- figure: ([a-z-]+)", t):
                kinds[k] += 1
                mods[mod] += 1
            notes[mod] += t.count(T2_NOTE)
        print("markers left:", sum(kinds.values()), dict(kinds.most_common()))
        for mod in sorted(set(mods) | {m for m in notes if notes[m]}):
            print(f"  {mod:28} {mods[mod]:3} markers  {notes[mod]:3} figures to enrich")
        return 0
    done = left = 0
    for f in files:
        text = f.read_text()
        def sub(m):
            nonlocal done, left
            block = convert(m.group(1))
            if block is None:
                left += 1
                return m.group(0)
            done += 1
            if not a.apply:
                print(f"{f.relative_to(REPO)}: {m.group(1)[:70]}")
            return block
        new = MARKER.sub(sub, text)
        if a.apply and new != text:
            f.write_text(new)
    print(f"{'converted' if a.apply else 'would convert'} {done} header markers; {left} left for the figure agent")
    return 0


if __name__ == "__main__":
    sys.exit(main())

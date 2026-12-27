"""An Item is one thing a node must hold: a route, an address, a rule. It has an id, the commands that make it
true (apply) and the commands that take it away again (undo). A node's desired state is an ordered list of Items;
the agent compares it with the list it applied last time and runs only the difference."""
from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class Item:
    id: str                      # stable across runs: "route rt-private 0.0.0.0/0"
    apply: list[str]             # shell commands, run in order with sh -c
    undo: list[str] = field(default_factory=list)   # run in order when the item goes away or changes
    why: str = ""                # the AWS object it comes from, shown in the log: "rtb-0a1… route 0.0.0.0/0"

    def as_dict(self) -> dict:
        return {"id": self.id, "apply": self.apply, "undo": self.undo, "why": self.why}


def vtysh(*lines: str) -> str:
    """One FRR configuration change as a shell command: vtysh -c 'configure terminal' -c '…' …"""
    parts = ["vtysh", "-c", "'configure terminal'"] + [x for line in lines for x in ("-c", shq(line))]
    return " ".join(parts)


def shq(s: str) -> str:
    """Quote a string for sh."""
    return "'" + s.replace("'", "'\"'\"'") + "'"


class Plan:
    """Items per node, in the order they were added (order matters: a table before its routes)."""

    def __init__(self) -> None:
        self.nodes: dict[str, dict[str, Item]] = {}
        self.files: dict[str, str] = {}      # served as /files/<name>: a VPN connection's configuration, say

    def add(self, node: str, item: Item) -> None:
        if not node:
            return
        self.nodes.setdefault(node, {})[item.id] = item

    def doc(self, node: str, generation: int) -> dict:
        items = list(self.nodes.get(node, {}).values())
        return {"node": node, "generation": generation, "items": [i.as_dict() for i in items]}


class Nft:
    """One nftables table per node, built from parts that several construct modules add (vpc.py the
    source/destination check, sg.py the security groups, edge.py the peering guard), then sent as one Item that
    replaces the whole table: nftables applies a file atomically, so the node never runs half a rule set."""

    def __init__(self, family: str, name: str) -> None:
        self.family, self.name = family, name
        self.sets: dict[str, str] = {}               # set name -> "type ...; elements = {...}"
        self.chains: dict[str, list[str]] = {}       # chain name -> lines (a base chain's first line is its hook)

    def set(self, name: str, typ: str, elements: list[str]) -> None:
        body = f"type {typ};" + (f" elements = {{ {', '.join(elements)} }}" if elements else "")
        self.sets[name] = body

    def chain(self, name: str, *lines: str) -> None:
        self.chains.setdefault(name, []).extend(lines)

    def hook(self, name: str, spec: str) -> None:
        """Make a chain a base chain ("type filter hook forward priority filter; policy accept;"), once."""
        c = self.chains.setdefault(name, [])
        if not c or not c[0].startswith("type "):
            c.insert(0, spec)

    def text(self) -> str:
        t = f"{self.family} {self.name}"
        out = [f"table {t}", f"delete table {t}", f"table {t} {{"]
        out += [f"  set {n} {{ {b} }}" for n, b in self.sets.items()]
        for n, lines in self.chains.items():
            out += [f"  chain {n} {{"] + [f"    {x}" for x in lines] + ["  }"]
        return "\n".join(out + ["}"])

    def item(self, why: str) -> Item:
        return Item(f"nft table {self.family} {self.name}", [f"nft -f - <<'NFT'\n{self.text()}\nNFT"],
                    [f"nft delete table {self.family} {self.name}"], why=why)

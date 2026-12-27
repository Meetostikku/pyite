"""Lab names: every Linux-based node resolves the lab's node names to their lab addresses (Gitea #865).

containerlab writes every node name with its management address into each node's /etc/hosts, and
Docker's embedded DNS (127.0.0.11) answers bare node names across every running lab, so `ssh srv1`
left through eth0 and bypassed the lab's own topology (a firewall, a jump host, a pulled link).

So each lab's .clab.yml carries its names, made from the lab's `ipam:` plan:

- `topology.defaults.env.PYITE_NAMES`: one `address name [name...]` line per address. A node's bare
  name goes to its loopback (an ipam host on `lo`/`loN`/`systemN`, or in a `use: loopback` prefix),
  else its first address in the plan; a host entry with `name: true` picks it instead. IPv6 addresses
  get the same names. Every address also gets `<node>-<iface>` (r1-eth2, r1-lo; dots and slashes in the
  interface name become dashes), as netlab does.
- `EXEC`, in the exec of every Linux group but the management-default one (k3s nodes need Docker's
  DNS to pull images): rewrites /etc/hosts in place (Docker bind-mounts it) with localhost, the lab
  names and, for a node the plan doesn't list, its own name on 127.0.1.1; and drops 127.0.0.11 from
  /etc/resolv.conf, so a name the lab doesn't define resolves nowhere instead of to another lab's node.
  Group exec runs before the node's own (containerlab 0.83), so a lab's init already sees the names.

Nodes the plan doesn't list get no name. SR Linux nodes are left alone (their CLI resolves in its own
network instance). A lab that teaches name resolution says `names: off` in lab.yaml (a series: in
series.yaml) and keeps containerlab's and Docker's behaviour.

Docker writes /etc/hosts again when a container restarts; labctl agent sees the start and runs the
script on that node again (`apply`), only where the file is Docker's (it has Docker's ip6-mcastprefix
line), so a lab's own /etc/hosts or a learner's edit stays.
"""
from __future__ import annotations

import ipaddress
import re

ENV = "PYITE_NAMES"
LOOPBACK_IF = re.compile(r"^(lo\d*|system\d+)$")

# One line per address in $PYITE_NAMES; written with printf so no file is renamed (bind mounts refuse it).
SCRIPT = ('[ -n "$PYITE_NAMES" ] || exit 0; h=$(cat /etc/hostname); '
          '{ printf "127.0.0.1 localhost\\n::1 localhost ip6-localhost ip6-loopback\\n"; '
          'printf "%s\\n" "$PYITE_NAMES" | grep -qE "[[:space:]]$h([[:space:]]|\\$)" || printf "127.0.1.1 %s\\n" "$h"; '
          'printf "%s\\n" "$PYITE_NAMES"; } > /etc/hosts; '
          'r=$(grep -v "^nameserver 127[.]0[.]0[.]11" /etc/resolv.conf); printf "%s\\n" "$r" > /etc/resolv.conf; true')
EXEC = f"sh -c '{SCRIPT}'"
# after a restart, only a file Docker wrote again (its own default lines): never one the lab or learner wrote
AGAIN = "grep -q ip6-mcastprefix /etc/hosts || exit 3; " + SCRIPT   # 3: left alone


def enabled(lab) -> bool:
    """`names:` in lab.yaml (series.yaml): on unless the lab says off (YAML reads a bare off as False)."""
    return lab.data.get("names", True) not in (False, "off")


def validate(lab) -> list[str]:
    v = lab.data.get("names", True)
    if v not in (True, False, "on", "off"):
        return [f"names: on or off, not {v!r}"]
    return []


def _alias(node: str, iface) -> str | None:
    if not iface:
        return None
    return f"{node}-{re.sub(r'[^A-Za-z0-9-]', '-', str(iface))}"


def lines(lab) -> list[str]:
    """The `address name...` lines for the lab's names, from its ipam plan (empty when names are off)."""
    if not enabled(lab):
        return []
    owners: dict[str, set] = {}
    entries = []   # (address, node, iface, loopback, picked), in plan order
    for e in lab.data.get("ipam") or []:
        for h in e.get("hosts") or []:
            node = h.get("node")
            try:
                a = ipaddress.ip_address(str(h.get("ip", "")).split("/")[0])
            except ValueError:
                continue
            if node not in lab.nodes or a.is_multicast or a.is_link_local or a.is_unspecified or a.is_loopback:
                continue
            loop = e.get("use") == "loopback" or bool(LOOPBACK_IF.match(str(h.get("iface") or "")))
            entries.append((a, node, h.get("iface"), loop, h.get("name") is True))
            owners.setdefault(str(a), set()).add(node)
    if not entries:
        return []

    def primary(node: str, version: int):
        mine = [x for x in entries if x[1] == node and x[0].version == version]
        own = [x for x in mine if len(owners[str(x[0])]) == 1]   # an anycast or virtual address names no one
        for pool in ([x for x in mine if x[4]], [x for x in own if x[3]], own, mine):
            if pool:
                return pool[0]
        return None

    first = {}
    for node in lab.nodes:
        for v in (4, 6):
            p = primary(node, v)
            if p:
                first[id(p)] = node
    taken = set(lab.nodes)
    out, seen = [], set()
    order = list(lab.nodes)
    for x in sorted(entries, key=lambda x: (order.index(x[1]), id(x) not in first, x[0].version)):   # its name first
        names = [x[1]] if id(x) in first else []
        alias = _alias(x[1], x[2])
        if alias and alias not in taken:
            names.append(alias)
        key = (str(x[0]), tuple(names))
        if names and key not in seen:
            seen.add(key)
            out.append(f"{x[0]} {' '.join(names)}")
    return out


def env(lab) -> dict:
    """The topology's `defaults.env` entry, or nothing."""
    ls = lines(lab)
    return {ENV: "\n".join(ls)} if ls else {}


def apply(lab, nodes) -> list[str]:
    """Write the names again on running nodes (after a restart Docker writes its own files back).
    Returns the nodes it wrote; never raises for one node."""
    from . import core
    if not enabled(lab) or not lines(lab):
        return []
    done = []
    known = core.kinds()
    for n in nodes:
        spec = lab.nodes.get(n) or {}
        k = known.get(spec.get("kind")) or {}
        if k.get("clab_kind") != "linux" or spec.get("mgmt_default"):
            continue
        try:
            r = core.sh(["docker", "exec", lab.container(n), "sh", "-c", AGAIN], timeout=20)
        except Exception:
            continue
        if r.returncode == 0:
            done.append(n)
    return done

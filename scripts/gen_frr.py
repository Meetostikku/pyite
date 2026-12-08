#!/usr/bin/env python3
"""Small helpers for writing FRR lab configs from Python (used by lab generator scripts).

Lab authors never need this: lab configs are plain frr.conf files. It just keeps the
bundled SP-backbone labs consistent.
"""
from __future__ import annotations

from pathlib import Path

HEADER = "frr version 10.4\nfrr defaults traditional\nhostname {name}\nservice integrated-vtysh-config\n!\n"


def isis_net(n: int) -> str:
    return f"49.0001.0000.0000.{n:04d}.00"


def frr_conf(name: str, loopback: str | None = None, ifaces=(), isis: dict | None = None,
             extra: str = "", lo6: str | None = None) -> str:
    """ifaces: list of (ifname, address, opts) where opts may hold isis=True, metric=N, desc=..., ipv6=..."""
    out = [HEADER.format(name=name)]
    if loopback:
        out.append(f"interface lo\n ip address {loopback}\n")
        if lo6:
            out.append(f" ipv6 address {lo6}\n")
        if isis:
            out.append(f" ip router isis core\n" + (" ipv6 router isis core\n" if lo6 else "") + " isis passive\n")
        out.append("!\n")
    for ifname, addr, opts in ifaces:
        out.append(f"interface {ifname}\n")
        if opts.get("desc"):
            out.append(f" description {opts['desc']}\n")
        if addr:
            out.append(f" ip address {addr}\n")
        if opts.get("ipv6"):
            out.append(f" ipv6 address {opts['ipv6']}\n")
        if opts.get("isis"):
            out.append(" ip router isis core\n")
            if opts.get("ipv6") or lo6:
                out.append(" ipv6 router isis core\n")
            out.append(" isis network point-to-point\n")
            if opts.get("metric"):
                out.append(f" isis metric {opts['metric']}\n")
        out.append("!\n")
    if isis:
        out.append(f"router isis core\n net {isis_net(isis['id'])}\n is-type level-2-only\n"
                   f" metric-style wide\n log-adjacency-changes\n{isis.get('extra', '')}!\n")
    out.append(extra.strip() + "\n" if extra.strip() else "")
    return "".join(out)


def write(lab_dir: Path, files: dict[str, str]):
    for rel, text in files.items():
        p = lab_dir / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text.lstrip("\n"))

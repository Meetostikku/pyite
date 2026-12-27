"""What the cloud tabs share: the cloud's map from cloudsync's export, and commands on the lab's nodes.

cloudsync (images/auto/cloudsync) runs on the lab's api node. `cloudsync export` (cloudsync/export.py) prints one
JSON document joining what moto holds with where cloudsync built it: each VPC route table with its kernel table on
its VPC router, each transit gateway route table with its VRF on the hub, each security group's and network ACL's
nftables chains, each network interface's node and router port, and every item a node holds with the AWS object it
comes from. A lab built by hand (cloud-foundations' troubleshooting lab) has no cloudsync: `cloud_map` returns None
and a tab reads the nodes' own state (rule comments, table names) instead.
"""
from __future__ import annotations

import json
import threading
import time

from .. import core
from . import TabError

CACHE_S = 3.0
_cache: dict[tuple, tuple[float, object]] = {}
_lock = threading.Lock()
EXPORT = "cloudsync export"


def api_node(lab, opts: dict) -> str | None:
    """The node running cloudsync: the `api` option, else a node named api (every cloud lab's name for it)."""
    n = opts.get("api") or ("api" if "api" in lab.nodes else None)
    if n and n not in lab.nodes:
        raise TabError(f"no node {n} in this lab")
    return n


def sh(lab, node: str, cmd: str, timeout: int = 20) -> str:
    """A command in the node's Linux shell; its output, or a TabError naming the node and the command."""
    r = core.run(lab, node, cmd, via="sh", timeout=timeout)
    if r.returncode != 0:
        raise TabError(f"{node}: `{cmd}` failed ({r.returncode}): {(r.stderr or r.stdout).strip()[:300]}")
    return r.stdout


def cached(key: tuple, fn, ttl: float = CACHE_S):
    with _lock:
        hit = _cache.get(key)
        if hit and time.time() - hit[0] < ttl:
            return hit[1]
    v = fn()
    with _lock:
        _cache[key] = (time.time(), v)
    return v


def cloud_map(lab, opts: dict) -> dict | None:
    """cloudsync's export on the api node (cached a few seconds), or None in a lab without cloudsync."""
    node = api_node(lab, opts)
    if not node:
        return None

    def read():
        r = core.run(lab, node, EXPORT, via="sh", timeout=30)
        if r.returncode != 0:
            if "not found" in (r.stderr + r.stdout) or r.returncode == 127:
                return None
            raise TabError(f"{node}: cloudsync could not read the cloud's API: {(r.stderr or r.stdout).strip()[:300]}")
        try:
            return json.loads(r.stdout)
        except ValueError as e:
            raise TabError(f"{node}: cloudsync export printed no JSON ({e})")
    return cached(("map", lab.id, node), read)

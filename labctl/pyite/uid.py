"""Generated ids for labs, series and modules (ADR-0017): a ULID.

26 characters of Crockford base32: 48 bits of milliseconds since 1970, then 80 random bits from the
OS. Time-ordered (a list of uids sorts by creation), case-insensitive, no dashes, safe in URLs and in
YAML without quotes. Standard library only: uuid.uuid7() would do, but it needs Python 3.14.
A uid is an identifier, never a secret.
"""
from __future__ import annotations

import os
import re
import time

ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"   # Crockford: no I, L, O, U
UID = re.compile(r"^[0-7][0-9A-HJKMNP-TV-Z]{25}$")


def new_uid(ms: int | None = None) -> str:
    """A new ULID. ms: the time part (milliseconds since 1970), for tests; default now."""
    ms = time.time_ns() // 1_000_000 if ms is None else ms
    n = (ms & ((1 << 48) - 1)) << 80 | int.from_bytes(os.urandom(10), "big")
    out = []
    for _ in range(26):
        out.append(ALPHABET[n & 31])
        n >>= 5
    return "".join(reversed(out))


def is_uid(s) -> bool:
    return isinstance(s, str) and bool(UID.match(s.upper()))

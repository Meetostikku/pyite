#!/usr/bin/env python3
"""Check the external links in the workbooks and docs (Q64, #648).

Reads labs/**/README.md, docs/*.md and labctl/ui/glossary.yaml, pulls out every external http(s) URL,
and checks each one once: HEAD first, GET when HEAD fails or redirects. Requests are polite: a few at a
time overall, at most --per-host at once to one host, and at least --delay seconds between two requests
to the same host. The User-Agent is a plain desktop-browser string with nothing about the person running
it, and no cookies are kept.

Every URL lands in one class:

  BROKEN       404 or 410: the page is gone                                        (fails the run)
  SOFT-404     redirected to a home page, search or "not found" page, or a 200 page
               titled "not found"                                                  (fails the run)
  BOT-BLOCKED  401/403/418/429, or a Cloudflare-style challenge: the site refused a script, not a
               missing page (not counted as broken: check it by hand in a browser)
  TIMEOUT/DNS  no answer in time, name does not resolve, connection refused/reset
  OTHER        anything else that is not a clean answer (5xx, TLS errors, odd codes)
  OK           2xx, after any redirects that keep to the same page

The exit code is 1 only when there are BROKEN or SOFT-404 links; every other class is information.

  scripts/check-links.py                         # whole repo, report to stdout
  scripts/check-links.py --out out/links.md      # also write the report to a file
  scripts/check-links.py docs/DEVOPS.md          # just these files
  scripts/check-links.py --list                  # print the URLs it would check, check nothing

Standard library only, so it runs on any Python 3.12+ without the venv.
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import ipaddress
import re
import socket
import ssl
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]

# A current desktop browser's string; nothing that names this machine or person.
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/131.0.0.0 Safari/537.36")
HEADERS = {
    "User-Agent": UA,
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
}

URL_RE = re.compile(r"""https?://[^\s<>"'`|\\\]\[{}]+""")
# hosts that are lab addresses or reserved names, never real sites
SKIP_TLDS = {"test", "example", "invalid", "localhost", "local", "lab", "internal", "home", "lan", "corp", "arpa"}
# example.*: reserved (RFC 2606); mshome.net: the name Windows Internet Connection Sharing gives a local VM
SKIP_HOSTS = {"example.com", "example.net", "example.org", "mshome.net"}
# names, not pages: YANG/XML namespace URIs quoted in command output
NAMESPACES = ("http://frrouting.org/yang/", "http://www.w3.org/2000/", "http://www.w3.org/1999/")
DOC_NETS = [ipaddress.ip_network(n) for n in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "2001:db8::/32")]

CLASSES = ["BROKEN", "SOFT-404", "BOT-BLOCKED", "TIMEOUT/DNS", "OTHER", "OK"]
FAILING = {"BROKEN", "SOFT-404"}
BLOCK_CODES = {401, 403, 418, 429}
NOT_FOUND_TITLE = re.compile(r"<title[^>]*>[^<]*(?:\b404\b|not\s+found|page\s+(?:does\s+not|doesn.t)\s+exist|"
                             r"no\s+longer\s+available|page\s+unavailable)[^<]*</title>", re.I)
CHALLENGE = re.compile(r"cf-chl|challenge-platform|Just a moment\.\.\.|Attention Required! \| Cloudflare|"
                       r"captcha|Access Denied</title>", re.I)
SOFT_PATH = re.compile(r"(?:^|/)(?:404|not[-_]?found|notfound|error|errors|search|page-not-found)(?:[/.?]|$)", re.I)


# ---------------------------------------------------------------- extraction

def default_files() -> list[Path]:
    files = sorted(REPO.glob("labs/**/README.md")) + sorted(REPO.glob("docs/*.md"))
    g = REPO / "labctl" / "ui" / "glossary.yaml"
    return files + ([g] if g.exists() else [])


def clean(url: str) -> str:
    """Trim what Markdown and prose glue onto a URL: trailing punctuation, an unbalanced ')'."""
    url = url.rstrip(".,;:!?*_~")
    while url.endswith(")") and url.count("(") < url.count(")"):
        url = url[:-1].rstrip(".,;:!?*_~")
    return url


def skip(url: str) -> bool:
    """Lab addresses, reserved names and templates: not real links."""
    if any(c in url for c in "<>{}$") or url.startswith(NAMESPACES):
        return True
    try:
        host = (urllib.parse.urlsplit(url).hostname or "").lower().rstrip(".")
    except ValueError:
        return True
    if not host or host in SKIP_HOSTS or any(host.endswith("." + h) for h in SKIP_HOSTS):
        return True
    try:
        ip = ipaddress.ip_address(host)
        return ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved or ip.is_multicast \
            or any(ip in n for n in DOC_NETS)
    except ValueError:
        pass
    return "." not in host or host.rsplit(".", 1)[1] in SKIP_TLDS


def extract(files: list[Path]) -> dict[str, list[str]]:
    """{url without fragment: ["file:line", ...]}, in first-seen order."""
    found: dict[str, list[str]] = {}
    for f in files:
        try:
            lines = f.read_text(errors="replace").splitlines()
        except OSError:
            continue
        rel = f.relative_to(REPO) if f.is_relative_to(REPO) else f
        for n, ln in enumerate(lines, 1):
            for m in URL_RE.finditer(ln):
                url = clean(m.group(0))
                if skip(url):
                    continue
                key = urllib.parse.urldefrag(url)[0]
                where = f"{rel}:{n}"
                found.setdefault(key, [])
                if where not in found[key]:
                    found[key].append(where)
    return found


# ---------------------------------------------------------------- checking

class Polite:
    """Per-host limits: at most `per_host` requests at once, `delay` seconds between starts."""

    def __init__(self, per_host: int, delay: float):
        self.per_host, self.delay = per_host, delay
        self.lock = threading.Lock()
        self.sems: dict[str, threading.Semaphore] = {}
        self.next_at: dict[str, float] = defaultdict(float)

    def __call__(self, host: str):
        with self.lock:
            sem = self.sems.setdefault(host, threading.Semaphore(self.per_host))
        return _Slot(self, host, sem)


class _Slot:
    def __init__(self, p: Polite, host: str, sem: threading.Semaphore):
        self.p, self.host, self.sem = p, host, sem

    def __enter__(self):
        self.sem.acquire()
        with self.p.lock:
            now = time.monotonic()
            start = max(now, self.p.next_at[self.host])
            self.p.next_at[self.host] = start + self.p.delay
        if start > now:
            time.sleep(start - now)

    def __exit__(self, *exc):
        self.sem.release()


class _Redirects(urllib.request.HTTPRedirectHandler):
    """Follow redirects (urllib's default) but remember the chain."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None:
            new.chain = getattr(req, "chain", []) + [newurl]   # type: ignore[attr-defined]
        return new


def _opener(ctx: ssl.SSLContext):
    # no cookie handler: nothing is stored or sent back
    return urllib.request.build_opener(_Redirects(), urllib.request.HTTPSHandler(context=ctx))


def _request(opener, url: str, method: str, timeout: float, read: int = 0):
    """(status, final url, headers, first `read` bytes of the body). Raises URLError/OSError on no answer."""
    req = urllib.request.Request(url, method=method, headers=HEADERS)
    try:
        with opener.open(req, timeout=timeout) as r:
            body = r.read(read) if read else b""
            return r.status, r.geturl(), r.headers, body
    except urllib.error.HTTPError as e:
        try:
            body = e.read(read) if read else b""
        except Exception:
            body = b""
        return e.code, e.geturl() or url, e.headers, body


def _norm(u: str) -> str:
    s = urllib.parse.urlsplit(u)
    path = s.path.rstrip("/") or "/"
    return f"{(s.hostname or '').removeprefix('www.')}{path}".lower()


def soft_404(orig: str, final: str, body: bytes) -> str | None:
    """Why this 200 is really a missing page, or None."""
    text = body.decode("utf-8", "replace")
    if NOT_FOUND_TITLE.search(text):
        return "page title says not found"
    if _norm(orig) == _norm(final):
        return None
    o, f = urllib.parse.urlsplit(orig), urllib.parse.urlsplit(final)
    deep = o.path.strip("/") != ""
    if deep and f.path.strip("/") in ("", "index.html", "index.htm", "en", "us/en", "en-us", "en_us", "home"):
        return f"redirected to a home page ({final})"
    if SOFT_PATH.search(f.path) and not SOFT_PATH.search(o.path):
        return f"redirected to a search/error page ({final})"
    if "search" in (f.query or "").lower() and "search" not in (o.query or "").lower() and deep:
        return f"redirected to a search ({final})"
    return None


def blocked(status: int, headers, body: bytes) -> bool:
    if status in BLOCK_CODES:
        return True
    h = {k.lower(): v for k, v in (headers or {}).items()}
    if "cf-mitigated" in h:
        return True
    if status in (503, 202) and CHALLENGE.search(body.decode("utf-8", "replace")):
        return True
    return False


def check(url: str, polite: Polite, timeout: float, ctx: ssl.SSLContext) -> dict:
    """Check once; a timeout or reset (not a DNS failure) gets one more try, after a pause."""
    r = check_once(url, polite, timeout, ctx)
    if r["cls"] == "TIMEOUT/DNS" and not r["why"].startswith("DNS"):
        time.sleep(5)
        r = check_once(url, polite, timeout, ctx)
    return r


def check_once(url: str, polite: Polite, timeout: float, ctx: ssl.SSLContext) -> dict:
    host = (urllib.parse.urlsplit(url).hostname or "").lower()
    opener = _opener(ctx)
    res = {"url": url, "status": None, "final": url, "why": ""}
    try:
        with polite(host):
            status, final, headers, _ = _request(opener, url, "HEAD", timeout)
        res.update(status=status, final=final)
        if 200 <= status < 300 and _norm(final) == _norm(url):
            return {**res, "cls": "OK"}
        # HEAD refused, failed or redirected: GET tells us what a browser sees
        with polite(host):
            status, final, headers, body = _request(opener, url, "GET", timeout, read=65536)
        res.update(status=status, final=final)
    except (urllib.error.URLError, TimeoutError, socket.timeout, ConnectionError, OSError) as e:
        reason = getattr(e, "reason", e)
        if isinstance(reason, ssl.SSLError):
            return {**res, "cls": "OTHER", "why": f"TLS: {reason}"}
        if isinstance(reason, socket.gaierror):
            return {**res, "cls": "TIMEOUT/DNS", "why": f"DNS: {reason}"}
        return {**res, "cls": "TIMEOUT/DNS", "why": f"{type(reason).__name__}: {reason}"}
    except Exception as e:   # a malformed URL or a server that speaks nonsense: report, don't crash
        return {**res, "cls": "OTHER", "why": f"{type(e).__name__}: {e}"}
    if status in (404, 410):
        return {**res, "cls": "BROKEN", "why": f"HTTP {status}"}
    if blocked(status, headers, body):
        return {**res, "cls": "BOT-BLOCKED", "why": f"HTTP {status}"}
    if 200 <= status < 300:
        why = soft_404(url, final, body)
        return {**res, "cls": "SOFT-404" if why else "OK", "why": why or ""}
    return {**res, "cls": "OTHER", "why": f"HTTP {status}"}


# ---------------------------------------------------------------- report

def report(results: list[dict], where: dict[str, list[str]], elapsed: float) -> str:
    by = defaultdict(list)
    for r in results:
        by[r["cls"]].append(r)
    out = ["# Link check", "",
           f"{len(results)} external URLs (fragments ignored) in {len({w.rsplit(':', 1)[0] for v in where.values() for w in v})} "
           f"files, checked in {elapsed:.0f} s. BROKEN and SOFT-404 fail the run; BOT-BLOCKED, TIMEOUT/DNS and "
           f"OTHER are information (check them by hand in a browser).", "",
           "| Class | URLs |", "|---|---|"]
    out += [f"| {c} | {len(by[c])} |" for c in CLASSES]
    for c in CLASSES:
        if c == "OK" or not by[c]:
            continue
        out += ["", f"## {c} ({len(by[c])})", ""]
        for r in sorted(by[c], key=lambda r: r["url"]):
            locs = where[r["url"]]
            more = f" (+{len(locs) - 5} more)" if len(locs) > 5 else ""
            out.append(f"- {r['url']} — {r['why'] or r['status']}")
            out.append(f"  - {', '.join(locs[:5])}{more}")
    return "\n".join(out) + "\n"


def interleave(urls: list[str]) -> list[str]:
    """Round-robin by host, so the workers don't all queue behind one big host's rate limit."""
    hosts: dict[str, list[str]] = defaultdict(list)
    for u in urls:
        hosts[(urllib.parse.urlsplit(u).hostname or "").lower()].append(u)
    queues, out = list(hosts.values()), []
    while queues:
        out += [q.pop(0) for q in queues]
        queues = [q for q in queues if q]
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("files", nargs="*", type=Path, help="files to read (default: workbooks, docs, glossary)")
    ap.add_argument("--out", type=Path, help="also write the Markdown report here")
    ap.add_argument("--workers", type=int, default=12, help="requests in flight overall (default 12)")
    ap.add_argument("--per-host", type=int, default=2, help="requests in flight to one host (default 2)")
    ap.add_argument("--delay", type=float, default=0.5, help="seconds between requests to one host (default 0.5)")
    ap.add_argument("--timeout", type=float, default=20, help="seconds per request (default 20)")
    ap.add_argument("--list", action="store_true", help="print the URLs and where they are; check nothing")
    a = ap.parse_args(argv)
    files = [f.resolve() for f in a.files] or default_files()
    where = extract(files)
    if a.list:
        for u, locs in where.items():
            print(u, " ".join(locs))
        return 0
    ctx = ssl.create_default_context()
    polite = Polite(a.per_host, a.delay)
    t0 = time.monotonic()
    results = []
    with cf.ThreadPoolExecutor(a.workers) as ex:
        futs = [ex.submit(check, u, polite, a.timeout, ctx) for u in interleave(list(where))]
        for i, f in enumerate(cf.as_completed(futs), 1):
            results.append(f.result())
            if i % 100 == 0:
                print(f"  {i}/{len(futs)}", file=sys.stderr, flush=True)
    text = report(results, where, time.monotonic() - t0)
    if a.out:
        a.out.parent.mkdir(parents=True, exist_ok=True)
        a.out.write_text(text)
    print(text)
    return 1 if any(r["cls"] in FAILING for r in results) else 0


if __name__ == "__main__":
    sys.exit(main())

"""Shared rules for PYITE's defense tests: the small scripts a security lab runs to check its own defenses.

Each test is small on purpose: you can read exactly what it sends. Each one
  - runs only on a lab link: it refuses eth0 (the container's management network) and lo,
  - stays inside the traffic budget (docs/WORKBOOK_ICD.md §8.6): at most 500 frames a second,
    10 000 frames and 60 seconds per run,
  - prints what it sent, so a check or the Tests panel can show it.

For the lab only: sending this traffic on networks you don't own, or aren't allowed to test, is illegal.
"""
import argparse
import os
import sys
import time

MAX_RATE, MAX_FRAMES, MAX_SECS = 500, 10_000, 60


def parser(desc: str) -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=desc + " (PYITE defense test: lab links only)")
    p.add_argument("-i", "--iface", default="eth1", help="lab interface to send on (default eth1; never eth0)")
    return p


def check_iface(iface: str) -> None:
    if iface in ("eth0", "lo") or not os.path.exists(f"/sys/class/net/{iface}"):
        sys.exit(f"refusing interface '{iface}': defense tests run on lab links only (eth1, eth2, ...)")


def send(frames, iface: str, rate: float, label: str) -> int:
    """Send frames (an iterable of scapy packets) at most `rate` a second, within the budget."""
    from scapy.all import conf
    check_iface(iface)
    rate = max(1.0, min(float(rate), MAX_RATE))
    sock = conf.L2socket(iface=iface)
    start, n = time.time(), 0
    try:
        for f in frames:
            if n >= MAX_FRAMES or time.time() - start > MAX_SECS:
                print(f"budget reached: stopped at {n} frames")
                break
            sock.send(f)
            n += 1
            wait = start + n / rate - time.time()
            if wait > 0:
                time.sleep(wait)
    finally:
        sock.close()
    print(f"{label}: sent {n} frames on {iface} in {time.time() - start:.1f} s")
    return n


def my_mac(iface: str) -> str:
    return open(f"/sys/class/net/{iface}/address").read().strip()

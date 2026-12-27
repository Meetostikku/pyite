"""Split a dispatch.py capture (dispatch-logs/<run>/capture-<id>.txt, made with script-<series>.txt here) into this
folder's fixtures: <step>/export.json, <step>/<node>.table-<n>.json, <step>/<node>.vrf-<v>.ip.json,
<step>/<node>.vrf-<v>.frr.json. Usage: split_capture.py capture.txt outdir"""
import re
import sys
from pathlib import Path

cap, out = Path(sys.argv[1]).read_text(), Path(sys.argv[2])
step = None
for block in re.split(r"(?m)^(?=## |### )", cap):
    if block.startswith("## "):
        step = block[3:].split(" (")[0].split()[0].strip()
        continue
    if not block.startswith("### ") or not step:
        continue
    head, _, body = block.partition("\n")
    node, _, cmd = head[4:].partition(": ")
    node = node.replace(" (shell)", "")
    d = out / step
    d.mkdir(parents=True, exist_ok=True)
    if cmd.strip() == "cloudsync export":
        (d / "export.json").write_text(body.strip() + "\n")
        continue
    for part in re.split(r"(?m)^== ", body)[1:]:
        h, _, txt = part.partition("\n")
        txt = re.sub(r"\n?\[exit \d+\]\s*$", "", txt.strip()).strip()
        if not txt or txt == "[]":
            continue
        m = re.match(r"ip -j route show table (\d+)", h)
        if m:
            (d / f"{node}.table-{m.group(1)}.json").write_text(txt + "\n")
        m = re.match(r"ip -j route show vrf (\S+)", h)
        if m:
            (d / f"{node}.vrf-{m.group(1)}.ip.json").write_text(txt + "\n")
        m = re.match(r"vtysh show ip route vrf (\S+) json", h)
        if m:
            (d / f"{node}.vrf-{m.group(1)}.frr.json").write_text(txt + "\n")

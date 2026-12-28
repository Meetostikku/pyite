"""Embed files into init scripts: insert after the first line matching ANCHOR a block that writes each file."""
import os, sys, pathlib
C = pathlib.Path(sys.argv[1])
def block(files, why):
    out = [f"# {why}"]
    for dest, src, mode in files:
        text = (C / src).read_text()
        assert "EOF_COPPERLEAF" not in text
        if not text.endswith("\n"): text += "\n"
        out.append(f"mkdir -p {os.path.dirname(dest)}")
        out.append(f"cat > {dest} <<'EOF_COPPERLEAF'\n{text}EOF_COPPERLEAF")
        if mode: out.append(f"chmod {mode} {dest}")
    return "\n".join(out) + "\n"
def insert(script, anchor, blk):
    p = C / script; s = p.read_text()
    i = s.index(anchor); j = s.index("\n", i) + 1
    p.write_text(s[:j] + blk + s[j:])
tools = ["chg", "chg-check", "chg-watch", "pr", "probe-history", "probelib.py", "nb-seed", "docslib.py"]
ctl_files = [(f"/opt/copperleaf/tools/{t}", f"tools/{t}", "755" if "." not in t else "644") for t in tools]
ctl_files += [("/opt/copperleaf/keys/you", "keys/you", "600"), ("/opt/copperleaf/keys/you.pub", "keys/you.pub", "644"),
              ("/opt/copperleaf/copperleaf-netbox.yml", "copperleaf-netbox.yml", "644")]
insert("ctl.sh", "ip -6 route del default dev eth0", "\n" + block(ctl_files,
  "The team's tools, your key and Copperleaf's NetBox fixture, written where the rest of this script expects them\n# (/opt/copperleaf). Each is a file of its own in the team's tool folder; here they are written in full."))
net = []
for root, _, fs in os.walk(C / "network"):
    for f in sorted(fs):
        rel = os.path.relpath(os.path.join(root, f), C)
        net.append(("/opt/copperleaf/" + rel, rel, "755" if f.endswith(".sh") else None))
trk = []
for root, _, fs in os.walk(C / "tracker"):
    for f in sorted(fs):
        rel = os.path.relpath(os.path.join(root, f), C); trk.append(("/opt/copperleaf/" + rel, rel, None))
for f in sorted(os.listdir(C / "tracker-seed")):
    trk.append((f"/opt/copperleaf/tracker-seed/{f}", f"tracker-seed/{f}", None))
rt = [(f"/opt/copperleaf/routers/{r}.conf", f"{r}.conf", None) for r in ("edge1", "edge2", "core1", "core2")]
gk = [("/opt/copperleaf/keys/ci", "keys/ci", "600"), ("/opt/copperleaf/keys/ci.pub", "keys/ci.pub", "644"),
      ("/opt/copperleaf/bots.yaml", "bots.yaml", None)]
insert("git.sh", "ip -6 route del default dev eth0", "\n" + block(net + trk + rt + gk,
  "The repositories' first contents (netops/network, ops/tracker), the earlier change requests, the routers'\n# configurations (the same files as configs/<router>.conf: keep the two the same), ci's key and the colleagues' rules,\n# written where the rest of this script expects them (/opt/copperleaf)."))
keys = [("/opt/copperleaf/keys/you.pub", "keys/you.pub", None), ("/opt/copperleaf/keys/ci.pub", "keys/ci.pub", None)]
for s, a in (("router-init.sh", "ip route del default dev eth0"), ("web.sh", "ip -6 route del default dev eth0")):
    insert(s, a, block(keys, "the public halves of the two test keys this machine trusts (you on ctl, ci on git)"))

#!/usr/bin/env python3
"""embed.py: copy the shared files (tools/, keys/, the fixture, the routers' configs) into the init scripts.

A lab node gets one file from configs/ (its init script; `labctl clab --write` keeps no other bind), so every file
a node needs travels inside its init script as a here-document. The originals stay here, one copy each:
    configs/copperleaf-netbox.yml     the fixture
    configs/tools/*                   nb-seed, docs-collect, docs-reconcile, docs-generate, docs-check, docslib.py
    configs/keys/*                    the lab's SSH test key pairs
    configs/<router>.conf             what each router runs (git's netops/network starts from them)
In an init script, a line `# @embed SRC DEST MODE` is followed by the generated block up to `# @end`; this script
rewrites each block from SRC. Run it after changing any of those files:  python3 configs/embed.py
(the series' other copies, docs-troubleshooting/configs, are rewritten by the same script).
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
TARGETS = [HERE / n for n in ("ctl.sh", "git.sh", "router-init.sh", "web.sh")]
TS = HERE.parent.parent / "troubleshooting" / "configs"
TARGETS += [TS / n for n in ("ctl.sh", "git.sh", "router-init.sh", "web.sh")]
MARK = re.compile(r"^# @embed (\S+) (\S+) (\d+)$")


def block(src, dest, mode, base):
    f = base / src if (base / src).exists() else HERE / src    # the target's own folder first (its own router files)
    text = f.read_text()
    tag = "EOF_" + re.sub(r"[^A-Za-z0-9]", "_", pathlib.Path(src).name).upper()
    assert tag not in text, f"{src} contains {tag}"
    if not text.endswith("\n"):
        text += "\n"
    d = str(pathlib.PurePosixPath(dest).parent)
    return f"mkdir -p {d}\ncat > {dest} <<'{tag}'\n{text}{tag}\nchmod {mode} {dest}\n"


changed = 0
for t in TARGETS:
    if not t.exists():
        continue
    lines = t.read_text().splitlines(keepends=True)
    out, i = [], 0
    while i < len(lines):
        m = MARK.match(lines[i].rstrip("\n"))
        out.append(lines[i])
        i += 1
        if not m:
            continue
        while i < len(lines) and lines[i].rstrip("\n") != "# @end":
            i += 1
        if i == len(lines):
            sys.exit(f"{t}: '# @embed {m.group(1)}' has no '# @end'")
        out.append(block(*m.groups(), t.parent))
        out.append(lines[i])
        i += 1
    new = "".join(out)
    if new != t.read_text():
        t.write_text(new)
        changed += 1
        print(f"embed.py: wrote {t.relative_to(HERE.parent.parent)}")
print(f"embed.py: {changed} file(s) changed")

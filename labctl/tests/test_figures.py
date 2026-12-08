"""```figure lint (ICD §6.6): labctl validate makes the same checks labctl/ui/figure.js does."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite.core import figure_errors, figure_lint

UI = Path(__file__).resolve().parents[1] / "ui" / "figure.js"

IPV4 = """type: header
title: IPv4 header
fields:
  - {name: Version, bits: 4, value: 4}
  - {name: IHL, bits: 4}
  - {name: DSCP, bits: 6}
  - {name: ECN, bits: 2}
  - {name: Total Length, bits: 16}
  - {name: Options, bits: var}
"""
STACK = """type: stack
title: Router on a stick
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4, bytes: 20, group: packet}
hops:
  - {at: "pc1 → sw1", values: {IPv4: TTL 64}, drop: [802.1Q tag]}
  - {at: "sw1 → r1", values: {802.1Q tag: VID 10, IPv4: TTL 64}}
"""


def test_good_figures_pass():
    assert figure_errors(IPV4) == []
    assert figure_errors(STACK) == []


@pytest.mark.parametrize("src, want", [
    ("type: pie\ntitle: x\n", "not one of header, stack"),
    ("type: header\nfields: [{name: A, bits: 8}]\n", "needs a title"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 7}]\n", "7 bits, not whole bytes"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 8, bytes: 1}]\n", "bits or bytes"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: lots}]\n", "positive whole number"),
    ("type: header\ntitle: t\nfields: [{name: A, bits: 8, colour: red}]\n", "unknown key 'colour'"),
    ("type: header\ntitle: t\nfields: [{name: TPID, bits: 16, value: 0x8100}]\n", "hex value must be quoted"),
    ("type: header\ntitle: t\nwidth: 24\nfields: [{name: A, bits: 8}]\n", "width is 8, 16 or 32"),
    ("type: stack\ntitle: t\nlayers: [{name: A}]\nhops: [{at: x, values: {B: 1}}]\n", "'B', which is not a layer"),
    ("type: stack\ntitle: t\nlayers: [{name: A}, {name: A}]\n", "share a name"),
    ("type: header\ntitle: [unclosed\n", "not valid YAML"),
])
def test_bad_figures_fail(src, want):
    assert any(want in e for e in figure_errors(src)), figure_errors(src)


def test_lint_finds_blocks_in_a_readme():
    text = f"# T\n\n```figure\n{IPV4}```\n\nprose\n\n```figure\ntype: header\ntitle: t\nfields: [{{name: A, bits: 3}}]\n```\n"
    errs = figure_lint(text)
    assert len(errs) == 1 and errs[0].startswith("README: figure 2:")


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_renderer_draws_what_the_lint_passes():
    import yaml
    js = f"""const F=require({json.dumps(str(UI))});
for (const s of {json.dumps([yaml.safe_load(IPV4), yaml.safe_load(STACK)])}) {{
  const svg=F.svg(s); if(!svg.startsWith("<svg")) throw new Error("no svg"); }}
try {{ F.svg({{type:"header",title:"t",fields:[{{name:"A",bits:3}}]}}); process.exit(3); }} catch(e) {{}}
console.log("ok")"""
    r = subprocess.run(["node", "-e", js], capture_output=True, text=True)
    assert r.returncode == 0 and r.stdout.strip() == "ok", r.stderr

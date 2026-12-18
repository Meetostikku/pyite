"""`labctl new` and `labctl prompt`: make it easy for anyone (or an LLM) to author labs."""
from __future__ import annotations

from pathlib import Path

import yaml

from . import core

FRR_CFG = """frr defaults datacenter
hostname {name}
!
interface lo
 ip address 10.255.0.{n}/32
!
{ifaces}
"""

SRL_CFG = """set / system name host-name {name}
set / interface system0 subinterface 0 ipv4 admin-state enable address 10.255.0.{n}/32
set / network-instance default interface system0.0
{ifaces}
"""


def new_lab(where: str, title: str, kind: str, routers: int) -> Path:
    """where: <slug> for your own lab (packs/my/), or <NN-module>/<NN-slug> for a course lab (ADR-0013)."""
    path = core.new_lab_dir(where)
    (path / "configs").mkdir(parents=True)
    (path / "solution").mkdir()
    names = [f"r{i}" for i in range(1, routers + 1)]
    ifname = (lambda i: f"e1-{i}") if kind == "srl" else (lambda i: f"eth{i}")
    links, ifaces = [], {n: [] for n in names}
    for i in range(routers - 1):  # a simple chain r1 - r2 - r3 ...
        a, b = names[i], names[i + 1]
        a_if, b_if = ifname(2), ifname(1)
        links.append(f"{a}:{a_if} -- {b}:{b_if}")
        net = f"10.0.{i}."
        ifaces[a].append((a_if, net + "0/31"))
        ifaces[b].append((b_if, net + "1/31"))
    nodes = {}
    for n_i, n in enumerate(names, 1):
        if kind == "srl":
            lines = []
            for ifc, ip in ifaces[n]:
                lines += [f"set / interface {ifc} admin-state enable",
                          f"set / interface {ifc} subinterface 0 ipv4 admin-state enable address {ip}",
                          f"set / network-instance default interface {ifc}.0"]
            (path / "configs" / f"{n}.cli").write_text(SRL_CFG.format(name=n, n=n_i, ifaces="\n".join(lines)))
            nodes[n] = {"kind": "srl", "config": f"{n}.cli", "pos": [n_i * 200, 100]}
        else:
            blocks = [f"interface {ifc}\n ip address {ip}\n!" for ifc, ip in ifaces[n]]
            (path / "configs" / f"{n}.conf").write_text(FRR_CFG.format(name=n, n=n_i, ifaces="\n".join(blocks)))
            nodes[n] = {"kind": "frr", "config": f"{n}.conf", "pos": [n_i * 200, 100]}
    lab = {   # id, module and order come from the folder (ADR-0013)
        "title": title,
        "level": "intermediate",
        "duration": 30,
        "tags": [],
        "summary": "One-line description shown in the lab list.",
        "objectives": ["What the learner will be able to do after this lab"],
        "topology": {"nodes": nodes, "links": links},
        "checks": [{"name": "r1 can reach r2 loopback", "node": "r1",
                    "cmd": "ping -c2 -W1 10.255.0.2", "via": "sh", "contains": " 0% packet loss"}],
    }
    (path / "lab.yaml").write_text(yaml.safe_dump(lab, sort_keys=False, width=110))
    from . import clabsrc
    clabsrc.migrate(core.load_lab(path))     # the topology lives in <id>.clab.yml (ADR-0016)
    lab_id = core.load_lab(path).id
    # outline from docs/WORKBOOK_ICD.md section 4
    (path / "README.md").write_text(f"# {title}\n\n## Scenario\n\n| Node | Role | Loopback | Interfaces |\n"
                                    f"|------|------|----------|------------|\n\n## Part 1 — <Concept>\n\n"
                                    f"**Task 1.** ...\n\n## Verify\n\n```console\nlabctl check {lab_id}\n```\n\n"
                                    f"## Further consideration\n")
    return path


def authoring_prompt(description: str) -> str:
    spec = (core.REPO / "docs" / "LAB_FORMAT.md").read_text()
    icd = (core.REPO / "docs" / "WORKBOOK_ICD.md").read_text()
    ex = core.find_lab("bgp-ebgp-fundamentals")
    example = ex.series["path"] if ex.series else ex.path
    files = []
    for f in sorted(example.rglob("*")):
        if f.is_file():
            files.append(f"--- {f.relative_to(example)} ---\n{f.read_text()}")
    kinds = yaml.safe_dump({k: {"description": v["description"]} for k, v in core.kinds().items()})
    return f"""You are writing a lab for PYITE, an open-source network lab system built on containerlab.

Write a complete lab for this request:

    {description}

Output every file of the lab directory, each preceded by a line of the form `--- <relative path> ---`:
lab.yaml, README.md (the workbook), configs/<node>.<cli|conf|sh> (starting configs) and
solution/task<N>/<node>.<cli|conf|sh> (each task's fix/answer, applied on top of the running config).

Rules:
- Only use these node kinds:
{kinds}
- Follow the Workbook ICD below exactly, including its AI generation protocol (section 10).
- Configs must be syntactically valid for the platform and version (SR Linux 25.x CLI `set /` commands,
  FRR 10.x frr.conf). Prefer FRR for MPLS/SR-MPLS/SRv6, SR Linux for EVPN/data-center labs.
- Starting configs set up the "before" state; the learner's tasks move it to the "after" state.
  Troubleshooting labs ship deliberately broken configs, and the README must not reveal the fault.
- Every objective needs at least one automated check that fails before and passes after the solution.
- Checks run the command through the node CLI (sr_cli / vtysh) unless `via: sh`.
  Prefer `| as json` (SR Linux) or `json` (FRR) output with `jq` + `equals` for robust checks.

The workbook ICD (how the README, show blocks, checks and conventions must look):

{icd}

The lab format specification (lab.yaml reference):

{spec}

A complete example lab:

{chr(10).join(files)}
"""

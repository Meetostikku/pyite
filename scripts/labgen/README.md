# labgen: labs generated from a spec

A big lab (docs/BIG_LABS.md) has 50 to 100 nodes. Writing their configs by hand means a change of
addressing or AS numbering is fifty edits. Instead the lab folder holds one `spec.yaml` that says what
the network is, and labgen writes the rest:

```
labs/19-big-labs/03-three-data-centers/
  spec.yaml        the network: blocks, tiers, link rules, address pools, segments, hosts   (hand-written)
  lab.yaml         title, checks, tests, flows                                              (hand-written)
                   … then, below the GENERATED marker: topology, ipam, groups               (generated)
  configs/         every router's .conf and -init.sh, every host's .sh                       (generated)
  solution/        the challenges' reference solutions                                      (hand-written)
```

```
.venv/bin/python scripts/labgen/labgen.py labs/19-big-labs/03-three-data-centers     # on the Mac
python3 /pyite/scripts/labgen/labgen.py /pyite/labs/19-big-labs/03-three-data-centers  # in the VM
```

It prints the node count and a memory estimate (61 MB per FRR router, measured), and checks every
flow in `lab.yaml` against the topology (each hop's interfaces exist and lead to the next hop).

**Why it lives in `scripts/labgen/` and the spec next to the lab:** the engine is shared by every
generated lab (Labs 1 and 2 next, and later Linux, Ansible or Terraform labs that need many similar
nodes), while the spec is that lab's source and belongs with it. A lab can also carry its own
renderer (`<name>.py` next to `spec.yaml` is found before the shared one), so a lab-specific role
never has to go into the shared file.

## The engine and the renderers

The engine (`labgen.py`) knows nothing about BGP, EVPN or FRR. It turns the spec into nodes, links,
addresses, map positions, groups and an IPAM table. What each node's files say is decided by a
**role renderer**, a Python module named by `renderer:` with one function per role:

```python
def role_dc_leaf(node, lab) -> {"conf": "...", "init": "...", "node": {extra lab.yaml fields}}
```

`node` has `name`, `kind`, `role`, `block`, `tier`, `asn`, `lo`, `vars`, `attrs` (`i`, `n`, `pod`,
`plane`, ...) and `ifaces` (each with `name`, `addr`, `plen`, `peer`, `peer_addr`, `vrf`, `link`
attributes, and `host` on an access port). `lab` gives `nodes`, `segments` and `spec`.
`frr_roles.py` has the FRR and Linux roles used by Lab 3 (see its docstring): `dc-fabric`,
`dc-leaf`, `dc-border`, `isp-pe`, `isp-router`, `edge-router`, `host`. `ai_roles.py` has Lab 2's
(a rail-optimized GPU fabric on BGP unnumbered, multi-NIC GPU servers, RED/ECN ports) and
`internet_roles.py` Lab 1's (tier-1s with LDP, SR-MPLS or SRv6, regionals, access ISPs with BNGs, IXP
route servers, an anycast CDN, DNS, RPKI). Each iface also says which end of its link it is (`side`:
`a` or `b`), so a renderer can read direction from a link (Lab 1: `transit` means a buys from b).

## spec.yaml

```yaml
renderer: frr_roles            # roles module (next to the lab, or scripts/labgen/)
evpn: {...}                    # any other top-level section is free-form, for the renderer (lab.spec)

blocks:                        # a box on the map: a site, a provider, a data center
  dc2:
    title: "DC2 · 3-tier"
    kind: dc                   # free text, copied to groups: (the viewer styles by it)
    box: [x, y, w, h]          # where the box sits on the map
    prefix: "dc2-"             # node-name prefix (default "<block>-"; "" for none)
    loopbacks: 10.102.255.0/24 # one /32 per node, in node order
    p2p: 10.102.0.0/24         # one /31 per link made by this block's link rules
    vars: {...}                # handed to every node of the block
    segments:                  # LANs hosts attach to (gw is host .1 unless gw: N)
      apps: {vrf: prod, vni: 10010, prefix: 10.2.10.0/24}
    segment_sets:              # many alike: one per value of each `for:` name (1..N), "=" values evaluated
      - {for: {rail: 8, pod: 5}, name: "r{rail}p{pod}", prefix: "10.{rail}.{pod}.0/24", rail: "=rail"}
    tiers:                     # top to bottom on the map, one row each (row: N to share a row)
      - tier: leaf
        name: "p{pod}-leaf{i}" # {i} index in its pod/plane, {n} index in the tier, {pod}, {plane}
        pods: 2                # repeat per pod (the box splits into columns)
        planes: 2              # or per plane
        count: 4               # per pod / plane
        role: dc-leaf
        asn: "=65220 + n"      # "=" makes it a Python expression over i, n, pod, plane and the vars
        label: "Leaf · VTEP"
        attrs: {plane: "=i"}   # extra attributes link rules can match on
        vars: {...}            # values may be "=" expressions too
        span: [0, 0.7]         # the part of the box's width this tier's row uses (default all of it)
        kind: host             # a node kind other than the spec's (an IXP's switch is a Linux host)
    links:                     # rules: every A-tier node to every B-tier node...
      - {a: spine, b: leaf, same: [pod]}    # ...that share these attributes
      - {a: r, b: r, kind: core}            # a tier to itself: each pair once; kind is free text
      - {a: p, b: pe, when: "a['i'] in (b['i'], b['i'] % 4 + 1)"}   # only pairs where this holds
      - {a: spine, b: leaf, numbered: false} # no addresses: BGP unnumbered over link-local IPv6

links:                         # between blocks, one by one
  - {a: dc1-border1, b: ispa-pe1, kind: vpn, pool: 100.64.2.0/24, b_vrf: corp}
                               # a_vrf / b_vrf: that side's VRF; any other key reaches the renderer
  - {a: reg1-r3, b: ixp1-switch, kind: ixp, segment: ixp1/lan, ip: 10}
                               # a's port on a shared LAN (an IXP): host 10 of that segment; b unaddressed
link_sets:                     # links like host_sets below: `for:` products, "=" values

hosts:                         # each host: its node, segment, address and anything the role needs
  dc1-db: {at: dc1-leaf3, segment: dc1/apps, ip: 12, app: db-primary}   # ip: N = host N of the segment
  isp1-user1: {at: isp1-bng1, segment: isp1/subs1, ip: dhcp}            # asks for its address at boot
  rpki: {nics: [{at: t1b-pe1, segment: t1b/services, ip: 10},          # several NICs: eth1, eth2, ...
                {at: ixp1-switch, segment: ixp1/lan, ip: 5}]}           # the first is the default route

host_sets:                     # many alike: one host per value of each `for:` name, "=" values evaluated
  - {for: {pod: 5, slot: 4}, name: "p{pod}-gpu{slot}", nics: "=[...]", app: gpu}

nodes:                         # per-node vars and labels on top of the tiers
  dc2-web: {vars: {down: true}}

overrides:                     # edits to one node's generated files, kept across regenerations
  dc2-p2-spine2:
    conf_replace: [["old text", "new text"]]   # fails loudly if the old text is gone
    conf_append: "..."                         # also init_replace / init_append
```

Outputs per node: `configs/<name>.conf` (routers) or `<name>.sh` (hosts), and `<name>-init.sh` when
the role returns one (the node's `init:` script, LAB_FORMAT.md). Files of nodes no longer in the spec
are removed. Interfaces are numbered in link order: a block's rules in order, then `links:`, then hosts.

The generated `groups:` list every block, pod and plane with its box and members, for the big-lab
viewer's collapsible boxes and its "map fills in" start-up state.

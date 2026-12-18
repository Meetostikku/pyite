# Machine sizes (T-shirt model)

Status: **decided and built.** The decisions are at the end. The sizes S to XXL are in the installers
(`vm/up.sh --size`, `up.ps1 -Size`) and in labctl (`labctl/pyite/resources.py`); each lab's size is
computed from its nodes and shown in the UI; the Mixed and FRR-only lab versions (decision 7) are in the
**Aa** menu. [INSTALL.md](INSTALL.md#requirements) has the sizes as they ship and which labs need more
than S. The measurements and lab survey below are from 2026-11-24, before the Linux, cybersecurity and
telephony modules: their server nodes (Debian or AlmaLinux with systemd as process 1) weigh more than
the plain Linux hosts measured here.

## The idea

PYITE should run well on a 16 GB laptop and still have something to offer a 64 GB, 32-core
workstation. Each machine gets a size, S to XXL, and each lab says which size it needs. Small
machines get labs built from FRR and Linux hosts; big machines also get SR Linux-heavy and
large topologies.

## What things cost (measured, 2026-11-24)

The resource meter reads each container's cgroup (`.run/footprint.json`):

| Node kind | Memory, settled | Notes |
|---|---|---|
| SR Linux (`srl`) | ≈ 1.5 GB | Boots for 1–2 minutes at high CPU; idle afterwards |
| FRR (`frr`) | ≈ 55 MB | Boots in seconds |
| Linux host (`host`) | ≈ 14 MB | |
| PYITE itself (UI, captures, Edgeshark) | ≈ 100 MB | Grows with running captures |

So an SR Linux node costs about as much as **28 FRR routers**. Memory is the limit for SR Linux.
For FRR the limit is CPU, during convergence and when many captures run.

## Where today's labs stand

59 topologies (including the old IS-IS labs still being converted); 40 use SR Linux, but mostly as **one or two nodes** that peer with FRR (the
"two vendors agree" point). Per module, the most SR Linux nodes in one topology:

| Module | Max SR Linux | Max nodes | Memory, roughly |
|---|---|---|---|
| 01-basics, 03-routing, 08-bgp, 09-internet-edge | 1–2 | 6–10 | 1.6–3.1 GB |
| 06-ospf, 07-isis | 2–3 | 8–9 | 3.1–4.6 GB |
| 02-switching, 12-mpls, 13-sr-mpls, 14-srv6 | 0 | 6–10 | < 0.6 GB |
| **15-datacenter** | **4–5** | 8 | **6.2–7.6 GB** |

Every lab fits today's 16 GB VM on its own. Two SR Linux-heavy labs at once (an agent's and a
learner's) don't. The sizes matter less for today's labs than for what we'd like to add:
real-size fabrics (8–32 leaves), BGP with many peers or full tables, IGP scale and convergence,
and multi-site EVPN.

## Proposed sizes

Sizes are defined by **what the VM gets**, not the host: on a Mac or Linux host the VM can have about 60–75 % of
the machine's memory.

| Size | VM memory / CPUs | Typical host | What runs |
|---|---|---|---|
| **S** | 8–12 GB / 4–6 | 16 GB laptop | FRR and hosts, up to ~40 nodes; at most 2 SR Linux (*decision 3*) |
| **M** | 16 GB / 8 | 24–32 GB | Every current lab, one at a time (today's VM) |
| **L** | 24–32 GB / 12–16 | 48 GB | Data center labs alongside others; ~15 SR Linux |
| **XL** | 48 GB / 24 | 64 GB | Real-size fabrics (16 leaves on SR Linux), big BGP |
| **XXL** | 64 GB+ / 32+ | 96–128 GB | 30+ SR Linux nodes, multi-site, several labs at once |

A lab's size is **computed, not declared**: from its nodes and the measured footprints, plus
headroom (VM base ~1.5 GB, 0.5 GB spare). `labctl validate` prints it, and the UI shows it.
Authors and agents only choose node kinds; the size follows.

## How a lab supports more than one size

The hard part. Checks and solutions are written in each node's own CLI (`sr_cli` or `vtysh`),
so a node that can be either kind needs two configs, two solutions and two sets of check commands.

**A. Size labels only (recommended to start).** Each topology keeps its node kinds; its size is
computed and shown. Labs above the machine's size stay visible, with a badge and the fit warning
(already built), so you can still try one. No duplication. Bigger labs are simply new labs.

**B. FRR-first, with an optional SR Linux flavour.** Every topology works with FRR alone. A node may
also have an SR Linux flavour, with its own config, solution and check commands (`checks:` gains
`srl:` / `frr:` variants), used when the machine is big enough or the learner picks
"multi-vendor". This gives S users every module, but doubles the authoring work wherever there's a
flavour, and checks need a per-kind form.

**C. A `router` kind resolved per size.** Like B, but for every router, with configs generated
from one neutral description. That means a config generator for two NOSes: too much for now.

Suggested path: **A now; B only where it buys a module for S users**, starting with
15-datacenter (FRR does EVPN-VXLAN, IRB and EVPN multihoming on the Linux kernel). That one
FRR-flavoured module makes S complete. Everything else is already S-sized.

## Where FRR falls short

| Feature | FRR | Affects |
|---|---|---|
| OSPF, IS-IS, BGP (RR, communities, MP-BGP, RPKI, BMP), BFD, VRRP, PIM | yes | — |
| LDP, MPLS L3VPN, SR-MPLS, TI-LFA (IS-IS), flex-algo (IS-IS) | yes, with the kernel's MPLS | — |
| SRv6 (locators, L3VPN, uSID) | yes, kernel version matters | 14-srv6 (already FRR) |
| EVPN-VXLAN, IRB, multihoming | yes, kernel data plane; multihoming needs PYITE's helper (below) | 15-datacenter flavour |
| RSVP-TE | **no** | a future TE lab would need SR Linux (or SR-TE only) |
| gNMI / YANG streaming telemetry | **not out of the box** | the automation module |
| VPLS, L2VPN pseudowire data plane | **no** (the kernel has no VPLS) | future L2VPN labs |
| A model-driven CLI (like SR Linux, Junos) | no: Cisco-like | the vendor tabs cover other syntaxes |

**EVPN on FRR, tested (P08 trial, 2026-11-25).** A 2-spine, 3-leaf FRR fabric with a host
dual-homed by LACP (a trial lab, kept in git at commit 82a8876: `scripts/dev/packs/frrtrial`) runs everything 15-datacenter teaches: EVPN-VXLAN
(Route Types 2 and 3), symmetric IRB over an L3 VNI with /32 host routes and Route Type 5, and
multihoming (Route Types 1 and 4, preference DF election, aliasing as ECMP to both ES leaves, mass
withdraw: one ping lost in 100 when a leaf's host link fails). FRR 10.4.1 on Linux 6.8 leaves three
data-plane gaps, which `images/frr/pyite-evpn-mh.sh` fills: DF filtering and split horizon (no kernel
hook upstream; done with tc), remote-ES MAC entries (the kernel now rejects zebra's dynamic nexthop
FDB entries) and neighbor sync between ES peers (rejected flag bits). FRR is working on the second
upstream; recheck the helper when the image moves past 10.4. The LACP bond with a shared
system MAC (the "MC-LAG without a peer link" step) works as on SR Linux. Not tested: the border-leaf
handoff (VRF-lite and eBGP Route Type 5, expected to work).

An FRR-only PYITE is also **fully open source**, in line with the project's licensing aim
(docs/THIRD_PARTY.md): SR Linux is its only proprietary dependency.

## Choosing the VM's size

- **The deployment script takes the size as a variable** (user, 2026-11-24), e.g.
  `install.sh --size L` or `PYITE_SIZE=L`, and creates the VM from it: memory and CPUs from the
  table above, written into the Lima config.
  Without a size, it reads the host (macOS `sysctl hw.memsize hw.ncpu`, Linux `/proc`) and suggests
  the largest size that leaves the host about a third of its memory and a quarter of its cores. A
  size too big for the host is refused, with the reason.
- Changing size later reruns the script with a new size: Lima resizes the VM on its next start
  (`limactl edit pyite --memory … --cpus …`), and labs and progress are kept.
- The chosen size is recorded (e.g. in `.run/size`), so the UI and `labctl` can name it without
  guessing from the VM's numbers.
- The UI reads the VM's size from the resource meter (`/api/resources`) and names it: "This VM: M".

**Built (P02, 2026-11-25).** `labctl/pyite/resources.py` computes a lab's size (`size_for`: the smallest
size whose memory holds the nodes plus 1.5 GB for the VM and 0.5 GB spare); `labctl validate` prints
it and `/api/labs` carries it. The VM's size is recorded as `size:` in `/etc/pyite/settings.yaml`
(`install.sh --size`, passed on by `vm/up.sh --size`), or read from its memory when not recorded.
`vm/up.sh` defaults to M, suggests the largest size leaving the host a third of its memory, refuses
one leaving less than a quarter, caps CPUs at three quarters of the host's, and resizes an existing VM
(stop, `limactl edit`, start). In the UI: a badge on lab rows above S (amber above this VM), a size pill
by the lab's state, a "Bigger than this VM" note with Start anyway, and the size in the meter header.
Today's labs: 135 S, 23 M (SR Linux topologies of 3 or more nodes), none above M.

## UX sketches

Lab rows in the drawer and on the home page, with the size badge (only shown above S):

```
  ▾ 15 · Data center                      2 h 10 m
     ● Leaf-spine underlay           [L]   25 m
     ○ EVPN-VXLAN layer 2            [L]   25 m
```

A lab above this VM's size: a note on its page, and Start still works (with the fit warning):

```
┌──────────────────────────────────────────────────────────────┐
│ ⚠ This lab is size L: about 7.6 GB, mostly 5 SR Linux nodes.  │
│   This VM is M (16 GB). It runs, but nothing else will fit.   │
│   [Start anyway]   [Use the FRR version]  ← only with option B │
└──────────────────────────────────────────────────────────────┘
```

The resource meter's breakdown header names the size:

```
VM resources                         M · 8 CPUs · 16 GB
```

Settings (Display menu, or the profile): "Open-source only: run FRR versions where a lab has one,
and hide labs that need SR Linux." Optional; see decision 5.

## Decisions

1. **Sizes and thresholds: agreed** (user, 2026-11-24) as in the table above. **M is the default.**
2. **Variants only above M** (user, 2026-11-24). Labs keep their node kinds and get a computed size
   label (option A). An FRR model of a lab is made only where the lab needs more than M, so it still
   has a version that runs on the default machine. Today that's nothing: every current lab is M or
   smaller (15-datacenter included, at ~7.6 GB). It applies to the large labs we add later.
3. **S can run SR Linux** (user, 2026-11-24). No kind is banned at any size; the size is a guide.
4. **Big-machine content: a real-size EVPN fabric first** (user, 2026-11-25), on FRR now that EVPN on
   FRR is proven (P08). Then BGP at scale, IGP scale and multi-site DCI, order to be decided.
5. ~~**No open-source-only setting**~~ (user, 2026-11-24); replaced by decision 7 (user, 2026-11-27).
6. **FRR versions are separate labs** (user, 2026-11-25). The FRR-only commercial edition and any FRR
   version of an SR Linux lab use their own lab next to the original (for example a `15-datacenter-frr`
   module), with their own configs, solutions and checks; no per-kind variants inside one lab. The
   SR Linux-out build flag (P09) hides the SR Linux ones.
7. **Lab versions mode: Mixed or FRR only** (user, 2026-11-27). A per-profile setting in the Display
   menu (without a profile it's kept in the browser), default Mixed. Mixed lists the SR Linux labs; FRR
   only lists their FRR versions instead, under the same module name and place, and hides SR Linux labs
   that have none. An install without SR Linux is always FRR only (the switch shows a lock). The FRR
   versions stay separate labs (decision 6) in `labs/NN-<module>-frr/` with `id_suffix: frr`, so their
   ids are the original's plus `-frr`; a link to either version opens the one the mode lists, the lab
   page tags an FRR version, and progress is shared: an FRR version's progress is kept under the
   original's id.

**Never block a lab on a smaller VM** (user, 2026-11-24): a lab above the VM's size shows its size
badge and the fit warning, and Start always works, in case it fits anyway.

**SR Linux's free-mode limits matter for big labs.** Without a licence file, containerlab documents
the SR Linux data path as limited to 1000 packets per second, and the `sr_linux` process restarts
once a week. Fine for protocol labs; a scale or throughput lab on SR Linux would hit it. The terms
themselves are in docs/THIRD_PARTY.md.

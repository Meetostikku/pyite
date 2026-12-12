# Lab series: smaller labs on a shared topology

Status: **built 2026-11-24** (labctl, UI, test-labs; ICD §2.1). 02-switching's two labs are converted
into the `switching-mac` and `switching-vlans` series. Decisions came from the user. Since then: the conversion agent prompt
([prompts/CONVERT_AGENT.md](prompts/CONVERT_AGENT.md), queue name `cv-<module>`), series-aware
`review-labs.py`, vendor tabs in the six switching labs, and a draft conversion plan for the other
modules ([SERIES_PLAN.md](SERIES_PLAN.md)). Not built yet: **Reset this lab** as its own button
(`labctl reset` already redeploys and reapplies 1…N−1).

## Why

Long labs teach too many ideas at once, and their workbooks read as verbose however they are
rewritten. Vendor training splits big topics into short, single-idea units:

- Nokia's BGP course: peering sessions → route updates and path attributes → basic route policies
  → multi-protocol BGP ([Nokia BGP Fundamentals for Services](https://nokia.com/networks/training/src/courses/bgp-fundamentals)).
- Cisco ENARSI (300-410) teaches route maps and redistribution as their own topics, apart from BGP
  ([Cisco ENARSI course outline](https://www.cisco.com/c/dam/en_us/training-events/training/courses/enarsi.pdf)).
- Juniper's JNCIP-ENT/SP list routing policy, communities and attributes as separate objectives
  ([JNCIP-SP](https://www.juniper.net/us/en/training/certification/tracks/service-provider-routing-switching/jncip-sp.html),
  [JNCIP-ENT](https://www.juniper.net/us/en/training/certification/tracks/enterprise-routing-switching/jncip-ent.html)).
- Arista's data center track splits EVPN into fundamentals, route types 2/3/5, VRFs and IRB
  ([Arista Data Center exam data sheet](https://www.training.arista.com/hubfs/Arista_Academy_Exam_Datasheets/Data%20Center.pdf)).

## Decisions (user, 2026-11-24)

1. **Module → series → labs.** A module (08-bgp) holds a few series. A series shares one topology
   and holds 3–6 short labs: 15–25 minutes, one idea, 1–3 tasks each.
2. **Chained, no redeploy.** The series topology deploys once. Lab N starts from lab N−1 solved.
   **Next lab ▶** moves on without redeploying; jumping ahead applies the earlier labs' solutions
   first.
3. **Series rows with step dots** on the home page and in the Labs drawer (`● ◐ ○`), opening the
   next unfinished lab. Module progress counts labs.
4. **Security:** a **Security lens** section in every lab, and later a **separate security track**.

## Example: 08-bgp

```
08-bgp
├─ bgp-session   eBGP on one link (2 routers + hosts)
│   1 Bring up the session        FSM, OPEN, capabilities
│   2 Advertise a prefix          network/export, UPDATE
│   3 Read the attributes         AS_PATH, NEXT_HOP, ORIGIN in a capture
├─ bgp-ibgp      iBGP and route reflection (4 routers, IS-IS underlay)
│   1 iBGP full mesh              why next-hop-self
│   2 Route reflector             cluster-id, originator-id
├─ bgp-policy    Policy (same 4-router topology plus a customer and a peer)
│   1 Import policy               prefix lists, max-prefix
│   2 Export policy               what you announce, to whom
│   3 Communities                 tag and act on tags
│   4 Redistribution into BGP     and why it needs a filter
├─ bgp-bestpath  Best path        local-pref, AS_PATH length, MED
├─ bgp-mp        MP-BGP and IPv6
└─ bgp-ops       Convergence, then the troubleshooting tickets
```

## Files

```
labs/08-bgp/04-policy/           one directory per series: NN-<slug> inside its module (ADR-0013)
  series.yaml                    title, level, topology, ipam, tests (id, module, order come from the folders)
  configs/                       starting configs for lab 1
  01-import/                     one directory per lab: NN-<slug>
    lab.yaml                     title, duration, objectives, checks; id bgp-policy-import
    README.md                    the workbook (same ICD, much shorter)
    solution/task1/ …            per-task solution (required)
  02-export/ …
```

- A lab's starting state is `configs/` plus the solutions of every earlier lab, applied in order.
  Nothing is copied, so a fix in lab 1 flows into the rest.
- Lab ids stay globally unique (`<series id>-<slug>`, no numbers), so progress, links and the glossary
  keep working, even when labs are reordered.
- `series.yaml` holds what labs share; a lab's `lab.yaml` holds only its own checks, tests and text.
- Single labs that don't need a series (e.g. a module's final troubleshooting lab) are a plain `NN-<slug>` lab folder in the module.

## Running a series

- **Start** deploys the series topology with `configs/`, then applies solutions up to the chosen lab.
  When routers' startup configs run LDP (the kind's `ldp:` entry in `images.yaml`), it first waits,
  up to 90 s, until all their LDP sessions are up: ldpd has then taken its label blocks from zebra, so
  a VPN label a solution turns on gets the same number on every start (Q78; 144 in the MPLS L3VPN
  series, where an immediate solve gave 80). Labs without LDP don't wait.
- **Next lab ▶** (Checks panel footer and end of the workbook): if this lab isn't solved, apply its
  solution (marked "seen", not done); then open the next lab's workbook and checks. No redeploy.
- **Reset this lab** reapplies the starting state for the current lab (redeploy, then solutions
  1…N−1) when a learner breaks something.
- `labctl` gains `start <series> --at N`, `next`, and `test-labs.sh` tests a series end to end:
  for each lab, its checks fail at its start and pass after its solution.

## Home page and drawer

```
08-bgp  BGP                                   4/14
 ━━━━━━━━━━░░░░░░░░░░░░░░░░░░
 eBGP on one link     ● ● ●       3/3 ✓
 Policy               ● ◐ ○ ○     1/4
 Best path            ○ ○ ○       0/3
                      [Continue: Export policy ▶]
```

Progress stays per lab (unchanged in `progress.py`); a series is done when all its labs are.

## Workbook rules for a series lab (ICD changes)

- **One idea per lab.** Scenario of 2–4 sentences that picks up where the last lab ended.
- Budget: up to **2500 words of prose** (ICD 1.14; was 800–1200), 1–3 tasks, one diagram or show card per
  idea, one Predict. Detail beyond that goes in a "Going deeper" fold or the next lab.
- Vendor tabs (ICD §5.4) for the lab's key config and verify commands.
- **Security lens** (new, required except troubleshooting labs): 3–5 short lines at the end:
  what an attacker could do with what was just built, how you'd notice it (a real command), and how
  you'd stop it (often the next lab, or a later one in the series).

## Security track (later)

A module path that builds on the networking labs, mapped against entry-level security
certification topics: threats on a LAN (ARP and DHCP spoofing, rogue gateways), routing attacks
(hijacks, leaks, session attacks), control-plane protection, segmentation and ACLs, logging and
detection. Its labs reuse the series format and the same topologies where they can.

## Migration

1. Build the series support (files, `labctl`, UI) and convert **one** module by hand: 02-switching or
   08-bgp, as the exemplar.
2. Update the ICD and the agent prompts (series format, budgets, Security lens).
3. Re-plan CURRICULUM.md as series. Existing labs become the source material: their topology and
   tasks are split, not rewritten from nothing.
4. Restart the held agent sweeps as **conversions** to series, module by module.

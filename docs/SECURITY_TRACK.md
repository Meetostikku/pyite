# Security track: design draft

Status: **platform built** (P04, 2026-11-25); the decisions are at the end. Labs (S1 first) are
content work for agy. The platform: `role: attacker` nodes, `attack: true` tests, checks with
`attack:` that re-run it, the safety line, and four scapy scripts in `security/attacks/` (mac-flood,
arp-spoof, double-tag, bpdu-root). How to write one: WORKBOOK_ICD §8.10. The P04 trial lab (MAC
flood against a locked port) is in git at a2a2ea6 (`scripts/dev/packs/sectrial`); trials aren't kept
in the tree.

**Where the labs go** (decision 1, sketched and agreed 2026-11-25). The home page has two groups,
**Networking** and **Cybersecurity**. A security series is its own module in `labs/`, numbered from 51
(S1 → `labs/51-lan-attacks`, S2 → `52-…`), with `area: cybersecurity` and `after: <module>` in its
`module.yaml`. The Cybersecurity group is red-tinted and sits below Networking. Each module shows
"after 02-switching" with a tick when that's done, and once the prerequisite is done a nudge under it
points to the security module. **Never locked** (user): a guide, not a gate.

```yaml
# labs/51-lan-attacks/module.yaml
title: "LAN attacks"
track: lan-attacks          # lab ids: lan-attacks-<slug>
area: cybersecurity
after: 02-switching
```

## What it is for

Every lab already ends with a **Security lens**: what an attacker could do with what you just built,
how you'd notice, and how you'd stop it. The track is where those three lines turn into hands-on labs.
You run the attack, watch it on the wire, catch it, then close the door.

It is a networking-security track, not a general cybersecurity course. It covers threats that live in
the network: frames, routing, control planes and segmentation. Malware, endpoints, cryptography maths
and governance are out of scope, except where a protocol needs them, such as session authentication.

Topic order and depth follow entry-level security certifications (CompTIA Security+ and CySA+, Cisco
CyberOps Associate) the way CURRICULUM.md follows the networking tracks: topics only, no exam
content.

## Shape

- **Series, like everything else.** Each security series reuses a topology the learner already knows
  from a networking module, so the only new thing is the attack.
- **Each lab follows one loop:** attack → see it → detect it → stop it. Its check passes when the
  defence holds: the attack is re-run automatically, and the check confirms it now fails.
- **An attacker node.** A `host` container with the attack tools, labelled clearly in the topology
  (red, "attacker"). It's added to the copied topology; the networking lab's own files are untouched.
- **A detector where it helps.** Most labs detect with what's already there (`bridge monitor`,
  router logs, `tcpdump` filters, Flows history). A few later labs add a small detection node.

## Proposed series

Each series lists where it sits in the curriculum (its prerequisite module).

| # | Series | After | Labs (one idea each) |
|---|---|---|---|
| S1 | **LAN attacks** | 02-switching | MAC flooding → port limits · ARP spoofing / man-in-the-middle → static entries + inspection (simulated where the bridge can't) · VLAN hopping by double tagging → unused native VLAN · rogue switch / STP root claim → root and BPDU guard (simulated) |
| S2 | **First-hop and address attacks** | 03-routing, 04-ip-services | Rogue DHCP server → DHCP snooping (simulated) · rogue IPv6 router advertisement → RA guard · gateway takeover in VRRP → VRRP authentication / priority |
| S3 | **Segmentation and filtering** | 04-ip-services | Flat network: one host reaches everything · VLAN + ACL segmentation · stateless vs stateful filtering (nftables) · management-plane access lists |
| S4 | **Routing protocol attacks** | 06-ospf, 07-isis | Rogue OSPF neighbour injects a route → passive interfaces + authentication · LSA/LSP forgery → keyed authentication · route flooding → max-LSA / overload |
| S5 | **BGP security** | 08-bgp | Prefix hijack (more-specific) → prefix filters · route leak → roles / Only-To-Customer (RFC 9234) · RPKI origin validation · session reset by spoofed TCP → TCP-AO / GTSM (TTL security) |
| S6 | **Control-plane protection** | 08-bgp | Flooding a router's CPU → control-plane policing · BFD and protocol timers under load · rate limits and their trade-offs |
| S7 | **Detection and logging** | S1–S5 | Central syslog of every lab event · flow export (IPFIX) and spotting a scan · correlating a hijack from logs alone · final lab: find the attacker in a busy lab (troubleshooting style, no hints) |

That's about 25 short labs. S1, S3 and S5 carry most of the value and could ship first.

## What it needs that doesn't exist yet

- **An attacker image** with scapy, arping, yersinia-like tools and hping. Building it means
  downloading packages, so it needs your yes first. One alternative: a plain Alpine host plus a few
  small Python scripts in the repo, using scapy only, which needs one package install.
- **Attack scenarios in lab.yaml.** The `tests:` buttons already run commands on a node. Attacks
  would be tests on the attacker node, with a `color: red` style and a "this is an attack" label.
- **Checks that re-run the attack.** A check step that runs the attack, then asserts the victim is
  unaffected. This mostly fits today's `checks:` format, with a short pause between steps.
- **Simulated attacks** for what the Linux bridge can't do, such as DHCP snooping and ARP
  inspection. These use the existing simulate cards, labelled as simulated, like the STP labs. BPDU
  guard, root guard and port locking turned out to be real on Linux 6.8 (WORKBOOK_ICD §8.9).
- **A safety line in the workbook.** Each security lab opens with a short note: these techniques run
  only inside the lab, and using them on networks you don't own is illegal. One line, the same
  everywhere (ICD addition).

## Decisions for you

1. **Placement.** Is it a separate track on the home page (its own column of series), or woven into
   the networking modules, with S1 appearing after 02-switching in the same list?
   *Suggestion: a separate track that unlocks as its prerequisite modules are done, shown on the
   home page with a red-tinted header.* **Decided (user, 2026-11-25): a separate track, as suggested.**
2. **Attacker tooling.** Use a custom image (more tools, a download and a build), or Alpine plus scapy
   scripts kept in the repo (small, readable, one package)?
   *Suggestion: scapy scripts, since learners can read exactly what each attack sends.* **Decided (user,
   2026-11-25): scapy scripts.**
3. **First series.** Should S1 (LAN attacks) come first, or S5 (BGP security), which has the most
   real-world value for operators? **Decided (user, 2026-11-25): S1 first.**
4. **Certification mapping.** Is a coverage table against Security+ / CyberOps topics worth keeping,
   as CURRICULUM.md does for CCNA? Or should the track stay purely practical? **Decided (user,
   2026-11-25): purely practical, no cert table.**

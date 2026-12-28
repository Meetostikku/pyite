# H1: reviewing PYITE together

Thanks for helping. H1 is the human review of the course: real people working through real labs and
saying where they break, mislead or confuse. It started before the first public beta and goes on now,
one GitHub issue per finding. We split the course into packs, by subject, so each reviewer takes one or
two and nobody repeats work.

## 1. Install

Follow [INSTALL.md](INSTALL.md) for your system: [macOS](INSTALL.md#macos), or the previews for
[Linux](INSTALL.md#linux) and [Windows 11](INSTALL.md#windows-11). It sets up a Linux VM with
everything inside; nothing touches your own network, and you never turn off a security feature.

- **16 GB of RAM or less?** Choose *FRR only* ([INSTALL.md, "FRR only, sizes and updates"](INSTALL.md#frr-only-sizes-and-updates))
  and take pack F below. SR Linux labs need about 2.5 GB per router.
- Open `http://localhost:8080` (Windows: the address `vm\up.ps1` prints), add yourself under
  **Who's learning**, and you're ready.
- Note the version you're on: `limactl shell pyite labctl --version` on macOS and Linux, `multipass exec pyite -- labctl --version` on Windows. It prints the release and the commit; put it in every report.

## 2. Pick a pack

Claim a pack on the pinned **H1 review** issue so two people don't take the same one. Each pack is
roughly a weekend; take part of one if that's what you have, and say which labs.

| Pack | Subject: modules | Lessons and labs | Needs |
|---|---|---|---|
| A | Networking: Before the first lab, How networks move data, Ethernet switching, Routing fundamentals, IP services and security | 70 | any size (with SR Linux) |
| B | Networking: TCP in depth, OSPF in depth, IS-IS in depth | 79 | any size |
| C | Networking: BGP, BGP security and the Internet edge, IP multicast, Quality of service | 60 | any size |
| D | Networking: MPLS and L3VPN, Segment routing (MPLS), SRv6 | 74 | any size |
| E | Networking: Data center fabrics, AI/ML cluster networking, Troubleshooting methodology, OS and platform networking, WAN and VPNs | 78 | M VM for the data center labs; any size for the rest |
| F | Every FRR version (the labs marked **FRR version**, in Networking and Automation) | 116 | any size, *FRR only* is fine |
| Big | Networking: Big labs: the Internet, an AI data center, three data centers | 3 | M VM (16 GB), one at a time; optional |
| L1 | Linux: Shell, files and text; Users, groups and permissions; Processes, services and systemd; Installing software; Disks, file systems and mounts | 62 | any size |
| L2 | Linux: Networking on a Linux host; Logs, performance and troubleshooting; SSH and hardening; Bash scripting; Containers and virtual machines | 48 | any size |
| S1 | Cybersecurity: Network security, Security frameworks and compliance, Hardening to a baseline in practice, Detect and respond | 57 | any size; one hardening lab uses SR Linux and one a [guest VM](INSTALL.md#guest-vms) |
| S2 | Cybersecurity: Firewalls in depth, DNS and email security, Web applications and the WAF, Wireless security | 53 | any size |
| AU1 | Automation: Python for infrastructure; Model-driven operations and telemetry; Git and review; Ansible and OpenTofu, first steps; Ansible in depth | 40 | any size (some labs use SR Linux) |
| AU2 | Automation: NetBox as the source of truth, OpenTofu in depth, Pipelines for network changes, Testing a change before it ships, Observability with Prometheus and Grafana | 36 | any size |
| T | Telephony: The telephone network (PSTN), IP telephony (SIP) | 41 | any size |

*Lessons and labs* counts the reading lessons and every step of a series, without the FRR versions (pack
F has those). *Needs* is the smallest VM size the size planner fits every lab of the pack into
([MACHINE_SIZES.md](MACHINE_SIZES.md)); each lab page shows its own size. The **☰ Labs** menu lists
every module under its subject.

The big labs are **informational** in this release: they start healthy, you watch the flows in the
viewer and explore. Their challenges come later. Review them for what you see: the viewer, the flows,
the explanations. At each hop the viewer shows three panels under the map: the packet's headers, the
lookups (tabs by layer: L2, L3, MPLS and so on, run live on the router), and "What happened here",
step by step. Check that the steps match the headers and the lookup output, and that the wording is
exact (source and destination address and port, ingress and egress interface). On Lab 1, try the game
flows' **Try a fault** buttons and watch the traffic reroute.

## 3. How to review a lab

Work through it as a learner would, start to finish:

1. **Read the workbook.** Is anything wrong (a fact, a command, expected output that doesn't match what
   you see)? Unclear? Too thin or too much? Typos count too, but fewer of them matter than one wrong fact.
2. **Start the lab** and predict before you look, as the workbook asks. Does the network do what it
   says it will?
3. **Do the tasks yourself** before reading any hint. Then **Checks**: they must fail before you've
   done the task and pass after any working solution, not just the one the workbook had in mind. A
   check that passes before you did anything, or fails on a correct solution, is a bug.
4. **Troubleshooting labs** (and any lab that starts broken): the fault must not be given away anywhere:
   not in the workbook, a hint, a check name, a lesson, or a file you can see from the UI. If you can
   find the answer without diagnosing it, report that.
5. **The UI:** terminals, topology, flows, captures, Play lab. Anything that hangs, shows the wrong
   thing or needs a reload.
6. **Stop** the lab when you're done (or **Next lab ▶** in a series).

Don't spend long stuck: if a lab won't deploy or a step can't be done, report it and move on.

## 4. Reporting

Open a GitHub issue with the **H1 finding** form, one issue per problem (several typos in one lab can
share one). Say:

- the lab id (shown on the lab page, e.g. `ospf-lsdb-spf-frr`) and the version (`labctl --version` in the VM, as above)
- what you did, what you expected, what happened; paste terminal output as text, screenshots for the UI
- how bad it is: blocks the lab / wrong but you can carry on / confusing / cosmetic

If it gives away a troubleshooting fault, describe *where* it leaks, not the fault itself, so others
reviewing that lab aren't spoiled.

Fixes land on `main`; `git pull` then `./vm/up.sh` (Windows: run `up.ps1` again) updates your VM. Re-test
your own issues when they're closed.

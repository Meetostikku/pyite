# H1: reviewing PYITE together

Thanks for helping. H1 is the human review of the Networking course before the community release: real
people working through real labs and saying where they break, mislead or confuse. We split the course
into packs so each reviewer takes one or two and nobody repeats work.

## 1. Install

Follow [INSTALL.md](INSTALL.md) for your system: [macOS](INSTALL.md#macos), or the previews for
[Linux](INSTALL.md#linux) and [Windows 11](INSTALL.md#windows-11). It sets up a Linux VM with
everything inside; nothing touches your own network, and you never turn off a security feature.

- **16 GB of RAM or less?** Choose *FRR only* ([INSTALL.md, "FRR only, sizes and updates"](INSTALL.md#frr-only-sizes-and-updates))
  and take pack F below. SR Linux labs need about 2.5 GB per router.
- Open `http://localhost:8080` (Windows: the address `vm\up.ps1` prints), add yourself under
  **Who's learning**, and you're ready.
- Note the version you're on: `git log -1 --format=%h` in your clone. Put it in every report.

## 2. Pick a pack

Claim a pack on the pinned **H1 review** issue so two people don't take the same one. Each pack is
roughly a weekend; take part of one if that's what you have, and say which labs.

| Pack | Modules (folder under `labs/`) | Labs | Needs |
|---|---|---|---|
| A | 00 Before the first lab, 01 Basics, 02 Switching, 03 Routing, 04 IP services | 65 | M VM (SR Linux) |
| B | 05 TCP, 06 OSPF, 07 IS-IS | 78 | M VM |
| C | 08 BGP, 09 Internet edge, 10 Multicast, 11 QoS | 60 | M VM |
| D | 12 MPLS, 13 Segment routing (MPLS), 14 SRv6 | 42 | M VM |
| E | 15 Data center (SR Linux), 16 AI networking, 17 Automation (SR Linux), 18 Troubleshooting | 50 | M VM; 15 and 17 are the heaviest |
| F | Every `-frr` module: 01, 02, 03, 04, 06, 07, 08, 09, 15, 17 | 115 | any size, *FRR only* is fine |
| Big | 19 Big labs: the Internet, an AI data center, three data centers | 3 | 16 GB VM, one at a time; optional |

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

- the lab id (shown on the lab page, e.g. `ospf-lsdb-spf-frr`) and the version (`git log -1 --format=%h`)
- what you did, what you expected, what happened; paste terminal output as text, screenshots for the UI
- how bad it is: blocks the lab / wrong but you can carry on / confusing / cosmetic

If it gives away a troubleshooting fault, describe *where* it leaks, not the fault itself, so others
reviewing that lab aren't spoiled.

Fixes land on `main`; `git pull` then `./vm/up.sh` (Windows: `vm\up.ps1`) updates your VM. Re-test
your own issues when they're closed.

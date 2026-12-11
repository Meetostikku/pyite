# PYITE 0.1.0: the first public beta

*Thursday, December 11, 2026*

PYITE (**Protocols You Investigate Through Emulation**) is a free, open-source lab for learning how
network protocols really work. Each lab builds a small network of real router software on your own
computer, shows you the packets that make a protocol work (or fail), and checks your work against what
the routers actually do.

Version 0.1.0 is the first release anyone can install. It's a **beta**: the whole thing works end to
end, and we'd love your help finding what still needs fixing.

## What you can do with it

- **Learn a protocol from the wire up.** The course has 23 modules: 97 short reading lessons and 305
  hands-on labs, from "what is a network?" through switching, routing, TCP, OSPF, IS-IS, BGP, the
  Internet edge, multicast, QoS, MPLS, segment routing, SRv6, data center fabrics, AI cluster
  networking, automation, platform networking, VPNs and network security.
- **Run real routers.** Labs use Nokia SR Linux and FRRouting (FRR), the same software that runs real
  networks. 115 labs also come in an all-FRR version, so the course works on a smaller computer and
  with open-source software only.
- **Follow a workbook that explains first.** Each lab starts with the ideas it uses, in plain English,
  then asks you to predict, do and observe. Animated cards replay a protocol step by step or play the
  real packets from your lab, and every lab lists its sources (RFCs and vendor documents).
- **See inside the network.** A live map with the routers' neighbours and traffic, a terminal on each
  router, decoded packets as they happen, and captures you can open in Wireshark.
- **Follow one packet hop by hop.** The viewer shows, at each router, the packet's headers as it
  arrived and as it left, the lookup that chose its path, and what happened there, step by step.
- **Pull levers and measure.** In some labs you can change a setting (a BFD timer, an SPF wait, a
  queue, a link's delay or loss), run an experiment, and compare it with your last run: how long
  traffic was lost, when each router noticed, how a TCP upload coped. Other labs draw a protocol's
  messages (ARP, DHCP, DNS, BGP and more) as a ladder between the routers.
- **Fix broken networks.** 32 troubleshooting labs start broken and hand you tickets, written the way a
  user would report a problem. You find the fault with the routers' own commands and captures, fix it,
  and the checks confirm the fix. Nothing gives the answer away.
- **Explore at scale.** Three big labs (70 to 80 routers each) show the Internet from a CDN to you, an
  AI data center, and three data centers across the Internet. Watch the flows, and press
  **Try a fault** to watch the traffic reroute.
- **Build and share your own labs** with the lab builder, and export them as one file for a friend.

## How to start

You need a Mac with **macOS** (the supported host in this release), about **24 GB of memory**
for the default setup (11 GB or more if you choose the smaller *FRR only* setup), and room for a 60 GB
virtual disk. PYITE runs everything inside its own Linux virtual machine, so nothing in a lab touches
your computer's own network, and you never have to turn off a security feature.

**Linux** and **Windows 11** (Home or Pro) installers are included as **previews**: they work, but have
had much less testing than macOS. Try them if you're happy to tell us how it went.

1. Follow the steps in [INSTALL.md](INSTALL.md) for your system. The first install
   downloads a few GB and takes 10 to 20 minutes.
2. Open the web UI in your browser (on macOS and Linux, <http://localhost:8080>).
3. Add yourself under **Who's learning**, open **☰ Labs**, and start with module 00 or 01.

New to networking? Begin with *00 Before the first lab*. Already know the basics? Many modules have a
**Check-in**: answer a few questions and skip what you know.

## What "beta" means

- **It works, and it will change.** Labs, workbooks and the UI still change often. Pull updates with
  `git pull` and run the installer again ([INSTALL.md](INSTALL.md#frr-only-sizes-and-updates) shows how on each system).
- **macOS is supported; Linux and Windows are previews.** The Linux installer has been tested in an
  arm64 Ubuntu VM but not yet on x86_64 Linux hardware, and Windows 11 has been tested on one laptop.
  Intel Macs haven't been tested yet. If you try one of these, tell us how it went.
- **Some parts are still to come.** The big labs are for watching and exploring; their challenges come
  later. Troubleshooting labs have the same faults every run and no timer, and quizzes aren't scored.
  Experiments and ladders are in a handful of labs so far. Release testing focused on modules 00 to 18;
  modules 20 to 22 have had less testing.
- **It's for one person on one computer.** There's no sign-in; the UI is meant for your own machine.

The [CHANGELOG](../CHANGELOG.md) lists everything in this release and the known issues, and the
[user guide](USER_GUIDE.md) walks you through the course, your first lab and the web UI.

## What comes next

These are the headline items on the project's roadmap, not promises with dates:

- **Challenges for the big labs:** faults to find and fix in the three big labs
  ([BIG_LABS.md](BIG_LABS.md)).
- **VoIP training, mostly SIP:** registration, call setup and teardown, SDP and RTP, NAT traversal and
  SIP security, with open-source proxies, PBXs and scripted phones in containers.
- **More simulations in every lab:** a simulated show card in each part where messages or state move
  between nodes, with a live twin where the traffic crosses a link in the lab.

## Tell us what you find

Something wrong, confusing or broken? Please open a
[GitHub issue](https://github.com/Meetostikku/pyite/issues). Helpful things to include:

- the lab id (shown on the lab page) and your version (`git log -1 --format=%h` in your PYITE folder)
- what you did, what you expected, and what happened (paste terminal output as text, screenshots for
  the UI)

Want to review labs properly? Use the **H1 finding** issue form, and see
[docs/H1_REVIEW.md](H1_REVIEW.md) for how to pick a set of labs and what to check. In a troubleshooting
lab, if you spot something that gives the fault away, say *where* it leaks, not what the fault is, so
nobody else gets spoiled. Security problems in the platform go privately, as
[CONTRIBUTING.md](../CONTRIBUTING.md#security-problems) describes.

Thank you for trying PYITE, and thanks to FRRouting, containerlab, Lima, Multipass, Wireshark,
Edgeshark and the many other open-source projects it's built on.

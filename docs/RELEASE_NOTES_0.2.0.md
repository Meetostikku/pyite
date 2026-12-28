# PYITE 0.2.0: VS Code, Linux, security and telephony

*Thursday, December 17, 2026*

PYITE (**Protocols You Investigate Through Emulation**) is a free, open-source lab for learning how
networks and the systems on them really work. Each lab builds a small network of real router, server and
phone software on your own computer, shows you what happens on the wire, and checks your work against
what the systems actually do.

Version 0.2.0 is the second public beta. A week after 0.1.0, PYITE works in **VS Code** as well as in the
browser, the course has grown from networking into **Linux**, **cybersecurity** and **telephony**, and it
runs with **no Internet connection** once it is installed.

## New: PYITE in VS Code

The **PYITE extension for VS Code** puts the labs where many engineers already work. It connects to the
same PYITE server as the web UI, so you can use both at once, and a lab started in one shows running in
the other.

- **Find and connect:** **Discover servers** finds the PYITE VM (and any SSH host running PYITE); the
  extension reaches it directly or through an SSH port forward it starts itself.
- **Open a lab:** click it in the **Labs** list. Its live **topology** fills the main window, and its
  **workbook** opens in a window of its own (put it on a second monitor) or beside the topology, with
  the figures, animated show cards, quizzes and glossary of the web UI.
- **Run it:** Start, Start solved, Reset and Stop over the topology; **Check** runs the lab's checks in
  the workbook's Checks panel, then offers **Next lab**; **Tests**, Flows and node windows open below the
  lesson.
- **Type into the routers:** click a node, or **⇥ paste** on a command block, for a VS Code terminal on
  that node with the command waiting for your Enter.
- **Capture:** click a link for a live capture below the map; save it as a `.pcap` that opens in
  Wireshark, or press **▶ Wireshark** to watch the link live in Wireshark on your own computer.
- **Change a link:** right-click it for **Impair this link** (delay, jitter, loss, rate, corruption) or
  to pull its cable.
- **Keep an eye on the machine:** the server's CPU and memory in the status bar, with each running
  lab's share, and a Resources view to stop a lab.

Install it with the installer: when VS Code is installed, `./vm/up.sh` asks whether to build the
extension from your copy of PYITE and install it (`./vm/up.sh --vscode` does it without asking). Or
download a ready-built `pyite.vsix` from the [Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly)
and run `code --install-extension pyite.vsix`. The
[user guide](USER_GUIDE.md#working-in-vs-code) shows every task both ways, in the browser and in VS Code;
[VSCODE.md](VSCODE.md) has the details.

Every lab's topology is now also a plain [containerlab](https://containerlab.dev/) file, `<lab>.clab.yml`
in the lab's folder, so the containerlab extension for VS Code (or `containerlab deploy`) can deploy,
draw, capture and impair any lab too, with each workbook as a step-by-step lab guide.

## New: Linux, cybersecurity and telephony

The course now has four subjects, and the home page and Labs menu fold by subject. 37 modules in all:
136 reading lessons and 435 hands-on labs (0.1.0 had 23 modules, 97 readings and 305 labs).

- **Linux (modules 25 to 34), all new:** the shell, files and text; users, groups and permissions;
  processes, services and systemd; installing software (apt, dnf, rpm, signed repositories); disks,
  file systems, LVM and NFS; networking on a Linux host (NetworkManager, netplan, nftables, firewalld);
  logs and performance; SSH, certificates, GnuPG and AppArmor; Bash scripting with Git and ShellCheck;
  containers with Podman. The labs run on real Debian 13 and AlmaLinux 10 servers with systemd as
  process 1, so services, the journal and timers behave as they do on a real server. Each module ends
  with a troubleshooting lab and has a check-in.
- **Cybersecurity:** two new modules join network security. **Security frameworks and compliance** (35)
  takes NIST SP 800-53 controls, STIGs and PCI DSS from the plan to a setting to the evidence an assessor
  collects, and finds and masks personal data. **Hardening to a baseline in practice** (36) scans a server
  against the DISA STIG profile with OpenSCAP, fixes findings by hand and with generated remediation,
  records deviations, catches drift, and holds a router to a baseline too.
- **Telephony (modules 23 and 24):** 17 reading lessons on the telephone network and IP telephony, and 24
  hands-on labs with an Asterisk PBX, a Kamailio proxy and scripted phones: registration and a first
  call, call flows (ringing, hold, transfer), codecs and DTMF, NAT and one-way audio, voice QoS, PBX
  features, dial plans and trunk failover, a voice VLAN, SIP over TLS with SRTP, and two troubleshooting
  labs.

## New: runs offline

Once installed, PYITE reaches nothing on the Internet. The web UI's libraries (the topology drawing, the
terminal, the Markdown and math renderers) now ship with PYITE instead of loading from public CDNs, the
VS Code extension takes them from your PYITE server, and lab images are all built or pulled at install
time. The labs work on a plane, or on a closed training network. The install itself still downloads a
few GB.

## Also new

- **See the routing decisions.** The viewer's new **Routing** tab draws a router's live SPF tree, computed
  from its own OSPF or IS-IS database and checked against its routing table; step through Dijkstra, pull
  a cable and watch the tree change. In a BGP lab it walks the best-path rules for a prefix, with FRR's
  own reason beside each step.
- **Impair this link** in the web UI too: right-click any link (except in troubleshooting labs) for
  delay, jitter, loss, rate and corruption on one end or both, with **Reset** back to the lab's own
  settings and the exact `tc` commands shown.
- **Captures for every protocol taught:** 66 one-click filters (up from 14), each explained on hover, the
  lab's own protocols first. **⇩ Export these packets** saves exactly what a capture showed, and
  **Wireshark ▾** shows how to watch a link live in Wireshark.
- **MPLS, rebuilt:** the long MPLS labs are now step-by-step series, with new inter-AS (options A, B and
  C), remote LFA and LDP–IGP sync labs, new readings, and a second troubleshooting lab with four tickets.
- **Easier to read:** every networking, WAN, security and telephone-network workbook was reread as a
  newcomer would: short, plain Concepts with details in folds, Before you start first, Predict questions
  that no longer give the answer away, and every acronym spelled out where it first appears.
- **More to watch:** a show card in every lab Part, including every troubleshooting Part (method and a
  healthy baseline, never the fault), and vendor command tabs (Cisco, Juniper, Nokia SR OS, Arista) in
  11 more modules.
- **A check-in for every module**, and the glossary has grown to 926 terms.
- **Nightly builds:** a rolling GitHub pre-release, refreshed each night from the newest version whose
  tests passed, with a ready-built `pyite.vsix`.

## How to start

You need a Mac with **macOS** (the supported host), about **24 GB of memory** for the default setup
(11 GB or more for the smaller *FRR only* setup), and room for a 60 GB virtual disk. PYITE runs
everything inside its own Linux virtual machine, so nothing in a lab touches your computer's own network,
and you never have to turn off a security feature. **Linux** and **Windows 11** (Home or Pro)
installers are included as **experimental**: they work, but have had much less testing than macOS.

1. Follow [INSTALL.md](INSTALL.md) for your system. The first install downloads a few GB and takes 10
   to 20 minutes.
2. Open the web UI (on macOS and Linux, <http://localhost:8080>), or install the VS Code extension and
   **Discover** your server.
3. Add yourself under **Who's learning**, open **☰ Labs**, pick a subject, and start with its first
   module, or take a **Check-in** to skip what you know.

Already on 0.1.0? `git pull` in your PYITE folder, then run `./vm/up.sh` again (on Windows, run `up.ps1`
again). The installer builds the new Linux, telephony and security lab images. Your progress and your
own labs are kept. To use the containerlab extension, see [VSCODE.md](VSCODE.md#set-it-up).

## What "beta" means

- **It works, and it will change.** Labs, workbooks and the UI still change often.
- **macOS is supported; Linux and Windows are experimental.** The Linux installer has been tested in an
  arm64 Ubuntu VM, and Windows 11 on one laptop. Intel Macs haven't been tested. The VS Code extension
  has been tried on macOS only, and isn't on a marketplace yet.
- **Some parts are still to come.** The big labs are for watching and exploring; their challenges come
  later. Troubleshooting labs have the same faults every run and no timer, and quizzes aren't scored.
- **It's for one person on one computer.** There's no sign-in; the UI is meant for your own machine.

## Known issues

Before this release, every lab was started, solved and checked on a fresh build of the lab images (Dec 16):
549 of 550 passed, and the one that didn't (a check in inet-session-hardening that could pass before its
task was done) is fixed. The VS Code extension's own test (open a lab, its workbook, a quiz, a capture, a
series) passed on Dec 17. What is still known to be wrong or rough:

- **Labs can reach each other's nodes over the management network.** Every lab's nodes share one
  management subnet, so from a node in one lab you can ping a node in another running lab. It doesn't
  change any lab's results, but labs aren't fully walled off from each other yet.
- **Telephony:** a lab phone (pjsua) once stopped answering after about ten calls in a row; restarting the
  phones (`phone restart`) cleared it. A phone that offers every codec sends an INVITE too big
  for UDP and the call hangs; the labs' phone settings avoid it, but your own phone settings might not.
- **Linux labs:** on the Debian nodes, sysstat collects data every 10 minutes although
  `/etc/default/sysstat` says `ENABLED="false"`; that setting only controls Debian's cron job, not the
  systemd timer.
- **MPLS with FRR:** in mpls-ldp-label-filtering, after `label local allocate host-routes`, the label
  table can keep entries it should have dropped. This is in FRR 10.4's LDP itself.
- **SR Linux:** a link brought up with `labctl link up` was seen going down again a minute later, once.
- **Machine size:** if you resized the VM yourself, PYITE may still show its old size until you run
  `./vm/up.sh` again with the new size.
- **Image builds are locked to this release.** The lab images now install exactly the package versions
  this release was tested with, and a build stops if anything differs. The lock lists were made on an
  Apple silicon Mac; on an Intel or AMD computer the versions are checked the same way, but a package
  that exists only on that architecture gives a warning instead of stopping the build.

The [CHANGELOG](../CHANGELOG.md) lists every change in this release.

## What comes next

These are the headline items on the project's roadmap, not promises with dates:

- **One new module in each new subject:** detect and respond for cybersecurity (alert triage, incident
  response, vulnerability scanning), SELinux, PAM and directory login for Linux, and resilient and safe
  trunks for telephony.
- **A live view of a host's state,** with levers and compared runs for its resources, as the TCP labs
  have for links.
- **More Live cards:** real packets animated on the topology in the modules that have the fewest.

## Tell us what you find

Something wrong, confusing or broken? Please open a
[GitHub issue](https://github.com/Meetostikku/pyite/issues). Helpful things to include:

- the lab id (shown on the lab page) and your version (`git log -1 --format=%h` in your PYITE folder)
- whether you used the web UI or VS Code
- what you did, what you expected, and what happened (paste terminal output as text, screenshots for
  the UI)

Want to review labs properly? Use the **H1 finding** issue form, and see
[docs/H1_REVIEW.md](H1_REVIEW.md) for how to pick a set of labs and what to check. In a troubleshooting
lab, if you spot something that gives the fault away, say *where* it leaks, not what the fault is, so
nobody else gets spoiled. Security problems in the platform go privately, as
[CONTRIBUTING.md](../CONTRIBUTING.md#security-problems) describes.

Thank you for trying PYITE, and thanks to FRRouting, containerlab, Debian, AlmaLinux, Asterisk,
Kamailio, Lima, Multipass, Wireshark, Edgeshark and the many other open-source projects it's built on.

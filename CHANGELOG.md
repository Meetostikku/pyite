# Changelog

All notable changes to PYITE are written down here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the version starts with 0, the labs,
the workbooks and the UI can still change between releases.

## [Unreleased]

### Added
- **The route path through SR Linux routers.** It used to stop at an SR Linux node; now it reads that router's
  route table (the default network-instance's, the longest matching prefix and its next hops, BGP next hops
  resolved through the route they ride on) and carries on, equal-cost paths included. Checked live on SR Linux
  25.10.1 in `dc-leaf-spine-underlay-ecmp-multipath-relax` (two paths over both spines) and in the mixed
  `basics-ping-traceroute` (SR Linux `r1`, FRR `r2` and `r3`), both directions.
- **The route path from a right-click, and in the viewer.** Right-click a node ▸ **Route path from here** / **to
  here** sets the path's two ends (✓ marks the node's end; both set turns the path on) and **Turn the route path off**.
  The viewer's own Layers menu gets the same **Paths and overlays** rows and draws them on its map: the route path
  with each hop's label operation, the ACL probe's chips (the path greyed past a drop), route-map hits and VXLAN
  tunnels. The two ends are kept per lab, so the workspace and the viewer show the same path.
- **History on the topology: a timeline strip.** While Flows ▸ History is on, the recorded minutes run along the bottom
  of the topology, one tick per packet in its protocol's color. Drag the handle to a moment: the links that carried a
  packet within 1 s of it light up in that color and the rest fade; ▶ replays from there with History's own replay.
  The map, legend and hint move up while it shows. (ROADMAP §3, the layout the user chose, 2027-01-01.)
- **Runs: a drain that comes too late (`ospf-convergence-max-metric-frr`).** The first lab to use `before_fault`: the
  Explore part drains `r2` before the run, 10 s or 0.5 s before it freezes, or not at all, with FRR's default or a 2 s
  SPF wait. Measured (3 runs each): with the default wait a drain 0.5 s ahead loses nothing; with the 2 s wait it loses
  1.55–1.74 s (no drain 2.65–2.88 s, 10 s ahead nothing), because `r1` and `r4` hadn't run SPF on it yet.

- **Layers ▸ Paths and overlays: route path, ACL probe, route-map hits, VXLAN tunnels.** **Route path** lights the path one
  packet takes between two nodes picked in the menu (remembered per lab), each hop labelled with what that router
  did: push, swap or pop of an MPLS / SR label, or the protocol of the route (`GET /api/labs/<id>/route-path`).
  **Probe ACLs** sends one packet along it and chips the nftables rule each node matched, for the request and the
  reply (`POST /api/labs/<id>/acl-probe`, `labctl/pyite/acltrace.py`: the Cloud path tab's trace table for a
  moment, nothing left in the ruleset). **VXLAN tunnels** draws each VTEP pair as a dashed session line with its
  VNIs; an end with no tunnel back says so. **Route-map hits** chips each BGP neighbor's route-map rules with FRR's
  own match counts, and the routes no rule matched (the implicit deny), at the router's end of the link
  (`GET /api/labs/<id>/route-maps`, `labctl/pyite/rmap.py`). Route path, probe and route-map hits are off in
  troubleshooting labs. Link labels (a hop, the load, a trunk's VLANs) now go through the label placement pass, so
  none sits under a port name on a short or diagonal link; the Layers menu scrolls inside a short topology panel.
- **Prebuilt lab images, ready for the first release push (one-step installers, step 1).** `scripts/install.sh`
  now pulls a release's prebuilt image by digest instead of building it, when `prebuilt.yaml` lists one built from
  the same context: a hash of the image's files, `images/pins/` and its bases' hashes, which every build now also
  carries as the label `org.pyite.context`. A pulled image whose label doesn't match, a newer checkout, no
  registry or no internet: it is built as before (`PYITE_BUILD_IMAGES=1` always builds). An image that is already
  this tree's build is no longer rebuilt on a re-run. `scripts/release-images.py` pushes a release's tested
  images from each test VM (`arch`, refusing any image not built from this tree) and joins them into multi-arch
  indexes, writing `prebuilt.yaml` (`index`); `--dry-run` shows every docker command. Nothing is pushed yet, so
  `prebuilt.yaml` lists no images and installs still build.
- **Route path data: one packet's path and its labels (`GET /api/labs/<id>/route-path`).** From a node to an
  address (or another node), hop by hop as each router's own tables decide it: a host's kernel route, an FRR
  router's route while the packet is plain IP (`show ip route <dst> json`: protocol, next hop, labels pushed) and
  its label table while it carries a label (`show mpls table json`: swap or pop, label 3 being PHP). Equal-cost
  next hops branch; a node it can't read (SR Linux, for now) ends the path and says so. Off in troubleshooting
  labs, as the Routing tab is. Checked on srmpls-segment-routing-prefix-node-sids: h1 → r1 (push 16005) → r2
  (swap) → r3 (pop) → r5 → h2, the five hops traceroute shows. The topology layer that draws it comes next.
- **VXLAN data: VTEPs, VNIs and the tunnels between them (`GET /api/labs/<id>/vxlan`).** Each node's VXLAN
  interfaces from the kernel (VNI, local VTEP, port, bridge), its head-end replication entries, and on FRR the remote
  VTEPs EVPN learned (`show evpn vni detail json`), joined into one tunnel per pair of VTEPs with the VNIs they share;
  a remote VTEP no node holds is listed as a loose end. Off in troubleshooting labs. The topology layer comes next.
- **Peering chips step through the states a refresh misses (FRR, peering v2).** A refresh reads each router's
  neighbors every few seconds, so OSPF's Init, ExStart, Exchange and Loading (milliseconds each when a link comes
  back) never showed. Now each FRR router's own log of every change, read live through `vtysh`'s `terminal
  monitor` with its millisecond timestamps (`labctl/pyite/peerlog.py`, `trans` in `GET /api/labs/<id>/peers`),
  plays on the chip before the refresh is drawn: OSPF and IS-IS (per level); BGP stays polled. It writes nothing to the
  routers' config; it turns on `debug ospf nsm status` and `debug isis events` while the layer is read, and off again after a minute without reads. SR Linux routers still show polled
  states only.
- **A root helper for the web server, off by default (ADR-0022 steps 1–3).** Every command that needs root now
  goes through one module (`labctl/pyite/priv.py`, with a test that fails on any other). `sudo bash
  scripts/install.sh --root-helper on` turns it on: those commands go to `labctl rootd` (pyite-rootd.socket), a
  small root process on a Unix socket that checks and logs every request, the web UI runs as user `pyite-ui`
  with no Docker socket, no sudo and no capabilities, and `labctl` works without sudo for members of group
  `pyite` (the installer adds the learner). With it on, the helper deploys a checked, root-only copy of each lab's
  topology and bound files (no host binds, ports, host networking or unknown images unless you allowed the pack:
  `labctl packs --allow <pack>`), so a `write memory` inside a node no longer reaches `.run/<lab>/configs`. Off,
  nothing changes. Not yet the default: it is tested next. On a Linux host the helper keeps `.run/` on the VM's own
  disk while it is on (copied in at on, back at off), so the host checkout's `.run/` doesn't change meanwhile.
  With it on, the helper also does `labctl agent`'s job from boot (labs deployed or destroyed outside labctl, such
  as from the VS Code extension, get their post-deploy and post-destroy steps), so there is no second root process.
- **Per-lab layers, IP addresses and OSPF areas / IS-IS levels on the map.** Layers ▸ Labels gains **IP
  addresses** (each port's addresses with their prefix length) and **OSPF areas / IS-IS levels** (≠ marks a link
  whose ends are in different areas), read from the running lab (`GET /api/labs/<id>/ports`). Each lab keeps
  its own Layers choice; a lab.yaml `layers:` key says what a lab opens with (the OSPF ABR lab opens with areas
  on), and **↺ Lab defaults** at the bottom of the menu puts that back.
- **Spanning tree in Layers ▸ Peering.** An **STP** entry turns the spanning-tree marks on switch ports (the
  colored port dots, the root bridge's crown, blocked links and their pulses) off and on, remembered with the other
  layers. On by default, so nothing changes until a learner turns it off.
- **History groups by conversation.** The History event list's grouping (Flows ▸ History and the viewer's History
  tab) now folds each conversation into one row, not each burst of one protocol: one OSPF neighbor (`r1 ↔ r2`),
  one DHCP transaction (by its transaction ID), one ARP request and its reply. Two adjacencies coming up at once
  get a row each. The row names who the conversation is between; packets a second or more apart still start a
  new row. A packet seen on several links is one message in it, with those links: a DHCP exchange on the
  client's and the server's link reads ×4 and opens to Discover, Offer, Request and ACK (checked on
  `basics-dhcp-frr`).
- **⇔ Widen in the node window.** Router output no longer wraps in the node terminals (FRR's `show ip ospf
  neighbor` is about 130 columns). The button makes the node window at least 60% of the page; if the terminal still
  has fewer than 140 columns, its font shrinks to fit them, never below 10px. ⇔ Narrow puts the width and font back.
  The choice is remembered in this browser and applies to every node window.
- **Screen readers can read the node terminals.** The terminals run in xterm.js's screen-reader mode: the
  visible rows are mirrored into an accessibility tree and new output is read out in a live region, where before
  only "Terminal input" was exposed. Each terminal is labeled with its node (`r1 terminal`). Nothing changes on screen.
- **Resource meter follow-ups (ROADMAP §2).** The meter's breakdown now shows the disk used by flow history
  (running labs, and stopped labs, whose files stay until their next start; on a Mac they're on the Mac's disk,
  not in the VM's Disk bar), the captures running (each lab's flow-history recorder, and live captures with
  their node and interface), each lab's own history and captures when it's opened, and a **This VM** table:
  its size's memory, CPUs and disk, what it has now, the next size, and the commands that raise each
  (`vm/up.sh --size`, and `limactl edit --disk` or `multipass set` for the disk, which sizes don't change). The
  header pill shows **⏺ N** while a live capture runs. A stopped lab's history total is written once at stop
  (`.run/history-sizes.json`); running labs are scanned every 30 s, never on the 5 s sample. `/api/resources`
  gains `history`, `captures`, `vm` and per-lab `history_mb`, `recorders`, `live`.

- **More live peering on the topology: IGMP, MLD, LLDP, RPKI-RTR and BMP.** Five new entries under Layers ▸
  Peering, in the existing chip style. IGMP and MLD: each router's LAN side shows whether it is the querier and
  how many groups hosts joined (MLD leaves out link-local groups). LLDP: each end names the device and port on
  the other end of the cable (lldpd and SR Linux). RPKI-RTR: the router's session to its validator cache with the
  VRPs it holds. BMP: the router's session to its monitoring station with the messages sent (FRR). Each is read
  only in labs whose files configure it, so other labs' polls don't change. `GET /api/labs/<id>/peers` carries
  them as protocols `igmp`, `mld`, `lldp`, `rpki` and `bmp`.
- **Runs: a command that starts just before the fault.** In a convergence run, a lever choice can give
  `before_fault: {seconds: N, cmd: ...}` (0.1–30 s): its lines are typed into the routers' CLI N seconds before the
  fault, after the network has settled, so a run can show work that began before a change took effect. The event
  strip marks when they were sent (a dashed mark left of the fault line, and a `−N s` row in the event list). After
  the repair the choice's own commands put the state back. Runs without it behave as before (WORKBOOK_ICD).
- **Report a problem (#2845).** Every lab and reading lesson has **⚑ Report a problem** in the top bar, in
  installed PYITE and in the browser labs. It opens a prefilled GitHub issue (lab id, Part, browser, PYITE
  version, and the learner's own words, nothing else), or copies the same report to the clipboard. PYITE sends
  nothing itself: only the learner's click opens GitHub. `GET /api/install` now includes `version`.
- **Plugins (ADR-0021).** A Python package installed in PYITE's environment can add an importer (it builds a
  pack, and PYITE installs it only if every lab validates), a lesson generator (it rewrites a copy of a pack lab's
  workbook, which is kept only if it validates), a Labs-menu panel, and settings with secret fields kept in a 0600
  file. New commands: `labctl plugins`, `labctl import-from`, `labctl lessons`. New API under `/api/plugins`, and
  `panels.register()` in `window.pyite.hooks` v1. With no plugin installed, nothing changes. See
  [PLUGINS](docs/PLUGINS.md).

- **Workbook sections fold.** Every section of a workbook or reading lesson folds from its heading. The
  heading shows a summary on the right: tasks passed for a Part, key terms for the Summary, read time for
  the others. Expand all and Collapse all buttons sit at the top. Of the Parts, only the next unfinished one
  starts open. A Part whose checks all pass folds, and the next unfinished Part opens. The browser remembers what you opened and closed, for each lab.
  Links and search hits open the section they point into. See [the user guide](docs/USER_GUIDE.md#folding-sections).

- **Browser labs preview (`browser/`).** Three Networking 101 labs (Ethernet and ARP, VLAN access ports, ping and
  traceroute) run entirely in the browser: v86 emulates Linux, and the nodes run real FRR in network namespaces. The
  page uses the normal lab UI. This is a preview only: it isn't on the site yet.
- **Browser labs: their own kernel.** The browser VM runs Linux 6.12.120 built from kernel.org with Alpine's
  `linux-virt` config plus SRv6, the ETS qdisc and `mac80211_hwsim`, so SRv6, ETS and Wi-Fi labs can run in the
  browser later. `browser/build.py --kernel` builds it in a pinned Debian container; boot time and download size
  are unchanged.
- **Lite browser copies of a lab (format only).** A lab can carry a smaller topology for the browser,
  `<name>.browser.yml` beside its `<name>.clab.yml`. The README gains `<!-- only: browser -->` and `<!-- only: vm -->`
  blocks, and checks gain `vm-only: <reason>`. `labctl validate` checks that a lite copy keeps a subset of the full
  lab's nodes and addresses, and warns when the full topology changed since the lite copy was checked
  (`scripts/dev/lite-sha.py`). No lab has a lite copy yet.
- **The Windows side of the one-step installers (step 4), as files.** `vm\up.ps1` gets `-OnlyAreas`, `-Videos`
  and question 5 as on macOS and Linux, and `-Release latest|<version>` (or `-Source <file>.tar.gz`), which puts a
  release tarball in the VM, checked by its sha256, instead of a git clone, keeping progress, packs and videos
  on an update. `packaging/windows/pyite.ps1` and `pyite.cmd` are the `pyite` command for Windows;
  `packaging/windows/pyite.nsi` builds an installer that needs no administrator rights (`build.sh`, NSIS), and
  `packaging/winget/` holds the winget manifests. Not yet run on Windows; the installer is not built, signed or
  published.
- **The `pyite` command, and lesson videos by area in the installer (one-step installers, steps 3 and the
  topic and video choices).** `packaging/pyite` wraps `vm/up.sh` on macOS and Linux: `pyite up`, `start`,
  `stop`, `update`, `areas` (question 4 alone, `vm/up.sh --only-areas`; `pyite areas add linux`), `videos`
  and `open`. `labctl videos` lists the lesson videos by subject area with their sizes and downloads or
  deletes an area's videos (`get linux`, `rm linux`, `all`), checked by sha256 as the Videos page does. The
  installer asks a fifth question once the VM is ready, whenever some lessons have videos: which areas'
  videos to download, showing each size (`--videos LIST|all|none`; `--yes` downloads none). For the
  release installs still to come: `packaging/pyite-sync.sh` updates a PYITE folder from a release tree and
  keeps the learner's progress, packs and downloaded videos, backing up any course file they changed;
  `packaging/get-pyite.sh` (download, sha256 check, `pyite up`) and a Homebrew formula
  (`packaging/homebrew/pyite.rb`) wait for the first release tarball to be published.
- **Node window buttons fit the lab (#2783).** A router's view buttons now start with the protocols the lab teaches
  and those the node runs (OSPF in an OSPF lab; MPLS, LDP and BGP on an MPLS PE router). Interfaces, Routes, LLDP
  and Config follow, and the other views are under ▾more. New views: OSPF (FRR and SR Linux), and OSPFv3, LDP, PIM,
  MSDP and BFD on FRR. A lab can set its own focus views with `node_views:` in lab.yaml (docs/LAB_FORMAT.md).
- **Release tarballs, built locally (one-step installers, step 2).** A maintainer script builds a release's public
  tree (the same files the GitHub copy has) into `pyite-<version>.tar.gz` with a `.sha256` file beside it, for the
  installers to download instead of cloning. The archive is reproducible: the same commit gives the same bytes.
  Nothing is uploaded yet.

### Changed

- **A lab opens on its Introduction, every other section folded.** A lab you haven't started shows only its
  `## Introduction` (its first section, while a lab has none yet); once a task has passed, it opens on the first
  unfinished Part instead, as before. Scenario, Concepts and the rest start folded now; the goals box stays open,
  finished Parts still fold and the next opens, and reading lessons still start all open. `## Reference` is never a
  step: no read time or ✓ on its header, never opened by itself (in a reading lesson too). (User, 2027-01-01.)
- **Gitea CI: a pull request that changes only `browser/` (and docs) runs no labctl UI specs.** Those
  Playwright specs never load the browser labs' `browser/dist`, so the six `ui-shard` jobs now skip their test step
  (`scripts/ci/ui-scope.py` scope `browser`); the CI's browser gate runs `browser/tests/ui.mjs` for the browser
  pages, and the nightly run still runs the whole suite. About half a Mac job-hour less per such train.

- **Browser labs: the landing page groups labs by topic.** One folded section per topic, from network basics
  through switching, routing and OSPF to BGP, VPNs and SRv6, with each series under its own title (order in
  `browser/topics.json`). The page is now called "Networking labs in your browser".
- **The lab map and the lab builder's canvas are drawn as SVG.** One renderer (`labctl/ui/topo-svg.js`) draws the
  workspace's topology and the builder's canvas. Labels, port names and peering chips sit where they did before,
  and cytoscape (372 KB) is no longer shipped. A lab whose nodes have no saved positions is laid out by a spring
  layout. In the builder, a new lab's view starts centred, captions go on the side their links don't use, and
  Arrange uses the same spring layout.

### Changed

- **Lab images off Alpine 3.20** (end of support April 2026, #2758): pyite/host, voip, otel, docker, kube,
  kube-images, kube-ovn-images and the Podman lab image in pyite/linux are on Alpine 3.25.1; pyite/frr and
  frr-snmp are on FRR 10.4.5 (upstream's image is on Alpine 3.22). The tools in pyite/host move to Alpine 3.25's
  versions, among them Loki 3.7, Prometheus 3.13, Grafana 12.4, Asterisk 22, Kamailio 6.0 and PostgreSQL 18, and
  Grafana Alloy replaces Promtail, which Alpine no longer packages. Image sizes on arm64, before → after: host 1.89 → 2.70 GB, voip 1.99 → 2.80 GB, otel 2.20 → 3.01 GB, docker 2.09 → 2.90 GB, kube 3.44 → 4.25 GB, frr 300 → 286 MB, frr-snmp 301 → 288 MB, kube-images 969 → 968 MB, kube-ovn-images 403 → 400 MB, linux 927 → 927 MB.
  Most of pyite/host's growth is Alloy (404 MB) and Grafana 12 (245 MB).

### Fixed

- **Browser labs self-test: a check that passes before the solution gets up to 60 s to fail (#2861).** As in `scripts/test-labs.py` (#2806), the page re-runs the checks every 10 s before it reports an early pass, so a route that has not arrived yet (mpls-inter-as-option-c) no longer counts as a problem.
- **Browser labs start in Safari again (#3030).** The lab page loaded the scripts that draw show cards (pdu.js, sim.js, stage.js, scene.js) after app.js. In the browser preview the lab's data is there at once, so WebKit could draw a card before those scripts had run, throw `Can't find variable: SIMSTEPS`, and never enable Start. They now load ahead of app.js, in the order stage.html already used, and the browser UI test checks that order.
- **In Safari, each browser lab after the first starts in a freshly reloaded page (#2855).** WebKit gets slower with every lab run in one page, until a lab no longer starts. A fresh page is fast again, so in WebKit browsers only (Safari, and every browser on iOS), starting another lab now reloads the page first, and the lab starts once the page is back. Chromium and Firefox are unchanged. In a trial of 10 SRv6 labs in a row in one WebKit page, all 10 started. Earlier, the late labs ran past the 299 s limit.
- **An idle browser lab uses far less CPU (#2891).** Each terminal's loop in the guest checked several times a second whether a terminal had been opened, which kept the emulator busy while the lab sat idle. It now sleeps until a terminal is opened. Measured on the Mac (ospf-multi-area-abr-summary-frr, 60 s idle): the browser's CPU went from 11–12 % of one core to 4–5 % in Chromium and WebKit, and with no lab running from 9–10 % to 2–3 %.
- **Windows runner: a routine `--probe` no longer keeps the VM from its idle stop (#2933).** Only jobs and open `multipass exec` sessions count as use.
- **Lab images: the host image builds again without a cache (#2934).** Alpine 3.25 replaced sqlite 3.54.1-r1 with -r2 and musl 1.2.6-r7 with -r9; a fresh install failed at "build pyite/host".
- **Lab images: the host image builds again without a cache (#2934).** Alpine 3.25 replaced sqlite 3.54.1-r1 with -r2 and musl 1.2.6-r7 with -r9; a fresh install failed at "build pyite/host". A runner's build cache made before the move kept the older revisions, so the Dockerfile now names musl, musl-utils and sqlite-libs at their lock revisions.

- **Tests: the plugin import-job test waits up to 60 s for the job (#2919).** Its fixed 10 s wait failed under CI load.
- **Tests: two browser-lab test runs on one machine no longer fight over a port (#2863).** `browser/tests/verify.mjs` and `ui.mjs` picked their static server's port at random, so two runs at once sometimes failed with `EADDRINUSE`. `serve.mjs` now takes port 0 for a free port from the OS and names the port it bound on its first line, and both tests use that.

- **Peering chips and the area lines under the ports (#2913).** The roadmap's "a chip on a downward link can
  cover the node's area label" (from the old topology) no longer happens: the shared placement pass keeps chips
  off the IP address and OSPF area lines too. A test now checks it on four labs.
- **Windows runner: the idle stop no longer shuts down the lab VM while it is in use (#2912).** It counted only
  lab jobs, so it stopped the VM under a probe that came just before a job. A probe of the
  running VM now counts as use, and the VM is never stopped while a `multipass exec` is running.

- **basics-dns counts as started only once its DNS servers answer (#2904).** Each nsd server's start config now
  waits until it answers for its own zones. Before, a lookup sent while one was still starting could leave the
  resolver without answers for that server's names for a while, and the browser test failed (WebKit 2 runs in 9, Chromium once).
- **A lab opened in place no longer shows the lab before's peering chips (#2877).** Switching labs without a
  reload could draw the previous lab's chips on the new map where node and port names matched; the topology
  now drops a peering answer whose lab is no longer open.
- **A frozen router stops forwarding (#2872).** The Hang fault (the viewer's ❄ Hang, and a run's "freezes" or
  "hangs" choice) paused the node's processes but its Linux kernel kept forwarding, so a frozen router lost no
  traffic. Its own ports now drop everything they send while it is frozen, until it thaws. The VRRP lab's
  "r1 hangs" row is measured again (all lost until the fault is removed, like a silent port).
- **Resource meter: tcpdump counted in "PYITE itself" (#2869).** pcap downloads and `labctl capture` run
  tcpdump, which the meter's memory count left out.
- **IPAM view: error for labs with both IPv4 and IPv6 prefixes (#2773).** `/api/labs/<id>/ipam` sorted the two
  families together and failed. IPv4 prefixes now come first, then IPv6.
- **Browser labs: kernel oops on lab start (#2771).** v86 answered a 9p flush before the read it flushed, so the
  guest freed a request that later got a reply. The page now holds the flush reply until the flushed request's own
  reply has gone out.
- **Browser labs: Test your defense didn't work (#2821, #2822).** A tester node had no `/opt/defense-tests`, and a
  check didn't run its defense test first, as the container lab does. Both now match the container lab. The
  security-firewalls tests build their packets on a raw socket there, because scapy loads too slowly in the browser.
- **Browser labs: setup the container labs run, missing in the browser (#2854, #2859).** The browser skipped the
  topologies' `nf-links` and `pyite-links.sh` lines, so SRv6 and MPLS were never turned on for an interface, and it
  made links at 1500 bytes where containerlab uses 9500. Both now match the container lab. Two builds at once on one
  machine no longer share a work folder (#2858).
- **Browser labs: a lab could start before its hosts were listening (#2851, #2885).** On a freshly booted
  browser VM, a host's web server and iperf3 can take more than 30 s to start. A series' earlier steps, run right
  after the lab started, then found nothing listening, and the start failed. A lab now waits, up to 60 s, until
  every host listens on its ports before it counts as started.

- **pyite/auto can be rebuilt while Ansible Galaxy is down (#2015).** The installer keeps the Ansible collection
  tarballs in the VM (`/var/cache/pyite/galaxy`), checked by sha256, and downloads only the missing ones. Each line of
  `images/auto/collections.txt` pins Galaxy's tarball and may give a second sha256: a tarball built with
  `ansible-galaxy collection build` from the collection's GitHub tag, used while Galaxy was down on Dec 28, 2026. The
  build accepts either hash and nothing else.

- **Browser labs: a terminal could open on the wrong node (#2886).** When the page pointed a terminal at a new
  node just as the terminal was starting a shell for the node before, the shell still opened on the old node, so a
  terminal for h1 could show r1's CLI. The terminal now checks its node again once the shell is set up.

## [0.3.1] - 2026-12-28 (public beta)

### Highlights since 0.3.0

- **Every lesson rewritten to explain why.** All eleven subjects and every module: the workbooks now give the
  problem each mechanism solves, its cost, its design reasons and its history (1,179 of 1,180 lesson workbooks
  changed).
- **Every fact checked.** Each module's full text was checked against its sources (RFCs, project documentation,
  the labs' own output); wrong or unsourced claims were corrected, sourced or cut. 645 tracker issues fixed.

### Added

- **Summary and Key terms in 1,166 lessons** (none in 0.3.0), a prerequisites section in words in 1,176 (was
  978), and a Background section in 896.
- **labctl says when a lab start or stop waits for another deploy,** and which one holds the lock.

### Changed

- Lesson videos are being re-recorded with a female voice. The male-voice recordings are withdrawn, so no lesson
  shows a video until the new ones are up.
- Workbooks and reading lessons have no total word budget any more, so lessons can explain the reasons behind each
  protocol in depth; paragraphs still keep to 150 words.
- Every lab and lesson now opens with what you will be able to do afterwards, in a box under the title, in the web
  UI and in the VS Code guide. `labctl validate` warns when a lesson has no closing `## Summary` with `### Key terms`.
- **Troubleshooting labs give less away.** Their objectives, hints and workbook lines, in every subject, no longer
  name the faults (#2593 and others); hints name the method instead.
- **Objectives, hints and summaries match each lesson,** module by module, in every subject.
- **RFC links use the .html form,** so links to a section land on it.
- Troubleshooting labs no longer show the objectives box: an objective there could name the fault.

### Fixed

- A lab no longer fails setup only because one of its nodes deletes a default route that is already gone (#2729).
  labctl removes each Linux node's management default route itself, so a lab's own `ip route del default` finds
  nothing; since 0.3.0 that counted as a failed setup and stopped the lab test. Every other setup failure still does.
- `firewall-inspection-synproxy` clears the flood's SYN_SENT entries (#2590); `baseline-network-devices`' no-root-
  login check fails until r2 refuses root (#2589); `soc` watches the drop counter for longer than the implant's
  timer (#2592); `dnsmail-tunnelling`'s scan output comes from a new run (#2591); `cyber-compliance` code spans name
  the right node (#2594); the security mirroring card's flow timing and the vrf lab's three leaked routes (#2595);
  `cyber-wireless` guest and wpa3 lab.yaml match their labs (#2558).
- `ops-incident`: edge2 announces the /24 to isp2 (its prefix list permitted only a /25).
- `flow-edge-timeouts` Task 2 from a clean run; `tel-events-frr` names the right lab under Before you start.
- Cloud networking and Automation workbooks: objectives match what each lab teaches, and the review's smaller
  corrections (heredoc ends, lab lists, US spelling).

## [0.3.0] - 2026-12-26 (public beta)

### Highlights since 0.2.0

- **Six new subjects, and Automation as a course of its own.** Observability, Identity, Cloud networking,
  SD-WAN and SASE, Kubernetes and container networking, and IT operations join Networking,
  Cybersecurity, Linux, Automation and Telephony: eleven subjects in `labs/areas.yaml`.
- **More Cybersecurity, Linux and Telephony:** five new Cybersecurity modules (security operations,
  firewalls, DNS and email, web applications and the WAF, wireless), concept readings in every Linux
  module and a guest-VM SELinux lab, and an emergency-calling reading.
- **Search every workbook** (🔍 or Ctrl+K, offline), **prerequisites** in each lesson's *Before you
  start*, and strict or suggested order per module.
- **Install only the areas you want:** the installer's fourth question, `--areas`, `--add-areas` and
  `--drop-areas`; a lab whose images are left out is greyed with the command that adds them.
- **Windows at localhost:** the UI at localhost:8080 and lab pages at `*.localhost:8081`, as on macOS.
- **Narrated lesson videos**, streamed or downloaded into the VM for offline use, and scene cards for
  subjects that aren't a network diagram.
- **Lab uids:** progress follows a lab when it is renamed or moved.

### Added

- **Cloud networking: six new hands-on steps, from the Cloud area review.**
  - `platform-cloud-vpc-middlebox`: an inspection appliance in a subnet of its own, with the traffic between the
    public and the private subnet sent through it by routes more specific than the VPC's local route, in both
    directions; what a one-way route and the source/destination check do to a stateful firewall.
  - `cloud-inspection-path-network-firewall`: an inline IPS modeled on AWS Network Firewall behind the transit
    gateway, with a stateless rule group in priority order that passes, drops or hands each packet to the
    stateful engine, and Suricata in IPS mode on a netfilter queue as that engine.
  - `cloud-transit-hub-nva-ecmp`: two NVAs behind one route (ECMP through the Route Server stand-in), the
    connections that fail when a request and its reply pick different firewalls, and three ways to symmetry,
    measured.
  - `cloud-hybrid-dc-allowed-prefixes`: a second VPC range that reaches the data center over the VPN only,
    because a Direct Connect gateway announces only its association's allowed prefixes; then 122 prefixes
    against the cloud's limit of 100, both sessions closed, and one summary route as the fix.
  - `cloud-dns-resolve-query-logging`: Route 53 Resolver query logging with OpenTofu, a record read field by
    field (which VPC and address asked, the answer, inbound or outbound endpoint), and the records used to
    find why a new private zone answers NXDOMAIN.
  - `cloud-multicloud-net-cloud-dns`: names between AWS and Azure straight across the tunnels, with no stop in
    the data center: an inbound Resolver endpoint and a private zone on the AWS side, a forwarding ruleset and
    endpoints on the Azure side, and a transit gateway route table per VPN so each path carries only what it
    should.

- **Identity: eleven new hands-on steps, deeper readings and troubleshooting, for every module.**
  - `id-ldap`: `ldap-directory-accounts`, accounts over their lifetime (ppolicy, lockout and a helpdesk unlock rule, `passwd` through PAM and SSSD, switching a leaver off). The `sssd` step teaches `sssctl domain-status`. `ldap-troubleshooting` has five tickets.
  - `id-kerberos`: `krb-tickets-replica`, a second KDC fed by kprop, and `krb-tickets-crossrealm`, a partner realm with cross-realm keys. `krb-troubleshooting` has four tickets.
  - `id-ad`: `ad-domain-operations` (online backups, FSMO roles, seizing them from a DC that dies and rebuilding it), `ad-domain-gpo` (a Group Policy that decides who may sign in to the Linux servers, enforced by SSSD) and `ad-domain-sites` (a branch office as a second site). `ad-troubleshooting` has six tickets.
  - `id-sso`: `sso-web-keycloak-ops`, running the identity provider. `sso-troubleshooting` has four tickets.
  - `id-aaa`: `aaa-office-accounting` (RADIUS accounting and ending a session with CoA/Disconnect) and `aaa-office-eap-tls` (EAP-TLS at the desk on both RADIUS servers, and a TOTP code after the password for router logins).
  - `id-operations`: `iam-ops-joiner-mover` (access by role, with an end date) and `iam-ops-review` (an access review).
  - `pyite/ident` adds krb5-kpropd and sssd-dbus (for `sssctl`), and turns pam_pwquality back on, so a directory user can change a password through SSSD (#1939).

- **Telephony: four new hands-on steps.**
  - `voip-nat-ice-turn`, a fourth step of "A phone behind NAT". A head office firewall lets in only SIP and STUN/TURN. alice's phone turns on ICE, learns its outside address with STUN (and sees why that alone fails behind nat1), then sends its audio through a TURN relay on a new `turn` node. `pyite/voip` adds coturn 4.6.2 (BSD-3-Clause).
  - `voip-secure-dtls`, a third `voip-secure` step. The PBX's own SIP logger shows every SDES key once TLS ends at it. Asterisk `media_encryption=dtls` with `dtls_verify=fingerprint` and a 488 for the phones' SDES offers, then pjsua `--srtp-keying=1`. The SDP's `a=fingerprint` and `a=setup` with no `a=crypto`, the fingerprint matched to `openssl x509 -fingerprint`, and eve reading the DTLS hellos on the media port (the `use_srtp` profile) but no key.
  - `voip-dial-plans-caller-id`, after trunk failover. The PBX sends P-Asserted-Identity on its trunks (`send_pai`), `141` withholds the caller's number (`CALLERID(pres)=prohib`, an anonymous From and `Privacy: id`, RFC 3323), and the trusted carrier keeps the asserted identity while the untrusted one gets none (`trust_id_outbound`/`trust_id_inbound`, RFC 3325).
  - `voip-pbx-features-cdr`, after the call queue. Call detail records with `cdr_custom`, answered, busy and no-answer dispositions, duration against billsec, one call's records found by linkedid, and CEL in outline.

- **Runs, set up and put back, in data** (#1847): the generic Runs workload gains `setup` (with `ready`
  waits and per-value `when`), `settle`, `restore` after every run, tcpdump `captures` around the window and
  `ratio_of` tiles, for any area's lab. Five Observability lab steps use it for compared runs.
- **Two new Telephony readings, from the Telephony area review.** `voip-reading-webrtc` (why the browser has no
  signaling protocol and JSEP leaves it to the page, getUserMedia, offer/answer with trickle ICE, mandatory
  DTLS-SRTP, BUNDLE and rtcp-mux, the required codecs, data channels over SCTP, and how a browser call reaches a
  PBX over SIP on WebSocket; RFC 8825–8835, 9429, 9143, W3C) and `voip-reading-mobile-voice` (from the MSC to
  IMS: the CSCFs and the HSS, IMS AKA and IPsec to the P-CSCF, VoLTE's QCI 1 and 5 bearers, AMR-WB and EVS,
  CS fallback and SRVCC, Wi-Fi calling through the ePDG, VoNR and EPS fallback, IMS emergency calls; 3GPP
  TS 23.228, 33.203, 23.203, 23.216, 23.402, 23.501 and GSMA IR.92/IR.51). Ten Parts each, a card in every Part.
- **Logs from a network, FRR version (`obs-logs-frr`).** The `syslog-pipeline` series and `syslog-troubleshooting`
  for learners without SR Linux, with `srl1` replaced by a fourth FRR router, `r4`, logging through BusyBox
  syslogd. FRR's `log syslog` has one level for all its daemons, so the relay does the choosing that SR Linux
  does by subsystem: a RainerScript filter forwards only r4's bgpd lines. Each workbook opens
  with what FRR can't show and points to the SR Linux lab; every output is from this version's own captures.
- **Observability: metrics at scale, and capacity planning** (area review ranks 7 and 8). Two hands-on labs in
  `auto-monitoring`, after the series: `auto-observability-scale` (retention and TSDB size measured, two
  Prometheus replicas, remote write to a store through an outage, federation for a site view, two clustered
  Alertmanagers that page once, a Watchdog and a dead man's switch; Thanos, Mimir and VictoriaMetrics as reading)
  and `auto-observability-capacity` (a stepped iperf3 load, average, maximum and 95th percentile, headroom
  against a circuit's contracted rate, `predict_linear` and a "full soon" alert).
- **SD-WAN and SASE, from the area review: five new lab steps and Runs views.** `wan-overlay-mesh-mtu` (the
  tunnel's 1420-byte MTU found with `ping -M do`, a path MTU black hole, MSS clamping in nftables, BFD from the
  controller, failover timed with and without it); `paths-steer-overlay-qos` (the outer DSCP WireGuard leaves at
  0, an outer EF re-mark, the herd on a full line, cake inside the tunnel); `apps-steer-flows` (softflowd exporting IPFIX to nfcapd, nfdump per app before and after NAT);
  `sse-pop-protective-dns` (Unbound with a Response Policy Zone at the PoP, the two ways around it and the rule
  that closes one); `sdwan-dual-edge` (two edges sharing the LAN gateway with FRR vrrpd, overlay tracking, the
  way back through the stateful firewall, failover timed with and without BFD). Runs views with levers in
  `wan-sd-wan-by-hand`, `full-mesh`, `sdwan-network`, `dns-sets`, `saas-paths`, `categories-tls` and
  `malware-scan`; `sdwan-network` gains a staged rollout (`sdwan-ctl publish <site>`, `rollback`).
- **Kubernetes area: new labs and steps.**
  - `k8sops-dns-debug` (`k8s-operate`): CoreDNS operations and pod debugging: the Corefile and k3s's
    coredns-custom imports, stub domains, the ndots:5 query cost, NodeLocal DNSCache, ephemeral containers,
    `kubectl debug node` and nsenter.
  - `k8sops-clustermesh` (`k8s-operate`): two Cilium clusters joined with ClusterMesh: its requirements, the
    clustermesh-apiserver, Helm connect with a shared CA, global Services, cross-cluster policy, and the
    sender's identity in the VXLAN identifier.
  - `k8sops-ovn-kubernetes` (`k8s-operate`): OVN-Kubernetes 1.4 on a two-node k3s cluster. Read each node's
    logical switches and routers with ovn-nbctl, find a Service as an OVN load balancer (no kube-proxy), follow
    a packet with ovn-trace, capture Geneve on the wire, and work out the MTU it costs against flannel's VXLAN.
    A new image, `pyite/kube-ovn-images`, the lab's own registry node, holds OVN-Kubernetes's image and its
    Helm chart as an OCI artifact.
  - `netpol-calico-whisker` (`k8s-policy`): install Calico with the Tigera operator and read every allow and
    deny, with its policy, in Calico Whisker and its flows API; preview a staged default deny on live flows.
    The lab registry adds the Tigera operator, Whisker, NodeLocal DNSCache, the ClusterMesh API server and a
    small debug toolbox (`pyite.test/toolbox:1`); `pyite/kube` adds a verifier-rejected XDP object and the
    NodeLocal DNSCache and Calico operator manifests.
  - `calico-dual-stack` (`k8s-routing`): an IPv6 pool next to IPv4 on a dual-stack k3s cluster, IPv6 pod
    blocks carried over BGP to the FRR leaves and spine, and a dual-stack Service.
  - `cni-flannel-backends` (`k8s-cni`): flannel's vxlan, host-gw and wireguard-native compared on one k3s
    cluster across a router, with captures, the MTU per backend and a Runs view. Its step 4, `whereabouts`:
    Multus, with its own service account and the RBAC of its release, in front of k3s's flannel, and
    Whereabouts' cluster-wide IPAM give pods on two nodes unique addresses from one range on a shared LAN,
    compared with host-local's duplicate. `pyite/kube` adds the CNI dhcp and vrf plugins and Whereabouts
    v0.9.4's install files; `pyite/kube-images` adds the Whereabouts image.
- **Kubernetes area: `k8s-cilium`.** New lab `cilium-fabric-egress`. New Parts on eBPF maps and their sizes,
  CiliumNode IPAM and cilium-health; Hubble metrics; a WireGuard off/on Runs view in encryption. The Maglev
  tables and DSR are shown from real captures; iperf3 capped at 200 MB (#1815). Troubleshooting no longer gives
  the faults away, and adds `cilium-dbg monitor` as a method. Primer: IPAM modes, ClusterMesh, egress gateway.
  Ten new check-ins.
  `cilium-fabric-routing` Part 6: `externalTrafficPolicy: Local` withdraws a LoadBalancer Service's /32 from
  nodes without a backend, read in `cilium bgp routes` and on the leaf, with a fold on
  `CiliumBGPNodeConfigOverride`, graceful restart and `authSecretRef`, and a pointer to L2 announcements in
  `gw-edge-lb-address`. `cilium-fabric-datapath-options`: eBPF host routing against legacy host routing (and why
  netkit refuses legacy), BIG TCP's requirements and its 192 KB GSO/GRO limits, and XDP acceleration for
  NodePort, refused by the veth driver at a 9500-byte peer MTU; every case measured three times with iperf3
  `-n 200M`, reported as measured. Every `cilium-fabric` solution is safe to re-apply.
- **IT operations, a new subject area.** Six modules on one small company's network (Copperleaf Outfitters'
  routers, web servers, NetBox, Gitea, Prometheus, Alertmanager and Loki), each with a primer, readings, a
  series and a troubleshooting lab with three tickets. `ops-docs`: documentation from the running network
  (discovery from LLDP, addresses and neighbor tables; NetBox reconciled against the network; the diagram,
  IP plan and service pages generated from NetBox; a docs pipeline that fails on drift). `ops-runbooks`: a
  runbook followed by hand, fixed in a pull request with a runbook lint, a new one written (an edge drain with
  BGP graceful shutdown and OSPF max-metric), automated as a manual workflow with guard rails, and both ways
  measured in Runs (`workload: method`). `ops-change`: a change request with a blast radius and a rollback
  trigger, a pre-check that calls no-go, a change window with a drain, a rollback when the trigger fires, and
  standard and emergency changes. `ops-oncall`: alert routing to a rotation, escalation, acknowledgement and
  handover, and a played shift whose pages are counted and tuned (`workload: shift`). `ops-incident`: a
  drill from the page through declaring, command, communication with a status page and a handover to
  resolution. `ops-postmortem`: a blameless postmortem from a timeline built from five records, actions with
  owners and dates, and a problem record shared by three incidents.

- **Kubernetes area: `k8s-operate`, the packet walk and troubleshooting.** Two readings: `k8sops-reading-method`, a triage order for "the app can't reach X" (DNS, policy, the Service and its EndpointSlice, node routing, encapsulation and MTU, conntrack) with the command for each question on flannel with kube-proxy, Calico and Cilium; and `k8sops-reading-beyond`, Cilium ClusterMesh and sidecar against sidecarless service meshes as concepts. `reading-openshift` moved here from `platform` as `k8sops-reading-openshift`; its old id `platform-reading-openshift` stays as an alias, so progress and links carry over, and its check-in question moved with it. A check-in, `labs/_checkins/k8s-operate.yaml`, and glossary entries for HBONE, mTLS, MCS and GAMMA. Two labs on two clusters sharing one leaf-spine fabric, one on k3s's defaults and one on Cilium: `k8sops-packet-walk`, one request proved hop by hop on both, and `k8sops-incident`, one ticket with three hidden faults on three layers. A glossary entry for CGI.
- **Kubernetes area: `k8s-cilium`, Cilium end to end.** A reading, `cilium-primer`, on Cilium 1.20.6: the agent,
  operator, CNI plugin and `cilium-dbg`; endpoints and label-based security identities; the eBPF program at tc on
  each pod's veth, and netkit; tunnel (VXLAN, Geneve) against native routing with the BGP control plane;
  kube-proxy replacement and socket load balancing; Hubble's server, Relay and UI. A six-step series,
  `cilium-fabric`, on the leaf-spine k3s cluster with no kube-proxy: Cilium installed and changed with Helm from the
  lab registry, Services in eBPF maps and socket load balancing seen on the spine, VXLAN, Geneve and native
  routing with each node peering with its FRR leaf, Hubble flows through Relay and Hubble UI, WireGuard between
  the nodes, veth against netkit and SNAT against DSR in saved runs, and the bandwidth manager switched on and
  shown disabling itself on nested-namespace nodes, with the reason. `cilium-troubleshooting`: three tickets. A
  check-in, `labs/_checkins/k8s-cilium.yaml`. `k8s-policy` now follows `k8s-cilium` and requires it. Shown
  outputs come from dispatcher captures.
- **Kubernetes area: `k8s-ebpf`, eBPF for network engineers.** A reading, `ebpf-primer`: a program's life
  (the bpf() system call, the verifier, JIT, attach), maps and helpers, BTF, pins in bpffs, the network hooks on
  the Linux stack and why Cilium attaches at each pod's veth and the cgroup root. A series of four on a one-node
  k3s cluster with Cilium 1.20.6, read and observe with no compiler: `ebpf-observe-read` (`bpftool prog`, `net`
  and `cgroup tree`, the Service maps matched to an EndpointSlice), `ebpf-observe-pwru` (one packet's functions,
  an nftables drop and a reverse-path drop by reason, a pod's request through Cilium's tc program),
  `ebpf-observe-bpftrace` (prepared scripts: drops by reason, retransmits under netem loss, `tcp_sendmsg`
  latency) and `ebpf-observe-xdp` (a prebuilt object loaded with bpftool and attached with ip link, native and
  generic mode). `ebpf-troubleshooting`: three tickets around one prebuilt port filter. A check-in,
  `labs/_checkins/k8s-ebpf.yaml`. Shown outputs come from dispatcher captures.
- **Kubernetes area: `k8s-policy`, network policy in depth.** A reading, `netpol-primer`: NetworkPolicy
  (namespaced, allow-only, additive), Cilium's and Calico's own policy (layer 7 through Envoy, DNS names through
  Cilium's DNS proxy, explicit deny, Calico's order and tiers) and ClusterNetworkPolicy with its Admin and Baseline
  tiers, with a check-in. A three-step series, `netpol-calico` (zero trust with NetworkPolicy, a Calico security
  tier with Log, Deny and Pass read through the rules' packet counters, and ClusterNetworkPolicy's Admin and
  Baseline tiers), and `netpol-troubleshooting` (three tickets), on the `calico-fabric` cluster; and a two-step
  series, `netpol-cilium` (HTTP rules in Envoy with Hubble's verdicts, and egress by DNS name with `toFQDNs`) on
  the same fabric with Cilium 1.20.6 and a DNS node, `ns1`. `security-segmentation-microsegmentation` links
  forward to it.
- **Kubernetes area: `k8s-gateway`, Gateway API and the edge.** A reading, `gw-primer`: from Ingress to the Gateway
  API, its three roles and their write permissions, GatewayClass, Gateway and listeners, HTTPRoute, GRPCRoute and
  TLSRoute with match precedence, the two namespace handshakes (`allowedRoutes`, ReferenceGrant), the Ingress NGINX
  retirement (announced 11 November 2025, maintenance ended March 2026), migration with ingress2gateway, and
  Cilium's Gateway compared with Traefik's from `platform-kubernetes-ingress`. A four-step series, `gw-edge`, on
  the leaf-spine k3s cluster with Cilium 1.20 and the Gateway API v1.6.3 resource definitions: `-lb-address` (a
  shared Gateway, its address from an LB IPAM pool selected by namespace and label, announced by Cilium's BGP
  control plane; Traefik compared; egress gateway as reading), `-roles` (a listener per team, a hijacking route
  refused, a ReferenceGrant, RBAC), `-tls` (HTTPS with a lab CA certificate, a redirect, TLS passthrough with a
  TLSRoute) and `-matching` (precedence, a weighted and header canary, mirroring, a GRPCRoute); and
  `gw-troubleshooting` (three tickets). A check-in, `labs/_checkins/k8s-gateway.yaml`. Shown outputs come
  from dispatcher captures on the images with Cilium, the Gateway API resource definitions, the lab CA and grpcurl.
- **Cloud networking: `cloud-multicloud`, two clouds and a data center.** The Cloud area's multicloud module
  joins an Azure-style hub virtual network to the AWS side and the data center of `cloud-hybrid`. A reading,
  `cloud-multicloud-primer`; a three-step series, `cloud-multicloud-net` (a VPN between the clouds with two
  tunnels and BGP; a large transfer that hangs across the tunnels and the MSS clamp Azure's gateway applies, with
  compare runs; the AWS side as an OpenTofu module with remote state, and a console change found by a plan); and
  `cloud-multicloud-troubleshooting` with three tickets. The AWS side comes from OpenTofu against the lab's own
  cloud API; the Azure side is built by hand and labeled. Every lab compares AWS with Azure and Google Cloud.
  New glossary entries: APIPA, STS.
- **Kubernetes area: `k8s-services`, Service data planes.** A reading, `svc-primer` (ClusterIPs as DNAT rules,
  EndpointSlices and their conditions, the kube-proxy contract and its modes in 1.37); a four-step series,
  `svc-fabric` (EndpointSlices with a readiness probe and a draining pod, kube-proxy switched from iptables to
  nftables node by node, internal and external traffic policies and traffic distribution by rack, session affinity
  and UDP conntrack entries cleared by kube-proxy and by hand); a reading, `svc-reading-ipvs` (IPVS mode, its
  schedulers, its deprecation and the move to nftables); and `svc-troubleshooting` (three tickets).
- **Kubernetes area: `k8s-routing`, native routing and BGP with Calico.** A reading, `calico-primer`; a
  four-step series, `calico-fabric` (Calico v3.33.1 installed on the leaf-spine cluster, IP-in-IP, VXLAN,
  CrossSubnet and no encapsulation, a route reflector instead of the full mesh, and each node peering with its
  leaf so the fabric carries the pod blocks); and `calico-troubleshooting` (three tickets). A new image,
  `pyite/kube-images`: a lab registry node holding Calico's images, so the nodes pull them with no internet
  (#1462). `pyite/kube` adds Calico's manifest and a `calicoctl` command.

- **Cloud networking: cloudsync builds more of a cloud.** The reconciler that turns the lab's AWS API calls into
  containers now builds network ACLs, managed prefix lists, IPv6 with egress-only internet gateways, transit
  gateway peering across regions, appliance mode, and a transit gateway's own attachment subnet route tables.
  It also builds load balancers and gateway load balancers with Geneve to their appliances, ingress routing,
  flow logs and traffic mirroring, and Route 53 Resolver endpoints and rules, each resolver on its own node. A
  second VPN connection keeps the first one's tunnels. Every lab shell points the AWS tools at the lab's API, so
  no call leaves for the real AWS. The Geneve kernel module loads on demand. The lab's AWS API carries more fixes
  (patches 08 to 12, listed with their issues in `images/auto/moto-patches/README.md`): an elastic IP comes from
  a documentation range, network ACL entries keep their ICMP type, and transit gateway attachments keep their
  tags (#1672, #1685, #1686). A gateway load balancer no longer loops Geneve into its own tunnel (#1676).
- **Cloud networking: `cloud-design`, designing a cloud network.** The Cloud area's second module plans a
  network before it is built, for Halden Outfitters' shop. Two readings (from one VPC to many: accounts, regions,
  zones and the address plan; the hosts under a VPC as the public papers describe them), the five-step
  `cloud-design-zones` series (an address plan as an OpenTofu module that refuses overlaps, proven with
  `tofu test`; two zones behind an internet-facing load balancer, one taken down; IPv6 with an egress-only
  internet gateway and a stateless network ACL; two VPCs both `10.0.0.0/16` through private NAT gateways and a
  transit gateway; one VPC over two hypervisor hosts with VXLAN and EVPN, as an analogy), and
  `cloud-design-troubleshooting` with three tickets.
- **Cloud networking: `cloud-inspection`, inspection and visibility.** The Cloud area's next module puts
  firewalls and sensors into a cloud's path with route tables. A reading (a firewall as a route target, both
  directions through one appliance, flow log records, mirrors and Geneve, with Azure and Google Cloud alongside),
  the five-step `cloud-inspection-path` series (flow logs with ACCEPT and REJECT records; traffic mirroring in
  VXLAN to a Suricata sensor; ingress routing with a gateway route table; a gateway load balancer with Geneve to
  two appliances; a central inspection VPC behind the transit gateway with appliance mode), and
  `cloud-inspection-troubleshooting` with three tickets.
- **Cloud networking: `cloud-transit`, transit at scale.** Pellmoor Freight's four VPCs (prod, dev, shared and
  egress) meet at one transit gateway written in OpenTofu against the lab's own cloud API. Two readings
  (hub-and-spoke on AWS, Azure and Google Cloud; the order a hub and a VPC route table pick a route in), the
  five-step `cloud-transit-hub` series (one prefix from three sources and the winner; prod and dev kept apart
  with two route tables and a blackhole; the Azure hub virtual network with an appliance and a Route Server
  stand-in, built by hand and labeled so; every spoke's Internet traffic through one egress VPC's NAT gateway; a
  second region's hub peered with static routes), and `cloud-transit-troubleshooting` with three tickets. Every
  lab compares AWS with Azure and Google Cloud.
- **Cloud networking: `cloud-dns`, hybrid DNS and private access.** The Cloud area's DNS module answers who
  resolves a name in the cloud. A reading, `cloud-dns-primer`; a five-step series, `cloud-dns-resolve`, on one
  network of two VPCs and Kestrel Water's data center with its own Unbound and NSD server (a private zone on two
  VPCs and the DNS attributes it needs; split horizon; an outbound endpoint with forwarding and system rules; an
  inbound endpoint and a conditional forwarder back; interface and gateway endpoints), all from OpenTofu against
  the lab's own cloud API; and `cloud-dns-troubleshooting` with three tickets. Every lab compares AWS with Azure
  Private DNS and DNS Private Resolver and Google Cloud DNS. New glossary entries: NODATA, REFUSED.
- **Cloud networking: `cloud-hybrid`, VPN and private circuits.** The Cloud area's second module joins Kestrel
  Water's data center to its VPC. Two readings (the VPN's two tunnels and Direct Connect's connections, virtual
  interfaces and gateways; a circuit on the wire with its VLAN, BGP, MD5 and BFD and how each cloud picks a path),
  the five-step `cloud-hybrid-dc` series (two tunnels from OpenTofu against the lab's own cloud API, with BGP, ECMP
  and MSS clamping; failover; two Direct Connect circuits; the VPN as their backup; steering with communities and
  prepending), and `cloud-hybrid-troubleshooting` with three tickets. Every lab compares AWS with Azure ExpressRoute
  and VPN Gateway and Google Cloud Interconnect and HA VPN. `cloudsync` now starts strongSwan only when none
  answers (#1550) and routes a transit gateway static route to a VPN attachment into its tunnel (#1553).
- **Observability: `obs-noc`, one outage, every signal.** The area's last module: a reading on joining signals
  (`noc-reading-correlation`: NTP and whose clock stamps each signal, shared labels, inhibition, a timeline back to
  the first cause) and three labs on `noc-lab`, four FRR routers on `pyite/frr-snmp` and one `noc` host running
  rsyslog, snmptrapd, nfcapd, Promtail, Loki, Prometheus, Alertmanager and Grafana. `noc-stack` renders every
  collector's targets from one inventory and checks each source with a known event; `noc-incident` walks an SLO
  page back to the queue drops that caused it and mutes the consequences with an inhibition rule; and
  `noc-troubleshooting` has three tickets that each need two signals that agree.

- **Runs: `workload: method`.** One operations task done two ways (a runbook by hand, a workflow), each a Run,
  measured from system records only: commands typed and failed (command logs), customers' lost probes and a
  drained state's time and spells; never the learner's time (#1577).
- **Streaming telemetry pipelines: the `tel-lab` series and `tel-troubleshooting`.** The Observability area's
  telemetry module gets its labs: gnmic as a long-running collector for two SR Linux routers, with processors
  that cut 144 series to 24 and a Grafana panel; one link's counter through SNMP, node_exporter and a 1-second
  gNMI sample against a 10-second burst, with the sample interval as a Runs lever; on-change state turned into
  Alertmanager pages by gnmic's event-trigger, timed from a link pull against a Prometheus rule on the FRR
  router's frr_exporter. Each step has a Part on the FRR router comparing streaming push with scraped pull,
  with measured values. Three tickets in the troubleshooting lab.
- **Streaming telemetry pipelines, FRR version (`obs-telemetry-frr`).** Four labs on three FRR routers and a
  collector, for learners without SR Linux: a metrics pipeline with frr_exporter, node_exporter and a textfile
  collector fed by vtysh JSON (`tel-pipeline-frr`); one counter read by SNMP, a 15-second and a 1-second scrape
  (`tel-compare-frr`); a BGP alert from a pulled link to a page, and a flap only a counter catches
  (`tel-events-frr`); and three troubleshooting tickets (`tel-troubleshooting-frr`). Each opens with what FRR
  can't show (subscriptions, on-change, router timestamps) and points to the SR Linux lab.
- **Observability: obs-slo, alerting on what users feel.** A primer and a reading on SLIs, SLOs, error
  budgets and burn rates (the SRE workbook's tables quoted with their source), the `slo-web` series (probes
  from two sites with blackbox_exporter, an SLO file turned into multiwindow, multi-burn-rate rules by Sloth
  with a 6-hour period, a netem lever that shows which faults page, which only open a ticket and which pass,
  and an Alertmanager tree tested with `amtool config routes test` that sends one page for one failure) and
  `slo-troubleshooting`.
- **Tracing with OpenTelemetry (Observability, `obs-tracing`).** Two readings (`trace-primer`: spans, traces,
  the W3C `traceparent` header byte by byte, the OpenTelemetry data model and OTLP, the Collector and Jaeger;
  `trace-reading-sampling`: head and tail sampling, exemplars, burn rate), the `trace-shop` series (a two-part
  Python shop instrumented with the OpenTelemetry SDK, the Collector and Jaeger; netem on one link to find the
  slow hop from client against server spans; a 10% head sampler against the Collector's tail sampler on
  failing orders; a burn-rate alert followed to an exemplar's trace and its log lines) and
  `trace-troubleshooting` (three tickets). New image `pyite/otel` (FROM pyite/host, in the `observability`
  set): the Collector's `otelcol-k8s` build 0.167.0 and Jaeger 2.23.0 as release binaries checked against
  their published sha256 sums, and the OpenTelemetry Python SDK 1.46.2 pinned with hashes.
- **SNMP, Kerberos and LDAP ladders; syslog and IPFIX/NetFlow counters; one descriptor per protocol.** A lab's
  `views: [timeline: snmp]` (or `kerberos`, `ldap`) draws that protocol's exchanges: polls, GetBulk, v3 Reports,
  traps and informs; AS and TGS exchanges with the KDC's errors by name; binds, searches and results, with the
  bind password never shown. Live show cards decode all five plus syslog and IPFIX. The flow-history recorder
  now keeps UDP/TCP 88, 161/162 and 389 in its control-plane ring, and syslog, NetFlow (2055) and IPFIX (4739)
  in a bulk ring of their own; a lab's `views: [streams: [syslog, ipfix]]` shows them in the viewer's
  Experiments tab as counter tiles, a per-sender chart and the newest messages or records. New
  capture presets: Kerberos, LDAP, IPFIX, NetFlow. Underneath, each protocol is one module in
  `labctl/pyite/decoders/` that the header parser, recorder, show cards and ladders all read.
- **Live cards played in lab tests.** `scripts/test-labs.sh --live` (or `LIVE_CARDS=1`) plays each lab's
  ▶ Live cards: it applies the solution one task at a time, runs the tests a card names while capturing
  on its link with its filter, and reports LIVE-PASS or LIVE-FAIL per card next to the checks; a card
  that sees no matching packet makes the lab BAD (Gitea #1492).

- **Emergency calling reading: `voip-reading-emergency-calling`.** A new Telephony reading follows a 911 or 112
  call from the dial pad to the answering point: E911 on the old network (ANI, the selective router, ALI), emergency
  dial strings and `urn:service:sos`, location by value and by reference (PIDF-LO in the `Geolocation` header),
  routing by location with LoST and the ESRP, the callback rules, and what the U.S. rules (47 CFR 9.16 and 9.11)
  ask each kind of office phone to send. Six Parts, a simulation in each. Four other SIP readings get the
  simulations their Parts were missing (message anatomy, the troubleshooting method, the five-line 200 OK check,
  DSCP queues, what each impairment sounds like), and the voice-quality table's unsourced loss figures are gone.
- **A simulation in every Part of the PSTN readings.** Eight Parts of five `pstn` readings had none: the history's
  big picture (a lanes scene of each era's bottleneck and fix) and its in-band against common-channel signaling,
  speech to a G.711 timeslot, the POTS line's states, a loaded rural loop against DSL, three E1 timeslots, the
  converged desk, and H.323's extra media channel against SIP's one exchange.
  Three PSTN readings get a new Part each: how many clock slips ITU-T G.822 allows on an international call,
  the information elements of a Q.931 `SETUP` byte by byte, and how an SS7 message is routed by point code and
  delivered by service indicator. ELIN in the PBX reading now cites Cisco's public Emergency Responder guide.
- **Four Linux concept readings, from the Linux area review.** `users-reading-pam` (PAM stacks and
  controls, `pam-auth-update` and `authselect`, password quality and history, `pam_faillock` lockout,
  changing PAM safely), `storage-reading-raid` (md RAID levels, `/proc/mdstat`, a failed disk and the
  rebuild, scrubbing and the write hole), `storage-reading-encryption` (LUKS and dm-crypt, keyslots and
  the volume key, `crypttab` and unlocking at boot) and `systemd-reading-devices` (kernel modules,
  `/etc/modprobe.d`, sysfs, uevents and udev rules, interface names). Their scene cards come from the
  cited manuals, and three of them have a terminal card from a throwaway run of `pyite/linux`.

- **Lab tests for what a change touches.** `scripts/ci/changed-labs.py` now maps images, `images.yaml`
  kinds and labctl modules to the labs they affect, not only lab folders, and skips workbook-only changes.
  The Linux CI box tests those labs first whenever main moves, ahead of its rotation (Gitea #1490).
- **Runs declared in data.** A lab's Runs (Experiments tab) can now say what a run does and measures in
  `lab.yaml` alone (`workload: probes`): commands at set times, commands run again and again during the
  window, metrics read from their output by regular expression, line count or JSON path, and the tiles,
  chart (lines, bars or a swimlane) and verdict rules built from them, with pin and compare as before.
  `labctl validate` checks every part. `basics-dns` is the first example: time five lookups with the
  resolver's cache emptied or kept, and a delay on ns1. A lab with a protocol ladder keeps it beside
  its runs as a second mode (#1476).

- **Shift runs.** An on-call lab's Runs can play a whole shift of faults (`workload: shift`) and count
  what the pager's log says reached a person: pages, escalations, duplicates, pages in quiet hours, pages
  that needed nothing, and whether the real outage paged anyone, with the faults on the chart of pages
  over the shift and pin and compare as before (#1580).

- **Host state in the Experiments tab (pilot).** A run's probe can read a host's systemd units (state,
  memory, processor time, restarts, out-of-memory kills), mounts, sockets and load, and the tab's new
  **Live** panel shows them every 2 seconds while the learner works. Piloted on
  `logs-performance-cpu-memory`: a load as its own unit, with MemoryMax= and CPUQuota= as levers (#1477).
  Block devices too (`state: {disks: [sdb, sdc]}`): each disk's tree from `lsblk -J`, down through partitions,
  RAID arrays, encrypted volumes and logical volumes to their mount points, and a RAID member's state, the
  array's missing members and resync progress from the md driver's files, as one row per disk in the Live panel.
- **Install only the areas you want (image sets).** The lab images come in sets, one or two per area
  (`sets:` in images.yaml). `./vm/up.sh --areas linux,automation` (Windows: `-Areas`) builds only those, and
  the installer asks a fourth question, *Areas*, where Enter keeps everything. `--add-areas containers` adds a set
  later without reinstalling; `--drop-areas` leaves one out. A lab whose set is left out is listed greyed as
  *not installed*; its workbook stays readable and says the command that adds it, and it doesn't start.
  `--no-vmguest` is now the `vmguest` set, so guest-VM labs are greyed instead of hidden. New images go in
  images.yaml `builds:`, not install.sh (Gitea #1487).
- **`labctl move`, and lesson ids that survive a move** (#1489). `labctl move <lab or series> <module>`
  moves a lesson's folder with `git mv` and updates both modules' lists, the check-in questions about it,
  its CURRICULUM row, `labs/…` paths in the docs and the lab guides; its FRR version moves too when the
  new module has one. The lesson keeps its id: when the new module's track would change it, lab.yaml gets
  `id: <old id>`. `--rename` takes the new id instead and keeps every old one in `aliases:`, with links,
  check-ins, the glossary and `videos.yaml` rewritten. `labctl move <module> <area>` moves a module to
  another area. `--dry-run` prints the impact table the Cloud and Kubernetes plans filled by hand.
  Progress and check-in results are keyed by uid, so they follow the lesson either way.
- **Kubernetes area: `k8s-cni`, the CNI contract.** A reading, `cni-primer`; a four-step series,
  `cni-plugins` (the reference bridge and host-local plugins run by hand with `cnitool` and with plain CNI_*
  variables, a whole CNI plugin written in bash and made a k3s node's only network, tuning, portmap and bandwidth
  chained after it, and Multus giving a pod a second interface on a storage LAN); and `cni-troubleshooting`
  (three tickets on a two-node cluster). `pyite/kube` now carries the CNI reference plugins v1.10.0, `cnitool`
  v1.3.1 and the Multus thin plugin v4.3.2.

- **A Kubernetes and container networking area, starting with `k8s-basics`.** A new area in `labs/areas.yaml`.
  Its first module holds a new reading, `platform-reading-kubernetes` (the four jobs of a cluster network and
  who does each), `platform-docker` and the six-lab `platform-kubernetes` series, moved from `platform` with
  their ids, uids and topology names (progress and links carry over), and a new troubleshooting lab,
  `platform-kubernetes-troubleshooting` (three tickets on the series' cluster). The six Docker and series
  check-in questions moved from `platform` to the new `k8s-basics` check-in. `platform-docker`'s
  containers-against-VMs section is now a recap card that links to `containers-primer`.

- **A lab knows its web pages' origins: `PYITE_WEB_ORIGIN_<NODE>_<PORT>`.** labctl gives `containerlab deploy`
  one variable per declared page, the page's `http://<lab>--<node>--<port>.localhost:8081` origin on every OS,
  so a sign-in lab can set an exact OpenID Connect issuer or SAML/OIDC redirect URI
  (`${PYITE_WEB_ORIGIN_IDP_8080:=…}` in its `.clab.yml`). The UI always opens such a page at that origin.
  On Windows, page ports (for a UI opened by the VM's name) are now fixed per page: worked out from the
  page's name, recorded in `.run/web/page-ports.json`, in a range grown to 8101–8999 (#1565).

- **Windows: the UI and lab pages at the same addresses as on macOS and Linux.** `vm\up.ps1` installs
  a loopback-only relay (`vm\localhost.ps1`, started at sign-in, no administrator rights), so the UI is
  at `http://localhost:8080` and lab pages keep their `<lab>--<node>--<port>.localhost:8081` address;
  sign-in labs need that fixed issuer URL (#1485). `-NoLocalhost` skips it; page ports stay the fallback.

- **Lab web pages: Kubernetes Services and HTTPS.** A `web:` page may name a Kubernetes Service
  (`service: kube-system/hubble-ui`); labctl keeps a `kubectl port-forward` running inside the node for
  it, so Hubble UI and Calico Whisker open like any lab page (#1483). A page that speaks HTTPS declares
  the lab CA that signs it (`tls: {ca: …}`); the proxy trusts that CA only and always checks the
  certificate (#1484).

- **Search every workbook, offline** (#1486). **🔍** in the top bar, or Ctrl+K, finds words in every
  workbook Part, the glossary and the labs' summaries, with a line of text around each hit; a hit opens
  the lesson at its Part and marks the words there. The Labs filter offers it too ("N more in
  workbooks"). It uses MiniSearch (MIT, vendored); `labctl ui` builds the index at start into
  `.run/search/`, and the browser loads it in a worker only while you search.
- **A cloud API in the lab, offline, and cloudsync.** `pyite/auto` gains moto 5.2.7 with boto3 (the AWS API
  answered from memory: no account, nothing leaves the lab) and the OpenTofu provider hashicorp/aws 6.75.0,
  kept unpacked in the mirror so `tofu init` links it instead of copying 700 MB per lab. **cloudsync** reads
  what moto holds (VPCs, subnets, route tables, security groups, internet and NAT gateways, elastic IP
  addresses, peering, transit gateways, site-to-site VPNs) and gives each lab node the routes, rules and
  tunnels the by-hand cloud labs build, each with the AWS object it comes from; `pyite/frr` and `pyite/host`
  carry its node agent, which applies only what changed and logs it to `/var/log/cloudsync.log`. Used by
  the Cloud networking modules from cloud-hybrid on; both services stay disabled until a lab starts them.
- **Cloud networking, a new subject area.** The home page has a Cloud networking group after Automation.
  Its first module, `cloud-foundations` (Cloud networks built by hand), holds the three cloud lessons that
  were in OS and platform networking, with their ids and progress unchanged (`platform-reading-cloud`,
  `platform-cloud-vpc`, `platform-cloud-connect`), plus two new labs: `platform-cloud-primer`, a reading on
  what the area teaches and how PYITE models a cloud, and `platform-cloud-troubleshooting`, three tickets on
  a VPC with three subnets and a peering connection. The cloud check-in questions moved with the lessons;
  the platform check-in has four new questions from its readings.

- **Observability, a new area, and its first module: SNMP at scale (`obs-snmp`).** The home page gets an
  Observability group, after Automation; `auto-monitoring` (Prometheus and Grafana) moves into it as a whole
  module, after `obs-snmp`, with its lab ids unchanged. `obs-snmp` has a primer that is the area's door (five
  signals, pull against push, the golden signals and USE on a link and a router), a reading on MIBs (the OID
  tree, SMIv2, tables, INDEX and AUGMENTS, IF-MIB's two tables, `snmptranslate`), the five-step series
  `snmp-scale` (GetBulk against GetNext and rates from counters; a real 32-bit wrap and agent restarts;
  SNMPv3 users, keys, engine IDs and VACM views; traps against informs, a JSON trap handler and SNMPv3
  traps; FRR's OSPF, BGP and route MIBs through AgentX, with BGP's own notifications), a troubleshooting
  lab with three tickets, a check-in and glossary entries. It runs on a new image and kind, `pyite/frr-snmp`
  (`frr-snmp`, `like: frr`): `pyite/frr` with FRR's AgentX SNMP modules, built at install from the same FRR
  release (#1456), in a new image set `observability` (`--areas observability`, 0.1 GB of its own layers).

- **Images for Observability (#1517).** `pyite/frr` gets softflowd (flow export as IPFIX, chosen in a
  trial against pmacct: byte counts within 0.12% of iperf3's, 152 KiB). `pyite/host` gets nfdump (nfcapd),
  the Prometheus SNMP and blackbox exporters, rsyslog's TLS driver and its Elasticsearch/OpenSearch output,
  and the Sloth v0.16.0 release binary (checked by SHA-256). `pyite/linux` gets rsyslog-gnutls for the syslog
  relay. None is started by default.
- **Observability: Logs from a network (`obs-logs`).** A primer on a network's logs (the path from a
  router's line to a store, relays, streams, labels and cardinality, retention), a reading on the syslog
  formats and transports (RFC 3164 and 5424, UDP, TCP with octet counting, TLS), the four-step series
  `syslog-pipeline` on FRR and SR Linux routers, an rsyslog relay and a Loki collector (collect through a
  relay that rewrites the old format; UDP against TCP with numbered lines, and a disk-assisted queue across
  a collector outage; LogQL parsers, a bounded label and retention; a recording rule, an alert and a
  dashboard from log lines), a troubleshooting lab with three tickets, and `syslog-opensearch` (two routers'
  syslog through rsyslog into OpenSearch 3.10 and its Dashboards: an index template, one JSON document per
  line in daily indexes, an Index State Management retention policy, full-text and exact searches, compared
  with Loki), on the optional image set `opensearch`.
- **SD-WAN paths: measuring them and choosing between them (`sdwan-paths`).** The second SD-WAN module. Three
  readings: the decision loop, measuring a path (STAMP, one-way delay and loss, probes marked like the class
  they measure) and deciding (windows, hysteresis, hold-down, sticky flows, last-resort transports). The series
  `paths-steer` runs on two sites with a private WAN, the Internet and an LTE link: the lab's own STAMP tool
  `nf-stamp` (four timestamps, loss counted by direction) shows a delay `ping` can't place; then `sdwan-ctl`
  and its agents run the loop (ten probes a second per tunnel and class mark, each edge judged by the direction
  it sends in, classes steered with nftables marks and a table per class, edges that decide by themselves
  while the controller is away), a flapping path is calmed with return limits and a hold time, running
  transfers keep their path through a move (conntrack marks), a metered LTE link is the last resort for voice
  only, and voice is sent down both paths at once.
  `paths-troubleshooting` has three tickets; the module has a check-in.

- **A new area, SD-WAN and SASE, and its first module, `sdwan-overlays`.** The two SD-WAN lessons of
  `wan-vpn` (`wan-reading-sd-wan`, `wan-sd-wan-by-hand`) move here with their ids. Two new readings count
  tunnels for a full mesh, hub and spoke and regional hubs, with the MEF 70.2 words and RFC 10090's BGP
  model, and explain what a controller does and what edges do without it. The six-lab series
  `wan-overlay-mesh` grows the overlay to six edges on WireGuard and eBGP (a branch behind NAT, a second
  region), then hands it to the lab's own controller `sdwan-ctl` and its agents: topology from one line of
  intent, headless edges, zero-touch provisioning with a CA fingerprint and a one-time token, and a guest
  segment in its own VRF. `wan-overlay-troubleshooting` has three tickets; the module has a check-in.
- **SD-WAN and SASE: `sdwan-apps`, recognizing applications and local breakout.** Two readings (how an edge
  tells applications apart, from ports to the TLS server name, and what each method misses; backhaul against
  local breakout against a security point of presence). The five-lab series `apps-steer` teaches one branch
  edge to steer by the DSCP mark a phone sets (and to re-mark a laptop that marks itself EF), by sets of
  addresses filled from its resolver's answers (with the gap between a set's timeout and the DNS cache), by the
  TLS server name a Suricata classifier reads without decrypting, then sends the SaaS class out of the
  branch's broadband with NAT and default-deny inbound (with a Runs tab comparing breakout and backhaul), and
  picks an exit per SaaS app from measurements. `apps-troubleshooting` has three tickets; the module has a
  check-in.
- **SD-WAN and SASE: `sdwan-operations`, designing and running an SD-WAN.** Three readings: MEF 70.2's
  service attributes walked through on the lab network, design (migration from an MPLS VPN, sizing with
  WireGuard's overhead, two edges per site, regions, clouds, BGP traffic engineering against per-flow choice),
  and buying (Mplify 117.1 and 119, managed against do-it-yourself, the questions on outages and leaving).
  `sdwan-network` is the whole company network, informational: six sites in two regions on three transports
  with an LTE backup, a guest segment, voice pinned to the private line, local breakout to a SaaS app and a
  firewall on every edge, all from one intent file of the controller, with a Runs view that pulls a private
  line during a call. `sdwan-troubleshooting` has four tickets, one per layer; the module has a check-in.

- **Observability: Flow records (`obs-flows`).** A primer on flow records (the flow key, the
  flow cache, export, NetFlow against IPFIX, templates, sFlow's sampling, what flows answer and what they
  don't), a reading that takes an IPFIX message apart byte by byte, the four-step series `flow-edge`:
  softflowd on an FRR edge router exporting IPFIX to nfcapd, one transfer's bytes checked against iperf3,
  the active and idle timeouts as levers with each record's times read back, 1-in-10 sampling compared
  with flows of known size, and pmacct's nfacctd peered with BGP for top talkers by AS and a routing change
  seen in the records (a Runs lever), and a troubleshooting lab with three tickets (lost templates after a
  collector restart, sampled counts not scaled, an exporter filter that drops the replies).
- **Optional image sets, and OpenSearch images.** An image set in images.yaml can say `default: off`: an
  install leaves it out unless asked (`--areas`/`--add-areas`, Windows `-Areas`/`-AddAreas`), the installer's
  Areas question says so at Enter, `/etc/pyite/settings.yaml` keeps one added in `sets_on:`, its labs stay
  greyed with the command that adds it, and `labctl validate` checks the sets' fields. The first is
  `opensearch` (3.4 GB): `pyite/opensearch` and `pyite/opensearch-dashboards`, OpenSearch 3.10.0 and its
  Dashboards from the official images pinned by digest, with iproute added and a start script that runs
  them as their own user, so PYITE can give them lab addresses. `pyite-lockcheck` gets a test for Amazon
  Linux's rpm lines.
- **Prerequisites as data (#1478).** A module or a lesson names what it builds on with `requires:`
  (modules or lessons, in any area); a module's `after:` counts too. `labctl validate` checks that each
  one exists and that there are no cycles. A lesson's "Before you start" opens with the list, each marked
  met (a passed check-in, or every lesson done) or not yet, and the home page's module rows show it. A
  guide, never a gate.
- **SASE and SSE, the area's security half (`sase-sse`).** A primer (with SASE and SSE moved out of
  `security-reading-zero-trust`), readings on the web gateway and on ZTNA two ways, and the eight-lab series
  `sse-pop`, built from open parts on a new image `pyite/sse` (Squid, c-icap and ClamAV with only an EICAR
  signature and no updates, OpenZiti, WireGuard; image set `sase`): an explicit and a transparent web proxy
  with a PAC file, categories and TLS inspection with a never-decrypt list the learner designs, downloads
  scanned over ICAP, a firewall as a service per site, a second point of presence and its cost, failing
  closed with one SaaS class failing open, and ZTNA through an OpenZiti overlay. `sse-troubleshooting` has
  five tickets; the module has a check-in.
- **`sse-pop-ztna-proxy`: ZTNA's second shape, an identity-aware proxy (#1627).** The series' eighth lab puts
  Pomerium at the PoP in front of the same HR application, signing users in at the Identity area's Keycloak (realm
  `harbor`, a new `idp` node) and reaching the app through the OpenZiti overlay; a route policy on the `groups`
  claim lets staff in and refuses a signed-in contractor. Image set `sase` now brings in `identity`; `pyite/sse`
  carries the home laptop's scripted browser (`pyite-sso-walk`, with https pages). The web proxy now turns an
  https redirect to one of its own pages into http (#1656).

- **Release notes for 0.3.0** (docs/RELEASE_NOTES_0.3.0.md), and the README, install and user guides
  brought up to date with the new areas, the Areas question, search and prerequisites.
- **Docs for authors and for leaving.** An author quickstart (one lab from an empty folder to a pull request),
  how to move and rename labs, series and modules without losing anyone's progress, how lesson videos are
  scripted, voiced, recorded and listed, and a docs index by reader. INSTALL has uninstall steps for macOS,
  Linux and Windows, and the user guide's FAQ covers install failures (KVM, Lima and Multipass, the lock
  check, disk space, port 8080) and videos that won't play.
- **`labctl --version` names the commit** as well as the release (`PYITE 0.2.0 (commit 1a2b3c4d)`), so a
  report says exactly what was running; it works in the VM on every system, where Windows has its copy of
  PYITE.
- **Identity, a new subject, and its first module, `id-ldap`: running a directory.** Area `identity` comes
  between Observability and Cloud. `id-ldap` has two readings, a five-lab series
  (`ldap-directory`) on two OpenLDAP servers, two Linux servers and a workstation, a troubleshooting lab with
  three tickets, and a check-in. The series builds Harbor's directory from LDIF, protects it with StartTLS,
  LDAPS, `olcSecurity` and access rules, signs people in to the servers through SSSD (with a cached login
  while the directory is down), hands out sudo from the directory, and adds a syncrepl copy that SSSD fails
  over to. The lab CA is made at each lab's start; no key is in the image or the repository.

- **`pyite/ident`, the Identity image** (#1466). `pyite/linux` with OpenLDAP 2.6.10, SSSD 2.10.1, the sudo
  project's OpenLDAP schema (sudo 1.9.16p2, checksum-checked) and `pyite-lab-ca`. Locked in
  `images/ident/lock.txt`, built by the installer (images.yaml `builds:`, in a new `identity` image set) and
  `image-locks.sh`, and started with systemd like `pyite/linux`.

- **Identity: `id-kerberos`, Kerberos tickets instead of passwords.** Two readings (how Kerberos works;
  keys, trust and delegation), a five-lab series (`krb-tickets`) on an MIT KDC with a name and time server, an
  SSH server, an intranet server and a workstation, a troubleshooting lab with three tickets, and a
  check-in. The series builds the realm HARBOR.TEST with pre-authentication for every principal, signs alice
  in to SSH and to the intranet with tickets, shows a clock skew error under `faketime` (with a lever to
  compare offsets, never touching the shared clock) and how DNS names become service principals, and
  rotates a service key. `users-reading-directory` now points to `krb-primer` for Kerberos. `pyite/ident`
  adds MIT krb5, Apache with `mod_auth_gssapi`, BIND 9 and `faketime`, all off until a lab starts them.

- **Identity: `id-aaa`, RADIUS and TACACS+ against the directory.** A reading (why AAA servers read the
  directory, the password check as a bind, two servers, Message-Authenticator and RadSec, a second factor for
  device logins, break-glass), a four-lab series (`aaa-office`) and a troubleshooting lab with three tickets, and a
  check-in. FreeRADIUS reads OpenLDAP over LDAPS with no users file of its own, and directory groups decide the
  router role (Management-Privilege-Level) and the desk VLAN; a second server, required Message-Authenticators
  and RadSec make it resilient and safe; tac_plus-ng gives an SR Linux device its role from the directory and
  records every command; and a break-glass account works only when no server answers, with an alert on every
  use. `pyite/ident` adds FreeRADIUS 3.2.7 with rlm_ldap and tac_plus-ng (built from a pinned source commit),
  off until a lab starts them.
- **Identity: `id-operations`, identity operations: lifecycle, audit, access that ends.** A reading
  (joiner, mover, leaver; least privilege and access reviews; service accounts; the audit trail; why a
  disabled account keeps access until each cached credential ends), the three-lab series `iam-ops` on one
  office with Samba AD, Keycloak federated to it, an OpenID Connect app, an SSSD server, FreeRADIUS,
  tac_plus-ng and an SR Linux router, a troubleshooting lab with three tickets, and a check-in. `lifecycle`
  disables alice and measures when each system really refuses her (a run with levers for app1's re-check at
  Keycloak and SSSD's cache), `audit` brings every sign-in and router command to one rsyslog server, and
  `service-accounts` takes Keycloak's bind account out of Domain Admins and rotates it with a second account.

- **Identity: `id-ad`, Active Directory on Samba.** Three readings (a domain as LDAP, Kerberos and DNS
  together; how clients find a DC through DNS; a safe baseline for a domain), a seven-lab series
  (`ad-domain`) on two Samba 4.22 domain controllers with a Linux server, a file server and a workstation,
  a troubleshooting lab with three tickets, and a check-in. The series provisions ad.harbor.test, adds OUs,
  users and a delegated helpdesk right, joins a Linux server with adcli and SSSD so alice signs in with her
  ticket, adds a second DC and signs in while the first is down, shares files to one group with mandatory
  signing, and ends on AES-only tickets, NTLM off and a separate admin account. `pyite/ident` adds the Samba
  AD DC, smbclient, winbind, adcli and SSSD's AD provider, all off until a lab starts them.

- **Identity: `id-sso`, web single sign-on with OpenID Connect and SAML.** Three readings (what single
  sign-on is and who trusts whom; OAuth 2.0 and OpenID Connect; SAML 2.0), a six-lab series (`sso-web`) on
  Keycloak 26.8.4 with an intranet app, an orders API, a SAML expenses app, the office directory and a
  workstation, a troubleshooting lab with three tickets, and a check-in. The series registers app1 as a
  confidential client with one exact redirect URI and PKCE, protects api1 with access tokens for its
  audience, signs carol in to app2 with SAML's HTTP-Artifact binding, reads users and groups from the
  directory over LDAPS, requires a one-time-code authenticator, and ends sessions everywhere with
  back-channel logout. Levers compare redirect URIs, token lifetimes, NameID formats, directory membership,
  the OTP requirement and back-channel logout. New image `pyite/keycloak` (the realm `harbor` baked in at
  build time); `pyite/ident` adds `mod_auth_openidc`, `mod_auth_mellon` and `pyite-sso-walk`, a scripted
  browser that prints each redirect of a sign-in. On Windows, the browser sign-ins wait for a stable page
  origin (#1565); `pyite-sso-walk` on ws1 does every task there.

- **A Kerberos ladder** (#1467). `views: [{timeline: kerberos}]` draws AS-REQ and AS-REP, TGS-REQ and
  TGS-REP and KRB-ERROR, with the client and service principals, the encryption types offered, the
  pre-authentication types, and errors named and explained (pre-authentication required is shown as the
  normal step it is). It never asks tshark for a key, a cipher or any encrypted part, and a test checks that.
  The recorder now keeps port 88, and the Capture panel has a Kerberos preset.

- **Narrated big-lab videos.** The big-lab viewer has a video mode (`?video=1`): one chapter of a lab's
  new `video:` section at a time, with an intro card, the packet walked hop by hop with its header change
  and lookup shown large, each hop's line as a caption, then what to watch for. `record-lab.mjs --viewer`
  captures the chapters once from the running lab and records them later with no lab. The Internet has
  five chapters, with new story lines for the online game behind CGNAT and both VPNs.

- **Four more Linux concept readings, from the Linux area review.** `hostnet-reading-routing` (an
  `ip route` entry field by field, the local table, `ip route get`, policy routing with `ip rule`, reverse
  path filtering), `hostnet-reading-netfilter` (hooks, connection tracking, chains and verdicts,
  iptables-nft against iptables-legacy, nftables sets, firewalld and ufw as front ends),
  `logs-reading-audit` (auditd rules, the login user ID, reading records, `ausearch`, immutable mode) and
  `logs-reading-monitoring` (the USE method, load average and pressure stall information, metrics and
  alerts). Their scene cards come from the cited manuals. Three have a terminal card from a throwaway run
  of `pyite/linux`: a source rule, an nft ruleset, and the VM's load and pressure files.

- **Seven more Linux concept readings, from the Linux area review.** `shell-reading-how-commands-run`
  (expansions, the command search, fork and exec), `shell-reading-backups` (tar incrementals, rsync
  `--link-dest`, disk images), `pkg-reading-language-packages` (holds, pinning, alternatives, pip, npm and
  cargo), `hardening-reading-integrity` (package verification, AIDE, `chattr`, secure deletion),
  `bash-reading-python` (Python for administrators), `bash-reading-git-history` (tags, stash, conflicts,
  rebase, reset and the reflog) and `containers-reading-provisioning` (cloud-init and kickstart). With
  them, every Linux module has three concept readings. Five of the readings have terminal cards from
  throwaway runs of `pyite/linux`.

- **Lesson videos in PYITE, streamed or downloaded for offline.** A reading lesson with videos gets a
  collapsed **▶ Video** card under each Part's heading; opening it plays the video in place, streamed from
  videos.pyite.network (Cloudflare R2), the one thing in PYITE that uses the Internet at run time. A
  lesson's line under its title, and **☰ Labs ▸ ▶ Videos**, download videos into the VM
  (`.run/videos`) for offline use, each checked by size and SHA-256; with no Internet and no
  download, the buttons are grayed with the reason. The list is `videos.yaml` (content-hashed file
  names, so a file never changes). Online so far: What a network is (7 Parts), Network layers (7 Parts), Subnetting by hand (13 Parts),
  Linux, the shell and the file tree (8 Parts), and OSPF packets, neighbor states and network types (6 Parts).

- **Four reading cards replayed from real runs, with the image changes they need.** `pyite/linux` gains an
  offline Flatpak repository (one runtime, two apps sharing one stored file); `pyite/vmguest` gains libvirt
  (`virsh`) and, in its AlmaLinux guest, httpd and the SELinux tools (`semanage`, `audit2allow`, `sesearch`);
  `pyite/voip`'s pjsua is built with DTLS-SRTP. The Flatpak, VMs, SELinux and SIP security readings now replay
  what those tools printed (#1250, #1252, #1309, #1320).

- **One narrated video per Part of a reading lesson.** Video mode takes `&part=N` (the N-th teaching `##`
  section), `scripts/dev/record-lab.mjs --part N` records it as `<lab>.part-N.mp4`, and a reading with no
  visual opens on a Part title card. The first Parts of "What a network is" (hosts and links, switches) are
  narrated. Videos are not in git (docs: the rollout plan).

- **Compliance and policy as code: `cicd-pipe-policy`.** A fifth step of the `cicd-pipe` series. The security
  team's rules for router configurations go into the repository as a checker and a rules file, and run as a
  policy stage that fails a pull request before any router is touched: an import and an export policy on every
  eBGP neighbor (RFC 8212), FRR's `bgp ebgp-requires-policy` left on, and a prefix limit (RFC 7454 section 8).
  The template is brought into line, the check is made required on `main`, and a colleague's temporary
  exception goes through as a waiver with an owner, a reason and an expiry. An aside links the same gate for
  servers to `baseline-scan-remediate` and `baseline-scan-drift` (OpenSCAP).
- **Guest-VM lab nodes (ADR-0019).** A new node kind, `vm` (image `pyite/vmguest`), boots a full AlmaLinux 9.9
  virtual machine inside a lab node with QEMU: its own kernel, a real boot and SELinux enforcing. It uses KVM
  when the PYITE VM has nested virtualization, which `vm/up.sh` turns on for Apple M3 or later with
  macOS 15 or later (an existing VM restarts once; `--no-nested` skips it), and QEMU's software emulation
  elsewhere (about 1–2 minutes to boot). On by default, as the `vmguest` image set; `./vm/up.sh --drop-areas
  vmguest` leaves it out, and its labs are listed greyed. The guest image is pinned by sha256 and fetched at install; the guest
  has no network beyond its node. The CLI opens the guest's shell (web UI and VS Code); the node's shell has
  `pyite-vm console` for the serial console. First lab: `hardening-selinux-guest`, SELinux's mode, labels and
  a real AVC denial fixed with `restorecon`.

- **Soft-RoCE for the AI-networking labs.** `scripts/install.sh` now loads `rdma_rxe` (listed in
  `scripts/host/pyite-modules.conf`; a missing module only warns), so a lab can make an rxe device over a veth
  and capture real RoCEv2 frames. A lab that sets one up says so before deploy if the module is missing.
- **Scene cards for ideas that aren't a network.** A workbook `show` card can now draw a `scene:` instead of a
  topology, picked per card by what the idea is: **lanes** (rows against ordered columns: pipeline stages,
  an Ansible play across hosts, boot order), **tree** (Git commits on branch rows with moving branch and
  `HEAD` chips, or an outline of files and processes), **table** (the card's tables as the picture, with
  tones per cell and arrows between related rows, such as a NetBox interface and its device), **ladder**
  (API calls, SIP: earlier messages stay in gray) and **terminal** (a command, its output, and the part
  that matters highlighted), or any two of them paired. Every value comes from a real run, named in
  `from:` (validate warns on a terminal scene without one). They step through one caption at
  a time like every show card, open large, and are checked by `labctl validate` (WORKBOOK_ICD §6.1
  "Scenes", ICD 1.33). A UI test draws every scene card at every step at 1920 × 1080 and fails on
  overlapping labels or an arrow crossing a label.
- **Ladder times and two terminals side by side.** A scene ladder message can print its time (`time: "+40 ms"`)
  and land later than it leaves (`late: N`), so a CANCEL can cross the 200 OK. A scene pair may now be two
  terminals side by side, such as SR Linux next to FRR, each step's `run:` naming the terminal it goes to.
- **A primer and a troubleshooting lab for `auto-iac-intro` and `auto-monitoring`.** Both modules now open and
  close like the rest of the Automation course. `auto-iac-primer` (reading) explains desired state and
  idempotence, how Ansible logs in and renders a template, OpenTofu's plan, apply and state, drift and import in
  each tool, and which tool fits which job; `auto-iac-troubleshooting` has three tickets from the week a new
  router joined the fabric (a login Ansible can't make, a playbook that reports changed every night, a DNS name
  OpenTofu can't create). `auto-observability-primer` (reading) explains the pull model and `up`, metrics,
  counters and gauges, `rate()` and its range, alerts from pending to firing, Alertmanager's routing tree and
  provisioned dashboards; `auto-observability-troubleshooting` has three tickets that follow a number from the
  scrape to the page (a router missing from every graph, a panel with No data, a BGP outage that paged
  nobody). Three new check-in questions in each module.
- **Narrated videos recorded without the VM (Play video replay, ICD §6.5).** `record-lab.mjs --capture` saves one
  real run's outputs (`run:`, `solve:`, `check:`, `test:`) in a quick pass in the VM; `--replay` then records on
  the Mac against the UI test server with no lab, several labs at once, and refuses a lab whose saved run is
  missing a step. `narrate.py` renders with Kokoro natively on the Mac by default (same pins and checked model
  files as the pyite/tts image; `--vm` keeps Docker in the VM). In replay, commands are typed at the router's
  prompt under the narration and the output scrolls in; pauses are capped and a convergence wait shows as an
  "N s after the fix" label. The capture pass also saves the real decoded OSPF packets of each link.
- **Narration and visuals line up in the videos (#1161).** Every field, row or line a sentence names is lit;
  marks also find text in terminals and code blocks; a new test fails narration that says "the highlighted
  fields" with fewer than two marked. Video steps can type each command at its sentence (`type_at:`), label a
  zoom (`label:`), hold a question with a countdown (`think:`) and hold a card at a step with no packets
  (`card: {still: N}`). A solution is typed per router, side by side, each with its own output. The
  "Applying…" status is a badge, not a subtitle, and a card's first caption no longer repeats its subtitle.
  A card can give a plain `video_text:` subtitle for the videos, a link state `none` draws a not-yet-formed
  adjacency faintly, and in the videos a changed port chip stays lit for its whole step.
- **Step cards keep their size and place in Play's video mode.** Tables hold every row they will show, the
  caption and packet area keep their largest step's height, the topology no longer re-zooms per step, and a
  step's packet fields open once the packet arrives; `card-stability.spec.mjs` fails on any move over 4 px.
  A frame's new `bad:` key draws the wrong fields of its PDU in red (the Dead interval, the MTU).
- **Narrated video walkthroughs (pilot) and recorded Play narration.** `scripts/dev/narrate.py` renders each
  ` ```play ` step's `say:` text with Kokoro-82M (Apache-2.0), offline, in a build-time `pyite/tts` image in
  the VM, after a pronunciation pass (addresses, router IDs, MACs, RFC numbers, glossary acronyms, commands);
  clips are keyed by a hash of voice and text, so only edited steps re-render. One voice (am_michael), so the
  animations can be timed to it. Play lab plays the clips when a lab has them and falls back to the browser
  voice. `scripts/dev/record-lab.mjs` records Play lab at 1920x1080 as the demo learner and writes an MP4
  and captions. The OSPF neighbors and adjacencies series has written Play scripts: each video
  is a lesson of its own, with every task solved live. Videos are not kept in the repository.
- **Play video mode (`?video=1`) and the `view`, `mark` and `zoom: prev` keys (ICD §6.5).** The narrated videos show one
  visual at a time full-frame (a diagram fitted whole, a terminal's output alone, the topology with its card), with
  captions under it; `mark:` outlines the state or field the narration is on. The OSPF neighbor and interface state
  diagrams read left to right with plain-English labels over the RFC names. A step's `card:` moves its show card to a given step on
  each spoken sentence, `show:` can name a card by its title so several steps share it, and `view: card` puts a
  table or stage card in the frame by itself.
- **Play actions `zoom`, `capture`, `highlight` and `until` (ICD §6.5).** A step can enlarge the figure,
  diagram, table or code block below it, open Capture on a link with a filter, mark texts in the output
  `run:` typed, and wait until a command's output matches (after a fix, until the routers converge);
  `labctl validate` checks each.
- **OpenTofu in depth (`auto-opentofu`).** A new Automation module after `auto-sot`, starting where the Networking
  course's `auto-iac-tofu` labs stopped: a primer (declarative against procedural, providers and the dependency
  lock file, state as one shared and locked record, modules with inputs and outputs and `moved` into them,
  staging and prod as workspaces or as separate root modules, `tofu test`, and when Ansible fits better), a
  reading on state (what a snapshot holds, the `pg` backend's table and PostgreSQL advisory locks, lock errors,
  moving local state into a backend, drift with a refresh-only plan, the state commands, secrets in state and
  state encryption), and a check-in. New glossary terms: state lock, advisory lock, root module.
- **Pipelines for network changes (`auto-cicd`).** A new Automation module after `auto-opentofu`: a primer
  (continuous integration and deployment and why a required status check binds where a hook can't, a workflow
  as jobs, steps and `needs:` gates, runners and their labels, why a runner in host mode has no isolation and
  the labs keep it in its own container, Actions secrets and what log masking protects, staging and a
  person's approval through a protected `prod` branch since Gitea Actions ignores `environment:`, and rollback
  by `git revert` through the pipeline), a reading on the workflow file line by line (`on:`, `runs-on`,
  `needs`, `if`, `run:` as `bash -e`, the job token and a checkout by `git clone`, status check names, why no
  `uses:` offline), and a check-in. New glossary terms: pipeline, workflow, Gitea Actions, runner, host mode,
  job token, status check; CD now also means Continuous Deployment in Automation.
- **Testing a change before it ships (`auto-network-testing`), readings.** The Automation subject's last
  module, after `auto-cicd`: a primer (a change the router accepts that still breaks the network; unit,
  integration, pre-check and post-check tests and where each runs in a pipeline; pytest's fixtures,
  `parametrize`, test ids and exit status; config tests against intent tests; Nornir snapshots compared with
  an expected list and a short ignore list; tests generated from the source of truth, the empty-list trap
  and an input test; a twin from the same design and what it can't prove; proving each test fails on its
  fault), a reading on configuration analysis with Batfish (parse, model, computed data plane; input
  questions first; undefined references, BGP session compatibility and status, exhaustive reachability,
  shadowed ACL lines, differential questions, pybatfish asserts in pytest; shown, not run in the labs), and a
  check-in. New glossary terms: pytest, intent test, Batfish.
- **NetBox as the source of truth (`auto-sot`).** A new Automation module after `auto-ansible`: a primer
  (intended against actual state and drift, why one agreed source of truth, what NetBox models from sites to
  IP addresses and in which order, its REST API with v2 tokens narrowed to read-only, expiry and allowed
  IPs, the change log, NetBox as Ansible's dynamic inventory, and which side to fix when NetBox and a router
  disagree), a reading on IPAM (the hierarchy NetBox builds itself, utilization, duplicates in the global
  table and in VRFs, /31 links, the next free prefix or address from the API, pynetbox, Ansible and OpenTofu,
  and the lock that keeps two clients from taking the same one), and a check-in. New glossary term: DCIM.
- **Simulated Wi-Fi radios for wireless labs** (ADR-0018). A host node's `radios:` (`pyite-radios: wlan0 mon0`
  in the .clab.yml) gets it `mac80211_hwsim` radios after the deploy, all of a lab's radios in one group, so two
  labs on one channel never hear each other; `radio_init:` starts hostapd or wpa_supplicant once they are in;
  `labctl capture`, the web UI's capture menu and live show cards work on a sensor's monitor radio, and nothing
  is left after stop. labctl loads the module with `radios=0`; `scripts/install.sh` sets that option too.
- **Wireless security (`cyber-wireless`).** A new Cybersecurity module after `security`, on the simulated
  radios: two readings (how 802.11 works and what the lab's radios are; WEP to WPA3), the `wifi-personal`
  series (a WPA2 handshake captured and cracked offline, WPA3-SAE with protected management frames against
  forged deauthentication, an isolated guest network), the `wifi-enterprise` series (PEAP with a VLAN per
  user, an evil twin stopped by the certificate check, EAP-TLS with a revoked laptop), a rogue access point
  sensor, a troubleshooting lab with three tickets, and a check-in. Its labs can be taken in any order.
  `pyite/host` gains `iw`, aircrack-ng and wireless-regdb.
- **Web applications and the WAF (`cyber-web`).** A new Cybersecurity module after `security`: a primer (how a
  request carries an attack, where input meets code, the same-origin policy, trust boundaries and the OWASP
  Top 10:2025, with Juice Shop, DVWA and WebGoat named for self-study), a reading on what a WAF can and can't
  do, the `websec-waf` series (nginx with ModSecurity 3.0.18 and the OWASP Core Rule Set 4.25.2 in front of a
  stand-in shop: detection only, blocking, tuning at paranoia level 2 with narrow exclusions and a virtual
  patch, and what passes the WAF), the `websec-tls` series (TLS at the reverse proxy in front of OWASP Juice
  Shop: a step-ca certificate, HSTS, a protocol and cipher policy, ACME with lego, client certificates), a
  troubleshooting lab with four tickets, and a check-in. Its labs can be taken in any order. A series of
  attacks against an application was left out by decision. New image `pyite/webapp` (OWASP Juice Shop
  20.5.0 on `pyite/linux`). Glossary: WAF, CRS, IDOR, HSTS, ACME, ASVS, DVWA and others, and PL now also
  means Paranoia Level.
- **Ansible in depth (`auto-ansible`).** A new Automation module after `auto-gitops`, starting where the
  Networking course's `auto-iac` labs stopped: a primer (push against pull, what runs where on a Linux server
  and on a router, collections, FQCNs and versions, Vault and `no_log`, testing with ansible-lint, check mode
  and `assert`), a reading on variable precedence and how to find which value a host got, and a check-in.
  New glossary terms: Ansible, FQCN, idempotent, check mode, Ansible Vault, no_log, ansible-lint, variable
  precedence.
- **A new subject: Automation, starting with Python for infrastructure** (`auto-python`). It starts from zero
  Python: two reading lessons (why automate and where Python, Ansible and OpenTofu fit; JSON, YAML and Jinja2,
  with the YAML values that load as something else), a series of five labs on FRR routers and an SR Linux node
  from a new Python controller image, `pyite/auto` (scripts and JSON, Netmiko over SSH, an HTTP API, Nornir on
  many devices, NETCONF with ncclient), a troubleshooting lab with three tickets, and a check-in. It also covers
  Linux+ objective 4.3, Python basics. New glossary terms: Python, interpreter, venv, pip, PyPI, PEP, Jinja2,
  REST, JSON-RPC, status code, Netmiko, Nornir, ncclient and datastore.
- **Automation: Git and review for infrastructure changes** (`auto-gitops`). Two reading lessons: a change
  as a reviewed diff (pull requests, reviews, Gitea's protected-branch rules, what the history proves and how
  a revert undoes a change, client-side hooks against server-side checks, and the response to a leaked
  secret in order), and reading a diff with the history each merge style leaves (merge commit, rebase,
  squash, fast-forward only, the revert-of-a-merge trap, conflicts); a check-in. The `gitops-repo` series
  on an in-lab, offline Gitea and its troubleshooting lab follow. New glossary terms: Git, GitOps, Gitea, PR,
  pull request, protected branch, pre-commit, yamllint, CI, fast-forward, merge commit, squash merge, rebase.
- **New lab: protecting the router itself** (`services-router-protection`, and `-frr`). A cheap SSH
  slot-holding attack locks the engineer out of a border router; the learner then builds an
  infrastructure ACL (SR Linux's CPM filter, or nftables' input hook) and polices ICMP with a token
  bucket and classes, each measured before and after, while transit traffic passes untouched.
- **Firewalls in depth (`cyber-firewalls`).** A new Cybersecurity module after `cyber-hardening`, all on
  Linux (nftables, conntrack, conntrackd, keepalived, Suricata): four readings (where firewalls sit, policy
  design, inspection, next-generation firewalls), the `firewall-policy` series (zones, objects, order,
  review, IPv6), the `firewall-inspection` series (state, asymmetry, SYN proxy, inline IPS, transparent
  firewall), the `firewall-site` series (edge, pair with state sync, internal zones, evidence), an
  assessment lab against SP 800-53 and the Firewall SRG, a troubleshooting lab with four tickets, and a
  check-in. `pyite/host` gains keepalived, vsftpd, lftp and tftp-hpa.
- **DNS and email security (`cyber-dns-email`).** A new Cybersecurity module after `security`, labs in any
  order: two readings and a primer (what DNS and SMTP trust; DNSSEC records, keys and rollovers; SPF, DKIM,
  DMARC to RFC 9989, MTA-STS and DANE), the `dnsmail-dnssec` series (sign with BIND's `dnssec-policy`, a chain
  up to a root signed with ldns on NSD, an on-path forger stopped by Unbound's validation, ZSK and CSK rolls
  with CDS, an expiry monitor), the `dnsmail-email` series (SPF, DKIM and DMARC on Postfix with rspamd, DANE
  against a STARTTLS stripper), a DNS tunneling lab (iodine and exfiltration, detected and stopped with an
  RPZ and an egress rule), a troubleshooting lab with three tickets, and a check-in. `pyite/host` gains
  ldns-tools, the BIND DNSSEC tools, Postfix, rspamd and iodine. New glossary terms: RRSIG, DNSKEY, NSEC,
  NSEC3, KSK, ZSK, CSK, CDS, CDNSKEY, DO, CD, EDNS, DKIM, DMARC, DANE, MTA-STS, ARC, SRS, RPZ and SPKI.
- **Lab uids, and course order from lists.** Every lab, series and module has a generated `uid:` (a ULID,
  written once), and learner progress, check-in results and imported packs are kept under it, so a lab can be
  renamed without losing anyone's progress (the old name stays in `aliases:`). The course order now comes from
  lists: `labs/areas.yaml` lists each area's modules, `module.yaml` its `labs:` and `series.yaml` its `steps:`.
  Folders lost their `NN-` numbers, so adding a lab is a folder and one list line (`labctl new` writes both),
  and `labctl validate` fails a folder that isn't listed or a list line with no folder. Progress saved by 0.1.0
  and 0.2.0 is mapped to the uids on load.
- **Strict or suggested order per module.** `lab_sequence: yes` (the default) in a module.yaml means its
  labs are done in order: the drawer and the VS Code tree number them and say "Do these in order".
  `lab_sequence: no` makes the list a suggested order ("Any order"); the big labs and your own labs use it.
- **A new Cybersecurity module, `cyber-detect-respond`: the security operations analyst's work.** Three
  readings, three series and a troubleshooting lab. `soc-triage` sends a firewall's drops (nftables through
  ulogd), Suricata's alerts and a server's SSH log to Loki, gives each line its own event time, follows one
  attacker through all three, writes alert rules (a threshold and a correlation) and works a queue of four
  alerts. `soc-incident` takes one intrusion through incident response as NIST SP 800-61 Rev. 3 describes it:
  scope, containment that keeps the evidence, collection in order of volatility with hashes and a custody
  log, eradication and recovery, and a lessons-learned report that becomes a new alert. `soc-vuln` scans two
  AlmaLinux servers with OpenSCAP and AlmaLinux's OVAL data, ranks the findings with CISA's Known Exploited
  Vulnerabilities list, exposure and CVSS, patches from a signed mirror and scans again. A check-in closes it.
  The images gain Loki, Promtail, lnav and ulogd (`pyite/host`), sshpass (`pyite/linux`), and the cvss
  library, a pinned KEV list and the OVAL file fetched at build (`pyite/linux-el`).

- **`auto-troubleshooting`, the `automation` module's troubleshooting lab.** Three tickets against the
  SR Linux pair and the team's gNMI scripts from `auto-config-as-code`: a drift report that never agrees
  with the intent, a retired loopback address that still answers after a deploy, and an r1–r2 link that is
  down while the nightly validation passes. A live card per Part; method-only hints. Validated, not yet run.
- **Scene cards in the `automation` readings.** Eight cards across `auto-reading-yang-datastores`,
  `auto-reading-gnmi-telemetry` and `auto-reading-config-as-code`, so every Part has one; values from
  the recorded runs in those readings.

- **Linux labs grade what the learner measured, not only the setting** (the Linux area review): in
  `hostnet-linux-stack` the Recv-Q and receive buffer read from `ss` and the segment length most common in the
  learner's own capture, with GSO and with GRO; in `hostnet-config-time` srv1's stratum, from a server whose
  stratum is picked when the lab starts; in `systemd-units-resources` the main process found in `systemd-cgls`; in
  `storage-health` the loop device behind the busy disk. `systemd-reading-boot` takes the `rd.break` steps from
  Red Hat's RHEL 9 guide and says that the RHEL 10 documentation has none; `shell-primer` lists the module's
  current labs and readings, and its claims about systemd and the distribution families are sourced.
  `pyite/linux` gains mdadm, cryptsetup, ufw with iptables, fail2ban and pam_pwquality, all off, for the
  hands-on RAID, LUKS, firewall and lockout labs that follow.
- **Three new hands-on Linux steps from the Linux area review.** `users-accounts-lockout`: a password policy
  with `pam_pwquality` and `pwscore`, lockout after failed logins with `pam_faillock` in Debian's `common-auth`,
  and a help-desk unlock with `faillock --reset`. `hostnet-firewall-ufw`: srv1 moves from a hand-written
  nftables ruleset to ufw, with SSH from the office LAN only and rate-limited, and the iptables-nft chains ufw
  writes underneath. `hardening-ssh-fail2ban`: fail2ban's sshd jail reads the journal and bans ws1 in nftables
  after repeated failed logins, compared with `pam_faillock` and sshd's own per-address penalties.
- **Storage labs that run RAID and encryption.** The new series `storage-protect` mirrors two of srv1's lab
  disks with `mdadm`, fails one, rebuilds onto a third, adds a hot spare and saves the array in `mdadm.conf`, then
  encrypts a disk with LUKS2: `luksDump`, a key file and a recovery passphrase, removing the setup passphrase and
  a header backup. Its Experiments tab shows the disks live, with a scrub run and an argon2id memory run.
- **auditd on a real server.** The new lab `logs-audit-guest` runs the Linux audit system in an AlmaLinux guest
  VM with its own kernel, since a container can't register an audit daemon: `auditctl -s`, a watch on
  `/etc/sudoers` and a rule for refused opens, made permanent with `augenrules`, then the learner's own events
  found with `ausearch` (who logged in against who ran it) and summed up with `aureport`.
- **Host state in three more Linux labs' Experiments tab.** `systemd-units-unit-files` measures restarts and
  the start limit by `Restart=` and how the process ends; `storage-lvm-extend` a volume's use before and after
  growing it, with the disks beneath it; `hostnet-monitoring` TIME-WAIT on each side by who closes first.
- **journalctl and test-operator checks grade what the learner read.** `logs-journal-journalctl` gets a
  `--since`/`--until` task on a window the lab picks at random, and `bash-scripts-conditions` asks for four
  measured exit statuses of `[ -n ]` and `[ = ]`, quoted and unquoted.

### Changed

- **Kubernetes Services module.** The troubleshooting lab is rewritten to teach the method only; `svc-primer`
  and `svc-reading-ipvs` gain cards, quizzes, a Service types table and a kube-proxy-replacement section;
  `svc-fabric-endpointslices` adds a headless Service Part.
- **Kubernetes operations module.** `k8sops-incident` no longer hints at its faults and gains constraint checks.
  `k8sops-packet-walk`'s checks compare against live values and can no longer pass when both sides are empty.
  The `k8s-operate` readings gain cards, quizzes, sourced facts and a section on MTU across stacked overlays.
- **Kubernetes Gateway API module.**
  - `gw-edge-lb-address`: a Part on Cilium L2 announcements: a LoadBalancer address on rack 1's LAN answered
    by ARP from the lease holder, failover by draining it, compared with BGP ECMP.
  - `gw-edge-tls`: certificate rotation in place, and re-encryption to an HTTPS backend with a
    BackendTLSPolicy.
  - `gw-edge-matching`: HTTPRoute request and backend timeouts against a slow backend, mirroring a percentage
    of requests, and a weight check that samples real traffic.
  - `gw-primer`: what Gateway API v1.4/v1.5 added and what Cilium 1.20 supports, certificate rotation, and
    rate limiting; corrected ReferenceGrant and TLSRoute versions.
  - `gw-troubleshooting`: no fault hints, constraint checks, and commands explained.
- **Kubernetes routing module.** `calico-fabric-bgp-tor` walks one packet hop by hop, advertises Service IPs to
  the fabric (externalTrafficPolicy Local /32s) and shows BGP graceful restart; `calico-fabric-encap` measures
  each encapsulation's wire cost in a Runs view; `calico-primer` gains quizzes and folds;
  `calico-troubleshooting` no longer hints at its faults.
- **Kubernetes CNI module.** `cni-troubleshooting` no longer hints at its faults, and ticket 3 must be fixed
  without routes on `lab`. `cni-primer` gains a failure-symptoms section, the host-network bootstrap, and
  quizzes. `cni-plugins` gains dual-stack host-local, portmap via CAP_ARGS, STATUS/GC, MTU in chaining,
  CNI 1.1.0 in write-a-plugin, and stronger checks. `cni-plugins-multus` gains Part 3 (sbr: replies leave by
  the interface the request came in on, with strict rp_filter on the router) and Part 4 (dhcp IPAM: the CNI
  dhcp daemon on the node keeps a pod's lease from the LAN's DHCP server).
- **Kubernetes eBPF module.** `ebpf-observe-xdp` gains a verifier-refusal Part, a native-XDP trace Part (veth
  copies the frame, then frees the copy) and a pinned-maps/links Part (30 → 45 min); `ebpf-primer` gains
  quizzes and covers BPF links; `ebpf-observe-read` shows what holds a program attached (`bpftool link`);
  `ebpf-troubleshooting` no longer hints at its faults and checks the constraints.

- **Every SIP and PSTN reading taken to TCP/OSPF depth.** The seventeen readings of `pstn` and `ip-telephony`
  (all but emergency calling) gain new Parts, each with its own card and quiz, and sources for every number:
  2600 Hz signaling and the blue box, the five switching classes, Erlang B trunk sizing and number portability;
  loop and ground start, glare and the G.168 echo canceller; MGCP and H.248; G.711 segments, G.811/G.812 clocks,
  the E1 CRC-4 and TS16 multiframes, I.411 reference points, LAPD, SS7 signal units and the ISUP timers; the SIP
  transaction state machines, loose routing, PRACK and UPDATE, forking, offer/answer, SSRC collisions and jitter
  worked by hand; RFC 4787 NAT behavior, TURN allocations and channels, SIP Outbound; the G.107 E-model with
  G.113's loss values; SRTP inside, DTLS-SRTP, Digest with SHA-256 and the Identity header; NAPTR/SRV lookups,
  Diversion and History-Info, call limits and failover; RTCP-XR and a worked 488, one-way audio and 32-second
  drop. Corrections on the way: line codes checked against ITU-T G.703 (AMI on T1 is allowed under its
  zeros rule, pulse voltages from Tables 7-1 and 11-1, the HDB3 B-pulse rule), static RTP payload types are only
  RFC 3551 Table 4's (96–127 are dynamic), CRLF keepalives are TCP/TLS only (RFC 5626), the 32-second drop is
  RFC 3261 §13.3.1.4 (not Timer H), STIR/SHAKEN attestation B per ATIS, ISDN's U is a port name and not an I.411
  reference point, and unsourced loop voltages, currents and coil spacings were removed.
- **Every SD-WAN and SASE reading taken to TCP/OSPF depth.** The fourteen readings of the five modules gain
  Parts, each with its own card and quiz, and sources for every number (RFC 8762 STAMP, RFC 9312 on QUIC,
  RFC 8305, MEF 70.2, Mplify 117.1, the nftables and dnsmasq manuals, among others).
- **SD-WAN labs, from the area review** (#1839, #1840, #1841–#1846, #1887, #1896, #1919, #1935, #1863, #1916): facts checked against
  captures, checks that test what each task builds, troubleshooting labs that describe symptoms and no longer
  name the fault, and fixes in the paths and dual-edge labs. The agent now applies a replaced private key, and the
  flows step says what its ToS field holds.
- **Cloud viewer tabs** (ADR-0020, provider tabs): four new tabs in the lab viewer, beside Topology and Capture, that a
  lab asks for with `views: - tabs: [...]`. **Cloud path** traces one probe from a source to a destination and port
  and lists each security group, network ACL, route table, transit gateway route table and appliance on the way,
  each with only the entry that matched and the one that decided. **Route table** shows a VPC or transit gateway
  route table in cloud terms (target, static or propagated, active or blackhole) beside the kernel table or VRF that
  carries it. **Flow logs** shows VPC flow log records in AWS's version 2 fields, filtered by network interface, with
  the rule that decided. **API to data plane** draws one `tofu apply` as a ladder, from the API call through
  cloudsync's decision to each node's commands and kernel routes, with the time of each step. In troubleshooting
  labs the tabs show evidence only, never a verdict. Behind them: one provider registry (`labctl/pyite/tabs/`), one
  endpoint, generic viewer renderers, and `cloudsync export` and `/events`, which say what each AWS object became
  in the lab and when. Declared in cloud-foundations' troubleshooting lab, cloud-design zones,
  cloud-transit hub, cloud-inspection path and cloud-hybrid dc.
- **CI runs on two machines, and content changes run only the UI tests they can break.** The portable `ci` jobs
  (lint, validate and the UI tests, now in 6 shards) run on any runner labelled `pyite-ci`: the Mac and the
  Windows laptop's Ubuntu VM, which reaches the Gitea on the Mac through an SSH reverse tunnel. A pull request that
  changes only course content runs the content specs, with the card overlap checks on its own labs only
  (`scripts/ci/ui-scope.py`); everything else and the nightly run run the whole suite. The Linux runner runs at
  low priority with a memory cap, so lab tests come first (#1579).

- **`pyite/kube` runs k3s v1.37.4** (was v1.31.6, out of upstream support), with the pause 3.10.2 and
  CoreDNS 1.15.0 images it asks for, and **MetalLB v0.16.2** (was v0.14.9, whose CRDs Kubernetes 1.37
  refuses, #1473). The moved `platform-kubernetes` labs pass again on it.

- **Automation readings: a card in every Part (batch 1).** `auto-observability-primer`, `auto-iac-primer`,
  `ntest-primer` and `ntest-reading-batfish` had 18 sections with no show card; each now has a scene card
  (lanes, tree, table, ladder or terminal) built from the series' own recorded runs and configuration files,
  and the two thinnest primers gain a quiz per section.

- **Automation is one course.** The Networking course's automation module moved to the Automation area, split in
  three, so the subject reads in one order: `auto-python`, `automation` (YANG, gNMI, streaming telemetry and
  configuration as code), `auto-gitops`, `auto-iac-intro` (new: the `auto-iac` series, first steps with Ansible
  and OpenTofu), `auto-ansible`, `auto-sot`, `auto-opentofu`, `auto-cicd`, `auto-network-testing` and
  `auto-monitoring` (new: the `auto-observability` series, Prometheus and Grafana). Every lab keeps its id and
  uid, so progress and links carry over. The check-in is split the same way, with eight new questions for each
  new module; a pass of the old automation check-in now counts for `automation` only. The workbooks that called
  these labs "the Networking course" now name their module, and four labs link across to Linux and
  Cybersecurity: `bash-scripts-automation`, `bash-git`, `baseline-scan-remediate` and `baseline-scan-drift`.

### Fixed

- **The Kubernetes troubleshooting labs' set-up job no longer gives the faults away (#1950, #1952).** The sealed
  set-up scripts wrote the fault manifests to /root and traced their apply with `set -x` into a log learners
  can read, and the background job's commands showed in `ps`. The job now runs from a file in /run/pyite that
  deletes itself, without `set -x`, writes one line to its log ("tickets: applied" or the step that failed)
  and deletes the manifests when it ends. Labs: `calico-troubleshooting`, `cilium-troubleshooting`,
  `gw-troubleshooting`, `k8sops-incident`, `platform-kubernetes-troubleshooting`, `cni-troubleshooting`.
- **`netpol-matrix` counts a silent `nc` timeout as a refused TCP flow (#1958).** BusyBox `nc -w 2` gives up on
  a dropped connection with no output, so a denied probe read as an error in `netpol-calico-zero-trust`.
- **`k8sops-incident`'s Task 1 fabric check reads the path MTU with tracepath (#1959).** The check before the
  fix left a cached path MTU of 1500 on the client, so a don't-fragment ping failed after the fix although
  the path carried 9500.
- **`calico-troubleshooting`'s Task 2 solution waits for the set-up to create the BGP peers (#1960).** On a
  slow machine it patched `rack1-leaf` before the peer existed; it now waits up to 9 minutes and fails with
  the set-up's log line if the peer never comes.
- **`cni-flannel-backends-vxlan`'s Task 2 solution matches the capture without a pipe (#1973),** and fails
  with a clear message after three tries.
- **A lab whose node setup failed says so (#1948).** containerlab reports a failed setup script (a node's
  exec lines, its `/pyite-init.sh`) but still deploys the lab, so a lab could come up half built with no error
  (#1937: automation's Gitea setup gave up under load). labctl now reads those failures from its deploys and
  keeps them in the lab's run folder: `labctl start` and `reset` name the node, show its last lines and exit
  with code 3 (the lab stays up, to look at), `labctl status` marks the lab, and a strict lab test fails such a
  lab as "setup failed" before it runs any check. A setup that succeeds runs and reports as before.
- **A storage lab that built a RAID array left it running in the VM** after `labctl stop`, holding its disks:
  the array is now stopped (md's `array_state`) before the disks are released (#1855).
- **A solution script now runs to its last line (#1890).** labctl fed solution and `labctl exec --file`
  scripts to the node's shell on stdin, so a command in them that reads stdin (`kubectl exec -i`,
  `crictl exec -i`, `ssh` without `-n`) swallowed the rest, and the solve passed with steps never run.
  labctl now stages the script in a private file in the node's /tmp, runs it with stdin from
  /dev/null and removes it; output and exit code are the script's own.
- **A troubleshooting lab's setup scripts no longer give its faults away (#1854).** Each node's
  `/pyite-init.sh` (and `/pyite-radios.sh`) plants that node's faults, and it stayed readable after the lab
  came up, so `cat /pyite-init.sh` solved the tickets. Once the scripts have run, labctl takes them off every
  node of a troubleshooting lab. This also covers a lab deployed from the VS Code extension, and a node that
  restarts. Other labs keep the script: the Linux basics labs read it. A strict lab test now fails a
  troubleshooting lab whose setup script can still be read on a node. The node settings that 37
  troubleshooting labs kept as `exec:` lines in their `.clab.yml` (MTUs, firewall rules, netem, which the
  VS Code extension shows) moved into those sealed scripts, and validate now refuses a troubleshooting lab
  with its own `exec:` lines. A lab can say `troubleshooting: true` in lab.yaml: the incident drills
  (k8sops-incident, inc-drill) say `troubleshooting: drill`: sealed and no play steps, but process quizzes allowed (ICD §6.7).

- **soc-incident-evidence's solution catches the implant every time (#1825).** The implant runs only while a
  poll is open, and the solution hashed it right after it first saw it running. On a slower machine the poll
  sometimes ended first, so `implant-exe.txt` had no hash and Tasks 1 and 2 failed. The solution now waits
  for a poll to start and collects the four volatile items again if the poll still ends mid-way. The
  workbook says how to spot that case and redo it by hand.
- **`pyite/auto` and `pyite/webapp` build again (#1631).** Their package locks hadn't picked up the packages
  `pyite/linux` gained for Observability (#1517): `rsyslog-gnutls`, and for `pyite/webapp` also Flatpak and its
  libraries. So a fresh build failed its lock check with "extra" packages. Both locks now list them at
  `pyite/linux`'s versions. A unit test that would catch a child lock drifting from its base is #1635.
- **Lab tests: a slow deploy or host-node solution step says why instead of stalling silently (test mode only).**
  Under scripts/test-labs.py (which sets `PYITE_TEST_LIMITS=1`), labctl prints
  `labctl: still deploying <lab> (120 s of 900 s)` or `labctl: still applying <file> on <node> (60 s of 600 s)`
  every 60 s. When the dispatcher passes its per-lab
  watchdog limit `PYITE_LAB_LIMIT_S` (L), the limits sit under it, deploy max(540, L - 60) and host solution steps
  max(420, L - 60), each failing with the lab or node and step named; without L they stay 900 s and 600 s. A
  learner's `labctl start` and the Start button are unchanged (#1633).

- **Automation readings: a card in every Part (batch 2).** The readings of `auto-python`, `auto-gitops`,
  `auto-ansible`, `auto-sot`, `auto-opentofu` and `auto-cicd` had 31 sections with no show card; each now
  has a scene card (lanes, tree, table, ladder or terminal), its values taken from the series' recorded runs,
  configuration files and the lessons' own throwaway runs.

- **Automation readings: the depth pass.** Ten readings (`auto-iac-primer`, `py-reading-data-formats`,
  `gitops-reading-review`, `cicd-reading-workflows`, `auto-primer`, `auto-reading-yang-datastores`,
  `auto-reading-gnmi-telemetry`, `auto-reading-config-as-code`, `ans-primer`, `sot-reading-ipam`) grew
  from 6–7k to 10.6–12.7k words, nearer the OSPF readings' depth: about 80 new Going deeper folds on the
  history, internals, trade-offs and production edge cases behind each topic, each tied back to the
  module's labs and sourced to RFCs, specifications, project docs and source, or the labs' recorded
  material, with about 20 new quizzes. Nine more quizzes fill the remaining sections without one in
  `sot-primer`, `ntest-primer`, `tofu-reading-state` and `ans-reading-precedence`. An unsourced claim
  about Gitea Runner's built-in checkout was removed from `cicd-reading-workflows`.

- **Automation readings: more quizzes, and a template-parser aside (batch 5).** Eleven quizzes in the
  sections of `py-reading-data-formats`, `gitops-reading-review`, `sot-reading-ipam` and
  `cicd-reading-workflows` that had none. `py-net-ssh`'s Going deeper on TextFSM now walks a template for
  the lesson's own `show bgp summary` text, shows where it still breaks, and compares TTP; TTP is in the
  glossary.
- **Batfish reading: a quiz in every content section.** Seven more quizzes in `ntest-reading-batfish`,
  on how it derives the data plane, snapshots, undefined references, session status, exhaustive
  reachability, forked failure snapshots and why the labs don't run it.
- **Lab sizes no longer count every host node at 7 GB (#1488).** Memory footprints are kept per image,
  not per kind (a `host` node runs anything from a 15 MB shell to a k3s server), and each lab's peak from
  a lab test run is recorded in `labs/_sizes/` and preferred. `labctl validate` warns when a lab needs
  more than size S.

- **The home page's Recent line names labs again (#1499).** It showed each lab's uid, with a link that
  opened nothing, since progress is kept by uid.
- **A node of any container kind now runs its `/pyite-init.sh` (#1563).** `labctl clab --write` added the line
  that runs a node's start script only for `host` nodes, so a node of another Linux kind from images.yaml
  (the new `keycloak` kind) got its script mounted but never ran it. `srl`, `frr` and `vm` keep their own start.
- **A lab web page's own form POST is no longer refused when it carries `Origin: null` (#1562).** Pages served
  with `Referrer-Policy: no-referrer` (Keycloak's sign-in page) post their forms with `Origin: null` (Fetch
  standard). This is a narrowed exception to the web proxy's CSRF guard, not a removal: a null origin is
  accepted only when the browser marks the request `Sec-Fetch-Site: same-origin`, which pages can't set. A
  null origin from another page, a sandboxed frame or a request with no Fetch metadata is still refused.
- **Narration says "dot", not "point", in dotted network names (#1241).** Interface names with a slot or
  subinterface (ethernet-1/1.0, eth1.10, system0.0, irb0.10), partial addresses and prefixes (10.0.12,
  10.1/16), dotted MACs, IS-IS LSP IDs and inet.0; real decimals and section numbers keep "point".
- **Video mode fixes from the first reading videos (#1255–#1259).** A Part opens with its own title, code in
  zoomed tables is readable, marks find stage nodes by label or id, a one-word sentence gets its caption, and
  card table cells wrap long words.
- **A reading's video shows its scene cards (#1333).** A `show:` step on a scene card (ladder, lanes, tree)
  now fills the frame like a stage card does; before, it looked for a topology the reading doesn't have and failed.
- **Scene cards fill a reading video's frame (#1335).** A tall scene (ladder, tree) sits beside its text, a
  wide one spans the frame, a pair (terminal and table) sits side by side, terminal text is readable, and a
  card taller than the frame shrinks to fit instead of running off the bottom.
- **Play marks light what the narration names in more places (#1217, #1220, #1221, #1227).** A `mark:` now finds a table cell
  with code or an abbreviation inside, lights a Mermaid subgraph's box when it names the subgraph's title, and
  is applied again when a show card redraws its packets, so a card's first sentence keeps its marks. New
  `zoom: same` lets several play steps mark one figure. The OSPF Hellos, point-to-point and MTU/ExStart videos
  now show, at every sentence, the card and marks that match the narration (DR/BDR is the reference). A stage
  card's drop label pushed above its link is no longer clipped, and Open large works again for show cards with
  video text.
- Zoomed diagrams in Play and in the videos keep their arrowheads: the copy now has its own ids (#1164).
- **Diagram labels that start like a list or quote show their text (#1418).** A label such as
  "1. Failure<br/>detection", "> max" or "+ create" showed "Unsupported markdown: list" (or
  "blockquote") in about 30 lessons, because Mermaid reads labels as Markdown. The workbook now
  escapes that first marker, so the label reads as written.
- **A Mermaid link written `---` no longer draws an arrowhead (#1231).** Mermaid 11.4.1 drew every open link
  as an arrow, so cables and other undirected links in workbook figures looked one-way. The vendored copy is
  patched (docs/THIRD_PARTY.md), and a UI test checks `---`, `-->` and `<-->`.

### Removed

- **Play no longer reads steps aloud with the browser's built-in voice.** A step with recorded
  narration still plays it; any other step shows its captions for a reading-length time. Reading
  lessons have narrated videos now (user decision, Dec 22).

## [0.2.0] - 2026-12-17 (public beta)

### Highlights since 0.1.0

- **Work in VS Code.** Every lab is now a plain containerlab file, and the new PYITE extension for VS Code
  (the installer builds and installs it; docs/VSCODE.md) shows a lab's topology, workbook, checks,
  live captures, tests and the server's CPU and memory, next to the lab's files.
- **Change a link and watch.** Right-click any link in the topology for **Impair this link** (delay, jitter,
  loss, rate, corruption, with Reset), or take it down. USER_GUIDE also shows the containerlab way.
- **See the routing decisions.** The viewer's new Routing tab draws a router's live SPF tree (OSPF, IS-IS)
  and walks the BGP best-path rules, with Explore Parts in the OSPF, IS-IS and BGP labs.
- **Captures for every protocol taught:** 66 one-click filters, each decoded in the browser. Export the
  packets you caught as a file, or watch a link live in Wireshark (one click from VS Code).
- **New and deeper content:** the MPLS module rebuilt as step-by-step series with three new labs (one a
  four-ticket troubleshooting lab), 17 telephony readings and four telephony labs, show cards in every
  lab Part, vendor command tabs (Cisco, Juniper, Nokia SR OS, Arista) in 11 more modules, and every acronym
  spelled out where it first appears.

### Added

- **The installer asks three questions.** `./vm/up.sh` (and `up.ps1` on Windows) asks for the machine
  size, the lab versions (*Mixed* with SR Linux, or *FRR only*) and whether to install the PYITE extension
  for VS Code, each with a default (on an existing VM, its current choices), then shows a summary to
  confirm. With VS Code found it builds the extension from `vscode/` and installs it (Node.js 20 or newer
  on macOS and Linux; in the VM on Windows). New options: `--vscode`/`--no-vscode`, `--yes` (every default)
  and `--dry-run`; `--size`, `--no-srlinux`/`--with-srlinux` and `PYITE_NO_SRLINUX` work as before, and
  nothing is asked outside a terminal. On an FRR-only install, Aa ▸ Lab versions, `labctl list` and the
  VS Code lab-mode command name the exact command that puts SR Linux back.
- **Glossary: security and Linux terms.** APT, AVC, CN, CSV, CVE, DAC, DLA, DSA, LSM, OWASP, PEM, RSA, SIGHUP
  and SSL now have hover cards. In the Linux labs MAC has two meanings, picked by module: Media Access Control in
  host networking, Mandatory Access Control in SSH and hardening.
- **A voice VLAN lab (`voip-voice-vlan`).** A desk phone and a PC share one switch port: data VLAN 10 untagged,
  voice VLAN 100 tagged. The switch's LLDP-MED network policy tells the phone its VLAN, priority and DSCP; the
  phone moves to the voice VLAN and marks its voice, and a PC that tags the voice VLAN itself is kept out by
  the phone's PC-port setting. `voip-pbx-features` also gains Cisco CME and Unity Express vendor tabs for
  voicemail and the call queue.
- **Secure telephony labs (`voip-secure`).** An attacker on the office LAN reads plain SIP, the digest answer and
  the voice; the series moves SIP to TLS on port 5061 with a lab CA the phones verify, then the voice to SRTP
  with SDES keys, and shows why SDES is only as private as the TLS that carries it.
- Workbooks link to other labs and modules: a lab id, an old alias or a module folder written as code (`platform-linux-stack`, `05-tcp`) becomes a link, with the title and your progress in its tooltip. Prerequisites in Before you start are now one click away.
- **Linux module 32-linux-security (SSH and hardening).** A primer on securing a host; the series `hardening-ssh`
  (keys and host key checks, a keys-only `sshd` with drop-ins and `AllowGroups`, `scp`, `sftp`, `rsync`, a jump host
  and port forwarding) and `hardening-crypto` (a private certificate authority and a server's chain checked with
  `openssl s_client`, GnuPG keys, signatures and encryption); `hardening-mac`, writing an AppArmor profile from
  complain mode to enforce mode and starting a systemd unit in it; a reading on SELinux; and a troubleshooting lab
  with four tickets read from both ends of an SSH login and the kernel's AppArmor log; plus its check-in. The
  `pyite/linux` image adds rsync, GnuPG and the AppArmor tools, and gives a node that teaches AppArmor a policy
  namespace of its own in the VM's kernel, so a lab's profiles never touch the VM's; it is removed when the lab stops.
- **Linux module 33-linux-scripting (Bash scripting).** A reading on how bash runs a script; the series
  `bash-scripts` (conditions, input and loops, functions and errors, expansions and arrays, and a check script run
  by a systemd timer, ShellCheck-clean); `bash-git`, keeping the scripts in Git and cloning them over SSH; and a
  troubleshooting lab with four broken scripts, worked with `bash -x`, ShellCheck and the journal; plus its
  check-in. The `pyite/linux` image adds Git, ShellCheck and the OpenSSH server.
- **A cybersecurity subject: the plan and its first module.** The curriculum now plans eight cybersecurity
  modules (35 to 42: frameworks and compliance, hardening to a baseline, risk, data protection, logging and
  evidence, identity, vulnerabilities, incident response), mapped to the Security+ (SY0-801), CySA+ (CS0-004) and
  CISSP domains. The first, **35-cyber-compliance (Security frameworks and compliance)**, is built: five readings
  (why frameworks exist, NIST SP 800-53 controls, STIGs, PCI DSS, personal data), a three-lab series that takes
  three controls (AC-7, AU-2, SC-7) from the plan to a setting to the evidence an assessor collects, a PCI DSS
  scoping and segmentation lab, a lab that finds and masks fake personal data, and a four-finding
  troubleshooting lab, plus its check-in and 70 new glossary entries.
- **Sixteen more telephony labs (24-ip-telephony).** Six step-by-step series turn the readings into practice:
  `voip-call-flow` (ringing and CANCEL, hold and music on hold, transfer with REFER), `voip-media` (codec
  negotiation and transcoding, DTMF as RFC 4733 events, SIP INFO and in-band tones), `voip-nat` (a phone
  behind a home router: signaling, one-way audio, keep-alives), `voip-qos` (DSCP marking and a trust
  boundary, a strict-priority queue on a slow WAN), `voip-pbx-features` (voicemail, ring groups, a call
  queue) and `voip-dial-plans` (E.164 numbers, trunk failover). A second troubleshooting lab,
  `voip-troubleshooting-2`, has three tickets on a branch phone behind NAT. The first troubleshooting lab
  moved to `30-troubleshooting` so troubleshooting stays last; its id is unchanged.
- **A Linux subject: the plan and its first module.** The home page's Infrastructure area is now **Linux**, with
  ten modules planned (shell, users, systemd, packages, storage, host networking, logs,
  SSH and hardening, scripting, containers), mapped to the LPIC-1, RHCSA and LFCS objectives. The first,
  **25-linux-shell (Shell, files and text)**, is built: a reading, three series of four labs (`shell-files`,
  `shell-text`, `shell-environment`) and a troubleshooting lab with four tickets, plus its check-in. The labs
  run on a new image, `pyite/linux` (Debian 13 with systemd as process 1, so services, the journal and timers
  behave as on a server); `scripts/install.sh` builds it.
- **Linux module: users, groups and permissions** (`26-linux-users`). A primer reading on who may do
  what; an accounts series (passwd and shadow, password aging, groups, sudo); a permissions series
  (modes, umask and the special bits, ACLs, resource limits); a reading on directory logins (LDAP,
  SSSD, NSS and PAM); and a three-ticket troubleshooting lab (a login that fails, a shared folder nobody
  can write to, a sudo rule that refuses). Each lab runs one Debian server and has a module check-in.
- **Linux module 28-linux-packages: installing software.** Two readings (`pkg-primer`: what a package
  holds, dependencies and solvers, repositories and signatures; `pkg-reading-flatpak`: Flatpak, Snap and
  AppImage) and four parts: `pkg-debian` (apt, dpkg, deb822 sources with Signed-By keys and a local
  repository), `pkg-rpm` (dnf and its history, rpm queries and verify, .repo files with gpgcheck and a
  repository made with createrepo_c, on AlmaLinux), `pkg-libraries` (ldd, ldconfig and its cache,
  LD_LIBRARY_PATH) and `pkg-troubleshooting` (three tickets), with a module check-in. The labs run offline:
  a lab node serves signed repositories built from package files kept in the `pyite/linux` and
  `pyite/linux-el` images.
- **Linux module 30-linux-networking: a host's network.** A reading (`hostnet-primer`: who configures the
  network, the name-lookup path, time, host firewalls) and four parts: `hostnet-config` (NetworkManager,
  netplan with systemd-networkd, host names and systemd-resolved, an active-backup bond with a bridge,
  chrony and time zones), `hostnet-firewall` (nftables, firewalld on AlmaLinux, forwarding and NAT, an nginx
  reverse proxy), `hostnet-monitoring` (ss, interface counters, nstat, tcpdump and the three ways a packet is
  lost) and `hostnet-troubleshooting` (three tickets), with a module check-in. A new image, `pyite/linux-el`
  (AlmaLinux 10 with systemd and firewalld), is built by the installer.
- **Linux module 27, processes, services and systemd** (`labs/27-linux-systemd`). Two readings: a primer on
  processes, process 1, units and targets against runlevels, and the boot from firmware through GRUB 2, the
  kernel and initramfs to the default target, with rescue mode and resetting a lost root password. Two lab
  series on Debian 13 nodes with systemd as process 1: processes (signals, nice values, shell jobs, `/proc`
  and sysctl) and units (services, unit files and drop-ins, targets, timers next to cron and at, resource
  limits through control groups). A troubleshooting lab with three tickets, and a module check-in. The
  `pyite/linux` image adds cron, at and nginx (left disabled).
- **Linux module 31, logs, performance and troubleshooting** (`labs/31-linux-logs`). A reading on where Linux
  writes down what happened (the journal and syslog, priorities and facilities, the kernel ring buffer,
  rotation, a method for troubleshooting a host). Two lab series: the journal and syslog (journalctl, a
  persistent journal and its limits, rsyslog with forwarding to a log server, logrotate) and performance
  (processor and memory, disk space and the deleted file still held open, disk input and output). A
  three-ticket host troubleshooting lab and a module check-in. The `pyite/linux` image adds rsyslog (left
  disabled), logrotate, sysstat, lsof and python3-minimal.
- **Linux module 34, containers and virtual machines** (`labs/34-linux-containers`). A reading on what a
  container is (processes in namespaces and a control group, images and layers, registries, rootless
  containers) and one on virtual machines with KVM, QEMU and libvirt (`virsh`, `virt-install`), and why the
  labs can't start one. A lab series with Podman: running containers, building images from a Containerfile
  and pushing them to a lab registry, volumes and bind mounts (also rootless), and containers as systemd
  services with Quadlet files. A three-ticket container troubleshooting lab and a module check-in. The
  labs need no internet: the `pyite/linux` image adds Podman with crun, netavark, aardvark-dns, passt,
  fuse-overlayfs and the Distribution registry (left disabled), and one container image, Alpine 3.20,
  fetched by digest when the image is built.
- **Cybersecurity module 36-cyber-hardening: hardening to a baseline in practice.** The hands-on side of
  STIGs, NIST SP 800-53 and PCI DSS. A primer on SCAP (`baseline-primer`: XCCDF rules, profiles and values,
  OVAL checks, CPE platforms, the result types and one finding's many names), a reading on the kernel, boot
  and disk rules a lab container can't show, and a six-step series on AlmaLinux 10 (`baseline-scan`): a
  first OpenSCAP scan against the DISA STIG profile of the SCAP Security Guide, reading a finding's STIG ID,
  NIST controls and PCI DSS requirements (with a PCI DSS scan), fixing by hand, remediation the scanner
  writes (Ansible, bash and `--remediate`), deviations recorded as a register and a tailoring file, and
  drift caught by a scheduled rescan. Then a network device baseline (`baseline-network-devices`: write the
  checklist from the controls, hold an SR Linux router and an FRR router to it, and script it), a
  troubleshooting lab with three tickets, and a module check-in. `pyite/linux-el` adds OpenSCAP, the SCAP
  Security Guide, ansible-core and kernel-core for it.
- **Linux module 29-linux-storage (Disks, file systems and mounts)** is built: a reading, three series
  (`storage-disks`: partition tables with fdisk, sgdisk and sfdisk, ext4, XFS and FAT, mounts from fstab by UUID
  and label, swap; `storage-lvm`: volume groups, growing volumes while mounted, snapshots; `storage-network`: an
  NFS server and its clients, systemd mount units, autofs), a lab on space, inodes, checks and load, and a
  troubleshooting lab with three tickets, plus its check-in. The disks are image files on loop devices with
  partitions, named `/dev/sdb`, `/dev/sdc` ... in the lab, and the VM's own disks are taken out of the lab's
  view; labctl releases them when the lab stops.
- **VS Code extension: ▶ Wireshark starts a live capture** (Gitea #821). In VS Code, the capture panel's Wireshark
  button runs containerlab's capture of the chosen interface on the server, over its SSH (Lima's included),
  and pipes it into Wireshark on your computer (`wireshark -k -i -`); closing Wireshark ends it. Without
  Wireshark it says so and offers the download; for a server reached by URL only, the command to copy.
- **Viewer: a Routing tab with the live SPF tree and a BGP best path.** In an OSPF or IS-IS lab, pick
  a root router: the map draws its shortest-path tree, computed from that router's own database
  (transit networks and IS-IS pseudonodes included, costs on each end, ECMP branches), and each
  destination is checked against the router's routing table (✓, or "differs" with both answers).
  Step through Dijkstra on the real database; pull a cable and the tree is computed again. In a BGP
  lab, pick a router and a prefix: the best-path waterfall for its paths in FRR's order, FRR's own
  reason beside it, arrows to each path's neighbor, and "Everyone's choice", which draws each BGP
  router's best next hop for that prefix. Not shown in troubleshooting labs. Served by
  `GET /api/labs/<id>/routing`, `/spf` and `/bgp` (`labctl/pyite/routing.py`).
- **Best-path waterfall:** the "older eBGP path" rule now says it is skipped when no path was selected
  before (paths that arrived together), as FRR's `bgp_path_info_cmp` does, so the router goes on to
  Router ID.
- **`scripts/dev/precheck.sh`:** runs CI's required checks (unit on 3.12, lint, validate, DCO) locally with CI's
  own venvs before a push; `--full` adds unit on 3.15 and the browser UI tests.
- **Vendor syntax tabs, configuration too:** the ```vendors tabs on workbook command blocks (ICD §5.4)
  now cover configuration as well as show commands in 01-basics, 05-tcp, 08-bgp, 08-bgp-frr,
  10-multicast, 17-automation, 20-platform, 21-wan-vpn, 22-security and 24-ip-telephony (Cisco IOS XE,
  Junos and SR OS where each documents the same step). Every command was checked on the vendor page its
  tab links to; the new Cisco ones were checked again in a browser against the full page. Tabs with no
  vendor source were left out.
- **Capture panel: Export these packets, and Wireshark ▾** (#817). **⇩ Export these packets** saves exactly the
  packets a capture showed as a `.pcapng` (tshark writes them as it prints them; in VS Code through its Save
  dialog). **Wireshark ▾** says what Edgeshark's **Open in Wireshark ↗** needs on your computer, since a
  browser can't tell, and offers a command to copy that streams containerlab's capture of the link into
  Wireshark (through Lima on a Mac, or SSH), plus where to get Wireshark. The old **⇩ .pcap** is now
  **⇩ Capture to .pcap**, a new timed capture into a file.
- **Impair this link,** in every lab but the troubleshooting ones: right-click a link for delay, jitter,
  loss, rate and corruption on both ends or one (netem shapes what an interface sends, so each end is
  one direction). **Reset** puts back the lab's own netem line, or none; the panel shows the exact `tc`
  commands it ran, and leaves a lab's own shaper or QoS queue alone (#810).
- **USER_GUIDE: the containerlab way.** containerlab's `tools netem` and `capture` on a PYITE lab, checked
  on a running lab with containerlab 0.83 (where the topology file is, units, setting one value resets
  the others, it overwrites a lab's own netem line), Edgeshark and the containerlab VS Code extension's
  Wireshark, next to PYITE's capture presets, decoding and Live cards (#811).
- **VS Code extension: the learner in the status bar** (Gitea #740). It shows whose progress and lab time count
  (amber "Who's learning?" when no one is chosen); click to switch or add a learner, and open pages switch
  at once. The Checks and reading footers name the learner, and their "Choose who's learning" opens the
  picker instead of pointing to the hidden 👤 chip.
- **VS Code extension: Tests, Flows, IPAM, node windows and Help** (Gitea #739). A Tests button over the workbook
  opens the PYITE UI's Tests panel below the lesson, so the workbook steps that say "run … in Tests" work in
  VS Code; the "…" menu has the rest of the UI's Panels menu: Flows, IPAM, a node window (its CLI and Shell
  tabs open VS Code terminals) and Help.
- **VS Code extension: live captures** (Gitea #738). Click a link on the topology and the PYITE UI's own capture
  panel opens below the map, packets arriving as in the browser, one tab per link; Stop, a filter change or
  closing the topology ends the capture on the server. The page's requests now stream through the
  extension. **.pcap** (and the Flows panel's history pcap) goes through a Save dialog, then opens in
  Wireshark if it is installed.
- **A capture preset for every protocol the course teaches.** The Capture panel's 14 presets grew to 66, now
  in `labctl/ui/protocols.yaml`: each has its BPF filter, a one-line explanation (on hover), its glossary
  term and the IANA registry or RFC its numbers come from (L2, IP, routing, multicast, IP services, labels
  and overlays, internet edge, QoS by DSCP and ECN, RoCEv2 and PFC, gNMI and NETCONF, SIP, RTP and voice,
  IPsec and WireGuard). The lab's own protocols come first; the rest are under **More ▾**, grouped by area
  and searchable. A Live card can name a preset (`filter: VRRP`, ICD §6.2). CI compiles every filter with
  `tcpdump -d`; `labctl validate` warns when a glossary protocol has no preset or a workbook names one that
  doesn't exist, and fails a Live card whose `filter:` names a preset that doesn't exist.
- **MPLS module, deepened and expanded** (12-mpls): the long labs are now
  series of short labs (`mpls-ldp` 8 steps, `mpls-l3vpn` 9, `mpls-l3vpn-topologies` 4) with a teaching-depth
  pass, plus new series `mpls-inter-as` (options A, B, C over BGP labeled unicast) and `mpls-isis-rlfa`
  (remote LFA, session protection), the standalone `mpls-l3vpn-ldp-igp-sync`, a second troubleshooting lab,
  and readings for Carrier supporting Carrier, 6PE/6VPE, L2VPN, RSVP-TE, MPLS OAM and BGP PIC. Each topic
  was tried on FRR 10.4.1 first; what FRR or the Linux kernel can't do became a reading.
- **New troubleshooting lab, `mpls-services-troubleshooting`:** four tickets across two providers joined by
  inter-AS option B, drawn from the labs added this month: LDP label filtering, option B forwarding, PE–CE
  OSPF in a VRF and local VRF leaking.
- **New MPLS lab, `mpls-l3vpn-pe-ce-isis-static`** (step 9 of `mpls-l3vpn`): IS-IS in a VRF and static
  routes as PE–CE routing, side by side with the series' eBGP and OSPF; a stub LAN that dies behind a static
  route shows the loop static routing can't see.
- **New MPLS lab, `mpls-isis-rlfa-session-protection`** (step 4 of `mpls-isis-rlfa`): cut a ring link and
  watch the LDP session drop and its labels re-learn, then keep the session up with targeted Hellos
  round the ring, the way session protection does (FRR has no single command for it).
- **MPLS check-in:** the 12-mpls module check-in now asks about every hands-on lab (24 questions, up from
  15): inter-AS options A, B and C, remote LFA, LDP–IGP sync in an L3VPN, PE–CE OSPF, VRF leaking and
  the MPLS Traffic Class.
- **Load-balancer lab:** HAProxy's statistics page, opened from the workbook with **Open HAProxy stats**
  (`platform-cloud-vpc-load-balancers`): watch a backend go `DOWN` when its server stops, and come back.
  The page listens on the load balancer's loopback only. This finishes the roadmap item "Open a lab's web
  pages from the browser" (the `web:` pages, the proxy on :8081 and the workbook buttons were built Dec 6).
  The cloud and Kubernetes labs have no task that needs a page, so they get no buttons: the VPC labs test
  reachability *from* a node, and a page through the proxy comes from the node's own loopback; the
  NodePort answers one line `curl` shows as well; the Ingress lab routes by `Host:` name, which the proxy
  can't set (it forwards the page's own `*.localhost` name).
- **A show card in every troubleshooting Part:** routing, IP services, OSPF, IS-IS, BGP, internet edge
  (both labs), QoS, SR-MPLS, SRv6 and data center, in both versions where there are two. They teach
  the method and a healthy baseline to compare against, never a ticket's cause; each was checked
  against the lab's solution for spoilers.
- **Kubernetes BGP fabric:** the cp–leaf1 BGP card gets ▶ Simulate steps beside ▶ Live: leaf1's
  connection refused (the MetalLB speaker doesn't listen), the speaker's own connection, OPEN with
  MetalLB's 90-second hold time, KEEPALIVE.
- **A check-in for every module:** "Know this already? Check-in" now appears on 00 Start here, IP services,
  TCP, Multicast, QoS, AI networking, Automation, Troubleshooting, Platforms, WAN and VPN, Security, the
  telephone network and IP telephony too, 12-20 questions each from the module's own workbooks. The FRR
  folders belong to their base module and share its check-in.
- **MST in the spanning-tree reading:** a step-through stage card: two MST instances share out sw3's
  uplinks by VLAN, then one switch's different VLAN map splits the region and an uplink blocks for every
  VLAN. This was the last L2 animation on the list (RSTP, port security, DHCP snooping and ARP
  inspection have theirs). Glossary: MST, MSTI, IST.
- **scripts/review-labs.py:** warns about a Part that describes message exchanges (a sequence diagram,
  or words such as sends, floods, Hello, UPDATE, LSA, BPDU) but has no ▶ Simulate card; a live-only card
  doesn't count, and a one-Part lab may simulate it in its Concepts.
- **UI tests:** `STAGE_IDS=<lab>,…` runs the stage-overlap check on a lab's stage cards, and
  `LABEL_CARDS="<lab>|<card title>;…"` runs the label check on more step cards, to check new cards
  before they land.
- **The PYITE VS Code extension as a download:** the Nightly build now carries a ready-built
  `pyite.vsix`; install it with `code --install-extension pyite.vsix`, no Node needed.
- **VS Code extension:** the server's resource meter in the status bar (CPU, memory; amber at 75 %, red at 90 %),
  with each running lab's memory and CPU on hover and Stop on click.
- **PYITE extension for VS Code (first version, `vscode/`).** Find a PYITE server (the Lima VM, an SSH
  host whose UI answers on port 8080, or one you add), connect, and work through any lab in VS Code: a Labs
  tree with Start, Check, Apply solution, Reset, Stop and Next lab; the workbook with PYITE's own figures,
  show cards and quizzes in a window of its own; the viewer; node terminals for the workbook's paste
  buttons. It uses the UI server's API as the web UI does and changes nothing on the server.
  docs/VSCODE.md.
- **labctl validate:** warns on a lab Part with no ```show card (ICD §4.2, §6), so a lab without
  simulations no longer passes silently. Readings are skipped.
- **Workbook math:** LaTeX in workbooks is drawn with KaTeX: `$…$` inline and `$$…$$` for a display formula
  (ICD §4.3). About 20 readings and labs already used it and showed the raw TeX until now.
- **Every lab runs in VS Code too.** Each lab's topology is now a plain containerlab file,
  `<lab>.clab.yml`, in the lab's folder (one per series), instead of a `topology:` in lab.yaml
  (ADR-0016). PYITE reads it, and the containerlab VS Code extension (or `containerlab deploy -t`)
  deploys it as it is, so you can run a lab from the PYITE web UI or from VS Code, and both see the
  same running lab. In VS Code, with the extension:
  - deploy, draw and destroy any lab, and `labctl agent` keeps PYITE's history, traffic and series step
    in step;
  - follow the workbook in the extension's **Guide** tab, one step per Part. Router commands are shown
    as you type them (`vtysh`, then plain CLI lines), not wrapped in `vtysh -c '…'`, and **Send** types
    them into the router's terminal. A series' guide has all its labs;
  - **Check**, **Start solved** and **Reset** buttons on the canvas, and **Next lab** in a series;
  - capture a link or add delay or loss with the extension's own tools.

  Set-up (Remote-SSH into the VM, rebuild the images once): docs/VSCODE.md. New commands: `labctl clab`
  (print, `--write`, `--check` or `--migrate` a lab's file), `labctl agent`, `labctl guide`. Figures,
  animations and quizzes stay in the PYITE web UI for now; a PYITE VS Code extension for them is being
  built.

- **Telephony:** 17 reading lessons on the phone network (23-pstn) and IP telephony (24-ip-telephony),
  and the first telephony hands-on lab, "SIP registration and a first call": two phones register with an
  Asterisk PBX, then a call is followed from INVITE to BYE, its SDP and RTP, with direct media on and off.
  A new lab image, `pyite/voip` (Asterisk, Kamailio, SIPp, sngrep, pjsua), and SIP and Voice capture
  presets.
- **Telephony labs:** "Voice quality: RTCP, loss, jitter and packet size" (netem on the path, RTCP
  reports, fraction lost, interarrival jitter, ptime 20 vs 40) and "A SIP proxy: Kamailio between the
  phones" (registrar, Via and Max-Forwards, Record-Route on and off, handing numbers to the PBX), and
  "A SIP trunk between two PBXs" (dial-plan routes per office, three dialogs for one call, digest
  authentication on the trunk), and "Telephony troubleshooting": three tickets on the two-office system
  (a phone that won't register, calls refused on the trunk, one-way audio), worked leg by leg.
- **Telephony labs, visuals:** the four telephony labs get step-by-step show cards (with header tables), live
  capture cards, RTP and RTCP header figures and a quiz closing each Part, as WORKBOOK_ICD §4.2 and §6 require.
- **Labs menu:** subjects (Networking, Cybersecurity, Telephony) fold; only the open lab's subject starts
  expanded.
- **Labs menu:** unfolding a subject, module or series scrolls the menu so what it opened shows, keeping
  its heading in view.
- **Nightly builds:** a rolling GitHub pre-release, "Nightly build", refreshed each night from the newest
  version whose tests passed. Tagged releases stay the tested ones.
- **Lab start-up:** starting a series at a later step waits for LDP before applying the earlier steps'
  solutions, so MPLS label numbers come out the same every run. After a start, the CLI and the web UI
  say "BGP still converging" until every BGP session is up.
- **Checks** can wait (`wait:`), for protocols that settle slowly, such as FRR's IS-IS routes (~35 s).
- **labctl:** `exec --shell/--file/--stdin/--timeout`, `start --json`, container names on start and
  status, and `capture --after <task>` to save a packet capture after a task's solution.
- **Figures:** empty fields (`bytes: 0`), label stacks, addresses with prefix brackets, and hex dumps.
- **Glossary:** one term can have several meanings in the same subject (CE, DF, RS, NS and others).
- **Authoring checks:** `labctl validate --strict`, a warning when an SR Linux lab and its FRR version
  drift apart, list items now count toward a step's word budget, a weekly link checker, and a UI test
  that no labels overlap on any reading-lesson card.
- iptables in the FRR lab image, for fault drills.

### Changed
- **The lab images are pinned to what this release was tested with.** Every base image is fetched by its
  digest, Debian's packages come from snapshot.debian.org at one fixed time, AlmaLinux's from the 10.3
  repositories with every package held to its tested version, and Alpine's from the 3.20 branch, which gets
  no more updates. Downloads (pam_radius, pjproject, frr_exporter, the MetalLB and Gateway API manifests,
  containerlab's setup script, scapy) are checked by their sha256, and SR Linux is pulled by its digest.
  Each image's build ends by comparing its packages with `images/<name>/lock.txt` and stops if they
  differ, so nothing upgrades between releases; `scripts/dev/image-locks.sh` writes new locks after a
  release's full test run. linuxptp is now built from its 4.4 release source instead of Alpine's testing
  repository, which changes every day. containerlab is installed at 0.83.0.
- Answer lines with a placeholder (`echo NAME > /root/answers/…`) moved out of the paste blocks in 12 Linux and security labs: the reader types them with the answer, so the paste button no longer writes the placeholder word. The `toor` fact now cites FreeBSD's own account file; a hardening-troubleshooting card no longer names its faults' settings. Glossary: OpenPGP.
- Linux networking labs (module 30) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (containers on the VM's shared kernel, veth links, a local time and name server), every command option and output read field by field, Predicts before the cards that answer them, every show card ending with its outcome. Statements that contradicted the labs' own output corrected, some re-measured (#981). Glossary: CET, mDNS, MII, NXDOMAIN, PSH, and RMS as chrony's offset.
- Logs and performance labs (module 31) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (which numbers are the whole VM's and which the lab's own), every command option and output read field by field, Predicts before the cards that answer them, every show card ending with its outcome and invented sizes replaced. Outputs that didn't match their commands corrected (#982). Glossary: PSI.
- Scripting labs (module 33) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (backups dated from the lab's start day, a local Git remote on the lab LAN), every command option and output read line by line, Predicts before the cards that answer them, every show card ending with its outcome. The git clone block split before its host-key prompt, and statements that didn't match the scripts corrected against bash 5.2 (#983).
- Container labs (module 34) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (containers inside a lab container, images from the lab's own registry, no internet), every command option and output read field by field, Predicts before the cards that answer them, every show card ending with its outcome. Blocks that open a shell as another user are split, the unit-not-found output re-measured (#985).
- Linux security hands-on labs (module 32) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab, every command option and output explained, Predicts before the cards that answer them, every show card ending with its outcome (four redrawn).
- IP telephony hands-on labs (module 24) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (software phones, test tones, stand-in carriers and networks), every command option and output explained, Predicts before the cards that answer them, every show card ending with its outcome. Fixed on the way: the ptime edit no longer changes bob too (#967), the ring-groups commands show what the task asks (#970), counters reset with `nft reset rules` (#971).
- systemd hands-on labs (module 27) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab, every command option and output explained, Predicts before the cards that answer them, every show card ending with its outcome (three redrawn). Five statements corrected against a running lab (#973).
- Users and permissions hands-on labs (module 26) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab, every command option and output explained, Predicts before the cards that answer them, every show card ending with its outcome. Blocks that run a password prompt are split so pasted lines don't become the password, and four statements are corrected against a running lab (#975).
- Shell hands-on labs (module 25) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab, every command option and output read line by line, Predicts before the cards that answer them, every show card ending with its outcome. Blocks that open man, info or a new shell are split so pasted lines don't become keystrokes, and sizes changed by the new /etc/hosts are re-measured (#977). Glossary: ASCII, BRE, ELF, ERE, FRR, IANA, JFIF, LZ77, LZMA2.
- Package labs (module 28) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (local mirrors baked into the images, no downloads), every command option and output read line by line, Predicts before the cards that answer them, every show card ending with its outcome. Statements about apt's CLI warning, key trust and history.log corrected (#979).
- Storage labs (module 29) rewritten for newcomers: "Before you start" first, a "What's real here" note per lab (image files on loop devices, the VM's shared kernel, tmpfs shares), every command option and output read line by line, Predicts before the cards that answer them, every show card ending with its outcome. Outputs and the inode ratio corrected against a running lab, and a check name that named a fault reworded (#980). Glossary: SMART, iSCSI, PE as LVM's physical extent.

- Compliance hands-on labs (module 35) rewritten for newcomers: "Before you start" first, a "What's real here" note on what is simulated, every command option and output explained, Predicts placed before the cards that answer them, and each show card ending with its outcome.
- Hardening hands-on labs (module 36) rewritten for newcomers: "Before you start" first, a "What's real here" note on what the container and the stand-in routers can and cannot show, every command option and output explained, sums added up, Predicts before the cards that answer them, every show card ending with its outcome, and two more real STIG rules from stigviewer.com in the network-devices lab.
- **Reading lessons for telephony, Linux and security, rewritten for newcomers.** The primers and
  concept readings of modules 24 to 36 had a fresh-eyes readability pass (Gemini for ten modules,
  Claude for 31, 34 and 35): terms spelled out where they first appear, long sentences split, the plain
  path first and detail in "Going deeper" folds. Commands and real output are kept: each comes after
  the idea it shows, with every option, argument and output field explained, and a pointer to the lab
  that runs it. Questions test the method rather than recall of specific rule ids, CVEs or flags. The
  SCAP primer now starts from one worked scan (root SSH login on `srv1`) and explains where the rules
  come from (ComplianceAsCode, built into `scap-security-guide`). The STIG reading gains a router rule
  from stigviewer.com next to the RHEL one, and no reading links to sites that need a DoD login.
  WORKBOOK_ICD 1.31 §2.2 records the rules.
- **Every simulation card in those readings re-checked (119 cards).** Each line now means one thing, every
  number is one the lesson or its labs measured or cite (invented ones removed), table cells are explained,
  and every card ends with a step saying what happened and which lab does the next part. Factual fixes
  along the way: SIP Timer A retransmits run to 31.5 s, not 15.5; a Session Timer fix had the refresher
  backwards; faillock's default is already `deny = 3`, so the "lockout turned off" card now uses
  `deny = 0`; an ENUM card contradicted the lesson's NAPTR example.
- **The user's Dec 16 curriculum decisions.** No certification material in the security labs: the
  Security+, CySA+ and CISSP exam-domain lines are gone from the objectives of all ten
  36-cyber-hardening labs, and the certification table from the `hardening-primer` reading;
  the security track's own rules now say so plainly. The curriculum's Linux+ mapping
  stays. Reading lessons keep WORKBOOK_ICD §2.2 strict: the four
  17-automation readings lost their "Seen in a running lab" sections, and the captured output moved
  into the labs that produce it, as "What `r1` printed" in the matching Part's What happened
  (`auto-yang` Parts 1 and 3, `auto-gnmi` Part 1, `auto-telemetry` Part 3, `auto-config-as-code`
  Part 2; the drift diff was already in `auto-config-as-code` Part 1). The roadmap lists the
  post-0.2.0 modules (37-cyber-detect-respond; Linux "SELinux, PAM and directory login"; voice
  "resilient and safe trunks") and the host-state view and host levers, which are also in
  the visualization plan; KVM, QEMU and libvirt stay a reading.
- **Docs for 0.2.0.** The README leads with the four subjects (networking, Linux, cybersecurity,
  telephony), the VS Code extension and running offline, with requirements per host OS and counts from
  the lab tree; the user guide has a **Working in VS Code** section that shows each task in the browser
  and in VS Code; INSTALL, VSCODE, LAB_FORMAT, the curriculum, MACHINE_SIZES, the big-lab docs, SECURITY, THIRD_PARTY
  and CONTRIBUTING were checked against the tree; docs/RELEASE_NOTES_0.2.0.md is new.
- **The storage workbooks follow the Part pattern** (Gitea #951). The disks, LVM and health labs of
  29-linux-storage now have a Predict prompt and 1–3 quiz questions in every Part, the show card before its
  task, and task commands in paste-able `bash on:srv1` blocks with the output below. `storage-lvm-extend` says
  only what lvm(8) documents about where extents come from, and `storage-lvm-snapshots` lets you fill a
  throwaway snapshot until it is invalid.
- `basics-linux` is now about the network tools only (`ip`, `ss`, `tcpdump`, `socat`, loops). Its first three steps, the shell, files and pipes, and root and processes, are the new series `shell-first-steps` at the start of the Linux module 25, where a Linux learner begins. Their old ids still open them and keep your progress.
- The Linux deep dives moved from 20 (OS and platform networking) into the Linux module 30 (Networking on a Linux host): `hostnet-linux-stack` (from socket to NIC) and `hostnet-linux-namespaces` (namespaces, veth and bridges), just before its troubleshooting lab. Their old ids (`platform-linux-stack`, `platform-linux-namespaces`) still open them and keep your progress.
- **Easier to read: the Networking, WAN and VPN, security and telephone-network workbooks.** The start-here lessons, the basics labs and every Networking module through the big labs, plus WAN and VPN, security and the telephone network (and their FRRouting (FRR) twins), were reread as a newcomer would. Each lab's Concepts section is in short, plain sentences with the details in folds, Before you start comes first, Predicts no longer give the answer away before the task, terms and card titles match across twins, and each source is listed once. Troubleshooting labs no longer name the fault after a Part. Facts the lab's own output or a cited source contradicted were corrected along the way.
- The home page, the Labs menu and the Continue card name modules by their title only, without the folder number ("Ethernet switching", not "02 Ethernet switching"). With Linux next to Networking, one running count no longer fit; modules keep their order under each subject.
- The home page folds by subject (Networking, Linux, Cybersecurity, Telephony): click a subject to open or close its modules, or use open all / close all. The heading shows its module count and labs done. Your choice is kept; until you choose, only the subject of the lab to continue is open.
- **VS Code extension: the resource meter's hover card and Resources view** (Gitea #809). Hovering the status-bar
  meter shows CPU and memory bars for the server and each running lab; a click opens a live Resources view
  in the PYITE sidebar (bars, each lab's nodes, Stop on your own labs) instead of a dropdown list.
- **VS Code extension: reading lessons open in the main window; Pop out and Open beside** (Gitea #743). A
  reading lesson no longer opens in a popped-out workbook's window. The workbook's title bar has Pop out (a
  window of its own) and Open beside (a split in the main window); the lesson keeps its scroll position
  when it moves.
- **VS Code extension: opening a lab no longer starts it** (Gitea #741). The topology has a bar with Start ·
  Start solved · Reset · Stop, enabled as the web UI's buttons are (Start reads Move here for a series
  running at another lab), and a "Not running" banner with Start while the lab is stopped; the Labs tree's
  rows have inline Start, or Check and Stop. The automatic "Move here" prompt is gone.
- **Workbooks spell every acronym out at its first use** (ICD §1.2), so a learner who opens any lab
  first meets "Bidirectional Forwarding Detection (BFD)", not a bare BFD. `labctl validate` checks it
  strictly: the spelled-out form comes before the first use or in that sentence, headings aren't uses,
  and ACK inside SYN-ACK isn't one (#749). Every workbook passes, and a miss now fails
  validate; new glossary term GROW.
- **Lab authors:** a lab's topology lives in `<lab>.clab.yml` (LAB_FORMAT.md, "The topology"); the lab
  builder, `labctl new` and the big-lab generator write it. After changing a lab's configs or workbook,
  run `labctl clab <lab> --write`: it brings the file's derived parts (the FRR daemons each router runs)
  and the VS Code guide up to date, and `labctl validate` fails a lab whose file is stale. Your own
  labs and imported packs with a `topology:` in lab.yaml still work; `labctl clab <lab> --migrate`
  moves one. An imported pack's `.clab.yml` is never deployed as it is: labctl deploys only what it
  read from it, and the import review lists anything it leaves out.
- Linux and Windows installs are now called **experimental** (they were "previews").
- Topology chips step off port names on short links.
- Workbooks that read counters (`nstat`, `tc -s`) reset them first; measured values updated.
- Juniper documentation links point to their new home on networkingdocs.hpe.com.

### Fixed
- inet-session-hardening: the Task 1 "session is up through GTSM" check now also requires ttl-security on edge, as its FRR twin does, so it can't pass before the task is done (#995).

- **PYITE runs with no internet connection.** Once installed, nothing it runs reaches the internet (#955).
  The web UI's libraries (xterm.js, dockview, Cytoscape.js, Mermaid, KaTeX with its fonts, marked, js-yaml)
  no longer load from public CDNs: the same pinned versions ship in `labctl/ui/vendor/` and the UI server
  serves them, so the UI works on a plane or a closed training network. The VS Code extension takes them
  from the server too (extension 0.3.16). labctl turns off containerlab's check for a newer release, and
  refuses to start a lab whose image is missing instead of letting containerlab pull it (run the install
  again). A unit test fails if a UI page names an outside host, and the browser tests abort every outside
  request.
- **`sips:` calls in `pyite/voip`** (#905, #904): a call to a phone registered with a `sips:` Contact was
  hung up the moment it was answered, with or without SRTP. pjsua answered the `sips:` INVITE from its local
  TLS account with a plain `sip:` Contact, and Asterisk's SIP stack (pjproject) ends such a dialog with
  "SIPS Required", as RFC 3261 §12.1.1 asks. The image now builds pjsua with a small patch
  (`images/voip/pjsua-sips-contact.patch`) that gives that answer a `sips:` Contact; Asterisk is unchanged.
  The `phone` helper now keeps a `sips:` URI as given and builds a number's URI in the registrar's scheme,
  so `phone call 1002` dials `sips:1002@10.0.10.10` on a `sips:` phone. `voip-secure-tls` now registers its
  phones with `sips:` instead of `sip:…;transport=tls`, and its Going deeper fold explains the rule.
- **Node names lead over the lab, not the management network.** A node's name (`ping h2`, `ssh srv1`) used to
  resolve to its management address, and Docker's DNS answered node names of every running lab, so traffic
  by name skipped the lab's own links, firewalls and faults and could reach another lab's node (#865). Every
  FRR and host node now gets the lab's names from its `ipam:` plan (a router's name is its loopback, a host's its
  first address, and every address also answers to `<node>-<iface>`), and Docker's DNS server is gone from
  `resolv.conf`, so an unknown name fails. `labctl agent` writes the names again after a node restarts. SR Linux
  and k3s nodes are left as they were. Labs that teach name resolution say `names: off`
  ([LAB_FORMAT.md](docs/LAB_FORMAT.md#node-names-names)). The hand-written name fixes in the Linux and cyber
  labs' configs are gone, and the storage labs that reach `nas1` by name now list it in `ipam:`.
- **Voicemail in `pyite/voip`.** The image no longer ships Asterisk's IMAP voicemail build, which loaded first
  and left the file-spool `app_voicemail` the labs use not running (#861). The image also adds `asterisk-srtp`
  (encrypted RTP, on libsrtp 2.5) for the secure-telephony labs.
- The VM's own LVM no longer scans loop devices, so a storage lab's volume groups can't be seen or auto-activated outside the lab (#864). New installs get the filter; on an existing VM, running `scripts/install.sh` again adds it.
- **No non-root login on Red Hat family nodes** (#867): on a `pyite/linux-el` node, PAM refused every user
  but root, even with an accepted SSH key. The VM's AppArmor profile for `unix_chkpwd` also confines that
  program inside a lab node, and it lacked the capability to read the node's `/etc/shadow`, which Red Hat family
  systems keep at mode 0000. `scripts/install.sh` now adds that one capability through the profile's local
  include (`scripts/host/apparmor-unix-chkpwd`) and reloads only that profile; AppArmor stays on. `labctl start`
  warns on a VM that doesn't have it yet, and `scripts/ci/check-linux-image.sh` logs in over SSH as a non-root user
  in a booted node and checks that AppArmor logged no denial.
- A series id written as code in a workbook (`switching-vlans`) now links to the series' first lab, like lab and module ids do (#877).
- **A stopped lab left its nodes' AppArmor namespaces in the VM's kernel** (#871): a Linux node that teaches
  AppArmor gets a policy namespace of its own, and containerlab's destroy gave the node no time to remove it.
  Whatever stops a lab now removes the namespaces of nodes that are gone, and no other.
- **FRR daemons:** a lab no longer starts a daemon because its workbook names another lab or links a
  page: only the README's code blocks and inline code count, and an inline lab id doesn't. `routing-bfd`
  in a Before you start used to turn bfdd on for every FRR node of the lab (#876). 50 labs drop a daemon
  they never used (bfdd in most, also bgpd, vrrpd, pbrd); no lab gains one.
- **The Linux image check read a Red Hat family image wrongly** (#875): on `pyite/linux-el`,
  `scripts/ci/check-linux-image.sh` started Debian's `ssh.service` and read a `systemd-sysctl` the image doesn't
  have, so it failed its SSH host key check and passed the sysctl check on empty output. It now starts the SSH
  unit the image has, and reports a `systemd-sysctl.service` that is absent or masked as applying no settings.
- **Resource limits and Podman on the Linux lab nodes no longer depend on timing** (Gitea #852). A node's
  setup script arrived through `docker exec` in the container's top control group, and while it sat there
  systemd couldn't hand the memory and pids controllers to its units: `MemoryMax=` could do nothing and
  Podman could refuse to start a container. On `pyite/linux` and `pyite/linux-el` the setup script now runs
  through the image's `pyite-init`, which moves it into `init.scope` and waits until systemd is up first
  (`systemctl is-system-running --wait` gave up at once while D-Bus wasn't running yet).
- **Show-card captions cut at a `#`** (#850): in an unquoted caption, YAML reads ` #` as the start of a
  comment, so cards showed half a sentence (`#!/bin/bash`, `packet #100`). The five affected captions are
  quoted, and `labctl validate` now fails a show or figure block with an unquoted ` #` in a prose value.
- **Every Linux lab node was the same machine** (#838, #839): all nodes started from `pyite/linux` had the
  machine ID and the SSH host keys made when the image was built. The image now ships neither: each node gets
  its own machine ID at boot and makes its own host keys when it starts ssh. `scripts/ci/check-linux-image.sh`
  checks both on two booted nodes, and notes which of the image's programs an AppArmor profile of the VM
  confines (#837).
- **A stopped lab could leave its disks attached to the VM** (#846): loop devices, LVM volumes and swap belong
  to the VM's kernel, and containerlab removes a lab's containers by force, so nothing inside them can clean up.
  After every stop, however the lab was stopped, labctl now releases the disks the lab made (their image files
  sit in a folder named after the lab's container): swap off, LVM volumes removed, loop devices detached.
  Other labs' disks are left alone, and so is everything else on the VM. The VM also loads `dm_snapshot` at
  boot, for LVM snapshots.
- **labctl stop could fail on a lab with an NFS mount between its nodes** (#866): containerlab removes a
  lab's containers all at once, and a client whose NFS server went first couldn't exit in time, nor could a
  node running a kernel NFS server. labctl now unmounts NFS inside the lab's running containers, then stops
  their NFS servers, before it destroys the lab.
- **A Linux lab node changed the VM's kernel settings at boot** (#835): the `pyite/linux` image applied
  Debian's `kernel.core_pattern` and `kernel.pid_max` defaults, which are not per container and so changed them
  for the whole VM. The image now applies only `net.*` settings at boot, and `scripts/ci/check-linux-image.sh`
  boots the image and checks it.
- **A lab could start empty after an update** (#831): a PYITE server still running old code read the new lab
  files, built a topology with no nodes, deployed nothing and said the lab had started. Now the server refuses
  Start and Reset once its own code changed on disk, saying to restart it, and a start that would create no
  nodes fails with that advice instead of reporting success.

- **VS Code extension:** the resource meter's hover bars drew their empty part as solid gray squares, so a
  low reading looked nearly full; the empty part is now a thin line (Gitea #815). After an update and
  Restart Extensions, a click on the meter said a command was not found: it now offers to reload the
  window, which brings the Resources view (Gitea #816).
- **Topology (web UI and VS Code):** while a lab deploys, resets or stops, the line under the map says so,
  not "Lab is stopped — press Start to deploy it" (Gitea #818).
- **VS Code extension:** after Start from VS Code, the page went on showing the lab stopped until the start
  job had finished; it now shows "deploying…" at once (Gitea #812).
- **VS Code extension:** a reading lesson opened while the workbook was popped out moved the workbook to the
  main window but kept showing the last lab, until a second click (Gitea #807).
- **Vendor tabs that cited the wrong page or sat under the wrong step** (#759, #773, #779, #781, #788,
  #791, #793): moved under the block they mirror, or pointed at a page that shows the command.
- **FRR daemon detection read vendor tabs** (#806): an IOS XE `tunnel protection` tab turned on nhrpd
  for the IPsec series, and SR-TE words in 14-srv6 tabs turned on pathd. Vendor tabs never run, so the
  detector now skips them.
- **labctl clab** (`--check`, `--write`, `--migrate`) no longer asks for sudo: it only reads lab files and
  writes the lab's `.clab.yml` and guide, so it runs on a Mac checkout as you (#712).
- **labctl validate** reads show, figure, quiz, vendors and play blocks as strictly as the Workbook does:
  a key given twice in one mapping (two `caption:` in one step) is now an error, where it used to pass and
  then break the card in the UI. An unquoted `: ` in a caption already fails, with a hint to quote it (#689).
- **labctl stop** of a series lab can no longer say "destroying" and leave the series' containers up
  (#623). Stopping waits for any containerlab deploy in progress instead of running alongside it, checks
  for the lab's containers in any state (not just running ones), tries once more, and removes what is
  still there by the lab's label, saying so.
- **Workbook links** the first link check found moved (#658): the Junos ELS VLAN page in the VLAN access
  and trunk labs now points to its current section in Junos's *Bridging and VLANs* guide, and the NSX for
  vSphere 6.4 *DLR ARP Suppression* page in the VMware reading to an archived copy (it is no longer in
  Broadcom TechDocs). The wg(8) man page answers again and is unchanged.
- **Viewer:** a lever moved just after a run finishes keeps its new value. It used to snap back about a
  second later, when a second check on the finished run redrew the strip (#735).
- **Web UI:** ⇥ paste into a node terminal that is still connecting waits for the node's prompt. It used
  to reach vtysh too early: the text was echoed raw and its first line ran without Enter (#727).
- **VS Code extension:** clicking a lab now opens it: its topology in the main window, its workbook in its
  own window, and Start if it isn't running. Actions act on the lab you clicked or have open, instead of
  asking for a lab from a list (Gitea #714, #715). Connect fills the Labs view at once; areas show the web UI's names.
  Check runs in the workbook's Checks panel (results, hints, progress there); a lab's terminals close
  without an error when it stops; a reading lesson closes the last lab's topology; PYITE tabs come back
  after a window reload instead of leaving an empty window (Gitea #717).
  A running lab always shows in the Labs view, whatever the lab mode lists; a block of several lines
  pastes into a node's terminal without running (you press Enter); no false "Containerlab is not
  installed" in a Remote-SSH window; no debug lines in the PYITE output (Gitea #719).
  The Checks panel's Next lab moves the series on as VS Code's does, without the web UI's dialog about
  other running labs; the resource list names series by title, shows CI's labs without Stop, and closes
  when you click away; empty windows left by an earlier session close at start-up (Gitea #720).
  A paste into a new node terminal waits for its shell, and a second paste starts its own line
  (Gitea #721). A workbook window whose page doesn't start is loaded again.
  A workbook restored after a restart says it is reconnecting instead of staying blank, and the PYITE
  output notes how long the restore took; the resource list stays open when clicked while VS Code isn't
  in front (Gitea #723).
  A block pasted into vtysh goes in as the web UI sends it: each line runs as it arrives and the last
  waits for Enter, instead of vtysh taking the block as one command (Gitea #726).
  PYITE works in Restricted Mode (an untrusted folder); there, its server list and remote folder come
  from your user settings only, and the start-up check doesn't call an extension that Restricted Mode
  turned off "not installed" (Gitea #732, #737).
  Check keeps the workbook's lesson where you were reading instead of sending it back to the top
  (Gitea #734).
- `labctl solve <series>` acted on the series' first lab instead of the step that is running.
- A failed SR Linux command left its half-made changes in the shared candidate configuration.
- Files under `.run` written by labctl needed sudo to clean up on Linux installs.
- The IS-IS capture preset missed jumbo IS-IS frames.
- Two MPLS VPN workbooks now say which label order you see depending on how you reached the step.

## [0.1.0] - 2026-12-11 (public beta)

The first public release. PYITE works end to end: install it, pick a lab, run real router software in
a VM on your own computer, watch the protocol on the wire, and check your work against the network.
A friendlier summary for learners is in [docs/RELEASE_NOTES_0.1.0.md](docs/RELEASE_NOTES_0.1.0.md).

### Added

#### The course

23 modules with **97 reading lessons, 305 hands-on labs and 115 FRR versions** (all-FRR copies of
SR Linux labs), plus one demo lab (`demo-triangle`). The counts come from the `lab.yaml` files under
`labs/`.

| Module | Reading lessons | Hands-on labs | FRR versions |
|---|---|---|---|
| 00 Before the first lab | 4 | 0 | 0 |
| 01 How networks move data | 4 | 14 | 6 |
| 02 Ethernet switching | 5 | 19 | 7 |
| 03 Routing fundamentals | 5 | 11 | 8 |
| 04 IP services and security | 4 | 6 | 4 |
| 05 TCP in depth | 3 | 23 | 0 |
| 06 OSPF in depth | 6 | 21 | 21 |
| 07 IS-IS in depth | 6 | 20 | 20 |
| 08 BGP | 5 | 23 | 20 |
| 09 BGP security and the Internet edge | 4 | 12 | 5 |
| 10 IP multicast | 4 | 5 | 0 |
| 11 Quality of service | 3 | 4 | 0 |
| 12 MPLS and L3VPN | 9 | 28 | 0 |
| 13 Segment routing (MPLS) | 4 | 13 | 0 |
| 14 SRv6 | 4 | 13 | 0 |
| 15 Data center fabrics | 5 | 20 | 20 |
| 16 AI/ML cluster networking | 4 | 5 | 0 |
| 17 Model-driven operations and telemetry | 4 | 16 | 4 |
| 18 Troubleshooting methodology | 4 | 4 | 0 |
| 19 Big labs: the life of a packet | 0 | 3 | 0 |
| 20 OS and platform networking | 5 | 18 | 0 |
| 21 WAN and VPNs | 3 | 12 | 0 |
| 22 Network security | 2 | 15 | 0 |
| **Total** | **97** | **305** | **115** |

- **Series:** 83 series (60 in the original labs, 23 in their FRR versions): short labs that share
  one network, each starting where the last ended. **Next lab ▶** moves on without a redeploy.
- **Check-ins** for 11 modules: a few questions that let you mark a module you already know as
  skipped.
- **Big labs** (module 19): the Internet from a CDN to you (70 FRR routers), an AI data center (80) and
  three data centers across the Internet (78). Some flows have **Try a fault** buttons to watch the
  traffic reroute.

#### Two kinds of router: SR Linux and FRR

- Labs run [Nokia SR Linux](https://learn.srlinux.dev/) and [FRRouting (FRR)](https://frrouting.org/)
  in containers under [containerlab](https://containerlab.dev/).
- 115 of the 116 labs that need SR Linux have an **FRR version**: the same lab, built from FRR routers
  only. The one without is the demo lab.
- **Aa ▸ Lab versions** switches between *Mixed* (SR Linux and FRR) and *FRR only*. The installer can
  leave SR Linux out altogether, for smaller machines and a fully open-source setup.

#### Workbooks

- Each lab opens with *Concepts for this lab*, then each part goes: why, how, a **Predict** question,
  your task, what to observe, and what happened.
- Command blocks with a **⇥ paste** button and the expected output; vendor tabs showing the same step
  on other vendors' gear (marked "not run in this lab").
- **Show cards:** simulated, step-by-step animations and live animations of the packets captured in
  your lab. Stage cards draw protocol steps in reading lessons.
- Interactive cards in some reading lessons: an **SPF sandbox** (OSPF and IS-IS: step through the
  shortest-path tree, change a cost, fail a link) and a **BGP best-path waterfall** (step rule by rule,
  ask "what if this path had…").
- Packet-header and encapsulation figures, **Check your understanding** questions that explain every
  choice, glossary hovers (642 terms), **Going deeper** folds, and a **Reference** list of the RFCs and
  vendor documents each lab relies on.

#### The web UI

- The course module by module, with progress per learner (**Who's learning**: names only, no
  passwords) and **Continue where you left off**.
- **Start**, **Stop**, **Reset**, **Start solved** and **Apply solution**; a resource meter for the VM.
- **Topology** with live layers: traffic flows, link load, VLANs, and peering state for OSPF, OSPFv3,
  BGP, IS-IS, LDP, MSDP, PIM, BFD and LACP, among others. Right-click a link to pull the cable.
- **Terminals** on every router (SR Linux `sr_cli`, FRR `vtysh`, or a Linux shell).
- **Flows:** decoded packets live, a history you can replay, and pcap download.
- **Captures** on any link with a filter or preset, saved as `.pcap` or opened live in Wireshark
  through [Edgeshark](https://edgeshark.siemens.io/).
- **Tests** (pings, traceroutes, your own; attacks in the security labs) and **Checks**, which grade
  what the routers actually do.
- Layouts (*Learn*, *Troubleshoot*, *Focus*, and your own), movable and pop-out panels, themes and
  text size.
- **▶ Play lab:** a narrated demo of a lab that applies each task's solution and runs its checks.
- **Lab builder** (**+ New lab**) and **lab packs**: export a lab or series as one `.pyite.tgz` file
  and import shared ones, with a review before anything is installed.

#### The viewer

- **⛶ Open the viewer** follows one flow at a time, hop by hop. At each hop: the packet's headers as
  it arrived and as it left, the router's lookups (run live on the router, one tab per layer) and
  **What happened here**, step by step.
- Pick the lab's own flows or one the capture sees right now; **● Live** walks real packets. A
  start-up checklist while the network converges, a history replay, and the **Real path** the packets
  took.

#### Experiments: levers, runs and ladders

- **Runs:** in 8 labs, an **Experiments** view sets levers, then **▶ Run** measures what happens;
  **Pin this run** keeps a run to compare the next one with.
  - **Convergence runs** in 5 labs: OSPF with BFD, OSPF SPF and LSA throttling, IS-IS with BFD, VRRP,
    and TI-LFA with BFD in segment routing. A run breaks something (a silent failure, a pulled cable
    or a hung router), probes the traffic and draws an event strip from the fault to traffic back:
    when the failure was detected, when each router heard about it, when routes changed and how many
    probes were lost.
  - **QoS runs** in 2 labs (policing and shaping; queuing and active queue management): one row per
    traffic class with data delivered, queue delay, drops and ECN marks.
  - **TCP under network conditions:** set a WAN link's delay, jitter, loss and rate, then read the
    upload as a **Ladder** of segments and as **Results** charts.
- **Protocol ladders** in 11 more labs: a protocol's messages between the nodes, each node's state
  beside its lane, and the full decode of every message. ARP, ping and traceroute, DHCP and DNS in
  module 01 (and the FRR versions of the first three), and BGP sessions and timers in module 08 (and
  their FRR versions).

#### Troubleshooting labs

- 32 troubleshooting labs (23 originals and 9 FRR versions): most modules end with one, and module 18
  is built around them.
- They start broken and give you **tickets** written as a user would report them. Hints point at where
  to look, never at the answer, and nothing in the UI gives the fault away. **Checks** confirm the fix.

#### Documentation

- [docs/INSTALL.md](docs/INSTALL.md): requirements, the install on each system, FRR only, sizes,
  updates, remote use and the command line.
- [docs/USER_GUIDE.md](docs/USER_GUIDE.md): the learner's guide: the course, a first lab step by step,
  the workbook, the web UI and the viewer, experiments, troubleshooting labs, progress, the command
  line, sizes and memory, and fixing common problems. It replaces the earlier UI guide.
- [docs/H1_REVIEW.md](docs/H1_REVIEW.md): how to review labs and report findings.

#### Command line

- `labctl`, inside the VM, does everything the UI does: list, start (`--solved`, series steps), next,
  stop, reset, check, solve, connect, exec, capture, pull a link down, flows and traffic, export and
  import, and the UI itself.
- For lab authors: `labctl validate` (lint every lab), `render`, `new` and `prompt`. Every lab has an
  acceptance test (`scripts/test-labs.sh`): each check must fail on the starting configs and pass after
  the reference solution.
- `labctl --version` prints the release.

#### Install

- One Ubuntu 24.04 VM per computer, so nothing in a lab touches your own network, and no security
  feature has to be turned off. Each VM runs with SR Linux and FRR, or FRR only.
- **macOS** (the supported host): Lima with Apple's Virtualization framework, through `./vm/up.sh`.
- **Linux** (x86_64 or arm64), **preview**: Lima on QEMU/KVM, through the same `./vm/up.sh`.
- **Windows 11** (Home or Pro), **preview**: Multipass on Windows' own hypervisor, through `vm\up.ps1`.
- VM sizes S (8 GB) to XXL (64 GB). The installer picks M, or S on a computer with less than 24 GB, and
  each lab shows the size it needs.

### Requirements

- A Mac running macOS (the supported host), with hardware virtualization turned on. Linux on x86_64
  or arm64 and Windows 11 (Home or Pro) work as **previews**.
- **Memory:** 11 GB or more for the smallest VM (size S); 24 GB or more for the default size M. With
  less memory, choose *FRR only*.
- **Disk:** room for the VM's 60 GB virtual disk.
- **Network:** an Internet connection for the install (a few GB) and for the web UI, which loads its
  libraries from public CDNs (pinned versions with integrity hashes).

See [docs/INSTALL.md](docs/INSTALL.md) for the full requirements and the install on each system, and
[docs/MACHINE_SIZES.md](docs/MACHINE_SIZES.md) for VM sizes.

### Known issues and limitations

- **Linux and Windows installers are previews; Intel Macs are untested.** The Linux installer has
  been tested in an arm64 Ubuntu VM, not yet on x86_64 Linux hardware. Windows 11 has been tested on
  one x86-64 laptop. Intel Macs haven't been tested yet. Reports from your machine are very welcome.
- **Release testing focused on modules 00 to 18.** Modules 20 to 22 (OS and platform networking, WAN
  and VPNs, network security) are included and have had less testing.
- **Big labs are informational.** They start healthy, with nothing to fix; their challenges come in a
  later release.
- **Troubleshooting labs are guided.** Each has a fixed set of faults, the same every run, and no
  timer. Quizzes aren't recorded; a check-in keeps only its last score, to show on the home page.
  Scoring, timers and exams are later work.
- **Experiments are in 8 labs and protocol ladders in 11 so far.** More are planned.
- **Single-user and local.** Profiles keep progress apart, but there's no sign-in and no per-user lab
  isolation, and the UI is meant for your own computer only (see [docs/SECURITY.md](docs/SECURITY.md)).
- **SR Linux** runs under Nokia's terms without a license file, which limits its data path to 1000
  packets per second ([docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)). The labs use small traffic.
- **Convergence runs:** the measured downtime can read a little short, and a run's probe can stop
  early when it gets an ICMP error back.
- **`mcast-anycast-rp-msdp`:** after Task 3 the baseline check "h1 still gets channel 1" was once seen
  to fail; it hasn't been reproduced since. If you see it, please report it.
- **Viewer charts:** the y-axis labels can be clipped at the left edge.

### Thanks, and how to give feedback

Thank you for trying PYITE, and thanks to the open-source projects it stands on (listed in
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md#thank-you)).

Found something wrong, confusing or broken? Open a
[GitHub issue](https://github.com/Meetostikku/pyite/issues). Reviewing a lab? Use the **H1 finding**
form; [docs/H1_REVIEW.md](docs/H1_REVIEW.md) explains how to review a lab and what to put in a report.
Give the lab id, the version (`git log -1 --format=%h` in your clone), what you did, what you expected
and what happened. In a troubleshooting lab, say *where* a fault leaks, not what it is. Security
problems in the platform go privately, as [CONTRIBUTING.md](CONTRIBUTING.md#security-problems)
describes.

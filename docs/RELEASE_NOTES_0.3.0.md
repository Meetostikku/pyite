# PYITE 0.3.0: six new subjects, search and install what you need

*Saturday, December 26, 2026*

PYITE (**Protocols You Investigate Through Emulation**) is a free, open-source lab for learning how
networks and the systems on them really work. Each lab builds a small network of real router, server and
phone software on your own computer, shows you what happens on the wire, and checks your work against
what the systems actually do.

Version 0.3.0 is the third public beta. Nine days after 0.2.0, the course has grown from four subjects to
eleven: **Automation** is now a course of its own, and **Observability**, **Identity**, **Cloud
networking**, **SD-WAN and SASE**, **Kubernetes and container networking** and **IT operations** are new.
You can **search every workbook**, each lesson says **what it builds on**, and the installer lets you
**install only the subjects you want**.

## What's in the course

The home page and **☰ Labs** fold by subject, in this order. Hands-on labs count each step of a series
on its own, since each one is a lab you start, solve and check. Some modules also come in an **FRR
version**, for learners who don't install SR Linux.

| Subject | Modules | Readings | Hands-on labs | Troubleshooting labs |
|---|---:|---:|---:|---:|
| Networking | 22, plus 9 FRR versions | 88 | 341 | 28 |
| Cybersecurity | 8 | 27 | 80 | 8 |
| Linux | 10 | 30 | 91 | 10 |
| Automation | 9, plus 1 FRR version | 19 | 46 | 9 |
| Observability | 8, plus 2 FRR versions | 13 | 41 | 10 |
| Kubernetes and container networking | 9 | 12 | 50 | 8 |
| Telephony | 2 | 20 | 26 | 2 |
| Identity | 6 | 12 | 41 | 6 |
| Cloud networking | 7 | 11 | 43 | 7 |
| SD-WAN and SASE | 5 | 14 | 33 | 5 |
| IT operations | 6 | 12 | 31 | 6 |
| **All eleven** | **92, plus 12 FRR versions** | **258** | **823** | **99** |

Every new module has a primer, readings, hands-on labs, a troubleshooting lab with tickets and a
check-in.

## New subjects

- **Automation, one course.** It starts from zero Python (scripts, SSH with Netmiko, an HTTP API, Nornir,
  NETCONF), then Git and review with an in-lab Gitea, first steps with Ansible and OpenTofu, Ansible in
  depth, NetBox as the source of truth, OpenTofu in depth, pipelines for network changes, and testing a
  change before it ships. The Networking course's automation module (YANG, gNMI, streaming telemetry,
  configuration as code) moved here; every lab kept its id, so your progress carries over.
  The labs that use the in-lab Gitea now get its database ready-made in the image, and a lab whose Gitea
  or repository is missing stops with a clear message instead of coming up half built (#1937).
- **Observability:** SNMP at scale; logs from a network (rsyslog, Loki, and OpenSearch as an optional
  extra), now with an **FRR version** for learners without SR Linux; flow records (IPFIX and NetFlow,
  sampling, top talkers by BGP AS); streaming telemetry pipelines with gNMI; Prometheus and Grafana;
  alerting on what users feel (SLIs, SLOs, error budgets, Alertmanager); tracing with OpenTelemetry and
  Jaeger; and one outage seen through every signal at once. Two newer labs go further with Prometheus:
  **metrics at scale** (how long metrics are kept and how much disk that takes, two Prometheus servers, remote write that
  survives an outage, federation, two Alertmanagers that page only once, a dead man's switch) and
  **capacity planning** (average against maximum against 95th percentile, headroom on a circuit, and a
  "this link will be full soon" alert). Five lab steps now have **compared Runs** in the Experiments tab,
  measured side by side: SNMP polling, SNMP traps, syslog transport, flow timeouts and flow sampling.
- **Identity:** running an LDAP directory (OpenLDAP, SSSD, replication); Kerberos tickets instead of
  passwords; Active Directory on Samba with two domain controllers; web single sign-on with OpenID Connect
  and SAML on Keycloak; RADIUS and TACACS+ for network devices; and identity operations (joiners, movers
  and leavers, audit, service accounts). Eleven new steps reach every module: account
  lockout and a helpdesk unlock, a second Kerberos server and a partner realm, Active Directory backups,
  roles and a rebuilt domain controller, a Group Policy that decides who may sign in to the Linux servers,
  a branch office as a second site, running Keycloak, RADIUS accounting and ending a session, EAP-TLS with
  a one-time code for router logins, access by role with an end date, and an access review.

- **Cloud networking:** VPCs, subnets, route tables and security groups; designing a cloud network;
  inspection and flow logs; transit at scale; VPN and private circuits; hybrid DNS and private access; and
  two clouds with a data center. The labs drive a real AWS API that runs inside your lab (no cloud
  account, no bill, no Internet), with OpenTofu, and every lab compares AWS with Azure and Google Cloud.

  The area review added six steps: an inspection appliance between two subnets of one VPC; an inline
  IPS modeled on AWS Network Firewall; two firewalls behind one route with ECMP, and the reply that goes
  the other way; the prefixes a Direct Connect gateway announces and the 100-route limit; Resolver
  query logs; and DNS straight across the tunnels between two clouds.

  **Cloud views in the lab viewer.** Some cloud labs get four new tabs beside Topology and Capture.
  **Cloud path** follows one test packet from a source to a destination and lists every security group,
  network ACL, route table and appliance it meets, showing only the rule that matched and the one that
  decided. **Route table** shows a VPC or transit gateway route table in cloud terms (target, static or
  propagated, active or blackhole), next to the Linux table that really carries it. **Flow logs** shows
  VPC flow log records with the rule that decided each one. **API to data plane** draws one `tofu apply`
  as a ladder, from the API call down to the routes on each node, with the time each step took. In
  troubleshooting labs these tabs show evidence only, never the answer. You'll find them in the
  foundations troubleshooting lab and the design, transit, inspection and hybrid series.

- **SD-WAN and SASE:** overlays and a lab controller with zero-touch provisioning; measuring paths and
  steering traffic between them; recognizing applications and local breakout; SASE and SSE (a secure web
  gateway, malware scanning, protective DNS at the point of presence, zero-trust access with OpenZiti and
  an identity-aware proxy); and designing, buying and running an SD-WAN. The area review added five lab
  steps (finding the tunnel's MTU and fixing a black hole with MSS clamping; QoS markings inside and
  outside the tunnel; flow records per application; protective DNS; two edges sharing one LAN gateway),
  **Runs views with levers** in seven labs, a staged rollout with rollback in the controller lab, and
  every reading taken deeper with its sources.

- **Kubernetes and container networking:** Docker and Kubernetes basics; the CNI contract; native routing
  and BGP with Calico; Service data planes (iptables, nftables, IPVS); eBPF for network engineers;
  Cilium end to end (Hubble, WireGuard, netkit, direct server return); network policy in depth; Gateway
  API and the edge; and a packet walk and an incident across two clusters. The area review added new
  labs: flannel's three backends compared on one cluster, and Multus with Whereabouts handing out
  addresses from one shared range; Calico with IPv6 next to IPv4; Calico Whisker, which shows every
  allowed and denied flow with the policy that decided it; a Cilium egress gateway; CoreDNS and pod
  debugging; two Cilium clusters joined with ClusterMesh; and OVN-Kubernetes, read switch by switch and
  traced packet by packet. **Runs views** compare flannel's backends, the wire cost of each Calico
  encapsulation and WireGuard off against on, next to the Cilium labs' saved runs (veth against netkit,
  SNAT against direct server return). Every Kubernetes troubleshooting lab now teaches the method
  without hinting at its faults.

- **IT operations:** a small company's network run day to day. Documentation generated from the running
  network and checked against NetBox; runbooks done by hand, then automated, and both measured; change
  management with a real change window and a rollback; on-call with paging, escalation and alert
  fatigue counted over a shift; running an incident (command, communication, a status page, a handover);
  and blameless postmortems with actions and problem records.

The four subjects from 0.2.0 have grown too:

- **Cybersecurity:** five new modules: the security operations analyst's work (triage, incident response,
  vulnerability management), firewalls in depth, DNS and email security (DNSSEC, SPF, DKIM, DMARC, DANE),
  web applications and the WAF, and wireless security on simulated Wi-Fi radios. A new lab protects the
  router itself. All of it teaches defense; there are no attack labs.
- **Linux:** new concept readings in every module (PAM, directory login, SELinux and more), new hands-on
  steps (password policy and lockout, moving a server to ufw, fail2ban for SSH), storage labs that build
  **RAID and encrypted disks**, and two labs on a full Linux virtual machine inside the lab: SELinux and
  **auditd** on AlmaLinux.
- **Telephony:** two new readings (calls in the browser with WebRTC, and voice on mobile networks from
  the old switches to VoLTE and VoNR), a reading on emergency calling, four new hands-on steps (a phone
  behind NAT reaching the PBX through a TURN relay, DTLS-SRTP keys that the PBX can't log, withholding and
  asserting caller ID, call detail records), and every SIP and telephone-network reading but emergency
  calling taken deeper: new Parts, each with its own card and quiz, and a source for every number.

## New: see what a lab is doing

- **Search every workbook:** press **🔍** in the top bar, or Ctrl+K. It finds words in every lesson, the
  glossary and the lab summaries, offline, and opens the lesson at the right Part with the words marked.
- **A Live view of a Linux host:** in some Linux labs the Experiments tab has a **Live** panel that
  shows a host's services, mounts, sockets and load every 2 seconds while you work. The storage labs
  show **each disk** too: its partitions, RAID arrays, encrypted volumes and logical volumes down to
  where they're mounted, and a RAID disk's state and rebuild progress.
- **A lab that didn't finish setting up says so (#1948).** Before, a lab whose node setup failed could
  look ready while half built. Now the lab page shows an amber **⚠ setup failed on** *node* pill beside
  the running state; click it for each failed node's exit code, its last lines and advice to reset.
  `labctl start` names the node and stops with an error, leaving the lab up for you to look at.
- **Troubleshooting labs keep their secrets (#1854).** The setup script that plants a troubleshooting
  lab's faults is removed from every node once it has run, also when the lab is started from VS Code or a
  node restarts, so the answer can't be read off the node. The strict lab test now fails any
  troubleshooting lab whose setup script can still be read on a node.
- **What a lesson builds on:** each lesson's *Before you start* lists the modules and lessons it builds on,
  even from another subject, each marked done or not yet. It's a guide, never a lock: you can always
  start any lab.
- **In order, or any order:** a module says whether its labs build on each other (*Do these in order*) or
  can be taken in any order.
- **Narrated lesson videos:** reading lessons with a video have a **▶ Video** card under each Part. They
  stream from videos.pyite.network; download them into PYITE from **☰ Labs ▸ ▶ Videos** to watch
  offline. Videos are the one part of PYITE that uses the Internet after the install.

## New: install only what you want

The installer asks a fourth question, **Areas**: which lab images to build (FRR routers and Linux hosts
always; Linux servers, Automation, Telephony, Kubernetes, Identity and more as you choose). Enter installs
them all except the large optional OpenSearch set. A lab whose images you left out shows greyed as *not
installed*: you can still read its workbook, and it names the command that adds its images.

```bash
./vm/up.sh --areas linux,automation    # only these
./vm/up.sh --add-areas containers      # add one later, without reinstalling
./vm/up.sh --drop-areas telephony      # leave one out
```

On Windows the options are `-Areas`, `-AddAreas` and `-DropAreas`. [INSTALL.md](INSTALL.md) lists every set
with its size.

## Also new

- **Windows uses the same addresses as macOS and Linux:** the web UI at <http://localhost:8080> and lab web
  pages at `*.localhost:8081`, through a small relay the installer sets up. `-NoLocalhost` keeps the old
  `pyite.mshome.net` address.
- **Lab web pages** can now be a Kubernetes Service, or use HTTPS with the lab's own certificate authority,
  and pages that sign you in (Keycloak) work through PYITE's web proxy.
- **Runs (the Experiments tab) do more:** a run can do one task two ways and compare them (by hand against
  a workflow), play a whole on-call shift and count the pages, read a Linux host's services, disks and
  state live, and set a lab up before a run and put it back after, so any subject's lab can compare runs.
- **New packet views:** message ladders for SNMP, Kerberos and LDAP, live counters for syslog and IPFIX or
  NetFlow, and one-click capture filters for Kerberos, LDAP, IPFIX and NetFlow.
- **Scene cards** for subjects that aren't drawn as a network: swimlanes, trees, tables, message ladders
  and terminals, stepped one caption at a time like every show card.
- **Guest-VM lab nodes:** a lab can boot a full Linux virtual machine inside the lab, for things a
  container can't do (SELinux, the audit daemon). It takes about 25 seconds on an Apple M3 or later with
  macOS 15 or later, and 1 to 2 minutes elsewhere.
- **Lab sizes are honest:** a lab's size badge now comes from what it really used in a test run, not from a
  fixed number per node.
- **Lessons keep your progress when they move:** every lab and module has a permanent id, so a lab can be
  renamed or moved to another module without losing anyone's progress.
- **`labctl --version`** now names the commit too, so a bug report says exactly what you run.
- **For authors:** an author quickstart (one lab from an empty folder to a pull request), a guide to moving
  content, `labctl move`, and [an index of all the docs](README.md).

## How to start

You need a Mac with **macOS** (the supported host), about **24 GB of memory** for the default setup
(11 GB or more for the smaller *FRR only* setup), and room for a 60 GB virtual disk. PYITE runs
everything inside its own Linux virtual machine, so nothing in a lab touches your computer's own network,
and you never have to turn off a security feature. **Linux** and **Windows 11** (Home or Pro)
installers are included as **experimental**.

1. Follow [INSTALL.md](INSTALL.md) for your system. The first install downloads a few GB and takes 10
   to 20 minutes, more if you install every area.
2. Open the web UI at <http://localhost:8080>, or install the VS Code extension and **Discover** your
   server.
3. Add yourself under **Who's learning**, open **☰ Labs**, pick a subject, and start with its first
   module, or take a **Check-in** to skip what you know.

**Already on 0.2.0?** `git pull` in your PYITE folder, then run `./vm/up.sh` again (on Windows, run
`up.ps1` again). The installer asks the new Areas question and builds the new images for the areas you
choose. Your progress, check-in results and own labs are kept: they are mapped to the new permanent lab
ids the first time PYITE loads them. On Windows, bookmarks to `pyite.mshome.net:8080` still work; the new
address is <http://localhost:8080>.

## What "beta" means

- **It works, and it will change.** Labs, workbooks and the UI still change often.
- **macOS is supported; Linux and Windows are experimental.** Intel Macs haven't been tested. The VS Code
  extension isn't on a marketplace yet: the installer builds it, or use the `pyite.vsix` from the
  [Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly).
- **Some parts are still to come.** The big labs are for watching and exploring. Troubleshooting labs have
  the same faults every run and no timer, and quizzes aren't scored. Service meshes (Istio) are a reading
  for now; a hands-on module comes after this release. Not every reading has a video yet.
- **Some things are big or slow by nature.** The optional `opensearch` set adds 3.4 GB, and its lab needs
  it (`--add-areas opensearch`). Guest-VM labs take 1 to 2 minutes to boot on Macs before the M3, on
  macOS before 15, and on most Linux and Windows hosts, where the lab's VM runs in software emulation.
  Videos need the Internet unless you downloaded them.
- **The cloud in the lab is a stand-in.** The Cloud networking labs talk to an AWS API that runs inside
  your lab. It behaves like AWS for what the labs teach, but not in every detail; the known differences
  are listed below.
- **It's for one person on one computer.** There's no sign-in; the UI is meant for your own machine.

## Known issues

Before this release every lab was tested on one of our three test machines (macOS, Linux and Windows), and on Windows one lab from each group that changed since was run again at the release commit. The Windows items below are the ones that still fail there from time to time, mostly when the machine is busy.

Each item below is an open issue in the project's tracker. What is still known to be wrong or rough:

**Everywhere**

- **Labs can reach each other's nodes over the management network,** as in 0.2.0. It doesn't change any
  lab's results (#873).
- **Lab nodes can change the VM's clock,** since they run privileged (#1532).
- **Troubleshooting labs:** in some labs, while a ticket's background job runs, its command line can
  still be read with `ps` on the node (#1952). In VS Code, a troubleshooting lab's `configs/` and `solution/` folders sit in the folder you
  open (#1867). If you spot a fault given away somewhere, please say *where*, not what the fault is.
- **Some show cards carry example values that didn't come from a real run** (#1063, #1064, #1065, #1067,
  #1068, #1069, #1070, #1074, #1075, #1085, #1096, #1106, #1113, #1115, #1122, #1152, #1156).
- **Under heavy load, mostly on Windows,** a few labs' solutions or checks can run out of time:
  ans-play (#1741) and gw-edge (#1920). In calico-troubleshooting and svc-troubleshooting the
  Kubernetes cluster can be too slow to get ready (#2003).
  On a loaded Windows machine, a lab's solution step can also go quiet partway through and never
  finish, until the test is stopped; seen in cicd-troubleshooting and rb-troubleshooting (#1979). Run
  the step again, or with fewer labs running.
  In some IT operations labs (inc-escalate, chg-canary), the lab's own Gitea or a scripted colleague
  can answer so slowly on a busy Windows machine that a correct solution or check times out; close
  other labs, reset the lab and try again (#1995).
- **On Windows, cloud-inspection-troubleshooting can hang while it starts,** with its containers busy,
  even on an otherwise idle machine (#2000). If it doesn't come up, stop it and start it again.

**Cloud networking**

- **Where the lab's AWS differs from AWS:** target health can say healthy while the load balancer has the
  target down (#1727); an ALB's backends see every request from one address (#1724); a VPC's IPv6 block
  is random, so IPv6 addresses can't be known in advance (#1581).

**Kubernetes and container networking**

- The `pyite/kube` nodes hold UDP port 53, which can block NodeLocal DNSCache and anything else that
  listens on port 53 (#1927).

**Identity**

- SSSD's GPO enforcing fails against Samba AD in ad-domain-join-linux (#1557).

**Observability and IT operations**

- syslog-pipeline-transport Task 4: the relay's TLS forward never connects (#1570); slo-web-burn's
  2.5-second window misses Task 1's 3-second blip (#1791); flow-edge-timeouts: closed connections wait
  for the maximum lifetime (#1912). On Windows, slo-troubleshooting's Ticket 3 check sometimes finds
  no dashboard panel even when the fix is right; reset the lab and check again (#1990).
- An issue comment in the lab's Gitea doesn't start a workflow run (#1670).

**Linux, Telephony and Networking (from 0.2.0 and still open)**

- Linux: systemd-udevd runs in lab containers but can't make device nodes (#1898); sysstat collects
  every 10 minutes although it's switched off (#853).
- Telephony: a lab phone once stopped answering after about ten calls in a row (#682); a phone that
  offers every codec sends an INVITE too big for UDP and the call hangs (#868).
- MPLS with FRR: the LDP label table can keep entries it should drop (#232, #330). SR Linux: a link
  brought up with `labctl link up` was seen going down again a minute later, once (#564).
- Machine size: if you resized the VM yourself, PYITE may still show its old size (#961).

Report problems in the [GitHub issues](https://github.com/Meetostikku/pyite/issues), with the lab id and
the output of `labctl --version`. The [changelog](../CHANGELOG.md) lists every change.

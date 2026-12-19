# Changelog

All notable changes to PYITE are written down here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the version starts with 0, the labs,
the workbooks and the UI can still change between releases.

## [Unreleased]

### Added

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
  against a STARTTLS stripper), a DNS tunnelling lab (iodine and exfiltration, detected and stopped with an
  RPZ and an egress rule), a troubleshooting lab with three tickets, and a check-in. `pyite/host` gains
  ldns-tools, the BIND DNSSEC tools, Postfix, rspamd and iodine. New glossary terms: RRSIG, DNSKEY, NSEC,
  NSEC3, KSK, ZSK, CSK, CDS, CDNSKEY, DO, CD, EDNS, DKIM, DMARC, DANE, MTA-STS, ARC, SRS, RPZ and SPKI.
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
  behind a home router: signalling, one-way audio, keep-alives), `voip-qos` (DSCP marking and a trust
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
  what; an accounts series (passwd and shadow, password ageing, groups, sudo); a permissions series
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

- **VS Code extension:** the resource meter's hover bars drew their empty part as solid grey squares, so a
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
- **SR Linux** runs under Nokia's terms without a licence file, which limits its data path to 1000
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

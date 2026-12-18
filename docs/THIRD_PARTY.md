# Third-party software

What PYITE uses, and under which licence. PYITE's own code is Apache-2.0 and its learning content is
CC BY-SA 4.0 (`LICENSE`, `LICENSE-CONTENT.md`, `NOTICE`). Audited 2026-11-24; versions are the
ones pinned in the repo. Rows marked *check* should be confirmed against the upstream repository before
a public release.

**Everything is open source except the Nokia SR Linux image** (free to use, not open source). PYITE
doesn't ship that image: `scripts/install.sh` pulls it from Nokia's registry under Nokia's terms
(see "Nokia SR Linux: terms of use" below).
nmap was removed from the host image on 2026-11-24, because its licence (NPSL) isn't OSI-approved.

## Thank you

PYITE stands on open-source work. Thank you to the people behind:

- [FRRouting](https://frrouting.org/): the open-source routing suite in every lab.
- [Nokia SR Linux](https://learn.srlinux.dev/): free to use for learning (not open source), pulled
  from Nokia's registry under Nokia's terms.
- [containerlab](https://containerlab.dev/), [Docker](https://www.docker.com/) and the Linux kernel:
  the networks themselves.
- [Lima](https://lima-vm.io/) (with [QEMU](https://www.qemu.org/) on Linux) and
  [Multipass](https://canonical.com/multipass): the VM on each OS, running
  [Ubuntu](https://ubuntu.com/).
- [Edgeshark](https://edgeshark.siemens.io/), [Wireshark and tshark](https://www.wireshark.org/) and
  tcpdump: captures and decoding.
- [Alpine Linux](https://alpinelinux.org/) and its packages in the lab images, including iperf3, scapy,
  nftables, FreeRADIUS, Net-SNMP, chrony, linuxptp, strongSwan, WireGuard tools, dnsmasq, Unbound, NSD,
  Suricata, hostapd, Prometheus, Grafana, Ansible, OpenTofu, k3s, MetalLB, Traefik, HAProxy, gNMIc
  and StayRTR.
- [Debian](https://www.debian.org/) and [AlmaLinux](https://almalinux.org/): the servers in the Linux
  and cybersecurity labs, with systemd, Podman, OpenSCAP and the SCAP Security Guide among their packages.
- [Asterisk](https://www.asterisk.org/), [Kamailio](https://www.kamailio.org/), SIPp, pjproject and
  sngrep: the PBXs, proxies and phones in the telephony labs.
- The web UI's libraries: xterm.js, dockview, Cytoscape.js, Mermaid, KaTeX, marked and js-yaml.
- [Visual Studio Code](https://code.visualstudio.com/)'s extension API, which the PYITE extension is
  built on, and the containerlab extension for VS Code.

The tables below list each component with its version and licence.

## Web UI (shipped in `labctl/ui/vendor/`, served by the UI server)

PYITE runs with no internet connection after it is built (Gitea #955): the UI loads these from its own
server, never from a CDN. Each is an unchanged file from the package's npm tarball, with its licence
file next to it; `labctl/ui/vendor/README.md` has the tarballs' sha256 and `MANIFEST.sha256` every file's.

| Library | Version | Licence | Shipped in |
|---|---|---|---|
| xterm.js (`@xterm/xterm`) | 6.0.0 | MIT | `labctl/ui/vendor/xterm-6.0.0` |
| `@xterm/addon-fit` | 0.11.0 | MIT | `labctl/ui/vendor/xterm-addon-fit-0.11.0` |
| dockview-core | 8.8.3 | MIT | `labctl/ui/vendor/dockview-core-8.8.3` |
| Cytoscape.js | 3.30.2 | MIT | `labctl/ui/vendor/cytoscape-3.30.2` |
| Mermaid | 11.4.1 | MIT | `labctl/ui/vendor/mermaid-11.4.1` |
| KaTeX (JavaScript, CSS and its fonts) | 0.19.1 | MIT | `labctl/ui/vendor/katex-0.19.1` |
| marked | 12.0.2 | MIT | `labctl/ui/vendor/marked-12.0.2` |
| js-yaml | 4.1.0 | MIT | `labctl/ui/vendor/js-yaml-4.1.0` |

`mermaid.min.js` bundles Mermaid's own npm dependencies (d3, dagre-d3-es, DOMPurify, lodash-es and
others, listed in its `package.json`); the VS Code extension takes the same files from the server.

## labctl and scripts

| Component | Licence |
|---|---|
| Python 3 standard library | PSF-2.0 |
| PyYAML | MIT |

## The VS Code extension (`vscode/`)

The extension has no runtime dependencies of its own: `pyite.vsix` holds only PYITE's code (Apache-2.0).
It shows the web UI's pages, with the libraries listed above, from the PYITE server. Building it uses:

| Component | Licence |
|---|---|
| TypeScript | Apache-2.0 |
| `@vscode/vsce` (packages the `.vsix`) | MIT |
| `@types/vscode`, `@types/node` | MIT |

The extensions it works with, *Remote - SSH* and *Containerlab*, aren't part of PYITE: VS Code installs
them from its marketplace, under their own terms, when you press Install.

## The VM and lab tooling

| Component | Licence |
|---|---|
| Lima (VM on macOS and Linux) | Apache-2.0 |
| QEMU (Lima's VM engine on Linux) | GPL-2.0 (the emulator as a whole) |
| Multipass (VM on Windows) | GPL-3.0 |
| Ubuntu cloud image and its packages | various open-source licences (mostly GPL, LGPL, BSD, MIT) |
| Docker Engine (Moby) | Apache-2.0 |
| containerlab | BSD-3-Clause |
| Wireshark / tshark | GPL-2.0-or-later |
| tcpdump, libpcap | BSD-3-Clause |
| jq | MIT |
| curl | curl (MIT-style) |
| iproute2 | GPL-2.0 |
| Edgeshark: ghostwire 2.8.0, packetflix 1.0.1 (Siemens) | MIT |

## Lab container images

| Image | Licence | Built or pulled |
|---|---|---|
| `pyite/frr`: FRRouting 10.4.1 (`quay.io/frrouting/frr`) | GPL-2.0-or-later | built locally from `images/frr` |
| … plus lldpd, tcpdump, iperf3, jq, iputils, nftables, conntrack-tools (Alpine packages) | ISC, BSD-3-Clause, BSD-3-Clause, MIT, BSD/GPL, GPL-2.0, GPL-2.0 | |
| … openssh-server (with PAM), linux-pam, net-snmp, chrony (Alpine packages; management-plane labs, 2026-11-30) | BSD-style (OpenSSH), BSD-3-Clause, BSD-style (Net-SNMP), GPL-2.0 | |
| … pam_radius 3.0.0 (FreeRADIUS project), built from its release source | BSD-3-Clause | built in a stage of `images/frr` |
| … prometheus-node-exporter 1.8.0 (Alpine package, pinned; telemetry labs, 2026-12-01) | Apache-2.0 | |
| … dnsmasq (Alpine package; DHCP on the Internet big lab's BNGs, 2026-12-01) | GPL-2.0/3.0 | |
| … frr_exporter 1.12.0 (tynany/frr_exporter release binary, SHA-256 checked against the release's `sha256sums.txt`; telemetry labs, 2026-12-01) | MIT | downloaded in `images/frr` |
| `pyite/host`: Alpine Linux 3.20 base | various open-source licences | built locally from `images/host` |
| … bash, iproute2, iputils, traceroute, mtr, ethtool | GPL-3.0, GPL-2.0, BSD/GPL, GPL-2.0, GPL-2.0, GPL-2.0 | |
| … iperf3, iperf 2 | BSD-3-Clause, BSD-style (NCSA) | |
| … curl, bind-tools (dig), socat, lldpd, jq, tini | curl, MPL-2.0, GPL-2.0, ISC, MIT, MIT | |
| … python3, scapy | PSF-2.0, GPL-2.0 | |
| … ndisc6, dnsmasq, nsd, unbound | GPL-2.0, GPL-2.0/3.0, BSD-3-Clause, BSD-3-Clause | |
| … nftables, conntrack-tools, openssh-client, freeradius and freeradius-utils, net-snmp and net-snmp-tools, chrony (for IP services, 2026-11-27) | GPL-2.0, GPL-2.0, BSD-style (OpenSSH), GPL-2.0, BSD-style (Net-SNMP), GPL-2.0 | |
| … linuxptp 4.4 (ptp4l, pmc), built from the release source (sha256-checked) | GPL-2.0 | for the PTP lab |
| … prometheus 2.52.0 and pmacct 1.7.8 (pmbmpd BMP collector) (Alpine packages, pinned; telemetry labs, 2026-12-01) | Apache-2.0, GPL-2.0-or-later | |
| … postgresql16 and postgresql16-client (Alpine packages; real database replication in the big labs, 2026-12-01) | PostgreSQL Licence (MIT-style) | |
| … nginx and openssl (Alpine packages; the Internet big lab's CDN caches, 2026-12-01) | BSD-2-Clause, Apache-2.0 | |
| … ansible-core 2.17.0, opentofu 1.7.2, bind 9.18.49 (Alpine packages, pinned; infrastructure-as-code series `auto-iac-*`, 2026-12-06). OpenTofu is used instead of Terraform, whose licence (BSL 1.1) isn't open source | GPL-3.0-or-later, MPL-2.0, MPL-2.0 | |
| … OpenTofu provider `hashicorp/dns` 3.6.2, mirrored into `/usr/share/terraform/plugins` at image build (`tofu providers mirror`) | MPL-2.0 | downloaded from the OpenTofu registry in `images/host` |
| … hostapd 2.10-r6, wpa_supplicant 2.10-r11, freeradius-eap 3.0.27-r0, suricata 7.0.7-r0, rsyslog 8.2404.0-r0 (Alpine packages, pinned; network security track `security-*`: 802.1X authenticator and supplicant, PEAP for FreeRADIUS, an intrusion detection system, a syslog collector, 2026-12-06) | BSD-3-Clause, BSD-3-Clause, GPL-2.0-or-later, GPL-2.0-only, Apache-2.0 AND GPL-3.0-or-later AND LGPL-3.0-or-later | |
| … stayrtr (`rpki/stayrtr`) | BSD-3-Clause | copied in from upstream image |
| … gnmic (`ghcr.io/openconfig/gnmic` 0.49.0) | Apache-2.0 | copied in from upstream image |
| … grafana 11.0.8 and alertmanager 0.27.0 (Alpine 3.20 packages, `grafana~11.0`, `alertmanager~0.27`; observability series `auto-observability-*`, 2026-12-06) | AGPL-3.0-only, Apache-2.0 | installed by the series' `monitor.sh` when the lab starts, until `images/host` ships them |
| `pyite/docker` (platform-docker, 2026-12-06): `pyite/host` plus Docker Engine 27.5.1 static binaries (dockerd, containerd, runc, docker-proxy, docker-init, docker CLI) copied from `docker:27.5.1-dind` | Apache-2.0 | built locally from `images/docker` |
| … iptables, ip6tables, busybox-extras (httpd), util-linux-misc (lsns) (Alpine packages) | GPL-2.0, GPL-2.0, GPL-2.0, GPL-2.0-or-later | |
| `pyite/kube` (platform-kubernetes, 2026-12-06): `pyite/host` plus k3s v1.31.6+k3s1 binaries copied from `rancher/k3s:v1.31.6-k3s1` | Apache-2.0 | built locally from `images/kube` |
| `pyite/voip` (24-ip-telephony labs, 2026-12-11): `pyite/host` plus Alpine 3.20's Asterisk 20.9 (with its English and music-on-hold sounds, and `asterisk-srtp` for encrypted RTP, built on libsrtp 2.5), Kamailio 5.8, SIPp 3.7, sngrep 1.8 and sox; and `pjsua` built from pjproject 2.14.1's release source, with one local patch (`images/voip/pjsua-sips-contact.patch`: a `sips:` Contact when answering a `sips:` request, #905) | Asterisk, Kamailio, SIPp, pjproject: GPL-2.0; libsrtp: BSD-3-Clause; Asterisk sound prompts: CC BY-SA 3.0; sngrep: GPL-3.0; sox: GPL-2.0 / LGPL-2.1 | built locally from `images/voip` |
| `pyite/linux` (25-linux-shell and the other Linux modules, 2026-12-15): Debian 13 (`debian:13`) with systemd as process 1, D-Bus, man-db and the manual pages, GNU info, vim, nano, less, file, tree, bash-completion, procps, psmisc, sudo, acl, curl, iproute2, iputils, traceroute, tcpdump, BIND's dig, OpenBSD netcat and the OpenSSH client; for 25-linux-shell also bzip2, xz-utils, zstd and plocate; for 27-linux-systemd also cron, at and nginx (left disabled); for 31-linux-logs also rsyslog (left disabled), logrotate, sysstat, lsof and python3-minimal; for 33-linux-scripting also Git, ShellCheck and the OpenSSH server; for 34-linux-containers also Podman 5.4.2, crun, netavark, aardvark-dns, passt, uidmap, catatonit, dbus-user-session, fuse-overlayfs and the Distribution registry (`docker-registry` 2.8.3, left disabled), and one container image (next row) | Debian main archive (DFSG free software): systemd LGPL-2.1+; coreutils, findutils, grep, sed, tar, gzip, bash, info: GPL-3.0+; man-db GPL-2.0+; vim: Vim license (GPL-compatible); tcpdump, OpenSSH: BSD; cron: Paul Vixie's license, ISC and GPL-2.0+; at: GPL-2.0+ and GPL-3.0+; nginx: BSD-2-Clause; rsyslog: GPL-3.0+, LGPL-3.0+ and Apache-2.0; logrotate: GPL-2 and GPL-3+; sysstat: GPL-2.0+; lsof: Purdue license and others; python3-minimal: PSF-2.0; Git: GPL-2.0; ShellCheck: GPL-3.0; Podman, netavark, aardvark-dns, docker-registry: Apache-2.0; crun: GPL-2.0+ and LGPL-2.1+; passt: GPL-2.0+ and BSD-3-Clause; uidmap (shadow): BSD-3-Clause; catatonit: GPL-2.0+; fuse-overlayfs: GPL-2.0+; dbus-user-session: AFL-2.1 or GPL-2.0+; each package's terms are in `/usr/share/doc/<package>/copyright` in the image | built locally from `images/linux` |
| … Alpine Linux 3.20.10 container image (`docker.io/library/alpine:3.20`, pinned by its index digest `sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc`) at `/opt/pyite/images/alpine-3.20.tar`, the image 34-linux-containers runs in Podman and seeds the lab registry with; its packages: alpine-baselayout, alpine-keys, apk-tools, busybox 1.36.1, ca-certificates-bundle, libcrypto3 and libssl3 (OpenSSL 3.3.7), musl 1.2.5, musl-utils, scanelf, ssl_client, zlib 1.3.2 | GPL-2.0-only (busybox, apk-tools, alpine-baselayout, scanelf, ssl_client); MIT (musl, alpine-keys); Apache-2.0 (OpenSSL); MPL-2.0 and MIT (ca-certificates-bundle); Zlib; each package's `L:` line in `/lib/apk/db/installed` in the image | fetched with skopeo from Docker Hub when `images/linux` is built |
| … for 30-linux-networking (2026-12-15): NetworkManager, netplan.io, systemd-resolved and libnss-resolve, dnsmasq, chrony, nftables, conntrack (conntrack-tools), nginx, openssh-server, socat | NetworkManager GPL-2.0+ (libnm LGPL-2.1+); netplan GPL-3.0; systemd LGPL-2.1+; dnsmasq GPL-2.0 or GPL-3.0; chrony GPL-2.0; nftables GPL-2.0+; conntrack-tools GPL-2.0+; nginx BSD-2-Clause; OpenSSH BSD; socat GPL-2.0 with OpenSSL exception; terms in `/usr/share/doc/<package>/copyright` | built locally from `images/linux` |
| … for 28-linux-packages (2026-12-15): gnupg, apt-utils (apt-ftparchive), binutils; and, kept in the image as package files for the lab's offline repository (`/opt/pyite/pkg/debian`), Debian's jq, libjq1, libonig5, tree and hello | gnupg GPL-3.0+ (parts LGPL-2.1+, LGPL-3.0+ or GPL-2.0+); apt GPL-2.0+; binutils GPL-3.0+; jq and libjq1 MIT (documentation CC-BY-3.0); libonig5 (Oniguruma) BSD-2-Clause; tree GPL-2.0+; GNU hello GPL-3.0+; terms in each package's `copyright` file | built locally from `images/linux` |
| `pyite/linux-el` (30-linux-networking, 2026-12-15): AlmaLinux 10 (`almalinux:10`) with systemd as process 1, man-db and the manual pages, less, vim-minimal, nano, file, procps-ng, psmisc, sudo, acl, iproute, iputils, traceroute, tcpdump, bind-utils, nmap-ncat; for 30-linux-networking firewalld, nftables, nginx, openssh-server | AlmaLinux packages (rebuilt from Red Hat Enterprise Linux sources): systemd LGPL-2.1+; firewalld GPL-2.0+; nftables GPL-2.0; nginx BSD-2-Clause; OpenSSH BSD-3-Clause and others; nmap-ncat the Nmap license (LicenseRef-Nmap); each package's license is in `rpm -qi <package>` in the image | built locally from `images/linux-el` |
| … for 32-linux-security: rsync, GnuPG (gnupg), AppArmor (apparmor, apparmor-utils; 2026-12-16) | GPL-3.0+ (rsync), GPL-3.0+ (GnuPG), GPL-2.0 (AppArmor) | Debian main archive; built locally from `images/linux` |
| … for 36-cyber-hardening (2026-12-15): openscap-scanner and openscap-utils 1.4.6 (`oscap`, `autotailor`), scap-security-guide 0.1.82 (the SCAP content with the DISA STIG and PCI DSS profiles), ansible-core 2.16, kernel-core 6.12 (installed, never booted: the content's kernel rules need a kernel package), openssh-clients, python3, libxml2 (`xmllint`) | OpenSCAP LGPL-2.1-or-later; SCAP Security Guide BSD-3-Clause; ansible-core GPL-3.0-or-later and others; the Linux kernel GPL-2.0-only WITH Linux-syscall-note and others; libxml2 MIT; Python PSF; `rpm -qi <package>` in the image has each package's full license | built locally from `images/linux-el` |
| … for 28-linux-packages (2026-12-15): createrepo_c, dnf-plugins-core, rpm-build, rpm-sign, gnupg2; and, kept in the image as package files for the lab's offline repository (`/opt/pyite/pkg/el`), AlmaLinux's jq, oniguruma, tree and nmap-ncat, signed by AlmaLinux | createrepo_c, dnf-plugins-core, rpm-build and rpm-sign GPL-2.0-or-later; gnupg2 GPL-3.0-or-later with parts under LGPL-2.1+, LGPL-3.0+, CC0-1.0, CC-BY-4.0 and MIT; jq MIT and ASL 2.0 and CC-BY and GPLv3 (as its package states); oniguruma BSD-2-Clause; tree GPL-2.0-or-later AND LGPL-2.1-or-later; nmap-ncat the Nmap license (LicenseRef-Nmap); from `rpm -q --qf %{LICENSE}` | built locally from `images/linux-el` |
| `pyite/auto` (auto-python, 2026-12-17): `pyite/linux` (above) with, from Debian 13's main archive, Python 3.13 (python3, python3-venv), IPython 8.35.0 (ipython3), PyYAML 6.0.2, Jinja2 3.1.6, requests 2.32.3, lxml 5.4.0, Netmiko 4.5.0, ncclient 0.6.17, ruamel.yaml 0.18.10, colorama 0.4.6 and jq, and the Python packages they bring: paramiko 3.5.1, scp 0.15.0, textfsm 2.1.0, ntc-templates 3.5.0, pyserial 3.5, rich 13.9.4 and others (every one listed in `images/auto/lock.txt`) | Python: the PSF licence and the licences of its incorporated software; IPython BSD-3-Clause; PyYAML MIT; Jinja2 BSD-3-Clause; requests Apache-2.0; lxml BSD-3-Clause (one test file GPL-2.0+); Netmiko MIT (Expat; its bundled telnetlib the Python licence, its textfsm helpers Apache-2.0); ncclient Apache-2.0; ruamel.yaml MIT; colorama BSD-3-Clause; paramiko LGPL-2.1; scp LGPL-2.1+; textfsm Apache-2.0; ntc-templates Apache-2.0; pyserial the Python-style licence in its copyright file; rich MIT; jq MIT; from `/usr/share/doc/<package>/copyright` in the image | Debian main archive; built locally from `images/auto` |
| … in the venv `/opt/pyite/venv` (pip wheels from PyPI, pinned by version and sha256 in `images/auto/requirements.txt`): Nornir 3.6.1, nornir-netmiko 1.0.1, nornir-utils 0.3.0; pip 25.1.1 (the venv's own, from Debian's python3-pip-whl) | Apache-2.0, Apache-2.0, Apache-2.0; pip MIT; from each package's `METADATA` and `LICENSE` in `/opt/pyite/venv/lib/python3.13/site-packages/*.dist-info` | built locally from `images/auto` |
| … `rancher/mirrored-pause` 3.6, `rancher/mirrored-coredns-coredns` 1.12.0, `busybox` 1.36.1, fetched with skopeo (Alpine package) at image build | Apache-2.0, Apache-2.0, GPL-2.0, Apache-2.0 | saved as airgap tarballs in the image |
| … MetalLB v0.14.9 (`quay.io/metallb/controller`, `quay.io/metallb/speaker`) and Traefik v3.3.4 (`traefik`), fetched with skopeo at image build (platform-kubernetes-bgp-fabric, -ingress) | Apache-2.0, Apache-2.0, MIT | saved as airgap tarballs in the image |
| … MetalLB native manifest v0.14.9 and Kubernetes Gateway API v1.2.1 standard CRDs, fetched at image build to `/opt/pyite`; util-linux-misc (lsns, Alpine package) | Apache-2.0, Apache-2.0, GPL-2.0-or-later | |
| HAProxy 2.8 (Alpine package, in `pyite/host`; platform-cloud-vpc, 2026-12-06): the layer 7 load balancer with active health checks | GPL-2.0-or-later (LGPL-2.1 for its headers) | `images/host/Dockerfile` |
| strongSwan 5.9 (Alpine package, in `pyite/frr`; also platform-cloud-connect, 2026-12-06): charon IKEv2 daemon and swanctl for the site-to-site VPN | GPL-2.0-or-later | `images/frr/Dockerfile` |
| wireguard-tools 1.0.20210914 (`wg` only, Alpine package `wireguard-tools-wg`, in `pyite/frr`; 21-wan-vpn, which also uses strongSwan above for IPsec and DMVPN-style labs, 2026-12-06): configures the kernel's WireGuard interfaces | GPL-2.0 | `images/frr/Dockerfile` |
| iptables 1.8.10 and ip6tables (Alpine packages, nf_tables backend, in `pyite/frr`; fault drills that drop packets by rule, 2026-12-11) | GPL-2.0-or-later | `images/frr/Dockerfile` |
| Nokia SR Linux (`ghcr.io/nokia/srlinux` 25.10.1) | **proprietary, free to use** (Nokia licence) | pulled from Nokia's registry |

## Nokia SR Linux: terms of use (checked 2026-11-24)

What Nokia publishes about the free container image (`ghcr.io/nokia/srlinux`):

- It's free to download and run, with no registration, licence key or contract (README of
  github.com/nokia/srlinux-container-image; learn.srlinux.dev/get-started/lab/).
- Its stated purpose: "meant to be used in learning, demo, test and CI environments" (the same
  README). PYITE is a learning platform, so it's squarely within that.
- No EULA or terms-of-use document is published for the image. The GitHub repo is BSD-3-Clause, but
  the repo holds packaging scripts; it doesn't say the image binaries are BSD-3. The login banner
  says "Use it - Share it".
- Without a licence file (containerlab docs): the data path is limited to 1000 packets per second,
  and the `sr_linux` process restarts once a week. Chassis-based platform types need a licence.

**What PYITE does, and why it's on safe ground:** it doesn't ship or rehost the image; the installer
pulls it from Nokia's own public registry, which is how Nokia's and containerlab's docs say to get
it. PYITE uses it for learning, its stated purpose, and names Nokia only to describe it (no logos,
no implied endorsement). Every lab can also be taught with FRR.

**Where to ask Nokia first, in writing:** before PYITE is offered **commercially** (a paid course or
a hosted service), or before it **redistributes** the image (a prebuilt VM or image bundle). The
published material doesn't cover either. This is a reading of public pages, not legal advice.

## Notes for a public release

- PYITE builds its images locally and doesn't publish them. If it ever publishes `pyite/frr` or
  `pyite/host`, the GPL components need their corresponding source made available. Alpine and FRR
  publish theirs, so a pointer per package version is enough.
- SR Linux stays a pull-from-Nokia dependency. Every lab that needs it is also teachable with FRR,
  which keeps a fully open-source path open.
- Text-to-speech for Play lab must be open source (ROADMAP: Piper or Kokoro).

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
- The web UI's libraries: xterm.js, dockview, Cytoscape.js, Mermaid, marked and js-yaml.

The tables below list each component with its version and licence.

## Web UI (loaded from public CDNs, with pinned versions and integrity hashes)

| Library | Version | Licence |
|---|---|---|
| xterm.js (`@xterm/xterm`) | 6.0.0 | MIT |
| `@xterm/addon-fit` | 0.11.0 | MIT |
| dockview-core | 8.8.3 | MIT |
| Cytoscape.js | 3.30.2 | MIT |
| Mermaid | 11.4.1 | MIT |
| marked | 12.0.2 | MIT |
| js-yaml | 4.1.0 | MIT |

## labctl and scripts

| Component | Licence |
|---|---|
| Python 3 standard library | PSF-2.0 |
| PyYAML | MIT |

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
| … linuxptp 4.4 (ptp4l, pmc), from Alpine edge/testing, pinned | GPL-2.0 | for the PTP lab |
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
| `pyite/voip` (24-ip-telephony labs, 2026-12-11): `pyite/host` plus Alpine 3.20's Asterisk 20.9 (with its English and music-on-hold sounds), Kamailio 5.8, SIPp 3.7, sngrep 1.8 and sox; and `pjsua` built from pjproject 2.14.1's release source | Asterisk, Kamailio, SIPp, pjproject: GPL-2.0; Asterisk sound prompts: CC BY-SA 3.0; sngrep: GPL-3.0; sox: GPL-2.0 / LGPL-2.1 | built locally from `images/voip` |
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

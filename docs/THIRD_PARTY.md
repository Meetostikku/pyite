# Third-party software

What PYITE uses, and under which licence. PYITE's own code is Apache-2.0 and its learning content is
CC BY-SA 4.0 (`LICENSE`, `LICENSE-CONTENT.md`, `NOTICE`). Audited 2026-11-24; versions are the
ones pinned in the repo. Rows marked *check* should be confirmed against the upstream repository before
a public release.

**Everything is open source except the Nokia SR Linux image** (free to use, not open source). PYITE
doesn't ship that image: `scripts/install.sh` pulls it from Nokia's registry under Nokia's terms
(see "Nokia SR Linux: terms of use" below).
nmap was removed from the host image on 2026-11-24, because its licence (NPSL) isn't OSI-approved.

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
| Lima (VM on macOS) | Apache-2.0 |
| Ubuntu cloud image and its packages | various open-source licences (mostly GPL, LGPL, BSD, MIT) |
| Docker Engine (Moby) | Apache-2.0 |
| containerlab | BSD-3-Clause |
| Wireshark / tshark | GPL-2.0-or-later |
| tcpdump, libpcap | BSD-3-Clause |
| jq | MIT |
| curl | curl (MIT-style) |
| iproute2 | GPL-2.0 |
| Edgeshark: ghostwire 2.8.0, packetflix 1.0.1 (Siemens) | MIT (*check*) |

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
| … stayrtr (`rpki/stayrtr`) | BSD-3-Clause | copied in from upstream image |
| … gnmic (`ghcr.io/openconfig/gnmic` 0.49.0) | Apache-2.0 | copied in from upstream image |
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

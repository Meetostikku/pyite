# PYITE client/server node: a small multi-arch box for generating and receiving test traffic.
#   - listens on the TCP/UDP ports in $NF_LISTEN (default: 22,80,443 tcp + 53 udp) so ACL tests have targets
#   - iperf3 server, HTTP server, lldpd
#   - `nf-srv6` to act as an SRv6 source (H.Encaps with a SID list) and endpoint (End.DT4/DT6/DX4)
#   - `nf-traffic` for pings, web/DNS/iperf flows, port probes and a background "client mix"
#   - `stayrtr` (RPKI-to-router server, for origin validation labs), `gnmic` (gNMI client, for telemetry labs),
#     `iperf` 2 (multicast send/receive; iperf3 has no multicast), `ndisc6` (rdisc6/ndisc6 for IPv6 ND)
#     `dnsmasq` (DHCP), `nsd` (authoritative DNS) and `unbound` (recursive DNS) for the basics labs;
#     none of them is started by default
# Every input is pinned to what passed the release's full test run (by digest, version or checksum), and the
# last step checks the installed packages against lock.txt (images/pins/pyite-lockcheck). The base is Alpine
# 3.25 (#2758: 3.20 reached end of support in April 2026); the pinned versions below are 3.25's packages.
FROM rpki/stayrtr@sha256:b2d5a73be582fffcebbb3154ffaaea0329a1c3f93d079d5a34c6d374b66b9d18 AS stayrtr
# gnmic 0.49.0
FROM ghcr.io/openconfig/gnmic@sha256:4a1d89eec79f876ec5b774638ac7f77b57947576e936d6a8010952d1f66ba3b5 AS gnmic
# Gatus 5.38.0 (status page, IT operations): the project publishes no release binaries, so its static binary is
# copied from the official image (the multi-architecture index digest of twinproduction/gatus:v5.38.0)
FROM twinproduction/gatus@sha256:085ed63da963728965d00a3c78aa6167e3bf135218485b893201758e079e8415 AS gatus

# linuxptp (ptp4l, pmc, phc2sys...) for the PTP lab. Alpine doesn't package it in main or community and its testing repository
# changes daily, so it is built here from the 4.4 release source (checked by its sha256), as Alpine's own
# package builds it, into /usr/sbin.
# alpine 3.25.1 (the multi-architecture index digest)
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS linuxptp
ARG LINUXPTP=4.4 LINUXPTP_SHA256=61757bc0a58d789b8fcbdddf56c88a0230597184a70dcb2ac05b4c6b619f7d5c
RUN apk add --no-cache build-base linux-headers bsd-compat-headers curl && \
    curl -fsSL -o /tmp/linuxptp.tgz https://downloads.nwtime.org/linuxptp/linuxptp-$LINUXPTP.tgz && \
    echo "$LINUXPTP_SHA256  /tmp/linuxptp.tgz" | sha256sum -c - && tar -xzf /tmp/linuxptp.tgz -C /tmp && \
    cd /tmp/linuxptp-$LINUXPTP && make version=$LINUXPTP EXTRA_CFLAGS="-O2 -flto=auto" >/dev/null && \
    make prefix=/usr mandir=/usr/share/man DESTDIR=/out install >/dev/null

# alpine 3.25.1 (the multi-architecture index digest)
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
COPY --from=stayrtr /stayrtr /usr/local/bin/stayrtr
COPY --from=gnmic /app/gnmic /usr/local/bin/gnmic
# apk upgrade first: the 3.25.1 base image's own packages (busybox, ...) lag the 3.25 repository, and a later
# `apk add` in an image built FROM this one (busybox-extras in pyite/docker) would otherwise upgrade them there, so
# the two locks would disagree (test_image_pins). lock.txt pins the result like every other package.
# musl, musl-utils and sqlite-libs are named with their lock revisions (#2934): a build cache made before the repository moved
# kept the older ones in this layer; naming them changes the layer, so every runner rebuilds it to the lock.
RUN apk upgrade --no-cache && apk add --no-cache musl=1.2.6-r9 musl-utils=1.2.6-r9 sqlite-libs=3.54.1-r2 bash iproute2 iputils traceroute mtr iperf3 iperf curl tcpdump bind-tools \
    socat lldpd jq ethtool python3 py3-pip tini ndisc6 dnsmasq nsd unbound \
    nftables conntrack-tools openssh-client freeradius freeradius-utils net-snmp-tools net-snmp chrony && \
    printf 'scapy==2.8.0 --hash=sha256:abf855145ee829a42b2eb28983cd6a0a52b12a31d3f861cb7be36791195ed9aa\n' > /tmp/req.txt && \
    pip install --no-cache-dir --break-system-packages --require-hashes --only-binary :all: -r /tmp/req.txt && rm /tmp/req.txt
COPY --from=linuxptp /out/usr/ /usr/
# Telemetry collectors for the automation labs (auto-telemetry-frr), not started by default:
# Prometheus (scrapes exporters on a fixed interval) and pmacct's pmbmpd (a BGP Monitoring Protocol,
# BMP, collector that logs what a router streams to it as JSON).
RUN apk add --no-cache prometheus=3.13.5-r0 pmacct=1.7.9-r1
# PostgreSQL 18 for the big labs (big-three-data-centers): a primary in one data center streams its WAL to a
# standby in another, so the inter-DC flows carry a real database's replication. Not started by default.
RUN apk add --no-cache postgresql18 postgresql18-client
# nginx and openssl for the big Internet lab's CDN caches (big-the-internet): TLS for the anycast address,
# a cache in front of the origin. Not started by default.
RUN apk add --no-cache nginx openssl
# Infrastructure as code for the automation labs (auto-iac), not started by default: Ansible (ansible-core),
# OpenTofu (the open-source fork of Terraform, same HCL language) and BIND (named, a DNS server that takes
# RFC 2136 dynamic updates, which is the API OpenTofu's DNS provider drives). The one OpenTofu provider
# the labs use is mirrored into OpenTofu's implicit local mirror, so `tofu init` works offline.
RUN apk add --no-cache ansible-core=2.22.1-r0 opentofu=1.13.11-r0 bind=9.20.30-r1 && \
    mkdir -p /tmp/tofu-mirror && cd /tmp/tofu-mirror && \
    printf 'terraform {\n  required_providers {\n    dns = { source = "hashicorp/dns", version = "3.6.2" }\n  }\n}\n' > main.tf && \
    tofu providers mirror /usr/share/terraform/plugins && cd / && rm -rf /tmp/tofu-mirror
# Grafana and Alertmanager for the observability series (auto-observability-*), not started by default;
# Prometheus is above. Baked in so the labs work offline.
RUN apk add --no-cache 'grafana~12.4' 'alertmanager~0.35'
# HAProxy for the cloud load-balancer lab (platform-cloud-vpc-load-balancers), not started by default: a layer 7
# proxy with active HTTP health checks (nginx, above, has only passive ones).
RUN apk add --no-cache haproxy=3.4.11-r0
# Network security labs (labs/security), not started by default: hostapd (its wired driver is the
# 802.1X authenticator on a switch port), wpa_supplicant (the wired 802.1X client), freeradius-eap (the
# EAP module FreeRADIUS needs for PEAP), Suricata (an intrusion detection system on a mirrored port) and
# rsyslog (a syslog relay and central collector).
RUN apk add --no-cache hostapd=2.12.1-r0 wpa_supplicant=2.12.2-r0 freeradius-eap=3.0.27-r4 \
    suricata=8.0.8-r0 rsyslog=8.2610.0-r1
# 37-cyber-detect-respond (alert triage), not started by default: Loki with its ruler (a log store that alerts
# through Alertmanager, above), Grafana Alloy (ships log files to Loki; it replaces Promtail, which Grafana ended and
# Alpine 3.25 no longer packages, #2758), logcli (queries Loki from a shell), lnav (reads raw log files side by side
# in time order) and ulogd with its JSON output (writes the packets a firewall rule logs to NFLOG as one JSON line
# each). Loki and Alloy have their usage reporting off in the labs' configs.
RUN apk add --no-cache loki=3.7.10-r0 alloy=1.22.0-r0 loki-logcli=3.7.10-r0 lnav=0.14.1-r0 \
    ulogd=2.0.9-r0 ulogd-json=2.0.9-r0
# cyber-firewalls (firewalls in depth), not started by default: keepalived (VRRP, moves a firewall pair's virtual
# addresses to the backup when the active one fails; conntrackd, above, copies the connection table across),
# vsftpd and lftp (an FTP server and client for the connection-tracking helper part) and tftp-hpa (a TFTP client
# and in.tftpd, the other helper example). nftables, Suricata and ndisc6 are above.
RUN apk add --no-cache keepalived=2.4.3-r0 vsftpd=3.0.5-r3 lftp=4.9.3-r0 tftp-hpa=5.2-r7
# cyber-dns-email (DNS and email security), not started by default: ldns-tools (ldns-signzone signs the lab's root
# zone offline for NSD, ldns-walk walks an NSEC chain) and bind-dnssec-tools (dnssec-keygen, dnssec-verify,
# dnssec-dsfromkey, dnssec-settime beside BIND's dnssec-policy); Postfix (the two mail domains' MTAs) and rspamd
# (SPF, DKIM signing and checking, DMARC and ARC as one Postfix milter, no Redis needed for those; its map updates
# are off in the labs' configs) with rspamc (rspamd-client, shows a message's symbols); Valkey (the open-source
# Redis fork) for the DMARC aggregate reports, which rspamd keeps in Redis-compatible storage; iodine for the DNS
# tunnelling lab. BIND, NSD, Unbound and curl (the SMTP client) are above.
RUN apk add --no-cache ldns-tools=1.9.2-r0 bind-dnssec-tools=9.20.30-r1 postfix=3.11.8-r0 rspamd=4.3.0-r0 \
    rspamd-client=4.3.0-r0 valkey=9.2.2-r0 valkey-cli=9.2.2-r0 iodine=0.8.0-r2
# cyber-web (web applications and TLS), not started by default: Flask and SQLite for the PYITE Shop (ours,
# deliberately weak, never reachable outside the lab), step-ca and step-cli (an offline ACME certificate authority)
# and lego (the ACME client, which talks only to the lab's step-ca). nginx and openssl are above.
RUN apk add --no-cache py3-flask=3.1.3-r2 sqlite=3.54.1-r2 step-certificates=0.30.2-r5 step-cli=0.31.0-r1 lego=5.5.2-r2
# cyber-wireless, not started by default: iw (drives the simulated mac80211_hwsim radios: scan, monitor mode,
# channels), aircrack-ng (reads a captured WPA handshake in the lab) and wireless-regdb (the channel rules).
# hostapd, wpa_supplicant and FreeRADIUS are above.
RUN apk add --no-cache iw=6.17-r0 aircrack-ng=1.7-r5 wireless-regdb=2025.10.07-r0
# Observability labs (labs/obs-*), not started by default (#1517): nfdump (nfcapd collects NetFlow and IPFIX,
# nfdump reads the files), the Prometheus SNMP exporter (turns SNMP walks into metrics) and blackbox exporter
# (probes a service from outside: ICMP, TCP, HTTP, DNS; IT operations uses it too), rsyslog's TLS driver and
# its Elasticsearch output (omelasticsearch, which also writes to OpenSearch), and Sloth (generates SLO
# recording and burn-rate alert rules for Prometheus), the upstream release binary checked against the
# release's checksums.txt (its version and sha256 go into /opt/pyite/binaries.txt, lock.txt's "# bin" section).
# Prometheus, Alertmanager, Grafana, Loki and rsyslog are above.
ARG SLOTH_VERSION=0.16.0
ARG TARGETARCH
RUN apk add --no-cache nfdump=1.7.10-r0 prometheus-snmp-exporter=0.31.0-r1 prometheus-blackbox-exporter=0.28.0-r8 \
    rsyslog-gnutls=8.2610.0-r1 rsyslog-elasticsearch=8.2610.0-r1 && \
    case "${TARGETARCH:-$(apk --print-arch)}" in \
      amd64|x86_64) arch=amd64; sum=1cecaa50853abbb3669a928612b523df8174d258ea6f2a3c8f048e5fc5af90b2 ;; \
      arm64|aarch64) arch=arm64; sum=7b570c465df3cc997e744dfcfcea83c3559bba6b12f4d6165994925419cbb41c ;; \
      *) echo "no Sloth build for this architecture" >&2; exit 1 ;; \
    esac && \
    curl -fsSL -o /tmp/sloth https://github.com/slok/sloth/releases/download/v${SLOTH_VERSION}/sloth-linux-$arch && \
    echo "$sum  /tmp/sloth" | sha256sum -c - && install -m 755 /tmp/sloth /usr/local/bin/sloth && rm -f /tmp/sloth && \
    sloth version | grep -q "v$SLOTH_VERSION" && mkdir -p /opt/pyite && \
    echo "/usr/local/bin/sloth $SLOTH_VERSION $(sha256sum /usr/local/bin/sloth | cut -d' ' -f1)" > /opt/pyite/binaries.txt
# IT operations labs (labs/ops-*), not started by default: ntfy (a push notification server with a web app and a
# CLI, the pager's delivery: its release tarball checked by sha256 per architecture; Apache-2.0 or GPL-2.0, both
# licence files kept), Gatus (a status page with its own health checks and announcements, from the gatus stage
# above; its LICENSE from the same tag, by sha256), and two small programs of this project: pyite-pager (rotation,
# escalation and acknowledgement between Alertmanager and ntfy) and ops-probe (a customer's HTTP probe with
# Prometheus metrics). Their interface: docs/ITOPS_COMPONENTS.md. /etc/ntfy/server.yml.pyite is the offline ntfy config
# the labs copy (no upstream relay, no Firebase, no web push, no signup).
ARG NTFY_VERSION=2.38.4 GATUS_VERSION=5.38.0
COPY --from=gatus /gatus /usr/local/bin/gatus
RUN case "${TARGETARCH:-$(apk --print-arch)}" in \
      amd64|x86_64) arch=amd64; sum=067d17fda524519d44ed7b416739ee0e91ee6e6f35f1f403d66d0f9b42947ebe ;; \
      arm64|aarch64) arch=arm64; sum=1e381f852f231a08e6f989dc9a6c6450017bbc092bf53da4b915a4ee68a354a7 ;; \
      *) echo "no ntfy build for this architecture" >&2; exit 1 ;; \
    esac && mkdir /tmp/ntfy && cd /tmp/ntfy && \
    curl -fsSL -o ntfy.tgz "https://github.com/binwiederhier/ntfy/releases/download/v$NTFY_VERSION/ntfy_${NTFY_VERSION}_linux_$arch.tar.gz" && \
    curl -fsSL -o LICENSE.GPLv2 "https://raw.githubusercontent.com/binwiederhier/ntfy/v$NTFY_VERSION/LICENSE.GPLv2" && \
    curl -fsSL -o gatus-LICENSE "https://raw.githubusercontent.com/TwiN/gatus/v$GATUS_VERSION/LICENSE" && \
    printf '%s  %s\n' "$sum" ntfy.tgz 4e5a9c09473dfc6348286ad82fae8e851a476d7e53cedbed8c9f3bcb5a870469 LICENSE.GPLv2 \
      c95bae1d1ce0235ecccd3560b772ec1efb97f348a79f0fbe0a634f0c2ccefe2c gatus-LICENSE | sha256sum -c - && \
    tar -xzf ntfy.tgz && d=ntfy_${NTFY_VERSION}_linux_$arch && \
    echo "41c6b5205cdb17128b6d003732c48e1d1cdf1080160fc8ac8dc9d992dd8dc398  $d/LICENSE" | sha256sum -c - && \
    install -m 755 $d/ntfy /usr/local/bin/ntfy && install -D -m 644 $d/LICENSE /usr/share/doc/ntfy/LICENSE && \
    install -m 644 LICENSE.GPLv2 /usr/share/doc/ntfy/LICENSE.GPLv2 && \
    install -D -m 644 gatus-LICENSE /usr/share/doc/gatus/LICENSE && cd / && rm -rf /tmp/ntfy && \
    ntfy --help >/dev/null && ntfy serve --help 2>&1 | grep -q -- '--upstream-base-url' && \
    ntfy --version 2>&1 | grep -qx "ntfy version $NTFY_VERSION" && \
    echo "/usr/local/bin/ntfy $NTFY_VERSION $(sha256sum /usr/local/bin/ntfy | cut -d' ' -f1)" >> /opt/pyite/binaries.txt && \
    echo "/usr/local/bin/gatus $GATUS_VERSION $(sha256sum /usr/local/bin/gatus | cut -d' ' -f1)" >> /opt/pyite/binaries.txt
COPY ntfy-server.yml /etc/ntfy/server.yml.pyite
COPY pyite-pager ops-probe /usr/local/bin/
RUN chmod 755 /usr/local/bin/pyite-pager /usr/local/bin/ops-probe && \
    ops-probe --target shop=http://192.0.2.1/healthz --check && \
    printf 'people: {you: {topic: page-you}}\nrotation: {cycle: {minutes: 5, people: [you]}}\n' > /tmp/p.yaml && \
    pyite-pager check -c /tmp/p.yaml && rm /tmp/p.yaml
COPY nf-traffic nf-services nf-links nf-srv6 /usr/local/bin/
RUN chmod +x /usr/local/bin/nf-*
# Cloud networking: the cloudsync node agent (stdlib Python; identical to images/auto/cloudsync/pyite-cloudsync-agent)
COPY pyite-cloudsync-agent /usr/local/bin/pyite-cloudsync-agent
RUN chmod 755 /usr/local/bin/pyite-cloudsync-agent
ENV NF_LISTEN="tcp:22,tcp:80,tcp:443,udp:53"
# tini as PID 1 reaps processes orphaned when a test is stopped
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/local/bin/nf-services"]
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt

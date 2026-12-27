# pyite/linux: a Debian server with systemd as process 1, for the Linux modules (labs/linux-*).
#   - systemd runs in the lab container as on a server: systemctl, journalctl, unit files, timers, services
#   - man pages, info pages and /usr/share/doc are installed (the full debian image, not -slim, which strips them)
#   - the PYITE host helper nf-links runs after containerlab attaches the links, as on pyite/host
# Each Linux module adds the packages its labs need below, one RUN per module, so modules don't conflict.
# Built by scripts/install.sh. Every package is from Debian's main archive (DFSG free software); the one container
# image inside it (for 34-linux-containers) is fetched in the stage below.

# 34-linux-containers: the image the labs run in Podman, fetched when this image is built, pinned by its digest, so
# a lab never pulls from the internet: a lab node loads it from /opt/pyite/images and pushes it to the lab registry.
# alpine 3.20.10 (the multi-architecture index digest; skopeo picks this build's architecture).
# Debian's packages come from snapshot.debian.org at one fixed time (DEBIAN_SNAPSHOT, the time the release's
# known-good image was built), so every build installs the same versions; lock.txt lists them and the last step
# checks them. The image's own sources file is put back at the end, so a lab node shows Debian's usual sources.
ARG DEBIAN_SNAPSHOT=20261217T050000Z
# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2 AS container-images
ARG DEBIAN_SNAPSHOT
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot
ARG ALPINE=docker.io/library/alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
RUN apt-get update && apt-get install -y --no-install-recommends skopeo ca-certificates && \
    mkdir -p /out && \
    skopeo copy --override-os linux --override-arch "$(dpkg --print-architecture)" \
      "docker://$ALPINE" docker-archive:/out/alpine-3.20.tar:docker.io/library/alpine:3.20

# cyber-web: libModSecurity 3.0.18 and its nginx connector 1.0.5, built from their release tarballs (checked by
# sha256). Debian 13's libmodsecurity3 (3.0.14-1+deb13u2) carries the fixes up to upstream 3.0.16's CVEs, not the 26
# advisories fixed in 3.0.17 and 3.0.18, and OWASP CRS 4.25 needs 3.0.16 or later (it fails to load on 3.0.14).
# The connector is built as a dynamic module against the nginx source of Debian's nginx version with --with-compat,
# as Debian's nginx is, so it loads into Debian's nginx. With libxml2 and YAJL (CRS reads XML and JSON bodies).
# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2 AS modsecurity
ARG DEBIAN_SNAPSHOT
ARG MODSEC=3.0.18 MODSEC_SHA256=971e764a456c5b8da431026cfc7bd879d972e25d446e199920722433bdf3f920
ARG CONNECTOR=1.0.5 CONNECTOR_SHA256=eb603f1e30c54121ce8eeb26c2d398e4d94f020a0a19cfbe77434fa95e22dd23
ARG NGINX=1.26.3 NGINX_SHA256=69ee2b237744036e61d24b836668aad3040dda461fe6f570f1787eab570c75aa
RUN sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot
RUN apt-get update && apt-get install -y --no-install-recommends build-essential pkgconf curl ca-certificates \
      libpcre2-dev libxml2-dev libyajl-dev zlib1g-dev libssl-dev && \
    cd /tmp && \
    curl -fsSL -o modsec.tgz https://github.com/owasp-modsecurity/ModSecurity/releases/download/v$MODSEC/modsecurity-v$MODSEC.tar.gz && \
    curl -fsSL -o connector.tgz https://github.com/owasp-modsecurity/ModSecurity-nginx/releases/download/v$CONNECTOR/ModSecurity-nginx-v$CONNECTOR.tar.gz && \
    curl -fsSL -o nginx.tgz https://nginx.org/download/nginx-$NGINX.tar.gz && \
    printf '%s  %s\n' "$MODSEC_SHA256" modsec.tgz "$CONNECTOR_SHA256" connector.tgz "$NGINX_SHA256" nginx.tgz | sha256sum -c - && \
    tar -xzf modsec.tgz && tar -xzf connector.tgz && tar -xzf nginx.tgz && \
    cd /tmp/modsecurity-v$MODSEC && \
    ./configure --prefix=/usr/local --with-pcre2 --with-libxml --with-yajl --without-curl --without-lua \
      --without-lmdb --without-ssdeep --without-maxmind --without-geoip --disable-static --disable-examples >/dev/null && \
    make -j"$(nproc)" >/dev/null && make install DESTDIR=/out >/dev/null && make install >/dev/null && \
    rm -rf /out/usr/local/include /out/usr/local/lib/pkgconfig /out/usr/local/lib/*.la && \
    mkdir -p /out/etc/nginx /out/usr/lib/nginx/modules && \
    sed -e 's|^SecAuditLog /var/log/modsec_audit.log|SecAuditLog /var/log/nginx/modsec_audit.log|' \
      modsecurity.conf-recommended > /out/etc/nginx/modsecurity.conf && \
    grep -q '^SecAuditLog /var/log/nginx/modsec_audit.log' /out/etc/nginx/modsecurity.conf && \
    cp unicode.mapping /out/etc/nginx/ && \
    cd /tmp/nginx-$NGINX && \
    MODSECURITY_INC=/usr/local/include MODSECURITY_LIB=/usr/local/lib \
      ./configure --with-compat --add-dynamic-module=/tmp/ModSecurity-nginx-v$CONNECTOR >/dev/null && \
    make modules >/dev/null && cp objs/ngx_http_modsecurity_module.so /out/usr/lib/nginx/modules/ && \
    strip /out/usr/lib/nginx/modules/ngx_http_modsecurity_module.so /out/usr/local/lib/libmodsecurity.so.3.*

# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2
ARG DEBIAN_SNAPSHOT
ENV container=docker DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot

# The base: systemd, the documentation, the shell tools and the network tools every Linux lab uses.
RUN apt-get update && apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus libpam-systemd \
      man-db manpages info less vim nano file tree bash-completion \
      procps psmisc sudo acl ca-certificates curl \
      iproute2 iputils-ping traceroute tcpdump bind9-dnsutils netcat-openbsd openssh-client && \
    rm -rf /var/lib/apt/lists/*

# 25-linux-shell: archives and compressors (gzip, bzip2, xz and zstd side by side), locate.
RUN apt-get update && apt-get install -y --no-install-recommends \
      bzip2 xz-utils zstd plocate && \
    rm -rf /var/lib/apt/lists/*

# 30-linux-networking: the tools that configure a host's network (NetworkManager, netplan with systemd-networkd),
# name resolution (systemd-resolved and its NSS module, dnsmasq as the lab's DNS server), time (chrony), the host
# firewall (nftables, and conntrack to list its connection tracking table), a reverse proxy (nginx), an SSH server to protect, and socat for small lab services.
# Every service is left disabled: the module's labs start the ones they teach. chrony runs with -x (never steer
# the clock): a lab container shares the VM's kernel and so its clock. systemd-udev-trigger stays masked: it
# would replay every device of the VM.
RUN apt-get update && apt-get install -y --no-install-recommends \
      network-manager netplan.io systemd-resolved libnss-resolve dnsmasq chrony nftables conntrack nginx openssh-server socat && \
    systemctl disable NetworkManager.service systemd-resolved.service dnsmasq.service chrony.service \
      nftables.service nginx.service ssh.service && \
    sed -i 's/^DAEMON_OPTS=.*/DAEMON_OPTS="-F 1 -x"/' /etc/default/chrony && \
    systemctl mask systemd-udev-trigger.service && \
    rm -rf /var/lib/apt/lists/*

# 27-linux-systemd: cron and at beside systemd timers, and nginx as a packaged service to start, enable and stop.
# nginx is left disabled, so no other module's lab node listens on port 80 unless its lab starts it.
RUN apt-get update && apt-get install -y --no-install-recommends \
      cron at nginx && \
    systemctl disable nginx.service && \
    rm -rf /var/lib/apt/lists/*

# 31-linux-logs: rsyslog beside the journal, logrotate, sysstat (iostat, pidstat), lsof,
# and python3-minimal for the io lab's reportd (a Python script that calls fsync).
# rsyslog is left disabled, so no other module's lab node writes /var/log/syslog unless its lab starts it.
# imklog is off: /proc/kmsg is the shared VM's kernel log, and reading it is destructive (proc(5), syslog(2)).
# $FileGroup root, not adm: the VM's AppArmor profile for /usr/sbin/rsyslogd also confines the container's rsyslogd
# and denies it chown, so a file it must chown to adm stays empty (Gitea #837).
RUN apt-get update && apt-get install -y --no-install-recommends \
      rsyslog logrotate sysstat lsof python3-minimal && \
    systemctl disable rsyslog.service && \
    sed -i -e 's/^module(load="imklog")/#&/' -e 's/^\$FileGroup adm$/$FileGroup root/' /etc/rsyslog.conf && \
    grep -q '^#module(load="imklog")' /etc/rsyslog.conf && grep -q '^\$FileGroup root$' /etc/rsyslog.conf && \
    rm -rf /var/lib/apt/lists/*

# Observability (obs-logs): rsyslog's GnuTLS driver, so a relay forwards syslog over TLS (RFC 5425) (#1517).
RUN apt-get update && apt-get install -y --no-install-recommends rsyslog-gnutls && \
    rm -rf /var/lib/apt/lists/*

# 33-linux-scripting: Git and ShellCheck; the OpenSSH server for cloning over SSH, disabled here (a lab starts it).
RUN apt-get update && apt-get install -y --no-install-recommends \
      git shellcheck openssh-server && \
    systemctl disable ssh.service && \
    rm -rf /var/lib/apt/lists/*

# 32-linux-security: rsync for copying over SSH, GnuPG, and the AppArmor tools (the OpenSSH server is above).
# apparmor.service stays disabled: it would load /etc/apparmor.d into the VM's kernel. A lab that teaches AppArmor
# enables pyite-apparmor.service instead, which gives the node a policy namespace of its own and removes it at a
# clean shutdown; labctl removes those of nodes destroyed without one (images/linux/pyite-apparmor; Gitea #837, #871).
RUN apt-get update && apt-get install -y --no-install-recommends \
      rsync gnupg apparmor apparmor-utils && \
    systemctl disable apparmor.service && \
    rm -rf /var/lib/apt/lists/*
COPY pyite-apparmor /usr/local/sbin/pyite-apparmor
COPY pyite-apparmor.service /etc/systemd/system/pyite-apparmor.service
RUN chmod 755 /usr/local/sbin/pyite-apparmor
# 34-linux-containers: Podman (rootful and rootless) with crun, netavark and aardvark-dns (container networks; netavark
# writes its rules with nft, from the 30 block), passt (rootless networking), uidmap (newuidmap for rootless user
# namespaces), catatonit (podman run --init), dbus-user-session (a user's systemd needs its own bus, or rootless
# Podman falls back to cgroupfs and ignores --memory), fuse-overlayfs (the kernel's overlay can't stack on the node's
# own overlayfs root, so Podman's storage mounts its layers through FUSE: "'overlay' is not supported over overlayfs,
# a mount_program is required" without it), and docker-registry (the lab's registry). docker-registry is left
# disabled: the lab that runs a registry starts it.
RUN apt-get update && apt-get install -y --no-install-recommends \
      podman crun netavark aardvark-dns passt uidmap catatonit dbus-user-session fuse-overlayfs docker-registry && \
    systemctl disable docker-registry.service && \
    rm -rf /var/lib/apt/lists/*
COPY --from=container-images /out/ /opt/pyite/images/
# 28-linux-packages: the labs run offline, so a small set of Debian's own packages is downloaded here into
# /opt/pyite/pkg/debian (jq with its two libraries, tree, hello) for a lab node to serve as a repository. gnupg
# signs the lab's repositories, apt-utils (apt-ftparchive) writes their index files, binutils (readelf) shows what
# a program needs from its shared libraries. dpkg-deb, which builds the lab's own packages, is part of dpkg.
RUN apt-get update && apt-get install -y --no-install-recommends gnupg apt-utils binutils && \
    mkdir -p /opt/pyite/pkg/debian && cd /opt/pyite/pkg/debian && \
    chown _apt /opt/pyite/pkg/debian && apt-get download jq libjq1 libonig5 tree hello && chown -R root: . && \
    rm -rf /var/lib/apt/lists/*
# 28-linux-packages, reading-flatpak: Flatpak and OSTree, and a tiny offline Flatpak repository made by
# pyite-flatpak-repo (a runtime that is one static shell, and two apps that ship the same libpng16 file), so a lab node can show
# deduplication and a small update with no internet (#1250). No remote is added: the lab adds the local one.
COPY --chmod=0755 pyite-flatpak-repo /usr/local/sbin/pyite-flatpak-repo
RUN apt-get update && apt-get install -y --no-install-recommends flatpak ostree libpng16-16t64 busybox-static && \
    rm -rf /var/lib/apt/lists/* && pyite-flatpak-repo build
# 29-linux-storage: partitioning (fdisk, gdisk, parted), file systems (XFS, VFAT), LVM, NFS, autofs, iostat.
# Every unit these enable is turned off: an NFS server in every Linux lab would load the VM's nfsd
# in its kernel. The storage labs start what they use. A container has no udev,
# so LVM makes its own device nodes (lvm.conf udev_sync, udev_rules) and runs no monitoring or polling daemon.
RUN apt-get update && apt-get install -y --no-install-recommends \
      fdisk gdisk parted e2fsprogs xfsprogs dosfstools lvm2 thin-provisioning-tools nfs-kernel-server nfs-common autofs sysstat lsof && \
    rm -rf /var/lib/apt/lists/* && \
    systemctl disable autofs.service blk-availability.service fsidd.service lvm2-monitor.service nfs-blkmap.service \
      nfs-server.service rpcbind.service rpcbind.socket dm-event.socket lvm2-lvmpolld.socket sysstat.service \
      sysstat-collect.timer sysstat-rotate.timer sysstat-summary.timer xfs_scrub_all.timer && \
    sed -i 's/^\(\s*\)# udev_sync = 1/\1udev_sync = 0/; s/^\(\s*\)# udev_rules = 1/\1udev_rules = 0/; s/^\(\s*\)# monitoring = 1/\1monitoring = 0/; s/^\(\s*\)# use_lvmpolld = 1/\1use_lvmpolld = 0/' /etc/lvm/lvm.conf
# Linux area review (Dec 25): mdadm (software RAID on the storage labs' loop disks), cryptsetup (LUKS on them), ufw
# with iptables (ufw writes its rules through iptables, here the nft back end), fail2ban with python3-systemd (it
# reads sshd's failed logins from the journal), and pam_pwquality with pwscore and cracklib's dictionary. pwquality's
# PAM profile is turned off again (pam-auth-update), so no other lab's passwords are checked until a lab turns it on.
# Every unit they bring is off: mdadm's monitor and check timers would act on md devices of the VM's kernel, which
# every lab shares; the labs that teach ufw and fail2ban start them.
RUN apt-get update && apt-get install -y --no-install-recommends \
      mdadm cryptsetup ufw iptables fail2ban python3-systemd \
      libpam-pwquality libpwquality-tools cracklib-runtime && \
    rm -rf /var/lib/apt/lists/* && \
    pam-auth-update --package --disable pwquality && ! grep -q pam_pwquality /etc/pam.d/common-password && \
    systemctl disable ufw.service fail2ban.service && \
    for u in $(systemctl list-unit-files --no-legend 'mdmonitor*' 'mdcheck*' | awk '{print $1}'); do systemctl mask "$u"; done
# pyite-disks: a storage lab's disks, made from image files in a folder named after the container (labctl
# releases what is attached to that folder when the lab stops, Gitea #846), with the VM's own disks taken out of
# the container's /dev, and partition nodes kept in step (no udev in a container). Off unless a lab starts it.
COPY pyite-disks /usr/local/sbin/pyite-disks
RUN chmod 755 /usr/local/sbin/pyite-disks && \
    printf '[Unit]\nDescription=Partition nodes for the lab disks (pyite-disks sync)\n\n[Service]\nExecStart=/usr/local/sbin/pyite-disks watch\n' \
      > /etc/systemd/system/pyite-disks.service

# 37-cyber-detect-respond: sshpass (the lab attacker's password guessing against an SSH server) and jq (reading
# the JSON the incident labs collect as evidence).
RUN apt-get update && apt-get install -y --no-install-recommends sshpass jq && \
    rm -rf /var/lib/apt/lists/*

# cyber-web: nginx as a web application firewall: libModSecurity 3.0.18 and its nginx module (built in the stage
# above), with the libraries they need (YAJL for JSON bodies; libxml2 and PCRE2 come with the base), and the OWASP
# Core Rule Set 4.25 LTS (the release tarball, checked by sha256) in /usr/share/modsecurity-crs4, baked in so the
# labs never download rules. testssl.sh (command testssl) checks a TLS endpoint from the outside. nginx stays
# disabled (the 30 block); modsecurity.conf is upstream's recommended file (DetectionOnly); the module is loaded
# by modules-enabled, the rules only where a lab's server block says modsecurity on.
ARG CRS=4.25.2 CRS_SHA256=a2d4b2a5bb4f397f7e40d4e22d0346350706a5f17c1cfefc09e8b9740e00d87e
COPY --from=modsecurity /out/ /
RUN apt-get update && apt-get install -y --no-install-recommends libyajl2 libxml2 libpcre2-8-0 testssl.sh && \
    ldconfig && \
    printf 'load_module modules/ngx_http_modsecurity_module.so;\n' > /etc/nginx/modules-enabled/50-mod-http-modsecurity.conf && \
    printf '%s\n' 'include modsecurity.conf' '# OWASP CRS 4 (a lab copies crs-setup.conf.example to /etc/nginx/crs-setup.conf):' \
      '#include crs-setup.conf' '#include /usr/share/modsecurity-crs4/rules/*.conf' > /etc/nginx/modsecurity_includes.conf && \
    curl -fsSL -o /tmp/crs.tgz https://github.com/coreruleset/coreruleset/releases/download/v$CRS/coreruleset-$CRS-minimal.tar.gz && \
    echo "$CRS_SHA256  /tmp/crs.tgz" | sha256sum -c - && mkdir -p /usr/share/modsecurity-crs4 && \
    tar -xzf /tmp/crs.tgz -C /usr/share/modsecurity-crs4 --strip-components=1 --no-same-owner && rm /tmp/crs.tgz && \
    nginx -t 2>&1 | grep -q 'test is successful' && \
    rm -rf /var/lib/apt/lists/*

# A lab container has no consoles and loads no kernel modules (the VM's kernel is shared): mask the units that
# would fail on that, so `systemctl is-system-running` says "running" and `systemctl --failed` is empty.
RUN systemctl mask systemd-modules-load.service getty@tty1.service console-getty.service \
      systemd-firstboot.service systemd-remount-fs.service sys-kernel-config.mount && \
    mandb -q 2>/dev/null; true

# A lab container shares the VM's kernel, and only net.* settings are per network namespace: kernel.*, vm.*
# and fs.* written at boot would change the whole VM for every lab (Gitea #835). So every vendor file in
# /usr/lib/sysctl.d is overridden by a file of the same name in /etc/sysctl.d (sysctl.d(5)) that keeps only its
# net.* lines. This block comes after every package block, so it covers the files they install.
# scripts/ci/check-linux-image.sh boots the image and checks it (run it in the VM after changing this file).
RUN for f in /usr/lib/sysctl.d/*.conf; do \
      n=$(basename "$f"); \
      { echo "# pyite: only the net.* lines of $f; the other keys are the VM's own (images/linux/Dockerfile)"; \
        grep -E '^[[:space:]]*-?net[.]' "$f" || true; } > "/etc/sysctl.d/$n"; \
    done

# Every lab node must be its own machine, not a copy of the one this image was built on: no machine ID and no SSH
# host keys in the image (Gitea #839, #838). An empty /etc/machine-id makes systemd generate a new ID at every boot
# without counting it as a first boot, which would apply the presets and re-enable the services the module blocks
# disable (machine-id(5)). Debian's sshd-keygen.service makes the host keys, but only on a first boot: the drop-in
# lifts that condition, and ssh-keygen -A makes only the keys that are missing. Keep this after the package blocks.
RUN : > /etc/machine-id && ln -sf /etc/machine-id /var/lib/dbus/machine-id && \
    rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub && \
    if [ -f /usr/lib/systemd/system/sshd-keygen.service ]; then \
      mkdir -p /etc/systemd/system/sshd-keygen.service.d && \
      printf '%s\n' '[Unit]' '# pyite: every boot, not only the first (images/linux/Dockerfile, Gitea #838)' \
        'ConditionFirstBoot=' 'ConditionPathIsReadWrite=/etc/ssh' 'ConditionPathIsSymbolicLink=!/etc/ssh' \
        > /etc/systemd/system/sshd-keygen.service.d/pyite.conf && \
      systemctl enable sshd-keygen.service; \
    fi

COPY nf-links /usr/local/bin/nf-links
# pyite-init runs the lab's /pyite-init.sh from init.scope once systemd is up (the node's exec: line; Gitea #852)
COPY pyite-init /usr/local/bin/pyite-init
RUN chmod +x /usr/local/bin/nf-links /usr/local/bin/pyite-init
# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
# systemd stops cleanly on SIGRTMIN+3 (systemd(1), "Signals")
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]

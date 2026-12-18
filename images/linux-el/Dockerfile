# pyite/linux-el: a Red Hat family server (AlmaLinux 10, built from the same sources as Red Hat Enterprise Linux 10)
# with systemd as process 1, for the Linux modules' labs on the Red Hat tools (dnf, rpm, firewalld).
#   - systemd runs in the lab container as on a server: systemctl, journalctl, unit files, services
#   - man pages are kept for what is installed here (the base image installs without them: tsflags=nodocs)
#   - the PYITE host helper nf-links runs after containerlab attaches the links, as on pyite/host and pyite/linux
# Each Linux module adds the packages its labs need below, one RUN per module, so modules don't conflict.
# Built by scripts/install.sh. Every package is from AlmaLinux's BaseOS and AppStream repositories.
# AlmaLinux 10.3 (the multi-architecture index digest). Its packages come from the 10.3 repositories only (on
# AlmaLinux's vault once 10.4 is out), and dnf's versionlock plugin holds every package to its version in lock.txt,
# so every build installs the versions that passed the release's tests; the last step checks them.
FROM almalinux@sha256:ccf217024b3d5e268cc208d1edb384a1edee6359370cf6ea1ecbc42254e57375
ENV container=docker LANG=C.UTF-8
COPY lock.txt /etc/pyite-lock.txt
RUN cd /etc/yum.repos.d && cp almalinux-baseos.repo almalinux-baseos.repo.pyite && \
    cp almalinux-appstream.repo almalinux-appstream.repo.pyite && \
    sed -i -e 's|^mirrorlist=|#mirrorlist=|' \
      -e 's|^# *baseurl=https://repo.almalinux.org/almalinux/\$releasever/\(.*\)|baseurl=https://repo.almalinux.org/almalinux/10.3/\1\n        https://vault.almalinux.org/10.3/\1|' \
      almalinux-baseos.repo almalinux-appstream.repo && \
    grep -q '^baseurl=https://repo.almalinux.org/almalinux/10.3/BaseOS/' almalinux-baseos.repo && \
    grep -q '^baseurl=https://repo.almalinux.org/almalinux/10.3/AppStream/' almalinux-appstream.repo && \
    v=$(sed -n 's/^python3-dnf-plugins-core-//p' /etc/pyite-lock.txt) && [ -n "$v" ] && \
    dnf -y -q install "python3-dnf-plugin-versionlock-$v" && \
    grep -v -e '^#' -e '^gpg-pubkey-' /etc/pyite-lock.txt | xargs dnf -q versionlock add >/dev/null && \
    dnf clean all

# The base: systemd, the documentation tools, the shell tools and the network tools every lab uses.
RUN dnf -y --setopt=tsflags= install \
      systemd man-db man-pages less vim-minimal nano file procps-ng psmisc sudo acl \
      iproute iputils traceroute tcpdump bind-utils nmap-ncat && \
    dnf clean all

# 30-linux-networking: firewalld (with its nftables backend) in front of a web server (nginx) and an SSH server.
# firewalld starts at boot, as on a fresh Red Hat family install; nginx and sshd are left for the labs to start.
RUN dnf -y --setopt=tsflags= install firewalld nftables nginx openssh-server && \
    systemctl enable firewalld.service && systemctl disable nginx.service sshd.service && \
    dnf clean all

# 36-cyber-hardening: the OpenSCAP scanner and its tools (autotailor), the SCAP Security Guide content with the
# DISA STIG and PCI DSS profiles, ansible-core to run the playbooks the scanner writes, and xmllint to read results.
# kernel-core is installed but never boots (a lab node runs on the VM's kernel): the content applies its kernel,
# audit and boot rules only to a system with a kernel package, as a real server has (about 186 MB). It also brings
# systemd-udev, and with it systemd-sysctl.service, which the mask below keeps from running (Gitea #874).
RUN dnf -y --setopt=tsflags= --setopt=install_weak_deps=False install \
      openscap-scanner openscap-utils scap-security-guide ansible-core kernel-core openssh-clients python3 libxml2 && \
    dnf clean all

# 28-linux-packages: the labs run offline, so a few of AlmaLinux's own packages (signed by AlmaLinux) are
# downloaded here into /opt/pyite/pkg/el for a lab node to serve as a repository. createrepo_c writes repository
# metadata, dnf-plugins-core adds dnf download, rpm-build and rpm-sign with gnupg2 build and sign the lab's own
# packages. dnf and rpm themselves are part of the base image.
RUN dnf -y --setopt=tsflags= install createrepo_c dnf-plugins-core rpm-build rpm-sign gnupg2 && \
    mkdir -p /opt/pyite/pkg/el && dnf download --destdir /opt/pyite/pkg/el jq-1.7.1-13.el10_3 oniguruma-6.9.9-7.el10 tree-2.1.0-8.el10 nmap-ncat-7.92-5.el10 && \
    dnf clean all

# A lab container has no consoles and loads no kernel modules (the VM's kernel is shared): mask the units that
# would fail on that, so `systemctl is-system-running` says "running" and `systemctl --failed` is empty.
# systemd-sysctl.service is masked too: a lab node shares the VM's kernel, and AlmaLinux's /usr/lib/sysctl.d sets
# kernel.*, vm.* and fs.* keys, which at boot would change the whole VM for every lab (Gitea #835, #874). The files
# stay, so a scanner still reads what the vendor configures; nothing applies them.
RUN systemctl mask systemd-modules-load.service getty@tty1.service console-getty.service \
      systemd-firstboot.service systemd-remount-fs.service sys-kernel-config.mount systemd-udev-trigger.service \
      systemd-sysctl.service && \
    (mandb -q 2>/dev/null; true)

COPY nf-links /usr/local/bin/nf-links
# pyite-init runs the lab's /pyite-init.sh from init.scope once systemd is up (the node's exec: line; Gitea #852)
COPY pyite-init /usr/local/bin/pyite-init
RUN chmod +x /usr/local/bin/nf-links /usr/local/bin/pyite-init
# the last steps: the version locks and the repository pins come off (a lab node shows AlmaLinux's own
# repository files), and the installed packages must match lock.txt
RUN dnf -q versionlock clear && dnf -y -q remove python3-dnf-plugin-versionlock && dnf clean all && \
    rm /etc/pyite-lock.txt && cd /etc/yum.repos.d && \
    mv almalinux-baseos.repo.pyite almalinux-baseos.repo && mv almalinux-appstream.repo.pyite almalinux-appstream.repo
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
# systemd stops cleanly on SIGRTMIN+3 (systemd(1), "Signals")
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]

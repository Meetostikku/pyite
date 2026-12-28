# pyite/vmguest: a lab node that boots a full Linux virtual machine (AlmaLinux 9.9) with QEMU, for content a
# container on the PYITE VM's own kernel can't show: SELinux, a real boot, kernel modules (ADR-0019).
#   - the node's process is `pyite-vm start`: QEMU with KVM when the PYITE VM has /dev/kvm (nested virtualization),
#     else QEMU's software emulation (TCG, about 2 minutes to boot)
#   - the guest boots from a throwaway overlay on the read-only base image below, with a NoCloud seed made at start
#   - the guest's only network is QEMU's user network with restrict=on: no route out, one forward from the node's
#     127.0.0.1:2222 to the guest's SSH (pyite-vm ssh, pyite-vm root)
# Built by scripts/install.sh. QEMU, its firmware and tools are from Debian's main archive (DFSG free software). The
# guest image is AlmaLinux's GenericCloud image (open source), fetched here at build time and checked by sha256;
# a lab never downloads anything (#955).
ARG DEBIAN_SNAPSHOT=20261217T050000Z

# The guest image: a dated file name (never -latest), from AlmaLinux's repository, or its vault once 9.10 is out.
# sha256 from upstream's CHECKSUM file (repo.almalinux.org/almalinux/9/cloud/<arch>/images/CHECKSUM, Dec 20 2026).
# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2 AS guest-image
ARG TARGETARCH
ARG ALMA=9.9 ALMA_BUILD=20261130
ARG ALMA_SHA256_arm64=8ca1c56cf119a8ace6e3cd2cbde42b9e71de6c60a2dd973ccce522137c00a0a2
ARG ALMA_SHA256_amd64=8d1aefbea25472d141055c2aa0a9da383fae2a948d676de8a689b47f74c1ee5b
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
RUN set -e; case "$TARGETARCH" in arm64) a=aarch64 s=$ALMA_SHA256_arm64 ;; amd64) a=x86_64 s=$ALMA_SHA256_amd64 ;; \
      *) echo "pyite/vmguest: no guest image for $TARGETARCH"; exit 1 ;; esac; \
    f="AlmaLinux-9-GenericCloud-$ALMA-$ALMA_BUILD.$a.qcow2"; mkdir -p /out; \
    for u in "https://repo.almalinux.org/almalinux/9/cloud/$a/images/$f" "https://vault.almalinux.org/$ALMA/cloud/$a/images/$f"; do \
      if curl -fsSL --retry 3 -o /out/base.qcow2 "$u" \
         && echo "$s  /out/base.qcow2" | sha256sum -c --quiet -; then echo "guest image: $f"; exit 0; fi; \
      rm -f /out/base.qcow2; \
    done; echo "pyite/vmguest: could not fetch $f with sha256 $s"; exit 1

# The guest's own packages for the SELinux reading (#1309): httpd (a service with its own SELinux domain, httpd_t),
# policycoreutils-python-utils (semanage, audit2allow) and setools-console (sesearch, seinfo), installed into the
# image with virt-customize (libguestfs, GPL/LGPL) from AlmaLinux's repositories at build time, then relabelled
# for SELinux. The versions installed are kept next to the image (guest-packages.txt). The tools run QEMU, with
# KVM when the build has it and software emulation when it doesn't (a few minutes).
# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2 AS guest-packages
ARG DEBIAN_SNAPSHOT TARGETARCH
RUN sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot && \
    apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libguestfs-tools ipxe-qemu "linux-image-$TARGETARCH" && \
    apt-get remove -y passt && rm -rf /var/lib/apt/lists/*
COPY --from=guest-image /out/base.qcow2 /out/base.qcow2
# passt (removed above) can't start in a build container; without it libguestfs uses QEMU's own user network
RUN LIBGUESTFS_BACKEND=direct virt-customize -a /out/base.qcow2 --network \
      --install httpd,policycoreutils-python-utils,setools-console \
      --run-command 'rpm -q httpd policycoreutils-python-utils setools-console selinux-policy-targeted > /root/guest-packages.txt && dnf clean all' \
      --selinux-relabel && \
    LIBGUESTFS_BACKEND=direct virt-cat -a /out/base.qcow2 /root/guest-packages.txt > /out/guest-packages.txt && \
    cat /out/guest-packages.txt && grep -q '^httpd-' /out/guest-packages.txt

# debian 13 (the multi-architecture index digest)
FROM debian@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2
ARG DEBIAN_SNAPSHOT TARGETARCH
ENV LANG=C.UTF-8
COPY lock.txt /etc/pyite-lock.txt
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot
# QEMU for this architecture and its UEFI firmware, qemu-img (the overlay), genisoimage (the NoCloud seed),
# the SSH client (pyite-vm ssh), socat (the serial console), and the shell tools a node's own shell uses.
RUN set -e; case "$TARGETARCH" in arm64) q="qemu-system-arm qemu-efi-aarch64" ;; amd64) q="qemu-system-x86 ovmf" ;; esac; \
    apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      $q qemu-utils genisoimage openssh-client socat procps iproute2 less && \
    rm -rf /var/lib/apt/lists/*
# libvirt (LGPL-2.1+): virsh drives a QEMU domain inside the node, for the virtual-machine reading's domain
# lifecycle (define, start, suspend, shutdown, undefine; #1252). Only the QEMU driver and the client are installed,
# and libvirtd isn't started: a lab runs `libvirtd -d` itself. A container has no machine cgroup or private
# namespaces for libvirt to make, so QEMU runs as root with them turned off (qemu.conf below).
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libvirt-daemon libvirt-daemon-driver-qemu libvirt-clients && \
    rm -rf /var/lib/apt/lists/* && \
    printf '# PYITE: libvirt inside a lab container (images/vmguest/Dockerfile)\ncgroup_controllers = [ ]\nnamespaces = [ ]\nuser = "root"\ngroup = "root"\nsecurity_driver = "none"\n' \
      >> /etc/libvirt/qemu.conf
# read-only: every guest boots from its own overlay on it
COPY --from=guest-packages --chmod=0444 /out/base.qcow2 /out/guest-packages.txt /var/lib/pyite-vm/
COPY --chmod=0755 pyite-vm /usr/local/bin/pyite-vm
# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
CMD ["pyite-vm", "start"]

# pyite/auto: the controller node of the automation modules (labs/auto-python and later), the machine a learner
# writes and runs Python on to read and change the lab's routers.
#   - everything pyite/linux has (systemd as process 1, nf-links, pyite-init, Git, OpenSSH, man pages): a lab node
#     uses it as a pyite/linux node (group: host, exec: [pyite-init], configs/<node>.sh bound to /pyite-init.sh)
#   - Python 3.13 with requests, PyYAML, Jinja2, lxml, Netmiko, ncclient, IPython (Debian packages) and
#     Nornir 3 with nornir-netmiko and nornir-utils (pip, hashed wheels), plus jq and curl
#   - a venv at /opt/pyite/venv whose python is the `python3` (and `python`) of every shell (see below)
# Built by scripts/install.sh after pyite/linux.
#
# Inputs, each pinned:
#   - FROM pyite/linux:latest, the local image install.sh builds just before this one (itself pinned by digest and
#     DEBIAN_SNAPSHOT, with its own lock)
#   - Debian's packages from snapshot.debian.org at DEBIAN_SNAPSHOT, the same time as images/linux/Dockerfile (keep
#     the two equal, or a package both install moves); lock.txt lists every package and the last step checks it
#   - the pip packages in requirements.txt: what Debian 13 doesn't package, every line a pure-Python wheel pinned by
#     version and sha256, installed with --require-hashes --only-binary :all: (no source build, no unhashed file)
#
# Why the venv sees Debian's packages (--system-site-packages): Debian packages first. Netmiko, ncclient, lxml,
# PyYAML, Jinja2, requests and their own dependencies (paramiko, cryptography, textfsm, ntc-templates...) come from
# Debian, built and security-patched by Debian and listed by dpkg in lock.txt; the venv holds only the three Nornir
# packages Debian lacks, and lock.txt's "# pip" section lists exactly those (pip list --local). A venv holding
# everything itself would carry a second copy of each of them, with C-extension wheels (lxml, cryptography, bcrypt)
# from PyPI instead of Debian, and Debian's ipython3 and python3 would then see other versions than the venv.
# PATH: /opt/pyite/venv/bin comes first for docker exec and labctl exec (ENV PATH below, which pyite-init and the
# node's /pyite-init.sh inherit), for login shells (/etc/profile.d/pyite-venv.sh, after Debian's /etc/profile resets
# PATH), for `ssh node command` (/etc/environment, read by pam_env) and for sudo (secure_path). systemd services
# keep systemd's own PATH: a lab unit names /opt/pyite/venv/bin/python3 itself.
ARG DEBIAN_SNAPSHOT=20261217T050000Z
FROM pyite/linux:latest
ARG DEBIAN_SNAPSHOT
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot

# auto-python: Python with venv (python3-venv brings the pip wheel the venv starts with), IPython, the libraries
# the labs use, and jq (curl is in pyite/linux). colorama and ruamel.yaml are for the Nornir packages from pip.
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-venv ipython3 python3-yaml python3-jinja2 python3-requests python3-lxml \
      python3-netmiko python3-ncclient python3-ruamel.yaml python3-colorama jq && \
    rm -rf /var/lib/apt/lists/*

COPY requirements.txt /opt/pyite/requirements.txt
# --no-deps: each wheel's dependencies are Debian's (requirements.txt names them), and pip's resolver can't be
# given Debian's set as it is: Debian's own metadata doesn't agree with itself (ntc-templates 3.5.0 asks for
# textfsm < 2.0 where Debian ships 2.1.0, its pynacl names cffi where Debian ships the cffi backend only), so pip
# would fetch an unhashed textfsm from PyPI. pyite-venv-check then checks that the venv's own packages have every
# requirement they declare (pip check, keeping only the lines about them).
COPY pyite-venv-check /usr/local/bin/pyite-venv-check
RUN python3 -m venv --system-site-packages /opt/pyite/venv && \
    /opt/pyite/venv/bin/python -m pip install --no-cache-dir --disable-pip-version-check --no-deps \
      --require-hashes --only-binary :all: -r /opt/pyite/requirements.txt && \
    chmod 755 /usr/local/bin/pyite-venv-check && pyite-venv-check && \
    printf '#!/bin/sh\n# IPython with the venv'"'"'s python, so it sees Nornir (images/auto/Dockerfile)\nexec /opt/pyite/venv/bin/python -m IPython "$@"\n' \
      > /opt/pyite/venv/bin/ipython3 && chmod 755 /opt/pyite/venv/bin/ipython3 && \
    ln -s ipython3 /opt/pyite/venv/bin/ipython
ENV PATH=/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
COPY pyite-venv.sh /etc/profile.d/pyite-venv.sh
RUN echo 'PATH="/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"' >> /etc/environment && \
    printf '# pyite/auto: the venv first for sudo too (images/auto/Dockerfile)\nDefaults secure_path="/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n' \
      > /etc/sudoers.d/pyite-venv && chmod 440 /etc/sudoers.d/pyite-venv && visudo -cq
COPY offline-check.sh /opt/pyite/offline-check.sh
RUN chmod 755 /opt/pyite/offline-check.sh && /opt/pyite/offline-check.sh

# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]

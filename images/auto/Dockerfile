# pyite/auto: the controller node of the automation modules (labs/auto-python and later), the machine a learner
# writes and runs Python on to read and change the lab's routers.
#   - everything pyite/linux has (systemd as process 1, nf-links, pyite-init, Git, OpenSSH, man pages): a lab node
#     uses it as a pyite/linux node (group: host, exec: [pyite-init], configs/<node>.sh bound to /pyite-init.sh)
#   - Python 3.13 with requests, PyYAML, Jinja2, lxml, Netmiko, ncclient, IPython (Debian packages) and
#     Nornir 3 with nornir-netmiko and nornir-utils (pip, hashed wheels), plus jq and curl
#   - a venv at /opt/pyite/venv whose python is the `python3` (and `python`) of every shell (see below)
#   - for auto-gitops, auto-ansible and auto-sot: ansible-core, ansible-lint, yamllint and pytest (Debian), pynetbox
#     and pre-commit (pip, hashed wheels), the Ansible collections of collections.txt (Galaxy tarballs by sha256, installed
#     offline), OpenTofu with the providers of tofu-check/ in a filesystem mirror (/opt/pyite/tofu-mirror), and the
#     Gitea server and Gitea runner (release binaries by sha256 per architecture) with a disabled gitea.service and
#     a `git` system user: a lab's node named `git` runs Gitea this way
#   - AWS_ENDPOINT_URL=http://api:5000 for every shell (ENV, /etc/environment, /etc/profile.d/pyite-venv.sh, sudo's
#     env_keep): a lab has no internet, and its api node runs moto, which stands in for AWS. The AWS SDKs (OpenTofu's
#     AWS provider, boto3, the aws CLI) send every service's requests to that one address, so a service a lab's
#     provider `endpoints {}` block leaves out still reaches moto instead of hanging on the real AWS (#1630). An
#     explicit endpoint (a lab's `endpoints {}`, cloudsync's boto3 endpoint_url) wins over the variable
# Built by scripts/install.sh after pyite/linux.
#
# Inputs, each pinned:
#   - FROM pyite/linux:latest, the local image install.sh builds just before this one (itself pinned by digest and
#     DEBIAN_SNAPSHOT, with its own lock)
#   - Debian's packages from snapshot.debian.org at DEBIAN_SNAPSHOT, the same time as images/linux/Dockerfile (keep
#     the two equal, or a package both install moves); lock.txt lists every package and the last step checks it
#   - the pip packages in requirements.txt: what Debian 13 doesn't package, every line a pure-Python wheel pinned by
#     version and sha256, installed with --require-hashes --only-binary :all: (no source build, no unhashed file)
#   - the Galaxy tarballs in collections.txt, each by sha256 (lock.txt's "# galaxy" section lists what is installed)
#   - OpenTofu, Gitea and the Gitea runner: release files by version and sha256 per architecture (below); each binary,
#     its version and its sha256 go into /opt/pyite/binaries.txt, which lock.txt's "# bin" section checks
#   - the OpenTofu providers: tofu-check/.terraform.lock.hcl (`tofu providers lock` for linux_amd64 and linux_arm64)
#     fixes each version and its hashes; `tofu providers mirror` keeps to it, and every zip it fetched must have its
#     sha256 among the lock's zh: hashes (lock.txt's "# tofu" section). Change a version in tofu-check/versions.tf,
#     then in that folder: tofu providers lock -platform=linux_amd64 -platform=linux_arm64 (a machine with internet)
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
# The collection tarballs kept on this machine (Gitea #2015): install.sh passes its cache as the named context
# "galaxy", which replaces this empty stage. A builder that passes no context gets this empty stage, and every
# tarball comes from Galaxy as before.
FROM scratch AS galaxy

FROM pyite/linux:latest
ARG DEBIAN_SNAPSHOT
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot

# auto-python: Python with venv (python3-venv brings the pip wheel the venv starts with), IPython, the libraries
# the labs use, and jq (curl is in pyite/linux). colorama and ruamel.yaml are for the Nornir packages from pip,
# packaging for pynetbox, cfgv, identify and virtualenv for pre-commit; flask through urllib3 for moto and boto3
# (requirements.txt, Cloud networking).
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-venv ipython3 python3-yaml python3-jinja2 python3-requests python3-lxml \
      python3-netmiko python3-ncclient python3-ruamel.yaml python3-colorama python3-packaging \
      python3-cfgv python3-identify python3-virtualenv jq \
      python3-flask python3-flask-cors python3-werkzeug python3-responses python3-dateutil python3-cryptography \
      python3-xmltodict python3-jmespath python3-urllib3 && \
    rm -rf /var/lib/apt/lists/*

COPY requirements.txt /opt/pyite/requirements.txt
# --no-deps: each wheel's dependencies are Debian's (requirements.txt names them), and pip's resolver can't be
# given Debian's set as it is: Debian's own metadata doesn't agree with itself (ntc-templates 3.5.0 asks for
# textfsm < 2.0 where Debian ships 2.1.0, its pynacl names cffi where Debian ships the cffi backend only), so pip
# would fetch an unhashed textfsm from PyPI. pyite-venv-check then checks that the venv's own packages have every
# requirement they declare (pip check, keeping only the lines about them).
COPY pyite-venv-check /usr/local/bin/pyite-venv-check
# moto-patches/: small fixes to moto 5.2.7 that the Cloud networking labs need (Gitea #1518, #1576, #1581, #1672, #1848; user, Dec 23: carried
# here, not reported upstream), applied to the installed wheel with git apply, which fails the build if moto
# changed under them: recheck each on every moto bump (offline-check.sh tests each).
COPY moto-patches /tmp/moto-patches
RUN python3 -m venv --system-site-packages /opt/pyite/venv && \
    /opt/pyite/venv/bin/python -m pip install --no-cache-dir --disable-pip-version-check --no-deps \
      --require-hashes --only-binary :all: -r /opt/pyite/requirements.txt && \
    chmod 755 /usr/local/bin/pyite-venv-check && pyite-venv-check && \
    cd "$(/opt/pyite/venv/bin/python -c 'import sysconfig; print(sysconfig.get_path("purelib"))')" && \
    for p in /tmp/moto-patches/*.patch; do git apply --verbose "$p" || exit 1; done && cd / && rm -rf /tmp/moto-patches && \
    printf '#!/bin/sh\n# IPython with the venv'"'"'s python, so it sees Nornir (images/auto/Dockerfile)\nexec /opt/pyite/venv/bin/python -m IPython "$@"\n' \
      > /opt/pyite/venv/bin/ipython3 && chmod 755 /opt/pyite/venv/bin/ipython3 && \
    ln -s ipython3 /opt/pyite/venv/bin/ipython
COPY tofu.rc /etc/pyite/tofu.rc
ENV PATH=/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    TF_CLI_CONFIG_FILE=/etc/pyite/tofu.rc \
    AWS_ENDPOINT_URL=http://api:5000
COPY pyite-venv.sh /etc/profile.d/pyite-venv.sh
RUN printf '%s\n' 'PATH="/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"' \
      'TF_CLI_CONFIG_FILE="/etc/pyite/tofu.rc"' 'AWS_ENDPOINT_URL="http://api:5000"' >> /etc/environment && \
    printf '# pyite/auto: the venv first for sudo too (images/auto/Dockerfile)\nDefaults secure_path="/opt/pyite/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\nDefaults env_keep += "TF_CLI_CONFIG_FILE AWS_ENDPOINT_URL"\n' \
      > /etc/sudoers.d/pyite-venv && chmod 440 /etc/sudoers.d/pyite-venv && visudo -cq

# auto-gitops, auto-ansible, auto-sot: Ansible and the tools around it, from Debian 13. ansible-core runs the
# playbooks; ansible-lint and yamllint check them; pre-commit runs those checks before each commit (labs use only
# `repo: local` hooks with `language: system`, so it never fetches a hook); pytest runs tests; git-filter-repo
# rewrites a repository's history (auto-gitops: taking a leaked secret out of every commit). The python3-* packages
# are what the collections' plugins import: netaddr (ansible.utils' ipaddr filters), jmespath (json_query), xmltodict
# (ansible.utils' XML filters), passlib (password_hash, Python 3.13 has no crypt module), pytz (netbox.netbox).
# pre-commit itself is a pip wheel (requirements.txt): Debian's pre-commit depends on Debian's nodeenv, which pulls
# in GCC, G++ and the C headers to build Node.js; its own dependencies (cfgv, identify, virtualenv) are Debian's,
# installed in the first step with the venv's other dependencies.
RUN apt-get update && apt-get install -y --no-install-recommends \
      ansible-core ansible-lint yamllint python3-pytest git-filter-repo \
      python3-netaddr python3-jmespath python3-xmltodict python3-passlib python3-pytz && \
    rm -rf /var/lib/apt/lists/*
# Debian's tools start with /usr/bin/python3, which can't see the venv (pynetbox, Nornir). The venv's bin holds a
# wrapper for each that runs it with the venv's python instead, so a playbook's implicit localhost, whose Python is
# the one that runs ansible-playbook, imports pynetbox for netbox.netbox, and a test run by pytest imports Nornir.
# The ansible-lint wrapper adds --offline: no installing of a project's requirements.yml from Galaxy, no download
# of newer JSON schemas (Debian already patched out its check for a newer ansible-lint).
RUN for t in ansible ansible-config ansible-console ansible-doc ansible-galaxy ansible-inventory ansible-playbook \
        ansible-pull ansible-vault ansible-lint pytest; do \
      test -f /usr/bin/$t && head -n 1 /usr/bin/$t | grep -q '/usr/bin/python3' || { echo "/usr/bin/$t: not a python3 script" >&2; exit 1; }; \
      x=; [ "$t" = ansible-lint ] && x=' --offline'; \
      printf '#!/bin/sh\n# %s with the venv'"'"'s python, so it sees the venv'"'"'s packages (images/auto/Dockerfile)\nexec /opt/pyite/venv/bin/python /usr/bin/%s%s "$@"\n' \
        "$t" "$t" "$x" > /opt/pyite/venv/bin/$t && chmod 755 /opt/pyite/venv/bin/$t; \
    done

# auto-ansible: Ansible's apt module needs python3-apt on the host it manages, and the lab's pyite/linux nodes have
# none. Debian's own .deb files of it (and the two packages it needs that pyite/linux lacks) join jq, tree and hello in
# /opt/pyite/pkg/debian (images/linux/Dockerfile), the folder a lab's controller serves as its APT repository.
RUN apt-get update && cd /opt/pyite/pkg/debian && chown _apt . && \
    apt-get download python3-apt python-apt-common distro-info-data && chown -R root: . && \
    ls python3-apt_*.deb python-apt-common_*.deb distro-info-data_*.deb && \
    rm -rf /var/lib/apt/lists/*

# The Ansible collections by sha256, installed offline into the system-wide collections path. Each tarball comes from
# this machine's cache (the "galaxy" context) when it has the file, otherwise from Galaxy; collection-check.sh accepts
# the tarball only if its sha256 is the line's Galaxy hash or its second hash (the GitHub-tag build, Gitea #2015).
COPY collections.txt collection-check.sh /opt/pyite/
RUN --mount=type=bind,from=galaxy,target=/galaxy \
    mkdir /tmp/collections && cd /tmp/collections && \
    grep -v '^#' /opt/pyite/collections.txt | while read -r f sum alt _; do \
      if [ -f "/galaxy/$f" ]; then cp "/galaxy/$f" "$f"; \
      else curl -fsSL -o "$f" "https://galaxy.ansible.com/api/v3/plugin/ansible/content/published/collections/artifacts/$f" || exit 1; fi; \
      sh /opt/pyite/collection-check.sh "$f" "$sum" "$alt" || { echo "$f: sha256 is neither hash in collections.txt" >&2; exit 1; }; \
      echo "$f"; \
    done > CHECKED && [ "$(wc -l < CHECKED)" = "$(grep -vc '^#' /opt/pyite/collections.txt)" ] && \
    ansible-galaxy collection install --offline -p /usr/share/ansible/collections ./*.tar.gz && \
    cd / && rm -rf /tmp/collections /root/.ansible

# OpenTofu, Gitea and the Gitea runner (Gitea's Actions runner, once called act_runner: `act_runner` names it too):
# release files checked by sha256 (OpenTofu's tofu_VERSION_SHA256SUMS, Gitea's .xz.sha256 files, checked against the
# downloads), with their LICENSE files from the same release tags.
ARG TOFU_VERSION=1.13.12
ARG GITEA_VERSION=28.5.0
ARG GITEA_RUNNER_VERSION=6.2.1
ARG TARGETARCH
RUN case "${TARGETARCH:-$(dpkg --print-architecture)}" in \
      amd64) a=amd64; tofu=febcebe26ebe2929634b30af516666aa37ca41a96d327c05282180e3f135eaa7; \
        gitea=8acbab92d1a01ddb256898d361377423d5a2da6b937845f5d5b192a28eead023; \
        runner=33bc8cbfa9ae8f509f82c9a998000d041bb6e6d735dc444955739321957e297a ;; \
      arm64) a=arm64; tofu=527353c62e14b9204064511e0b41edf01891e920f4ae916bf729513ac850ddc1; \
        gitea=c2806f479d41556798d35ed75da2207b6d764a8421b12e940a5314bb6e9465b3; \
        runner=fa221a0a64e56acabec12f6c1037509e9b4501f5d2709a4cf5cb882005e4a0ce ;; \
      *) echo "no OpenTofu, Gitea or runner build for this architecture" >&2; exit 1 ;; \
    esac && \
    mkdir /tmp/bin && cd /tmp/bin && \
    curl -fsSL -o tofu.tar.gz "https://github.com/opentofu/opentofu/releases/download/v$TOFU_VERSION/tofu_${TOFU_VERSION}_linux_$a.tar.gz" && \
    curl -fsSL -o gitea.xz "https://github.com/go-gitea/gitea/releases/download/v$GITEA_VERSION/gitea-$GITEA_VERSION-linux-$a.xz" && \
    curl -fsSL -o runner.xz "https://gitea.com/gitea/runner/releases/download/v$GITEA_RUNNER_VERSION/gitea-runner-$GITEA_RUNNER_VERSION-linux-$a.xz" && \
    curl -fsSL -o gitea-LICENSE "https://raw.githubusercontent.com/go-gitea/gitea/v$GITEA_VERSION/LICENSE" && \
    curl -fsSL -o runner-LICENSE "https://gitea.com/gitea/runner/raw/tag/v$GITEA_RUNNER_VERSION/LICENSE" && \
    printf '%s  %s\n' "$tofu" tofu.tar.gz "$gitea" gitea.xz "$runner" runner.xz \
      ed2f10a9d78b8c6c9ef33f1420d0eb266981891caf2f15d630553f02dc60d3ae gitea-LICENSE \
      9a785a6826eaeab1f4961761070b40cf46696b958e8abc6c4d53dd93824be0de runner-LICENSE | sha256sum -c - && \
    mkdir tofu && tar -xzf tofu.tar.gz -C tofu && install -m 755 tofu/tofu /usr/local/bin/tofu && \
    install -D -m 644 tofu/LICENSE /usr/share/doc/opentofu/LICENSE && \
    xz -dc gitea.xz > /usr/local/bin/gitea && xz -dc runner.xz > /usr/local/bin/gitea-runner && \
    chmod 755 /usr/local/bin/gitea /usr/local/bin/gitea-runner && ln -s gitea-runner /usr/local/bin/act_runner && \
    install -D -m 644 gitea-LICENSE /usr/share/doc/gitea/LICENSE && \
    install -D -m 644 runner-LICENSE /usr/share/doc/gitea-runner/LICENSE && \
    tofu version | head -n 1 | grep -qx "OpenTofu v$TOFU_VERSION" && \
    gitea --version | grep -q "^gitea version $GITEA_VERSION " && \
    gitea-runner --version | grep -qx "gitea-runner version v$GITEA_RUNNER_VERSION" && \
    for b in tofu:$TOFU_VERSION gitea:$GITEA_VERSION gitea-runner:$GITEA_RUNNER_VERSION; do \
      echo "/usr/local/bin/${b%%:*} ${b#*:} $(sha256sum /usr/local/bin/${b%%:*} | cut -d' ' -f1)"; \
    done > /opt/pyite/binaries.txt && \
    cd / && rm -rf /tmp/bin
# `tofu` on every PATH is this wrapper (/usr/local/sbin comes before /usr/local/bin): it holds THE switch for OpenTofu's
# provider log (/var/log/tofu.log, read by the viewer's API to data plane tab), PYITE_TOFU_LOG=1 (on) or 0, one line
# in images/auto/tofu-wrapper. Only a cloud lab's apply or destroy is logged (a root module with provider "aws"), with
# its credentials scrubbed by pyite-tofu-scrub (images/auto/tofu-scrub); every other run is the real
# /usr/local/bin/tofu, unchanged
COPY tofu-wrapper /usr/local/sbin/tofu
COPY tofu-scrub /usr/local/sbin/pyite-tofu-scrub
RUN chmod 755 /usr/local/sbin/tofu /usr/local/sbin/pyite-tofu-scrub && [ "$(command -v tofu)" = /usr/local/sbin/tofu ] && \
    echo 'Authorization: AWS4-HMAC-SHA256 Credential=pyite/x' | /usr/bin/python3 -I /usr/local/sbin/pyite-tofu-scrub | \
      grep -qx 'Authorization: \[scrubbed\]' && \
    tofu version | head -n 1 | grep -qx "OpenTofu v$TOFU_VERSION"

# Gitea's user and folders, as Gitea's installation docs lay them out (binary installation): a `git` system user
# with a shell (Git over SSH logs in as git), its data in /var/lib/gitea, its configuration in /etc/gitea (the lab
# writes app.ini there). The password is `*`, not locked, so SSH keys work for git. gitea.service stays disabled.
# Gitea's release binary carries the licences of the Go modules it is built from: extracted to /usr/share/doc/gitea.
COPY gitea.service /etc/systemd/system/gitea.service
# gitea-setup.sh: the bounded wait, checked API calls and setup log every Gitea lab's configs/git.sh sources (#1937)
COPY gitea-setup.sh /usr/local/lib/pyite/gitea-setup.sh
RUN useradd --system --user-group --shell /bin/bash --home-dir /home/git --create-home --comment 'Gitea (Git server)' git && \
    usermod -p '*' git && \
    install -d -o git -g git -m 750 /var/lib/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log && \
    install -d -o root -g git -m 770 /etc/gitea && \
    d=$(mktemp -d) && chmod 755 "$d" && install -d -o git -g git "$d/out" && \
    setpriv --reuid=git --regid=git --init-groups env HOME="$d/out" GITEA_WORK_DIR="$d/out" \
      gitea embedded extract --destination "$d/out" public/assets/licenses.txt >/dev/null && \
    install -m 644 "$d/out/public/assets/licenses.txt" /usr/share/doc/gitea/licenses.txt && rm -rf "$d" && \
    ! systemctl is-enabled gitea >/dev/null 2>&1

# Gitea's database, made here once: `gitea migrate` creates every table in /var/lib/gitea/data/gitea.db, the SQLite
# file every lab's app.ini names. A lab's first `gitea web` then only checks the tables instead of creating them, the
# step that took about 3 minutes on a busy Windows laptop and outran the labs' setup (#1937). The database holds
# no accounts and no keys: each lab writes its own app.ini, secrets included, and makes its own accounts. (migrate
# writes an INTERNAL_TOKEN and a JWT_SECRET into the app.ini it is given, so that file belongs to git; it is deleted.)
RUN d=$(mktemp -d) && chmod 755 "$d" && \
    printf '%s\n' 'RUN_USER = git' 'WORK_PATH = /var/lib/gitea' '[database]' 'DB_TYPE = sqlite3' \
      'PATH = /var/lib/gitea/data/gitea.db' '[security]' 'INSTALL_LOCK = true' '[log]' 'MODE = console' 'LEVEL = Warn' \
      > "$d/app.ini" && chown -R git:git "$d" && \
    setpriv --reuid=git --regid=git --init-groups env HOME=/home/git \
      gitea --config "$d/app.ini" --work-path /var/lib/gitea migrate && \
    rm -rf "$d" && test -s /var/lib/gitea/data/gitea.db && [ "$(stat -c %U /var/lib/gitea/data/gitea.db)" = git ]

# The OpenTofu providers, in a filesystem mirror. /etc/pyite/tofu.rc (TF_CLI_CONFIG_FILE, set above for every shell)
# (copied above) makes the mirror the only source, so `tofu init` never asks a registry. The mirror holds this architecture's zips,
# except hashicorp/aws (Cloud networking), kept unpacked: its binary is about 700 MB, and from an unpacked mirror `tofu init`
# links .terraform/providers to the mirror instead of unpacking a copy into every lab's working folder (0.8 s and 28 KB
# against 5 s and 712 MB, trial Dec 23). Its zip was checked against the lock like the others before it was unpacked, and
# tofu init checks the unpacked folder against the lock's h1: hash.
COPY tofu-check /opt/pyite/tofu-check
RUN cd /opt/pyite/tofu-check && \
    TF_CLI_CONFIG_FILE=/dev/null tofu providers mirror -platform="linux_$(dpkg --print-architecture)" /opt/pyite/tofu-mirror && \
    cp .terraform.lock.hcl /opt/pyite/tofu-mirror/.terraform.lock.hcl && cd /opt/pyite/tofu-mirror && \
    find . -name '*.zip' | sort > /tmp/zips && [ "$(wc -l < /tmp/zips)" = 4 ] && \
    while read -r z; do \
      grep -q "\"zh:$(sha256sum "$z" | cut -d' ' -f1)\"" .terraform.lock.hcl || { echo "$z: not in the lock" >&2; exit 1; }; \
    done < /tmp/zips && \
    for z in registry.opentofu.org/hashicorp/aws/terraform-provider-aws_*_linux_*.zip; do \
      v=${z##*/terraform-provider-aws_}; v=${v%.zip}; d=registry.opentofu.org/hashicorp/aws/${v%%_*}/${v#*_}; \
      mkdir -p "$d" && python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$z" "$d" && \
      chmod 755 "$d"/terraform-provider-aws* && rm "$z" || exit 1; \
    done && rm -rf /tmp/zips /root/.terraform.d
# Cloud networking: moto (requirements.txt) as a disabled moto.service, cloudsync (the reconciler, cloudsync/) as a
# disabled cloudsync.service and the `cloudsync` command, and pyite-cloudsync-agent, which every Cloud networking node
# runs (pyite/frr and pyite/host carry identical copies). A lab starts them: systemctl start moto cloudsync.
COPY cloudsync/cloudsync /opt/pyite/cloudsync/cloudsync
COPY cloudsync/pyite-cloudsync-agent /usr/local/bin/pyite-cloudsync-agent
COPY moto.service cloudsync.service /etc/systemd/system/
RUN chmod 755 /usr/local/bin/pyite-cloudsync-agent && \
    printf '#!/bin/sh\n# cloudsync, the reconciler of the Cloud networking labs (images/auto/cloudsync)\nPYTHONPATH=/opt/pyite/cloudsync exec /opt/pyite/venv/bin/python3 -m cloudsync "$@"\n' \
      > /usr/local/bin/cloudsync && chmod 755 /usr/local/bin/cloudsync && \
    ! systemctl is-enabled moto >/dev/null 2>&1 && ! systemctl is-enabled cloudsync >/dev/null 2>&1
# IT operations labs (labs/ops-*): Graphviz from Debian 13 (dot renders the diagrams the docs labs generate from
# NetBox and from LLDP, to SVG), and pyite-bots, the lab's colleagues in Gitea (requests-free: urllib, with
# Debian's PyYAML and Jinja2 from the first step) as a disabled pyite-bots.service: a lab writes
# /etc/pyite-bots/rules.yaml and runs `systemctl start pyite-bots`. Interface: docs/ITOPS_COMPONENTS.md.
RUN apt-get update && apt-get install -y --no-install-recommends graphviz && rm -rf /var/lib/apt/lists/*
COPY pyite-bots /usr/local/bin/pyite-bots
COPY pyite-bots.service /etc/systemd/system/pyite-bots.service
RUN chmod 755 /usr/local/bin/pyite-bots && install -d -m 750 /etc/pyite-bots /var/lib/pyite-bots && \
    ! systemctl is-enabled pyite-bots >/dev/null 2>&1
COPY offline-check.sh /opt/pyite/offline-check.sh
RUN chmod 755 /opt/pyite/offline-check.sh && /opt/pyite/offline-check.sh

# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]

#!/bin/bash
# ctl: your workstation. Git, Python with PyYAML and Jinja2, pre-commit and yamllint are in the image (pyite/auto);
# this script gives ctl its address on the management LAN, your Git identity, your Gitea login, and the team's
# router repository: its history pushed to Gitea with main protected, and the clone in /root/routers.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

git config --global user.name sam
git config --global user.email sam@netops.test
git config --global init.defaultBranch main
# Your Gitea login, a test password for this lab series only. Your tokens are made with it below.
printf 'user: sam\npassword: sam-lab-pw1\n' > /root/gitea-login.txt
chmod 600 /root/gitea-login.txt

R=/root/routers
mkdir -p $R/hosts $R/templates $R/tools
cd $R && git init -q

# commit as a given person on a given day, so the history reads as the team's own
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@netops.test GIT_AUTHOR_DATE="$day 10:00:00 +0100" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@netops.test GIT_COMMITTER_DATE="$day 10:00:00 +0100" \
  git commit -q "$@"; }

host() {  # host <n> <password line>: hosts/r<n>.yaml
  n=$1; p=$((3 - n)); cat > hosts/r$n.yaml <<YAML
# r$n: what this router should be. tools/render.py turns it into r$n/frr.conf.
hostname: r$n
asn: 6500$n
router_id: 10.255.0.$n
interfaces:
  - name: eth2
    description: to r$p
    address: 10.0.1.$((n - 1))/31
neighbors:
  - address: 10.0.1.$((2 - n))
    remote_as: 6500$p
    description: r$p
$2
# prefixes this router routes to a blackhole and announces in BGP, besides its loopback
originate: []
YAML
}

cat > templates/frr.conf.j2 <<'J2'
frr version 10.4
frr defaults traditional
hostname {{ hostname }}
service integrated-vtysh-config
!
interface lo
 ip address {{ router_id }}/32
!
{% for i in interfaces %}
interface {{ i.name }}
 description {{ i.description }}
 ip address {{ i.address }}
!
{% endfor %}
{% for p in originate %}
ip route {{ p }} blackhole
!
{% endfor %}
router bgp {{ asn }}
 bgp router-id {{ router_id }}
 no bgp ebgp-requires-policy
{% for n in neighbors %}
 neighbor {{ n.address }} remote-as {{ n.remote_as }}
 neighbor {{ n.address }} description {{ n.description }}
{% if n.password is defined %}
 neighbor {{ n.address }} password {{ n.password }}
{% endif %}
{% endfor %}
 !
 address-family ipv4 unicast
  network {{ router_id }}/32
{% for p in originate %}
  network {{ p }}
{% endfor %}
 exit-address-family
!
J2

cat > tools/render.py <<'PY'
#!/usr/bin/env python3
"""render.py: write <hostname>/frr.conf for every hosts/*.yaml, from templates/frr.conf.j2.

  python3 tools/render.py           render every router's file
  python3 tools/render.py --check   render in memory only; exit 1 if a file in Git would change
"""
import pathlib
import sys

import jinja2
import yaml

root = pathlib.Path(__file__).resolve().parent.parent
env = jinja2.Environment(loader=jinja2.FileSystemLoader(root / "templates"), undefined=jinja2.StrictUndefined,
                         trim_blocks=True, lstrip_blocks=True, keep_trailing_newline=True)
template = env.get_template("frr.conf.j2")
check = "--check" in sys.argv[1:]
stale = []
for source in sorted((root / "hosts").glob("*.yaml")):
    data = yaml.safe_load(source.read_text())
    target = root / data["hostname"] / "frr.conf"
    text = template.render(**data)
    if check:
        if not target.exists() or target.read_text() != text:
            stale.append(str(target.relative_to(root)))
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(text)
        print("rendered", target.relative_to(root))
if stale:
    print("out of date (run python3 tools/render.py):", ", ".join(stale))
    sys.exit(1)
PY

# The hooks the team agreed on (gitops-repo-hooks and gitops-repo-secrets)
hooks() {
cat > .yamllint <<'YAML'
# yamllint's own rules, with longer lines allowed and no "---" required at the top of a file
extends: default
rules:
  line-length:
    max: 120
  document-start: disable
YAML
cat > tools/no-secrets <<'SH'
#!/bin/sh
# no-secrets: refuse a commit that writes a password in clear. A password line must name a secret the routers
# keep themselves: password: "${NAME}" in hosts/, password ${NAME} in a rendered frr.conf.
[ $# -eq 0 ] && exit 0
bad=$(grep -nHE 'password:?[[:space:]]' "$@" | grep -vE 'password:?[[:space:]]+"?\$\{[A-Z0-9_]+\}"?[[:space:]]*$')
[ -z "$bad" ] && exit 0
echo 'A password in clear. Write ${NAME} and keep the value in /etc/gitops/secrets on the routers:'
echo "$bad"
exit 1
SH
chmod 755 tools/no-secrets
cat > .pre-commit-config.yaml <<'YAML'
# Checks pre-commit runs before every commit. Every hook is local: it runs a tool already on this machine.
repos:
  - repo: local
    hooks:
      - id: yamllint
        name: yamllint (the data and this file)
        entry: yamllint
        language: unsupported
        types: [yaml]
      - id: render-check
        name: rendered frr.conf matches hosts/ and the template
        entry: python3 tools/render.py --check
        language: unsupported
        files: ^(hosts/|templates/|tools/render\.py$|r[0-9]+/frr\.conf$)
        pass_filenames: false
      - id: no-secrets
        name: no passwords in clear
        entry: tools/no-secrets
        language: unsupported_script
        files: ^(hosts/|r[0-9]+/)
YAML
}
originate() {  # originate <n> <prefix>...: set r<n>'s originate list
  f=hosts/r$1.yaml; shift
  if [ $# -eq 0 ]; then list="originate: []"; else list="originate:"; for p in "$@"; do list="$list\n  - $p"; done; fi
  sed -i "s|^originate:.*|$list|; /^  - 10\.[0-9.]*\/24$/d" $f
  sed -i "s|^originate:$|&|" $f
}

# The team's history, as it is on Gitea after the series gitops-repo
cat > .gitignore <<'EOF2'
__pycache__/
*.pyc
EOF2
cat > README.md <<'EOF2'
# netops/routers

What r1 and r2 should be, as data (`hosts/`), one template (`templates/frr.conf.j2`) and the file each
router applies (`r1/frr.conf`, `r2/frr.conf`, written by `python3 tools/render.py`; never edit them by hand).
EOF2
host 1 ""; host 2 ""
python3 tools/render.py >/dev/null
git add . && commit alex 2026-11-02 -m "r1 and r2 as data, rendered from one template"

host 1 '    password: "${BGP_R1_R2}"'; host 2 '    password: "${BGP_R1_R2}"'
python3 tools/render.py >/dev/null
commit alex 2026-11-20 -am "r1-r2: protect the BGP session with a TCP MD5 password, kept on the routers"

cat >> README.md <<'EOF2'

## How a change reaches a router

Each router runs `gitops-agent`. Every 10 seconds it reads its own `frr.conf` from `main`, fills in the
secrets it keeps in `/etc/gitops/secrets` (a line `BGP_R1_R2=...` for `${BGP_R1_R2}`), and applies the file
with FRR's `frr-reload.py` when it differs from what it applied last. Its log is `/var/log/gitops-agent.log`.
So a commit on `main` is a change on the routers.

## Before your first commit

    pre-commit install

The hooks in `.pre-commit-config.yaml` then run on every commit in your clone.
EOF2
commit sam 2026-12-01 -am "README: how a change reaches the routers"

originate 1 10.1.1.0/24
python3 tools/render.py >/dev/null
commit sam 2026-12-03 -am "r1: announce the customer prefix 10.1.1.0/24 (#1)"

hooks
git add .yamllint .pre-commit-config.yaml tools/no-secrets
commit sam 2026-12-05 -m "pre-commit: yamllint, a render check and no passwords in clear (#2)"

# sam's lab network for r2, on a branch that waited for a while
git switch -q -c r2-lab
originate 2 10.2.3.0/24
python3 tools/render.py >/dev/null
commit sam 2026-12-08 -am "r2: announce the lab network 10.2.3.0/24"
git switch -q main

originate 2 10.2.2.0/24
python3 tools/render.py >/dev/null
commit alex 2026-12-09 -am "r2: advertise the new office LAN 10.2.2.0/24 (#4)"

# alex merges r2-lab on Dec 17; both branches changed the same lines of r2's files
GIT_AUTHOR_DATE="2026-12-17 16:40:00 +0100" GIT_COMMITTER_DATE="2026-12-17 16:40:00 +0100" \
  git -c user.name=alex -c user.email=alex@netops.test merge -q --no-ff --no-commit r2-lab >/dev/null 2>&1
git checkout -q --theirs hosts/r2.yaml r2/frr.conf
git add hosts/r2.yaml r2/frr.conf
GIT_AUTHOR_NAME=alex GIT_AUTHOR_EMAIL=alex@netops.test GIT_AUTHOR_DATE="2026-12-17 16:40:00 +0100" \
GIT_COMMITTER_NAME=alex GIT_COMMITTER_EMAIL=alex@netops.test GIT_COMMITTER_DATE="2026-12-17 16:40:00 +0100" \
  git commit -q -m "Merge pull request 'r2: announce the lab network 10.2.3.0/24' (#3) from r2-lab into main"
git branch -q -D r2-lab

# Push it all to Gitea once Gitea and the empty repository exist. Your password is used for this setup only.
SETUP=http://sam:sam-lab-pw1@git:3000
for i in $(seq 240); do
  curl -sf -u sam:sam-lab-pw1 http://git:3000/api/v1/repos/netops/routers >/dev/null && break; sleep 1
done
git push -q "$SETUP/netops/routers.git" main
git remote add origin http://git:3000/netops/routers.git
git fetch -q "$SETUP/netops/routers.git" main:refs/remotes/origin/main && git branch -q -u origin/main main
curl -sS -o /dev/null -u sam:sam-lab-pw1 -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/routers/branch_protections \
  -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
       "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'

# Tokens: one for the API in ~/.config/gitea/token, and the login Git uses in ~/.git-credentials
token() { curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/sam/tokens \
  -d "{\"name\": \"$1\", \"scopes\": $2}" | jq -r .sha1; }
mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
token ctl '["write:repository", "write:issue", "read:user"]' > /root/.config/gitea/token
chmod 600 /root/.config/gitea/token
git config --global credential.helper store
printf 'http://sam:%s@git:3000\n' "$(token ctl-git '["read:repository", "read:user"]')" > /root/.git-credentials
chmod 600 /root/.git-credentials

# The hooks in your clone, and the shared hooks folder an older team setup left in Git's global configuration
pre-commit install >/dev/null
mkdir -p /usr/local/share/netops/git-hooks
printf 'Shared Git hooks for the old build server.\n' > /usr/local/share/netops/git-hooks/README
git config --global core.hooksPath /usr/local/share/netops/git-hooks

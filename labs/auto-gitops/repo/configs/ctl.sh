#!/bin/bash
# ctl: your workstation. Git, Python with PyYAML and Jinja2, pre-commit and yamllint are in the image (pyite/auto);
# this script gives ctl its address on the management LAN, your Git identity, your Gitea login, and the team's
# router repository in /root/routers with the history it had before it moved to Gitea.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

git config --global user.name sam
git config --global user.email sam@netops.test
git config --global init.defaultBranch main
# Your Gitea login, a test password for this lab series only. Task 1 of gitops-repo-push trades it for a token.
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
chmod 755 tools/render.py

# 1. alex, Nov 2: the two routers as data and one template
cat > .gitignore <<'EOF'
__pycache__/
*.pyc
EOF
cat > README.md <<'EOF'
# netops/routers

What r1 and r2 should be, as data (`hosts/`), one template (`templates/frr.conf.j2`) and the file each
router applies (`r1/frr.conf`, `r2/frr.conf`, written by `python3 tools/render.py`; never edit them by hand).
EOF
host 1 ""; host 2 ""
python3 tools/render.py >/dev/null
git add . && commit alex 2026-11-02 -m "r1 and r2 as data, rendered from one template"

# 2. alex, Nov 20: TCP MD5 on the r1-r2 session, the password written into the data
host 1 "    password: Rk7-bgp-2025"; host 2 "    password: Rk7-bgp-2025"
python3 tools/render.py >/dev/null
commit alex 2026-11-20 -am "r1-r2: protect the BGP session with a TCP MD5 password"

# 3. alex, Nov 21: the password moves out of the repository; the routers' agent fills it in
host 1 '    password: "${BGP_R1_R2}"'; host 2 '    password: "${BGP_R1_R2}"'
python3 tools/render.py >/dev/null
commit alex 2026-11-21 -am "Keep the BGP password on the routers, not in Git"

# 4. sam, Dec 1: how a change reaches the routers
cat >> README.md <<'EOF'

## How a change reaches a router

Each router runs `gitops-agent`. Every 10 seconds it reads its own `frr.conf` from `main`, fills in the
secrets it keeps in `/etc/gitops/secrets` (a line `BGP_R1_R2=...` for `${BGP_R1_R2}`), and applies the file
with FRR's `frr-reload.py` when it differs from what it applied last. Its log is `/var/log/gitops-agent.log`.
So a commit on `main` is a change on the routers.
EOF
commit sam 2026-12-01 -am "README: how a change reaches the routers"

#!/bin/bash
# images/auto/offline-check.sh: the pyite/auto image works with no network. Run it after every build, in the VM:
#   docker run --rm --network none pyite/auto:dev /opt/pyite/offline-check.sh
# It imports every Python module the labs use and prints its version, checks that python3 is the venv's in a plain
# docker exec and in a login shell, runs a Nornir inventory with no hosts, runs a playbook on localhost with the
# collections' filters, ansible-lint, yamllint, a pre-commit hook and pytest, `tofu init` and `tofu validate` from the
# mirror, starts Gitea on the loopback address and asks its API for its version, and exits non-zero on any failure.
# Every tool runs in a scratch folder that is removed at the end (the build runs this script too).
# shellcheck disable=SC2016  # the single-quoted scripts are expanded by their inner shell, on purpose
set -u
fail=0
check() {   # check <what> <command...>
  local out
  if out=$("${@:2}" 2>&1); then printf 'ok    %-28s %s\n' "$1" "$(head -n 1 <<< "$out")"
  else printf 'FAIL  %-28s %s\n' "$1" "$(tail -n 3 <<< "$out" | tr '\n' ' ')"; fail=1; fi
}
check "python3 (docker exec PATH)" sh -c '[ "$(command -v python3)" = /opt/pyite/venv/bin/python3 ] && python3 --version'
check "python3 (login shell)" bash -lc '[ "$(command -v python3)" = /opt/pyite/venv/bin/python3 ] && echo "$(command -v python3)"'
check "venv requirements" pyite-venv-check
for m in yaml jinja2 requests lxml ncclient netmiko paramiko textfsm ntc_templates ruamel.yaml nornir nornir_netmiko \
    nornir_utils colorama IPython pynetbox pytest ansible netaddr jmespath xmltodict passlib pylibsshext; do
  check "import $m" python3 -c "
import importlib, importlib.metadata as md, sys
importlib.import_module('$m')
dist = {'yaml': 'PyYAML', 'ruamel.yaml': 'ruamel.yaml', 'IPython': 'ipython', 'ntc_templates': 'ntc_templates',
        'ansible': 'ansible-core', 'pylibsshext': 'ansible-pylibssh'}.get('$m', '$m')
print(md.version(dist.replace('_', '-')))"
done
check "netmiko device types" python3 -c "
from netmiko.ssh_dispatcher import CLASS_MAPPER as c
need = ['linux', 'nokia_srl']
missing = [d for d in need if d not in c]
assert not missing, missing
print(', '.join(need), 'present;', len(c), 'types')"
check "ncclient manager" python3 -c "
from ncclient import manager
print('connect' if callable(manager.connect) else '')"
check "nornir, no hosts" python3 -c "
import sys, tempfile, pathlib
import logging; logging.disable(logging.WARNING)  # the empty inventory's own warning
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command
from nornir_utils.plugins.functions import print_result
d = pathlib.Path(tempfile.mkdtemp())
(d / 'hosts.yaml').write_text('{}\n')
nr = InitNornir(runner={'plugin': 'threaded', 'options': {'num_workers': 1}},
                inventory={'plugin': 'SimpleInventory', 'options': {'host_file': str(d / 'hosts.yaml')}},
                logging={'enabled': False})
r = nr.run(task=netmiko_send_command, command_string='show version')
assert len(nr.inventory.hosts) == 0 and len(r) == 0 and not r.failed
sys.__stdout__.write(f'0 hosts, 0 results, failed = {r.failed}\\n')  # past colorama's wrapper (nornir_utils)"
check "ipython3 (venv)" sh -c 'ipython3 -c "import nornir; print(nornir.__file__)" | grep -q /opt/pyite/venv/ && ipython3 --version'
check "jq" jq --version
check "curl" curl --version
check "git" git --version
check "ssh client" sh -c 'ssh -V 2>&1'

# --- auto-gitops, auto-ansible, auto-sot (and OpenTofu, the Gitea runner for later modules)
w=$(mktemp -d) && chmod 755 "$w"
export HOME="$w/home" XDG_CACHE_HOME="$w/cache" PRE_COMMIT_HOME="$w/pre-commit" ANSIBLE_LOCALHOST_WARNING=False \
  ANSIBLE_INVENTORY_UNPARSED_WARNING=False
mkdir -p "$HOME"
check "ansible uses the venv" sh -c 'ansible --version | grep -q "python version = .*(/opt/pyite/venv/bin/python)" &&
  ansible --version | head -n 1'
check "collections (collections.txt)" sh -c '
  have=$(ansible-galaxy collection list 2>/dev/null | awk "NF == 2 {print \$1}")
  for f in $(grep -v "^#" /opt/pyite/collections.txt | cut -d" " -f1); do
    c=$(echo "$f" | sed -E "s/-[0-9][^-]*\.tar\.gz\$//; s/-/./")
    echo "$have" | grep -qx "$c" || { echo "missing $c"; exit 1; }
  done; echo "$(grep -vc "^#" /opt/pyite/collections.txt) present"'
for c in ansible.netcommon ansible.posix ansible.utils community.general frr.frr netbox.netbox nokia.srlinux; do
    check "ansible-doc -l $c" sh -c 'n=$(ansible-doc -l "$1" 2>/dev/null | wc -l); [ "$n" -gt 0 ] && echo "$n plugins"' _ "$c"
done
cat > "$w/site.yml" <<'EOF'
---
- name: Offline check of pyite/auto
  hosts: localhost
  gather_facts: false
  tasks:
    - name: Filters from ansible.utils, community.general and ansible.builtin, and the controller's python
      ansible.builtin.assert:
        that:
          - "'10.1.2.3/24' | ansible.utils.ipaddr('network') == '10.1.2.0'"
          - "[{'n': 'r1'}] | community.general.json_query('[0].n') == 'r1'"
          - "('<a><b>1</b></a>' | ansible.utils.from_xml).a.b == '1'"
          - "'pyite' | password_hash('sha512', 'saltsaltsalt') is match('[$]6[$]')"
          - "ansible_playbook_python == '/opt/pyite/venv/bin/python'"
        quiet: true
    - name: The python that runs localhost's modules imports pynetbox (netbox.netbox's modules need it)
      ansible.builtin.command: "{{ ansible_playbook_python }} -c 'import pynetbox'"
      changed_when: false
EOF
check "ansible-playbook (localhost)" sh -c 'cd "$1" && out=$(ansible-playbook site.yml 2>&1)
  echo "$out" | grep -E "^localhost .*failed=0" || { echo "$out" | grep -E "fatal|ERROR"; exit 1; }' _ "$w"
check "ansible-lint" sh -c 'cd "$1" && git init -q lint && cp site.yml lint/ && cd lint && ansible-lint site.yml 2>&1 &&
  ansible-lint --version | head -n 1' _ "$w"
check "yamllint" sh -c 'yamllint -d relaxed "$1/site.yml" && yamllint --version' _ "$w"
check "pre-commit (local hook)" sh -c 'cd "$1" && git init -q pc && cd pc && cp ../site.yml . &&
  printf "repos:\n  - repo: local\n    hooks:\n      - id: yamllint\n        name: yamllint\n        entry: yamllint -d relaxed\n        language: system\n        types: [yaml]\n" > .pre-commit-config.yaml &&
  git add -A && pre-commit run --all-files >/dev/null && pre-commit --version' _ "$w"
cat > "$w/test_check.py" <<'EOF'
import nornir
import pynetbox


def test_imports():
    assert pynetbox.api and nornir.InitNornir
EOF
check "pytest" sh -c 'cd "$1" && pytest -q -p no:cacheprovider test_check.py | tail -n 1' _ "$w"
check "tofu init (mirror only)" sh -c '[ "$TF_CLI_CONFIG_FILE" = /etc/pyite/tofu.rc ] && cp -r /opt/pyite/tofu-check "$1/tofu" &&
  cd "$1/tofu" && tofu init -input=false -no-color >/dev/null && tofu validate -no-color && tofu version | head -n 1' _ "$w"
check "tofu config (login shell)" env -u TF_CLI_CONFIG_FILE bash -lc '[ "$TF_CLI_CONFIG_FILE" = /etc/pyite/tofu.rc ] && echo "$TF_CLI_CONFIG_FILE"'
check "git filter-repo" git filter-repo --version
check "lab repository .debs" sh -c 'cd /opt/pyite/pkg/debian && for p in python3-apt python-apt-common distro-info-data; do
  f=$(ls "${p}"_*.deb) && dpkg-deb -f "$f" Package | grep -qx "$p" || exit 1; done; ls *.deb | wc -l | sed "s/$/ .deb files/"'
check "gitea-runner" sh -c 'act_runner --version && gitea-runner --version >/dev/null'
check "gitea user and unit" sh -c 'id git >/dev/null && [ "$(systemctl is-enabled gitea 2>/dev/null)" = disabled ] &&
  [ "$(stat -c %U /var/lib/gitea)" = git ] && echo "git user; gitea.service disabled"'
# Gitea itself: a throwaway instance on 127.0.0.1 (SQLite, no SSH, update checker off), started as the git user;
# its API must answer with the binary's version.
mkdir -p "$w/gitea" && chown git:git "$w/gitea" && cat > "$w/gitea/app.ini" <<EOF
APP_NAME = offline-check
RUN_USER = git
WORK_PATH = $w/gitea
[server]
HTTP_ADDR = 127.0.0.1
HTTP_PORT = 3987
DISABLE_SSH = true
OFFLINE_MODE = true
[database]
DB_TYPE = sqlite3
PATH = $w/gitea/gitea.db
[security]
INSTALL_LOCK = true
[cron.update_checker]
ENABLED = false
[log]
MODE = console
LEVEL = Error
EOF
chown git:git "$w/gitea/app.ini"
check "gitea web (loopback)" sh -c '
  setpriv --reuid=git --regid=git --init-groups env HOME="$1" USER=git GITEA_WORK_DIR="$1" \
    gitea web --config "$1/app.ini" > "$1/out.log" 2>&1 &
  pid=$!
  for _ in $(seq 60); do v=$(curl -fsS http://127.0.0.1:3987/api/v1/version 2>/dev/null) && break; sleep 0.5; done
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  echo "$v" | grep -q "\"version\":\"$(gitea --version | cut -d" " -f3)\"" && echo "$v" || { tail -n 5 "$1/out.log"; exit 1; }' _ "$w/gitea"
rm -rf "$w"
if [ "$fail" = 0 ]; then echo "offline-check: all ok"; else echo "offline-check: FAILED" >&2; exit 1; fi

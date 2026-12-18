#!/bin/bash
# images/auto/offline-check.sh: the pyite/auto image works with no network. Run it after every build, in the VM:
#   docker run --rm --network none pyite/auto:dev /opt/pyite/offline-check.sh
# It imports every Python module the labs use and prints its version, checks that python3 is the venv's in a plain
# docker exec and in a login shell, runs a Nornir inventory with no hosts, and exits non-zero on any failure.
set -u
fail=0
check() {   # check <what> <command...>
  local out
  if out=$("${@:2}" 2>&1); then printf 'ok    %-28s %s\n' "$1" "$(head -n 1 <<< "$out")"
  else printf 'FAIL  %-28s %s\n' "$1" "$(tail -n 3 <<< "$out" | tr '\n' ' ')"; fail=1; fi
}
# shellcheck disable=SC2016  # expanded by the inner shell, on purpose
check "python3 (docker exec PATH)" sh -c '[ "$(command -v python3)" = /opt/pyite/venv/bin/python3 ] && python3 --version'
# shellcheck disable=SC2016
check "python3 (login shell)" bash -lc '[ "$(command -v python3)" = /opt/pyite/venv/bin/python3 ] && echo "$(command -v python3)"'
check "venv requirements" pyite-venv-check
for m in yaml jinja2 requests lxml ncclient netmiko paramiko textfsm ntc_templates ruamel.yaml nornir nornir_netmiko \
    nornir_utils colorama IPython; do
  check "import $m" python3 -c "
import importlib, importlib.metadata as md, sys
importlib.import_module('$m')
dist = {'yaml': 'PyYAML', 'ruamel.yaml': 'ruamel.yaml', 'IPython': 'ipython', 'ntc_templates': 'ntc_templates'}.get('$m', '$m')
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
if [ "$fail" = 0 ]; then echo "offline-check: all ok"; else echo "offline-check: FAILED" >&2; exit 1; fi

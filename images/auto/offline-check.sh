#!/bin/bash
# images/auto/offline-check.sh: the pyite/auto image works with no network. Run it after every build, in the VM:
#   docker run --rm --network none pyite/auto:dev /opt/pyite/offline-check.sh
# It imports every Python module the labs use and prints its version, checks that python3 is the venv's in a plain
# docker exec and in a login shell, runs a Nornir inventory with no hosts, runs a playbook on localhost with the
# collections' filters, ansible-lint, yamllint, a pre-commit hook and pytest, `tofu init` and `tofu validate` from the
# mirror, starts Gitea on the loopback address and asks its API for its version, and exits non-zero on any failure.
# A service it starts (Gitea, moto_server) gets 90 s to answer: image builds run side by side under load (#1640).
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
check "AWS endpoint (login shell)" env -u AWS_ENDPOINT_URL bash -lc '[ "$AWS_ENDPOINT_URL" = http://api:5000 ] && echo "$AWS_ENDPOINT_URL"'
# #1630: with no endpoints {} block, AWS_ENDPOINT_URL alone sends every request of the AWS provider to moto
check "tofu apply, AWS_ENDPOINT_URL only" sh -c '
  moto_server -H 127.0.0.1 -p 5000 > "$1/moto-ep.log" 2>&1 &
  pid=$!; trap "kill $pid 2>/dev/null" EXIT
  for _ in $(seq 50); do curl -fs http://127.0.0.1:5000/moto-api/ >/dev/null 2>&1 && break; sleep 0.2; done
  cp -r /opt/pyite/tofu-check "$1/tofu-ep" && cd "$1/tofu-ep" && cat > main.tf <<TF
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "pyite"
  secret_key                  = "pyite"
  max_retries                 = 1
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}
resource "aws_vpc" "check" {
  cidr_block = "10.9.0.0/16"
}
TF
  tofu init -input=false -no-color >/dev/null &&
  AWS_ENDPOINT_URL=http://127.0.0.1:5000 TF_LOG=DEBUG TF_LOG_PATH="$1/tofu-ep.log" \
    timeout -k 10 120 tofu apply -auto-approve -input=false -no-color >/dev/null &&
  # the request URL of every call the provider sent; its User-Agent links (+https://...) are not requests
  hosts=$(grep "HTTP Request Sent" "$1/tofu-ep.log" | grep -oE "(^|[^+])https?://[][A-Za-z0-9.:-]+" | grep -oE "https?://.*" | sort -u) &&
  [ -n "$hosts" ] && [ "$hosts" = http://127.0.0.1:5000 ] &&
  echo "every AWS request went to $hosts" || { echo "request hosts: ${hosts:-none}"; exit 1; }' _ "$w"
check "git filter-repo" git filter-repo --version
check "lab repository .debs" sh -c 'cd /opt/pyite/pkg/debian && for p in python3-apt python-apt-common distro-info-data; do
  f=$(ls "${p}"_*.deb) && dpkg-deb -f "$f" Package | grep -qx "$p" || exit 1; done; ls *.deb | wc -l | sed "s/$/ .deb files/"'
check "gitea-runner" sh -c 'act_runner --version && gitea-runner --version >/dev/null'
check "gitea user and unit" sh -c 'id git >/dev/null && [ "$(systemctl is-enabled gitea 2>/dev/null)" = disabled ] &&
  [ "$(stat -c %U /var/lib/gitea)" = git ] && echo "git user; gitea.service disabled"'
check "gitea-setup.sh" bash -c '. /usr/local/lib/pyite/gitea-setup.sh && for f in gitea_setup_begin gitea_wait gitea_call gitea_require gitea_setup_done; do declare -F $f >/dev/null || exit 1; done && echo "/usr/local/lib/pyite/gitea-setup.sh: 5 functions"'
check "gitea database (made at build)" python3 -c "
import sqlite3; c = sqlite3.connect('file:/var/lib/gitea/data/gitea.db?mode=ro', uri=True)
n = c.execute(\"select count(*) from sqlite_master where type = 'table'\").fetchone()[0]
u = c.execute('select count(*) from user').fetchone()[0]
assert n > 50 and u == 0, (n, u); print(n, 'tables, no accounts')"
# Gitea itself: a throwaway instance on 127.0.0.1 (SQLite, no SSH, update checker off), started as the git user;
# its API must answer with the binary's version. Its database lives in memory (/dev/shm) when the build has it:
# the first start creates every table, and on the Windows laptop's build disk that ran past the whole wait,
# still on the first try (#1924). The check is for Gitea, not for the build disk.
db=$(mktemp -d -p /dev/shm 2>/dev/null) || db="$w/gitea"
mkdir -p "$w/gitea" && chown git:git "$w/gitea" "$db" && cat > "$w/gitea/app.ini" <<EOF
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
PATH = $db/gitea.db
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
  t0=$(date +%s); v=
  while [ $(($(date +%s) - t0)) -lt 120 ]; do v=$(curl -fsS http://127.0.0.1:3987/api/v1/version 2>/dev/null) && break; sleep 0.5; done
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  echo "$v" | grep -q "\"version\":\"$(gitea --version | cut -d" " -f3)\"" && echo "$v ($(($(date +%s) - t0)) s)" ||
    { echo "no answer in $(($(date +%s) - t0)) s"; tail -n 5 "$1/out.log"; exit 1; }' _ "$w/gitea"
# --- Cloud networking: moto, boto3, cloudsync
for m in moto boto3 botocore; do
  check "import $m" python3 -c "import importlib.metadata as md, $m; print(md.version('$m'))"
done
check "moto and cloudsync units" sh -c '[ "$(systemctl is-enabled moto 2>/dev/null)" = disabled ] &&
  [ "$(systemctl is-enabled cloudsync 2>/dev/null)" = disabled ] && echo "moto.service, cloudsync.service disabled"'
check "moto_server, cloudsync (loopback)" sh -c '
  moto_server -H 127.0.0.1 -p 5099 > "$1/moto.log" 2>&1 &
  pid=$!; trap "kill $pid 2>/dev/null" EXIT
  t0=$(date +%s)
  until curl -fs http://127.0.0.1:5099/moto-api/ >/dev/null 2>&1; do
    [ $(($(date +%s) - t0)) -lt 90 ] || { echo "moto_server: no answer in 90 s"; tail -n 5 "$1/moto.log"; exit 1; }
    sleep 0.5
  done
  printf "vpcs:\n  lab-vpc: {router: vrouter}\n" > "$1/map.yaml"
  CLOUDSYNC_ENDPOINT=http://127.0.0.1:5099 python3 -c "
import boto3
e = boto3.client(\"ec2\", endpoint_url=\"http://127.0.0.1:5099\", region_name=\"us-east-1\",
                 aws_access_key_id=\"x\", aws_secret_access_key=\"x\")
v = e.create_vpc(CidrBlock=\"10.9.0.0/16\", TagSpecifications=[{\"ResourceType\": \"vpc\",
    \"Tags\": [{\"Key\": \"Name\", \"Value\": \"lab-vpc\"}]}])[\"Vpc\"]
print(v[\"VpcId\"])" >/dev/null &&
  out=$(CLOUDSYNC_ENDPOINT=http://127.0.0.1:5099 CLOUDSYNC_MAP="$1/map.yaml" CLOUDSYNC_STATE="$1/cs" cloudsync show vrouter) &&
  echo "$out" | grep -q "local route 10.9.0.0/16" &&
  python3 -c "
import boto3
k = dict(endpoint_url=\"http://127.0.0.1:5099\", region_name=\"us-east-1\", aws_access_key_id=\"x\", aws_secret_access_key=\"x\")
e, r = boto3.client(\"ec2\", **k), boto3.client(\"route53\", **k)
v = e.describe_vpcs()[\"Vpcs\"][-1][\"VpcId\"]
s = e.create_subnet(VpcId=v, CidrBlock=\"10.9.1.0/24\")[\"Subnet\"][\"SubnetId\"]
t = e.create_transit_gateway()[\"TransitGateway\"][\"TransitGatewayId\"]
a = e.create_transit_gateway_vpc_attachment(TransitGatewayId=t, VpcId=v, SubnetIds=[s])[\"TransitGatewayVpcAttachment\"]
rt = e.create_transit_gateway_route_table(TransitGatewayId=t)[\"TransitGatewayRouteTable\"][\"TransitGatewayRouteTableId\"]
e.create_transit_gateway_route(DestinationCidrBlock=\"10.8.0.0/16\", TransitGatewayRouteTableId=rt,
                               TransitGatewayAttachmentId=a[\"TransitGatewayAttachmentId\"])
got = e.search_transit_gateway_routes(TransitGatewayRouteTableId=rt, Filters=[{\"Name\": \"type\", \"Values\": [\"static\"]}])
assert got[\"Routes\"][0][\"TransitGatewayAttachments\"], \"patch 01 (#1518) not applied\"
z = r.create_hosted_zone(Name=\"corp.internal\", CallerReference=\"x\", VPC={\"VPCRegion\": \"us-east-1\", \"VPCId\": v})
assert z[\"HostedZone\"][\"Config\"][\"PrivateZone\"], \"patch 02 (#1518) not applied\"
# sync2:dns
q = boto3.client(\"route53resolver\", **k)
for d in (\"a.example\", \"b.example\"):
    rr = q.create_resolver_rule(CreatorRequestId=d, RuleType=\"SYSTEM\", DomainName=d)[\"ResolverRule\"][\"Id\"]
    q.associate_resolver_rule(ResolverRuleId=rr, VPCId=v)
assert len(q.list_resolver_rule_associations()[\"ResolverRuleAssociations\"]) == 2, \"patch 07 (#1583) not applied\"
qc = q.create_resolver_query_log_config(Name=\"ql\", CreatorRequestId=\"ql\",
    DestinationArn=\"arn:aws:logs:us-east-1:123456789012:log-group:ql\")[\"ResolverQueryLogConfig\"][\"Id\"]
q.list_tags_for_resource(ResourceArn=q.get_resolver_query_log_config(ResolverQueryLogConfigId=qc)[\"ResolverQueryLogConfig\"][\"Arn\"])
q.associate_resolver_query_log_config(ResolverQueryLogConfigId=qc, ResourceId=v)
q.disassociate_resolver_query_log_config(ResolverQueryLogConfigId=qc, ResourceId=v)
q.delete_resolver_query_log_config(ResolverQueryLogConfigId=qc)
assert not q.list_resolver_query_log_configs()[\"ResolverQueryLogConfigs\"], \"patch 16 (#1848) not applied\"
ep = e.create_vpc_endpoint(VpcId=v, ServiceName=\"com.amazonaws.us-east-1.monitoring\", VpcEndpointType=\"Interface\",
                         SubnetIds=[s])[\"VpcEndpoint\"]
ip = e.describe_network_interfaces(NetworkInterfaceIds=ep[\"NetworkInterfaceIds\"])[\"NetworkInterfaces\"][0][\"PrivateIpAddress\"]
assert ip.startswith(\"10.9.1.\"), (ip, \"patch 08 (#1591) not applied\")
# sync2:inspect
lb = boto3.client(\"elbv2\", **k)
g = lb.create_load_balancer(Name=\"g1\", Subnets=[s], Type=\"gateway\")[\"LoadBalancers\"][0][\"LoadBalancerArn\"]
assert \":loadbalancer/gwy/g1/\" in g, \"patch 05 (#1584) not applied\"
f = e.create_traffic_mirror_filter()[\"TrafficMirrorFilter\"][\"TrafficMirrorFilterId\"]
e.create_traffic_mirror_filter_rule(TrafficMirrorFilterId=f, TrafficDirection=\"ingress\", RuleNumber=10, RuleAction=\"accept\",
                                    DestinationCidrBlock=\"0.0.0.0/0\", SourceCidrBlock=\"0.0.0.0/0\")
got = e.describe_traffic_mirror_filters(TrafficMirrorFilterIds=[f])[\"TrafficMirrorFilters\"][0]
assert got[\"IngressFilterRules\"][0][\"RuleNumber\"] == 10, \"patch 06 (#1585) not applied\"
vs = e.describe_subnets(SubnetIds=[s])[\"Subnets\"][0][\"VpcId\"]
sn = e.create_vpc_endpoint_service_configuration(GatewayLoadBalancerArns=[g])[\"ServiceConfiguration\"][\"ServiceName\"]
ep = e.create_vpc_endpoint(VpcId=vs, ServiceName=sn, VpcEndpointType=\"GatewayLoadBalancer\", SubnetIds=[s])[\"VpcEndpoint\"][\"VpcEndpointId\"]
rt9 = e.create_route_table(VpcId=vs)[\"RouteTable\"][\"RouteTableId\"]
e.create_route(RouteTableId=rt9, DestinationCidrBlock=\"0.0.0.0/0\", NetworkInterfaceId=e.create_network_interface(SubnetId=s)[\"NetworkInterface\"][\"NetworkInterfaceId\"])
e.replace_route(RouteTableId=rt9, DestinationCidrBlock=\"0.0.0.0/0\", VpcEndpointId=ep)
r9 = e.describe_route_tables(RouteTableIds=[rt9])[\"RouteTables\"][0][\"Routes\"]
assert any(x.get(\"GatewayId\") == ep for x in r9), \"patch 09 (#1628) not applied\"
n11 = e.create_network_acl(VpcId=vs)[\"NetworkAcl\"][\"NetworkAclId\"]
e.create_network_acl_entry(NetworkAclId=n11, RuleNumber=120, Protocol=\"1\", RuleAction=\"allow\", Egress=True,
                           CidrBlock=\"0.0.0.0/0\", IcmpTypeCode={\"Code\": -1, \"Type\": -1})
x11 = [x for x in e.describe_network_acls(NetworkAclIds=[n11])[\"NetworkAcls\"][0][\"Entries\"] if x[\"RuleNumber\"] == 120]
assert x11[0].get(\"IcmpTypeCode\") == {\"Code\": -1, \"Type\": -1}, (x11, \"patch 11 (#1685) not applied\")
t12 = e.create_transit_gateway()[\"TransitGateway\"][\"TransitGatewayId\"]
a12 = e.create_transit_gateway_vpc_attachment(TransitGatewayId=t12, VpcId=vs, SubnetIds=[s], TagSpecifications=[
    {\"ResourceType\": \"transit-gateway-attachment\", \"Tags\": [{\"Key\": \"Name\", \"Value\": \"a12\"}]}])[\"TransitGatewayVpcAttachment\"]
t12 = e.describe_transit_gateway_vpc_attachments(TransitGatewayAttachmentIds=[a12[\"TransitGatewayAttachmentId\"]])
assert t12[\"TransitGatewayVpcAttachments\"][0].get(\"Tags\") == [{\"Key\": \"Name\", \"Value\": \"a12\"}], \"patch 12 (#1686) not applied\"
# sync2:net
s6 = e.associate_subnet_cidr_block(SubnetId=s, Ipv6CidrBlock=\"2600:1f18:9::/64\")[\"Ipv6CidrBlockAssociation\"]
got = e.describe_subnets(Filters=[{\"Name\": \"ipv6-cidr-block-association.association-id\", \"Values\": [s6[\"AssociationId\"]]}])
assert [x[\"SubnetId\"] for x in got[\"Subnets\"]] == [s], \"patch 03 (#1576) not applied\"
b6 = [e.create_vpc(CidrBlock=\"10.7.0.0/16\", AmazonProvidedIpv6CidrBlock=True)[\"Vpc\"][\"VpcId\"] for _ in (1, 2)]
b6 = [e.describe_vpcs(VpcIds=[x])[\"Vpcs\"][0][\"Ipv6CidrBlockAssociationSet\"][0][\"Ipv6CidrBlock\"] for x in b6]
assert b6 == [\"2400:6500:1::/56\", \"2400:6500:2::/56\"], (b6, \"patch 04 (#1581) not applied\")
# sync2: #1672
ea = e.allocate_address(Domain=\"vpc\")[\"PublicIp\"]
assert ea.startswith(\"198.51.100.\") and int(ea.rsplit(\".\", 1)[1]) >= 128, (ea, \"patch 10 (#1672) not applied\")
# sync2: #1853
c20 = e.create_customer_gateway(BgpAsn=65515, PublicIp=\"192.0.2.10\", Type=\"ipsec.1\")[\"CustomerGateway\"][\"CustomerGatewayId\"]
v20 = e.create_vpn_connection(Type=\"ipsec.1\", CustomerGatewayId=c20, TransitGatewayId=t, Options={\"TunnelOptions\": [
    {\"TunnelInsideCidr\": \"169.254.21.0/30\", \"PreSharedKey\": \"lab_key_one\"}, {\"TunnelInsideCidr\": \"169.254.22.0/30\"}]})
o20 = e.describe_vpn_connections(VpnConnectionIds=[v20[\"VpnConnection\"][\"VpnConnectionId\"]])[\"VpnConnections\"][0]
x20 = [x.get(\"TunnelInsideCidr\") for x in o20[\"Options\"][\"TunnelOptions\"]] + [x.get(\"PreSharedKey\") for x in o20[\"Options\"][\"TunnelOptions\"]]
assert x20 == [\"169.254.21.0/30\", \"169.254.22.0/30\", \"lab_key_one\", None], (x20, \"patch 20 (#1853) not applied\")
assert \"<ip_address>169.254.22.1</ip_address>\" in o20[\"CustomerGatewayConfiguration\"], \"patch 20 (#1853): configuration\"" && echo "moto $(python3 -c "import moto; print(moto.__version__)") with #1518 #1576 #1581 #1584 #1585 #1628 #1672 #1685 #1686 #1853 patches, cloudsync: vrouter local route 10.9.0.0/16"' _ "$w"
check "pyite-cloudsync-agent" sh -c 'python3 -I /usr/local/bin/pyite-cloudsync-agent --help | grep -q "applies\|apply" && echo present'
# --- IT operations: Graphviz renders SVG offline; pyite-bots validates a rules file (Jinja2 templates compile)
check "graphviz dot -Tsvg" sh -c 'printf "graph g { edge1 -- core1; core1 -- web1 }\n" | dot -Tsvg > "$1/g.svg" &&
  grep -q "<svg" "$1/g.svg" && ! grep -q "https\?://[^\"]*\.\(js\|css\|woff\)" "$1/g.svg" && dot -V 2>&1' _ "$w"
check "pyite-bots check" sh -c 'cd "$1" && echo t > tok && printf "%s\n" "bots: {sam: {token_file: $1/tok}}" "repos: [ops/tracker]" \
  "rules:" "  - {id: r1, on: comment, match: \"^/ask sam status\", as: sam, do: [{comment: \"{{ event.number }} {{ run.x.out }}\"}], run: {x: {node: local, cmd: true}}}" \
  > rules.yaml && /opt/pyite/venv/bin/python3 /usr/local/bin/pyite-bots check -c rules.yaml' _ "$w"
rm -rf "$w" "$db"
if [ "$fail" = 0 ]; then echo "offline-check: all ok"; else echo "offline-check: FAILED" >&2; exit 1; fi

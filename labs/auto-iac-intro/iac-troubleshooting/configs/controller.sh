# controller: the automation host. Ansible and OpenTofu are installed in the image; this script gives
# it an address on the management LAN, the SSH key the routers trust, and the starting project.
ip addr add 192.168.0.10/24 dev eth1
ip -6 route del default dev eth0 2>/dev/null
# a test key pair for this lab series only: the account netops on r1–r3 trusts its public half
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACA5jifSPlx19iN7y/ZhfKFjKnzIP1jQwbsBiZMqgp698QAAAJgHKQNlBykD
ZQAAAAtzc2gtZWQyNTUxOQAAACA5jifSPlx19iN7y/ZhfKFjKnzIP1jQwbsBiZMqgp698Q
AAAEC9AVjgOAtihSraun7zYdQ7F+Nlcdx0FFWLPB8eWq33dTmOJ9I+XHX2I3vL9mF8oWMq
fMg/WNDBuwGJkyqCnr3xAAAAEW5ldG9wc0Bjb250cm9sbGVyAQIDBA==
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
cat > /root/.ssh/config <<'CONF'
Host 192.168.0.*
  User netops
  IdentityFile /root/.ssh/id_ed25519
  StrictHostKeyChecking accept-new
  BatchMode yes
  ConnectTimeout 5
  LogLevel ERROR
CONF

# This lab starts where auto-iac-pipeline ended: the Ansible project with the frr role and fabric.yml, the
# OpenTofu project that reads fabric.yml, and pipeline.sh. Then the team added r3 on Friday, Dec 18.

# --- the Ansible project
mkdir -p /root/iac/ansible/group_vars /root/iac/ansible/host_vars \
  /root/iac/ansible/roles/frr/tasks /root/iac/ansible/roles/frr/handlers \
  /root/iac/ansible/roles/frr/templates /root/iac/ansible/roles/frr/defaults
cd /root/iac/ansible
cat > ansible.cfg <<'CONF'
[defaults]
inventory = inventory.yml
remote_user = netops
interpreter_python = auto_silent
fact_caching = jsonfile
fact_caching_connection = facts
fact_caching_timeout = 86400
CONF
cat > inventory.yml <<'YAML'
all:
  children:
    routers:
      hosts:
        r1:
          ansible_host: 192.168.0.1
        r2:
          ansible_host: 192.168.0.2
        r3:
          ansible_host: 192.168.0.3
YAML
cat > group_vars/routers.yml <<'YAML'
# Every host in the routers group gets these; they beat the frr role's defaults.
log_level: informational
YAML
cat > host_vars/r3.yml <<'YAML'
# r3 arrived pre-staged by the vendor (Dec 18); settings from their staging checklist
ansible_user: admin
ansible_python_interpreter: /usr/bin/python3
YAML
cat > /root/iac/fabric.yml <<'YAML'
fabric:
  domain: lab.example
  ospf: {area: 0.0.0.0}
  routers:
    r1: {loopback: 10.255.0.1, mgmt: 192.168.0.1}
    r2: {loopback: 10.255.0.2, mgmt: 192.168.0.2}
    r3: {loopback: 10.255.0.3, mgmt: 192.168.0.3}
  links:              # each link once; both ends are derived from it
    - {a: {node: r1, port: eth2, ip: 10.0.1.0}, b: {node: r2, port: eth2, ip: 10.0.1.1}, prefix: 31, cost: 10}
    - {a: {node: r2, port: eth3, ip: 10.0.2.0}, b: {node: r3, port: eth2, ip: 10.0.2.1}, prefix: 31, cost: 10}
    - {a: {node: r1, port: eth3, ip: 10.0.3.0}, b: {node: r3, port: eth3, ip: 10.0.3.1}, prefix: 31, cost: 100}
YAML
cat > roles/frr/defaults/main.yml <<'YAML'
# Role defaults: the lowest precedence of all, so group_vars and host_vars override them.
log_level: warnings
frr_intended: /etc/frr/intended/frr.conf
frr_candidate: /etc/frr/intended/candidate.conf
YAML
cat > roles/frr/tasks/main.yml <<'YAML'
- name: Render a candidate configuration on the router (also in --check mode)
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_candidate }}"
    mode: "0640"
  check_mode: false
  changed_when: false

- name: Let FRR's parser check the candidate (vtysh -C is a dry run)
  ansible.builtin.command: vtysh -C -f {{ frr_candidate }}
  check_mode: false
  changed_when: false

- name: Put the rendered configuration on the router
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_intended }}"
    mode: "0640"
  notify: reload frr

- name: Look for drift between running and the file
  ansible.builtin.command: /usr/lib/frr/frr-reload.py --test {{ frr_candidate }}
  register: drift
  changed_when: drift.stdout | trim | length > 0
  check_mode: false
  notify: reload frr

- name: Show the drift
  ansible.builtin.debug:
    var: drift.stdout_lines
  when: drift is changed
YAML
cat > roles/frr/handlers/main.yml <<'YAML'
- name: reload frr
  ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
YAML
# Dec 17: "stamp each rendered file so we can see on the router when Ansible last wrote it" (pull request #14)
cat > roles/frr/templates/frr.conf.j2 <<'J2'
! {{ ansible_managed }}
! rendered {{ now(utc=true, fmt='%Y-%m-%d %H:%M:%S') }} UTC from fabric.yml
frr defaults traditional
hostname {{ inventory_hostname }}
log syslog {{ log_level }}
service integrated-vtysh-config
!
{% for link in fabric.links %}
{% for end, peer in [(link.a, link.b), (link.b, link.a)] if end.node == inventory_hostname %}
interface {{ end.port }}
 description to-{{ peer.node }}
 ip address {{ end.ip }}/{{ link.prefix }}
{% if fabric.ospf is defined %}
 ip ospf area {{ fabric.ospf.area }}
 ip ospf network point-to-point
 ip ospf cost {{ link.cost }}
{% endif %}
exit
!
{% endfor %}
{% endfor %}
interface lo
 ip address {{ fabric.routers[inventory_hostname].loopback }}/32
{% if fabric.ospf is defined %}
 ip ospf area {{ fabric.ospf.area }}
 ip ospf passive
{% endif %}
exit
!
{% if fabric.ospf is defined %}
router ospf
 ospf router-id {{ fabric.routers[inventory_hostname].loopback }}
exit
!
{% endif %}
J2
cat > site.yml <<'YAML'
- name: Configure the fabric from the source of truth
  hosts: routers
  gather_facts: false
  vars_files:
    - ../fabric.yml
  roles:
    - frr
YAML

# --- the OpenTofu project: DNS records from fabric.yml. The DNS key lives outside the code, as secrets should.
mkdir -p /root/iac/tofu /root/iac/secrets && chmod 700 /root/iac/secrets
cat > /root/iac/tofu/main.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
  }
}

# Where to send RFC 2136 updates. The TSIG key comes from DNS_UPDATE_KEY* in the environment.
provider "dns" {
  update {
    server = "192.168.0.53"
  }
}

# One source of truth for both tools: the file Ansible's frr role reads.
locals {
  fabric = yamldecode(file("${path.module}/../fabric.yml")).fabric
}

resource "dns_a_record_set" "router" {
  for_each  = local.fabric.routers
  zone      = "${local.fabric.domain}."
  name      = each.key
  addresses = [each.value.loopback]
  ttl       = 300
}

output "router_names" {
  description = "Fully qualified name => loopback"
  value       = { for k, r in dns_a_record_set.router : "${k}.${local.fabric.domain}" => r.addresses }
}
TF
cat > /root/iac/tofu/imported.tf <<'TF'
# controller.lab.example existed before OpenTofu did; this block adopted it into the state.
import {
  to = dns_a_record_set.controller
  id = "controller.lab.example."
}

resource "dns_a_record_set" "controller" {
  zone      = "lab.example."
  name      = "controller"
  addresses = ["192.168.0.10"]
  ttl       = 300
}
TF
cat > /root/iac/secrets/dns-key.env <<'ENV'
# TSIG key for dynamic DNS updates to ns1 (a test key for this lab only).
# OpenTofu's DNS provider reads these variables, so the secret never appears in a .tf file.
export DNS_UPDATE_KEYNAME=tofu.
export DNS_UPDATE_KEYALGORITHM=hmac-sha256
export DNS_UPDATE_KEYSECRET=fw0FAOVUFaG1hGEjPB1SYsLgJxPdmhgqAqGF8aJSOec=
ENV
# the key file nsupdate uses, as the DNS team left it on Friday, Dec 18
cat > /root/iac/secrets/tofu.key <<'KEY'
key "tofu" {
  algorithm hmac-sha256;
  secret "Fv2BCmfsQFcBuxozjW3/lNvlLGerSvlMblD9fjKe5hU=";
};
KEY
chmod 600 /root/iac/secrets/*

# --- the pipeline the platform team wrote: validate, apply, verify
mkdir -p /root/iac/pipeline /root/iac/reports
cat > /root/iac/pipeline/pipeline.sh <<'SH'
#!/bin/bash
# pipeline.sh: deliver a change to the routers (Ansible) and to DNS (OpenTofu) in three stages.
#   1 validate  nothing is changed: playbook in --check --diff mode, tofu validate and tofu plan
#   2 apply     the playbook for real, then the saved OpenTofu plan
#   3 verify    post-checks: OSPF neighbors, loopback pings and DNS answers (verify.yml)
# Every run ends with one line in reports/history.log: PIPELINE_OK, or PIPELINE_REJECTED and the stage.
source /root/iac/secrets/dns-key.env
LOG=/root/iac/reports/history.log
stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }
stage() { printf '\n=== %s\n' "$1"; }
reject() { echo "PIPELINE_REJECTED stage=$1 $(stamp) $2" | tee -a "$LOG"; exit 1; }

stage "1/3 validate: nothing changes in this stage"
cd /root/iac/ansible || exit 2
ansible-playbook site.yml --syntax-check >/dev/null || reject validate "playbook syntax"
ansible-playbook site.yml --check --diff || reject validate "ansible check run"
cd /root/iac/tofu || exit 2
tofu validate -no-color || reject validate "tofu validate"
tofu plan -no-color -input=false -out=/tmp/pipeline.tfplan || reject validate "tofu plan"

stage "2/3 apply"
cd /root/iac/ansible && ansible-playbook site.yml || reject apply "ansible-playbook"
cd /root/iac/tofu && tofu apply -no-color -input=false /tmp/pipeline.tfplan || reject apply "tofu apply"

stage "3/3 verify"
sleep 5   # let OSPF settle after a change
cd /root/iac/ansible && ansible-playbook ../pipeline/verify.yml || reject verify "post-checks failed"
echo "PIPELINE_OK $(stamp)" | tee -a "$LOG"
SH
chmod +x /root/iac/pipeline/pipeline.sh
cat > /root/iac/pipeline/verify.yml <<'YAML'
# verify.yml: the post-checks pipeline.sh runs after every apply. Read-only: it changes nothing.
- name: Every router has its OSPF neighbors, reaches every loopback and has its name in DNS
  hosts: routers
  gather_facts: false
  vars_files:
    - ../fabric.yml
  tasks:
    - name: Read the OSPF neighbor table
      ansible.builtin.command: vtysh -c 'show ip ospf neighbor json'
      register: ospf
      changed_when: false

    - name: One Full OSPF neighbor for every fabric link this router has
      ansible.builtin.assert:
        that: full == expected
        fail_msg: "{{ inventory_hostname }} has {{ full }} Full OSPF neighbors, expected {{ expected }}"
        success_msg: "{{ inventory_hostname }}: {{ full }} Full OSPF neighbors"
      vars:
        expected: "{{ (fabric.links | selectattr('a.node', 'eq', inventory_hostname) | list | length) + (fabric.links | selectattr('b.node', 'eq', inventory_hostname) | list | length) }}"
        full: "{{ (ospf.stdout | from_json).neighbors.values() | flatten | selectattr('converged', 'eq', 'Full') | list | length }}"

    - name: Ping every other router's loopback, sourced from this router's loopback
      ansible.builtin.command: ping -c1 -W1 -I {{ fabric.routers[inventory_hostname].loopback }} {{ item.value.loopback }}
      loop: "{{ fabric.routers | dict2items | rejectattr('key', 'eq', inventory_hostname) | list }}"
      loop_control:
        label: "{{ item.key }} {{ item.value.loopback }}"
      changed_when: false

    - name: ns1 answers this router's name with its loopback
      ansible.builtin.command: dig +short @192.168.0.53 {{ inventory_hostname }}.{{ fabric.domain }}
      delegate_to: localhost
      register: dns
      changed_when: false
      failed_when: dns.stdout != fabric.routers[inventory_hostname].loopback
YAML

# --- the record of earlier runs: the nightly job runs pipeline.sh at 02:00
cat > /root/iac/reports/history.log <<'LOG'
PIPELINE_OK 2026-12-15T02:00:41Z
PIPELINE_OK 2026-12-16T02:00:39Z
PIPELINE_OK 2026-12-17T02:00:52Z
PIPELINE_OK 2026-12-18T02:00:55Z
PIPELINE_REJECTED stage=validate 2026-12-19T02:00:18Z ansible check run
PIPELINE_REJECTED stage=validate 2026-12-20T02:00:17Z ansible check run
LOG
cat > /var/log/oncall.log <<'LOG'
2026-12-18T09:40:12Z r3 racked and cabled; vendor staging done; added to inventory.yml and fabric.yml
2026-12-18T16:05:30Z dns team: key "tofu" rotated on ns1 (yearly rotation), secrets/tofu.key updated
LOG

# --- OpenTofu's state as the team had it before Friday: the r1, r2 and controller records that ns1's zone
# file holds. Made here once at start-up with ns1's current key (the lab can't go back in time).
( for i in $(seq 60); do dig +short @192.168.0.53 ns1.lab.example | grep -q . && break; sleep 1; done
  cd /root/iac/tofu
  export DNS_UPDATE_KEYNAME=tofu. DNS_UPDATE_KEYALGORITHM=hmac-sha256 DNS_UPDATE_KEYSECRET=Fv2BCmfsQFcBuxozjW3/lNvlLGerSvlMblD9fjKe5hU=
  tofu init -no-color -input=false >/tmp/boot-tofu.log 2>&1
  for r in r1 r2; do tofu import -no-color -input=false "dns_a_record_set.router[\"$r\"]" "$r.lab.example." >>/tmp/boot-tofu.log 2>&1; done
  tofu import -no-color -input=false dns_a_record_set.controller controller.lab.example. >>/tmp/boot-tofu.log 2>&1
  echo done >>/tmp/boot-tofu.log ) &

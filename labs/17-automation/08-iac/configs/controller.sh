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

# --- the Ansible project (labs 1–4)
mkdir -p /root/iac/ansible
cat > /root/iac/ansible/ansible.cfg <<'CONF'
[defaults]
inventory = inventory.yml
remote_user = netops
interpreter_python = auto_silent
CONF
cat > /root/iac/ansible/inventory.yml <<'YAML'
all:
  children:
    routers:
      hosts:
        r1:
          ansible_host: 192.168.0.1
YAML

# --- the OpenTofu project (labs 5–7). The DNS key lives outside the code, as secrets should.
mkdir -p /root/iac/tofu /root/iac/secrets && chmod 700 /root/iac/secrets
cat > /root/iac/secrets/dns-key.env <<'ENV'
# TSIG key for dynamic DNS updates to ns1 (a test key for this lab only).
# OpenTofu's DNS provider reads these variables, so the secret never appears in a .tf file.
export DNS_UPDATE_KEYNAME=tofu.
export DNS_UPDATE_KEYALGORITHM=hmac-sha256
export DNS_UPDATE_KEYSECRET=fw0FAOVUFaG1hGEjPB1SYsLgJxPdmhgqAqGF8aJSOec=
ENV
cat > /root/iac/secrets/tofu.key <<'KEY'
key "tofu" {
  algorithm hmac-sha256;
  secret "fw0FAOVUFaG1hGEjPB1SYsLgJxPdmhgqAqGF8aJSOec=";
};
KEY
chmod 600 /root/iac/secrets/*

# --- lab 6: the on-call engineer's 3 a.m. change, made by hand with nsupdate (RFC 2136)
mkdir -p /opt/oncall
cat > /opt/oncall/dns-hotfix.sh <<'SH'
#!/bin/bash
# dns-hotfix.sh: what the on-call engineer did at 3 a.m., by hand, outside OpenTofu:
# moved r2's name to a new address and added a temporary name for the old one.
nsupdate -k /root/iac/secrets/tofu.key <<'UPD'
server 192.168.0.53
zone lab.example.
update delete r2.lab.example. A
update add r2.lab.example. 300 A 10.255.0.22
update add r2-temp.lab.example. 300 A 10.255.0.2
send
UPD
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) by hand: r2.lab.example -> 10.255.0.22, added r2-temp.lab.example" | tee -a /var/log/oncall.log
SH
chmod +x /opt/oncall/dns-hotfix.sh

# --- lab 7: the pipeline the platform team wrote: validate, apply, verify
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

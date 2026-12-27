# Task 1: how Ansible reaches each kind of router, and a first read-only play against both
cd /root/ans
cat > group_vars/frr/main.yml <<'YAML'
---
# FRR: the frr.frr collection logs in over SSH and talks to vtysh (network_cli)
ansible_connection: ansible.netcommon.network_cli
ansible_network_os: frr.frr.frr
ansible_user: ansible
ansible_password: "{{ vault_frr_password }}"
YAML
cat > group_vars/srl/main.yml <<'YAML'
---
# SR Linux: the nokia.srlinux collection sends JSON-RPC requests over HTTP (httpapi)
ansible_connection: ansible.netcommon.httpapi
ansible_network_os: nokia.srlinux.srlinux
ansible_user: admin
ansible_password: "{{ vault_srl_password }}"
ansible_httpapi_use_ssl: false    # lab only: JSON-RPC over plain HTTP on the management LAN (Security lens)
YAML
cat > facts.yml <<'YAML'
---
# facts.yml: ask each router what it runs, each through its own collection
- name: What FRR runs
  hosts: frr
  gather_facts: false
  tasks:
    - name: Read FRR's facts
      frr.frr.frr_facts:
        gather_subset: default

    - name: Say what it runs
      ansible.builtin.debug:
        msg: "{{ inventory_hostname }} runs FRRouting {{ ansible_net_version }}"

- name: What SR Linux runs
  hosts: srl
  gather_facts: false
  tasks:
    - name: Read the system information from the state datastore
      nokia.srlinux.get:
        paths:
          - path: /system/information
            datastore: state
      register: info

    - name: Say what it runs
      ansible.builtin.debug:
        msg: "{{ inventory_hostname }} runs SR Linux {{ info.result[0].version }}"
YAML
ansible-playbook facts.yml

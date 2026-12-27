# Task 2: the team's peering standard, as data, applied by each vendor's collection
cd /root/ans
cat > host_vars/r1.yml <<'YAML'
---
# r1's BGP: its AS, and one entry per eBGP peer
bgp_asn: 65001
bgp_peers:
  - {address: 10.0.1.1, asn: 65002, name: srl1, max_prefixes: 100}
YAML
cat > host_vars/srl1.yml <<'YAML'
---
# srl1's BGP: its AS, and one entry per eBGP peer
bgp_asn: 65002
bgp_peers:
  - {address: 10.0.1.0, asn: 65001, name: r1, max_prefixes: 100}
YAML
cat > network.yml <<'YAML'
---
# network.yml: every eBGP session has a description and a limit on the prefixes it accepts
- name: The peering standard on FRR
  hosts: frr
  gather_facts: false
  tasks:
    - name: Each peer's description and prefix limit
      frr.frr.frr_bgp:
        config:
          bgp_as: "{{ bgp_asn }}"
          neighbors:
            - neighbor: "{{ item.address }}"
              remote_as: "{{ item.asn }}"
              description: "{{ item.name }}"
          address_family:
            - afi: ipv4
              neighbors:
                - neighbor: "{{ item.address }}"
                  maximum_prefix: "{{ item.max_prefixes }}"
        operation: merge
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

- name: The peering standard on SR Linux
  hosts: srl
  gather_facts: false
  tasks:
    - name: Each peer's description and prefix limit
      nokia.srlinux.config:
        update:
          - path: "/network-instance[name=default]/protocols/bgp/neighbor[peer-address={{ item.address }}]"
            value:
              description: "{{ item.name }}"
              afi-safi:
                - afi-safi-name: ipv4-unicast
                  ipv4-unicast:
                    prefix-limit-accepted:
                      max-received-routes: "{{ item.max_prefixes }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"
YAML
ansible-playbook network.yml

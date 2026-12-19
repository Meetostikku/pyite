# Task 3: post-checks that read each router's BGP state and compare it with the data
cd /root/ans
cat > verify_network.yml <<'YAML'
---
# verify_network.yml: every peer in the data is up, with the description and limit the data gives
- name: Verify BGP on FRR
  hosts: frr
  gather_facts: false
  tasks:
    - name: Read each peer's state as JSON
      ansible.netcommon.cli_command:
        command: "show bgp neighbors {{ item.address }} json"
      register: nbr
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

    - name: Each peer is Established, with its description and prefix limit
      ansible.builtin.assert:
        that:
          - peer.bgpState == "Established"
          - peer.nbrDesc == item.name
          - peer.addressFamilyInfo.ipv4Unicast.prefixAllowedMax == item.max_prefixes
        fail_msg: "{{ inventory_hostname }}: the session to {{ item.name }} doesn't match the data"
        quiet: true
      vars:
        peer: "{{ (nbr.results[i].stdout | from_json)[item.address] }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        index_var: i
        label: "{{ item.name }}"

- name: Verify BGP on SR Linux
  hosts: srl
  gather_facts: false
  tasks:
    - name: Read each peer from the state datastore
      nokia.srlinux.get:
        paths:
          - path: "/network-instance[name=default]/protocols/bgp/neighbor[peer-address={{ item.address }}]"
            datastore: state
      register: nbr
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

    - name: Each peer is established, with its description and prefix limit
      ansible.builtin.assert:
        that:
          - peer['session-state'] == "established"
          - peer.description == item.name
          - v4['ipv4-unicast']['prefix-limit-accepted']['max-received-routes'] == item.max_prefixes
        fail_msg: "{{ inventory_hostname }}: the session to {{ item.name }} doesn't match the data"
        quiet: true
      vars:
        peer: "{{ nbr.results[i].result[0] }}"
        v4: "{{ peer['afi-safi'] | selectattr('afi-safi-name', 'search', 'ipv4-unicast$') | first }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        index_var: i
        label: "{{ item.name }}"
YAML
ansible-playbook verify_network.yml

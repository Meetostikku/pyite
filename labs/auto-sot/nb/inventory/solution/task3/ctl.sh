# Task 3: site.yml puts each rendered file on its router and reloads FRR from it, only when the file changed
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/ansible
cat > site.yml <<'YAML'
# Configure r1–r3 from NetBox: the core template for the core routers, the edge template for the edge routers
- name: Configure the core routers
  hosts: device_roles_core_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/core.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed

- name: Configure the edge routers
  hosts: device_roles_edge_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/edge.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed
YAML
ansible-playbook -i netbox.yml site.yml
# OSPF needs a few seconds to form its adjacencies and send the default route
for i in $(seq 1 30); do ssh -n 192.168.0.1 "vtysh -c 'show ip route 0.0.0.0/0'" 2>/dev/null | grep -q ospf && break; sleep 2; done

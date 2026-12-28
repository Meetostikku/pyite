# Task 2: one base template, a core and an edge template built on it, rendered on ctl into build/
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/ansible
mkdir -p templates build
cat > templates/base.j2 <<'J2'
! {{ ansible_managed }}
frr version 10.4
frr defaults traditional
hostname {{ inventory_hostname }}
service integrated-vtysh-config
!
{% for intf in interfaces | rejectattr('mgmt_only') | sort(attribute='name') %}
interface {{ intf.name }}
{% if intf.description %}
 description {{ intf.description }}
{% endif %}
{% for ip in intf.ip_addresses %}
 ip address {{ ip.address }}
{% endfor %}
{% if intf.ip_addresses and intf.name == 'lo' %}
 ip ospf area 0
 ip ospf passive
{% elif intf.ip_addresses %}
 ip ospf area 0
 ip ospf network point-to-point
{% endif %}
exit
!
{% endfor %}
router ospf
 ospf router-id {{ (interfaces | selectattr('name', 'equalto', 'lo') | first).ip_addresses[0].address.split('/')[0] }}
{% block ospf_extra %}{% endblock %}
exit
!
J2
cat > templates/core.j2 <<'J2'
{% extends "base.j2" %}
J2
cat > templates/edge.j2 <<'J2'
{% extends "base.j2" %}
{% block ospf_extra %}
 default-information originate always
{% endblock %}
J2
cat > render.yml <<'YAML'
# Render each router's FRR configuration from NetBox's data into build/<router>.conf, on ctl only
- name: Render the core routers
  hosts: device_roles_core_router
  gather_facts: false
  tasks:
    - name: Render templates/core.j2
      ansible.builtin.template: {src: templates/core.j2, dest: "build/{{ inventory_hostname }}.conf"}
      delegate_to: localhost

- name: Render the edge routers
  hosts: device_roles_edge_router
  gather_facts: false
  tasks:
    - name: Render templates/edge.j2
      ansible.builtin.template: {src: templates/edge.j2, dest: "build/{{ inventory_hostname }}.conf"}
      delegate_to: localhost
YAML
ansible-playbook -i netbox.yml render.yml

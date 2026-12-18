# Task 1: variables per group and per router, one template, and a playbook that renders it locally
cd /root/iac/ansible
mkdir -p group_vars host_vars templates
cat > group_vars/routers.yml <<'YAML'
# Every host in the routers group gets these, unless its own host_vars file overrides them.
log_level: informational
frr_intended: /etc/frr/intended/frr.conf
YAML
cat > host_vars/r1.yml <<'YAML'
loopback: 10.255.0.1
interfaces:
  - {name: eth2, peer: r2, address: 10.0.1.0/31}
  - {name: eth3, peer: r3, address: 10.0.3.0/31}
YAML
cat > host_vars/r2.yml <<'YAML'
loopback: 10.255.0.2
interfaces:
  - {name: eth2, peer: r1, address: 10.0.1.1/31}
  - {name: eth3, peer: r3, address: 10.0.2.0/31}
YAML
cat > host_vars/r3.yml <<'YAML'
loopback: 10.255.0.3
interfaces:
  - {name: eth2, peer: r2, address: 10.0.2.1/31}
  - {name: eth3, peer: r1, address: 10.0.3.1/31}
YAML
cat > templates/frr.conf.j2 <<'J2'
! {{ ansible_managed }}
frr defaults traditional
hostname {{ inventory_hostname }}
log syslog {{ log_level }}
service integrated-vtysh-config
!
{% for intf in interfaces %}
interface {{ intf.name }}
 description to-{{ intf.peer }}
 ip address {{ intf.address }}
exit
!
{% endfor %}
interface lo
 ip address {{ loopback }}/32
exit
!
J2
cat > render.yml <<'YAML'
- name: Render every router's FRR configuration on the controller
  hosts: routers
  gather_facts: false
  tasks:
    - name: Render templates/frr.conf.j2 into build/<router>.conf
      ansible.builtin.template:
        src: templates/frr.conf.j2
        dest: "build/{{ inventory_hostname }}.conf"
      delegate_to: localhost
YAML
mkdir -p build
ansible-playbook render.yml

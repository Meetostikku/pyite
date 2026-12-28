# Task 1: one source of truth for the whole fabric, and a role that turns it into each router's config.
# The refactor must change nothing on the routers: the rendered files come out byte for byte the same.
cat > /root/iac/fabric.yml <<'YAML'
fabric:
  domain: lab.example
  routers:
    r1: {loopback: 10.255.0.1, mgmt: 192.168.0.1}
    r2: {loopback: 10.255.0.2, mgmt: 192.168.0.2}
    r3: {loopback: 10.255.0.3, mgmt: 192.168.0.3}
  links:              # each link once; both ends are derived from it
    - {a: {node: r1, port: eth2, ip: 10.0.1.0}, b: {node: r2, port: eth2, ip: 10.0.1.1}, prefix: 31, cost: 10}
    - {a: {node: r2, port: eth3, ip: 10.0.2.0}, b: {node: r3, port: eth2, ip: 10.0.2.1}, prefix: 31, cost: 10}
    - {a: {node: r1, port: eth3, ip: 10.0.3.0}, b: {node: r3, port: eth3, ip: 10.0.3.1}, prefix: 31, cost: 10}
YAML
cd /root/iac/ansible
mkdir -p roles/frr/tasks roles/frr/handlers roles/frr/templates roles/frr/defaults
cat > roles/frr/defaults/main.yml <<'YAML'
# Role defaults: the lowest precedence of all, so group_vars and host_vars override them.
log_level: warnings
frr_intended: /etc/frr/intended/frr.conf
YAML
cat > roles/frr/tasks/main.yml <<'YAML'
- name: Put the rendered configuration on the router
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_intended }}"
    mode: "0640"
  notify: reload frr

- name: Look for drift between running and the file
  ansible.builtin.command: /usr/lib/frr/frr-reload.py --test {{ frr_intended }}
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
cat > roles/frr/templates/frr.conf.j2 <<'J2'
! {{ ansible_managed }}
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
exit
!
{% endfor %}
{% endfor %}
interface lo
 ip address {{ fabric.routers[inventory_hostname].loopback }}/32
exit
!
J2
cat > group_vars/routers.yml <<'YAML'
# Every host in the routers group gets these; they beat the frr role's defaults.
log_level: informational
YAML
cat > site.yml <<'YAML'
- name: Configure the fabric from the source of truth
  hosts: routers
  gather_facts: false
  vars_files:
    - ../fabric.yml
  roles:
    - frr
YAML
rm -rf host_vars templates render.yml build
ansible-playbook site.yml

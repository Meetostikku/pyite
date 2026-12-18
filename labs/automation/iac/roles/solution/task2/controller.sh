# Task 2: an OSPF underlay for the whole fabric: one block of data, one template change
cd /root/iac
grep -q '^  ospf:' fabric.yml || sed -i 's/^  domain: lab.example$/  domain: lab.example\n  ospf: {area: 0.0.0.0}/' fabric.yml
cat > ansible/roles/frr/templates/frr.conf.j2 <<'J2'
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
cd ansible && ansible-playbook site.yml

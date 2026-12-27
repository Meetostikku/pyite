# Task 2: the same site.yml as in sot-nb-inventory, run again: the new addresses reach r2 and r3
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/ansible && ansible-playbook -i netbox.yml site.yml
for i in $(seq 1 30); do ssh -n 192.168.0.2 "vtysh -c 'show ip ospf neighbor'" 2>/dev/null | grep -q "Full.*eth3" && break; sleep 2; done

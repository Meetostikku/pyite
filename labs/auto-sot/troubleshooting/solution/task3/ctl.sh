# Ticket 3: r3 eth3 was recorded with 10.0.0.4/31, r2's address, in the VRF staging, which allows duplicates, so
# NetBox accepted it. Give r3 eth3 the link's other address, in the global table, then run the nightly job.
sot-wait
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
python3 - <<'PY'
import os
import pynetbox
nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
iface = nb.dcim.interfaces.get(device="r3", name="eth3")
ip = nb.ipam.ip_addresses.get(interface_id=iface.id)
if ip.address != "10.0.0.5/31" or ip.vrf:
    ip.address, ip.vrf = "10.0.0.5/31", None
    ip.save()
PY
cd /root/sot/ansible && ansible-playbook site.yml
for i in $(seq 1 30); do ssh -n 192.168.0.2 "vtysh -c 'show ip ospf neighbor'" 2>/dev/null | grep -q "Full.*eth3" && break; sleep 2; done

# Ticket 2: r3 is recorded with the core role, so the edge play (and its default route) never configures it.
# Give it the edge role in NetBox, then run the nightly job.
sot-wait
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
python3 - <<'PY'
import os
import pynetbox
nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
r3 = nb.dcim.devices.get(name="r3")
edge = nb.dcim.device_roles.get(slug="edge-router")
if r3.role.id != edge.id:
    r3.role = edge.id
    r3.save()
PY
cd /root/sot/ansible && ansible-playbook site.yml
for i in $(seq 1 30); do ssh -n 192.168.0.1 "vtysh -c 'show ip route ospf'" 2>/dev/null | grep -q '^O>\* 0\.0' && break; sleep 2; done

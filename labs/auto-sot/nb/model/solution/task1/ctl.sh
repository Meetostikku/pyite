# Task 1: what the learner does in NetBox's web interface, done through the API instead: the objects r1 needs, then r1
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
python3 - <<'PY'
import os
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])

def ensure(endpoint, lookup, **fields):
    """Return the object matching lookup, creating it with lookup plus fields when there is none."""
    return endpoint.get(**lookup) or endpoint.create(**lookup, **fields)

site = ensure(nb.dcim.sites, {"slug": "north-works"}, name="North Works", status="active")
maker = ensure(nb.dcim.manufacturers, {"slug": "frrouting"}, name="FRRouting")
dtype = ensure(nb.dcim.device_types, {"slug": "frr-router"}, model="FRR router", manufacturer=maker.id)
role = ensure(nb.dcim.device_roles, {"slug": "core-router"}, name="Core router", color="3f51b5")
platform = ensure(nb.dcim.platforms, {"slug": "frr"}, name="FRR", manufacturer=maker.id)
ensure(nb.dcim.devices, {"name": "r1"}, site=site.id, role=role.id, device_type=dtype.id, platform=platform.id,
       status="active")
PY

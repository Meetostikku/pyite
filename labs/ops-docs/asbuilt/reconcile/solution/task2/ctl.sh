# Task 2: the network is right about core1-core2 (CHG-0931 moved it to eth3): fix NetBox, with a change-log message
set -eu
echo "solution: Task 2, NetBox follows CHG-0931 (cable and addresses to eth3)"
nb-wait 110
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
MSG = "CHG-0931: the core1-core2 link moved to eth3 at both ends (ops/tracker#1); NetBox updated from discovery"
for dev, peer in (("core1", "core2"), ("core2", "core1")):
    e3 = nb.dcim.interfaces.get(device=dev, name="eth3")
    e5 = nb.dcim.interfaces.get(device=dev, name="eth5")
    for ip in nb.ipam.ip_addresses.filter(device=dev, interface="eth5"):
        ip.update({"assigned_object_type": "dcim.interface", "assigned_object_id": e3.id, "changelog_message": MSG})
    e3.update({"description": peer, "changelog_message": MSG})
    e5.update({"description": "", "changelog_message": MSG})
a5 = nb.dcim.interfaces.get(device="core1", name="eth5")
c1, c2 = (nb.dcim.interfaces.get(device=d, name="eth3") for d in ("core1", "core2"))
cable = nb.dcim.cables.get(a5.cable.id) if a5.cable else None
if cable is None:   # already moved (a second run): the cable is on eth3
    cable = nb.dcim.cables.get(c1.cable.id)
cable.update({"a_terminations": [{"object_type": "dcim.interface", "object_id": c1.id}],
              "b_terminations": [{"object_type": "dcim.interface", "object_id": c2.id}],
              "changelog_message": MSG})
print(f"cable {cable.id} ({cable.label}): core1 eth3 -- core2 eth3")
PY

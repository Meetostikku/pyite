# Task 4: each circuit names its provider's NOC (a contact assignment, role Provider NOC: isp2's circuit had none),
# then the circuits page generated from NetBox into /root/docs/tour
set -eu
echo "solution: Task 4, Provider NOC on each circuit, then circuits.md"
nb-wait 60
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
noc = nb.tenancy.contact_roles.get(name="Provider NOC")
for c in nb.circuits.circuits.all():
    contact = nb.tenancy.contacts.get(name=f"{c.provider.name} NOC")
    if not list(nb.tenancy.contact_assignments.filter(object_type="circuits.circuit", object_id=c.id,
                                                      contact_id=contact.id, role_id=noc.id)):
        nb.tenancy.contact_assignments.create({"object_type": "circuits.circuit", "object_id": c.id,
                                               "contact": contact.id, "role": noc.id, "priority": "primary",
                                               "changelog_message": "ops/tracker#2: whom to call when the circuit fails"})
    print(f"circuit {c.cid}: Provider NOC {contact.name}")
PY
docs-generate -o /root/docs/tour >/dev/null
grep -F 'ISP2-MB-7731' /root/docs/tour/circuits.md

# Task 1: priya owns the shop: a contact assignment (role Owner) on each of the two shop services
set -eu
echo "solution: Task 1, priya Owner of both shop services"
nb-wait 110
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
priya = nb.tenancy.contacts.get(name="priya")
owner = nb.tenancy.contact_roles.get(name="Owner")
for s in nb.ipam.services.filter(name="shop"):
    if not list(nb.tenancy.contact_assignments.filter(object_type="ipam.service", object_id=s.id, contact_id=priya.id,
                                                      role_id=owner.id)):
        nb.tenancy.contact_assignments.create({"object_type": "ipam.service", "object_id": s.id, "contact": priya.id,
                                               "role": owner.id, "priority": "primary",
                                               "changelog_message": "ops/tracker#2: priya owns the shop"})
    print(f"shop on {s.parent.name}: owner priya")
PY

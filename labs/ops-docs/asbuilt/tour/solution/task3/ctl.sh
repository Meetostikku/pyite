# Task 3: a journal entry on each shop service saying what changed and why, naming lee's ticket ops/tracker#2
set -eu
echo "solution: Task 3, a journal entry naming ops/tracker#2"
nb-wait 60
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
note = ("ops/tracker#2: owner priya recorded (she confirmed); depends_on now lists core1, core2, edge1 and edge2: "
        "either core can carry the shop's traffic to either edge.")
for s in nb.ipam.services.filter(name="shop"):
    old = [j for j in nb.extras.journal_entries.filter(assigned_object_type="ipam.service", assigned_object_id=s.id)
           if "ops/tracker#2" in j.comments]
    if not old:
        nb.extras.journal_entries.create({"assigned_object_type": "ipam.service", "assigned_object_id": s.id,
                                          "kind": "info", "comments": note})
    print(f"shop on {s.parent.name}: journal entry")
PY

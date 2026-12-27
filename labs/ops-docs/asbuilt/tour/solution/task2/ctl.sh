# Task 2: each shop service depends on all four routers (depends_on), whichever path its traffic takes
set -eu
echo "solution: Task 2, depends_on: all four routers"
nb-wait 60
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
ids = [nb.dcim.devices.get(name=n).id for n in ("core1", "core2", "edge1", "edge2")]
for s in nb.ipam.services.filter(name="shop"):
    s.update({"custom_fields": {"depends_on": ids},
              "changelog_message": "ops/tracker#2: the shop's traffic can cross all four routers"})
    print(f"shop on {s.parent.name}: depends on core1, core2, edge1, edge2")
PY

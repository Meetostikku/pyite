# Task 4: NetBox records what each device runs: the custom field software_version on devices, the four routers'
# releases from show version, and the netbox node on the platform it really runs (Ubuntu 26.04, not Debian 13)
set -eu
echo "solution: Task 4, software_version and the netbox node's platform"
nb-wait 60
. /root/docs/env
cat > /root/docs/versions.py <<'EOF'
import os, re, subprocess
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
MSG = "ops/tracker#2: what the device runs, from show version and /etc/os-release"
if not nb.extras.custom_fields.get(name="software_version"):
    nb.extras.custom_fields.create({"name": "software_version", "label": "Software version", "type": "text",
                                    "object_types": ["dcim.device"],
                                    "description": "the release the device reports, exactly as it reports it"})
for r in ["edge1", "edge2", "core1", "core2"]:
    first = subprocess.run(["ssh", "-n", r, "vtysh -c 'show version'"], capture_output=True, text=True,
                           check=True).stdout.splitlines()[0]
    release = re.match(r"FRRouting (\S+)", first).group(1)
    d = nb.dcim.devices.get(name=r)
    d.update({"custom_fields": {"software_version": f"FRRouting {release}"}, "changelog_message": MSG})
    print(f"{r}: platform {d.platform.name}, software_version FRRouting {release}")
generic = nb.dcim.manufacturers.get(name="Generic")
ubuntu = nb.dcim.platforms.get(slug="ubuntu-2604") or nb.dcim.platforms.create(
    {"name": "Ubuntu 26.04", "slug": "ubuntu-2604", "manufacturer": generic.id})
d = nb.dcim.devices.get(name="netbox")
d.update({"platform": ubuntu.id, "custom_fields": {"software_version": "Ubuntu 26.04.1 LTS"}, "changelog_message": MSG})
print(f"netbox: platform {ubuntu.name}, software_version Ubuntu 26.04.1 LTS")
EOF
/opt/pyite/venv/bin/python3 /root/docs/versions.py

#!/bin/bash
# ctl (docs-troubleshooting): your workstation. Python with pynetbox, Graphviz, Git, curl, jq and OpenSSH are in the image (pyite/auto);
# this script gives ctl its address on the ops LAN, your SSH key for the routers and the shop servers, the NetBox and
# Gitea logins, the team's docs tools (docs-collect, docs-reconcile, docs-generate, nw-deploy) and, once NetBox
# answers, loads Copperleaf's fixture into it (nb-seed, in the background: /run/pyite-nb-seeded when done).
# --- files this node needs, copied in by configs/embed.py from their one copy in configs/ (do not edit below)
# @embed keys/you /opt/copperleaf/keys/you 600
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you <<'EOF_YOU'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCqOOZ/DowlSxxlx77NdSEoZl9Sm5tIXm5HgA5mnb09GgAAAKD4cgl4+HIJ
eAAAAAtzc2gtZWQyNTUxOQAAACCqOOZ/DowlSxxlx77NdSEoZl9Sm5tIXm5HgA5mnb09Gg
AAAEBdNpn1p1MQmDkOm7VdLS9I2uP3FFW7PksrXduiOTqx8ao45n8OjCVLHGXHvs11IShm
X1Kbm0hebkeADmadvT0aAAAAFnlvdUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
EOF_YOU
chmod 600 /opt/copperleaf/keys/you
# @end
# @embed keys/you.pub /opt/copperleaf/keys/you.pub 644
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you.pub <<'EOF_YOU_PUB'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKo45n8OjCVLHGXHvs11IShmX1Kbm0hebkeADmadvT0a you@ctl (lab test key)
EOF_YOU_PUB
chmod 644 /opt/copperleaf/keys/you.pub
# @end
# @embed tools/docslib.py /opt/copperleaf/tools/docslib.py 644
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docslib.py <<'EOF_DOCSLIB_PY'
"""docslib: Copperleaf's network as one plain data model, read from NetBox or from the fixture file.

nb-seed, docs-reconcile and docs-generate all use it, so they agree on what "the documented network" is:

    model = docslib.from_netbox(url, token)          # what NetBox holds now
    model = docslib.from_fixture("copperleaf-netbox.yml")   # the same shape, straight from the file

The model is a dict:
    devices:  {name: {site, role, device_type, platform, status, description, primary_ip4,
                      interfaces: {name: {type, description, mgmt_only, enabled, addresses: [cidr]}},
                      contacts: [[contact, role]]}}
    cables:   [{a: [device, interface], b: [device, interface], status, label}]
    prefixes: [{prefix, status, description}]
    services: [{name, device, protocol, ports, description, depends_on: [device], contacts: [[contact, role]]}]
    contacts: {name: {title, email, phone}}
    journal:  [{device, kind, comments}]
    circuits: [{cid, provider, type, status, commit_rate, description, site, where, contacts: [[contact, role]]}]
              (site and where: the A end's site and its description, the edge interface the circuit reaches)
"""
import os
import time

import yaml

FIXTURE = os.environ.get("COPPERLEAF_FIXTURE", "/opt/copperleaf/copperleaf-netbox.yml")


def from_fixture(path=FIXTURE, as_fixed=False):
    with open(path) as f:
        data = yaml.safe_load(f)
    if as_fixed:
        data = fixed_raw(data)
    devices = {}
    for d in data["devices"]:
        ifaces = {}
        for i in d.get("interfaces", []):
            ifaces[i["name"]] = {"type": i.get("type", "1000base-t"), "description": i.get("description", "") or "",
                                 "mgmt_only": bool(i.get("mgmt_only", False)), "enabled": i.get("enabled", True),
                                 "addresses": list(i.get("addresses", []))}
        devices[d["name"]] = {"site": d["site"], "role": d["role"], "device_type": d["device_type"],
                              "platform": d.get("platform"), "status": d.get("status", "active"),
                              "description": d.get("description", ""), "primary_ip4": d.get("primary_ip4"),
                              "interfaces": ifaces, "contacts": [list(c) for c in d.get("contacts", [])]}
    cables = [{"a": list(c["a"]), "b": list(c["b"]), "status": c.get("status", "connected"),
               "label": c.get("label", "")} for c in data.get("cables", [])]
    services = [{"name": s["name"], "device": s["device"], "protocol": s.get("protocol", "tcp"),
                 "ports": list(s.get("ports", [])), "description": s.get("description", ""),
                 "depends_on": sorted(s.get("depends_on", [])), "contacts": [list(c) for c in s.get("contacts", [])]}
                for s in data.get("services", [])]
    circuits = [{"cid": c["cid"], "provider": c["provider"], "type": c["type"], "status": c.get("status", "active"),
                 "commit_rate": c.get("commit_rate"), "description": c.get("description", ""),
                 "site": (c.get("termination") or {}).get("site"),
                 "where": (c.get("termination") or {}).get("description", ""),
                 "contacts": [list(x) for x in c.get("contacts", [])]} for c in data.get("circuits", [])]
    return {"source": f"fixture {os.path.basename(path)}" + (" (as docs-asbuilt fixes it)" if as_fixed else ""), "raw": data, "devices": devices, "cables": cables,
            "prefixes": [dict(p) for p in data.get("prefixes", [])], "services": services,
            "contacts": {c["name"]: {k: c.get(k, "") for k in ("title", "email", "phone")}
                         for c in data.get("contacts", [])},
            "journal": [dict(j) for j in data.get("journal", [])], "circuits": circuits}


def _env_file(name, path="/root/docs/env"):
    """NAME from ctl's env file (export NAME=value), for checks that run without a login shell."""
    try:
        for line in open(path):
            if line.startswith(f"export {name}="):
                return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return None


def connect(url=None, token=None):
    """A pynetbox API object for NetBox: NETBOX_URL (default http://netbox) and NETBOX_TOKEN from the environment,
    else from ctl's /root/docs/env."""
    import pynetbox
    url = url or os.environ.get("NETBOX_URL") or _env_file("NETBOX_URL") or "http://netbox"
    token = token or os.environ.get("NETBOX_TOKEN") or _env_file("NETBOX_TOKEN")
    if not token:
        raise SystemExit("no NetBox token: set NETBOX_TOKEN")
    nb = pynetbox.api(url, token=token)
    import requests
    from requests.adapters import HTTPAdapter

    class _Timeout(HTTPAdapter):            # no NetBox call waits more than 20 s (pynetbox sets none of its own)
        def send(self, *a, **k):
            k["timeout"] = k.get("timeout") or 20
            return super().send(*a, **k)
    s = requests.Session()
    s.mount("http://", _Timeout(max_retries=3)); s.mount("https://", _Timeout(max_retries=3))
    nb.http_session = s
    return nb


def wait_for_netbox(nb, seconds=300):
    """Wait until NetBox's API answers (it is up about 15 s after the lab starts)."""
    deadline = time.time() + seconds
    while True:
        try:
            return nb.status()
        except Exception:
            if time.time() > deadline:
                raise
            time.sleep(2)


def _val(x):
    """A choice field's value (status, type, kind) whatever shape pynetbox gives it."""
    if x is None:
        return None
    return getattr(x, "value", x)


def _ends(terminations):
    out = []
    for t in terminations or []:
        obj = t.object if hasattr(t, "object") else t["object"]
        dev = obj.device.name if hasattr(obj, "device") else obj["device"]["name"]
        name = obj.name if hasattr(obj, "name") else obj["name"]
        out.append([dev, name])
    return out


def from_netbox(nb=None):
    nb = nb or connect()
    devices = {}
    for d in nb.dcim.devices.all():
        devices[d.name] = {"site": d.site.name, "role": d.role.name, "device_type": d.device_type.model,
                           "platform": d.platform.name if d.platform else None, "status": _val(d.status),
                           "description": d.description or "",
                           "primary_ip4": d.primary_ip4.address if d.primary_ip4 else None,
                           "interfaces": {}, "contacts": [], "id": d.id}
    by_id = {v["id"]: k for k, v in devices.items()}
    for i in nb.dcim.interfaces.all():
        devices[i.device.name]["interfaces"][i.name] = {
            "type": _val(i.type), "description": i.description or "", "mgmt_only": bool(i.mgmt_only),
            "enabled": bool(i.enabled), "addresses": [], "id": i.id}
    for ip in nb.ipam.ip_addresses.all():
        o = ip.assigned_object
        if o is not None and getattr(ip, "assigned_object_type", "") == "dcim.interface":
            devices[o.device.name]["interfaces"][o.name]["addresses"].append(ip.address)
    for dev in devices.values():
        for i in dev["interfaces"].values():
            i["addresses"].sort()
    cables = []
    for c in nb.dcim.cables.all():
        a, b = _ends(c.a_terminations), _ends(c.b_terminations)
        if len(a) == 1 and len(b) == 1:
            cables.append({"a": a[0], "b": b[0], "status": _val(c.status), "label": c.label or "", "id": c.id})
    contacts = {c.name: {"title": c.title or "", "email": c.email or "", "phone": c.phone or "", "id": c.id}
                for c in nb.tenancy.contacts.all()}
    services, svc_by_id = [], {}
    for s in nb.ipam.services.all():
        dev = getattr(s, "device", None)
        if dev is not None:
            dname = dev.name
        else:   # NetBox 4.3 and later: a service belongs to a parent object
            dname = by_id.get(s.parent_object_id) if getattr(s, "parent_object_type", "") == "dcim.device" else None
        deps = (s.custom_fields or {}).get("depends_on") or []
        svc = {"name": s.name, "device": dname, "protocol": _val(s.protocol), "ports": list(s.ports),
               "description": s.description or "",
               "depends_on": sorted(x["name"] if isinstance(x, dict) else getattr(x, "name", str(x)) for x in deps),
               "contacts": [], "id": s.id}
        services.append(svc)
        svc_by_id[s.id] = svc
    circuits, cct_by_id = [], {}
    for c in nb.circuits.circuits.all():
        cct = {"cid": c.cid, "provider": c.provider.name, "type": c.type.name, "status": _val(c.status),
               "commit_rate": c.commit_rate, "description": c.description or "", "site": None, "where": "",
               "contacts": [], "id": c.id}
        circuits.append(cct)
        cct_by_id[c.id] = cct
    for t in nb.circuits.circuit_terminations.all():
        cct = cct_by_id.get(t.circuit.id)
        if cct is not None and _val(t.term_side) == "A":
            term = getattr(t, "termination", None)
            cct["site"] = term.get("name") if isinstance(term, dict) else getattr(term, "name", None)
            cct["where"] = t.description or ""
    circuits.sort(key=lambda c: c["cid"])
    for a in nb.tenancy.contact_assignments.all():
        pair = [a.contact.name, a.role.name if a.role else ""]
        if a.object_type == "dcim.device" and a.object_id in by_id:
            devices[by_id[a.object_id]]["contacts"].append(pair)
        elif a.object_type == "ipam.service" and a.object_id in svc_by_id:
            svc_by_id[a.object_id]["contacts"].append(pair)
        elif a.object_type == "circuits.circuit" and a.object_id in cct_by_id:
            cct_by_id[a.object_id]["contacts"].append(pair)
    journal = []
    for j in nb.extras.journal_entries.all():
        if j.assigned_object_type == "dcim.device" and j.assigned_object_id in by_id:
            journal.append({"device": by_id[j.assigned_object_id], "kind": _val(j.kind), "comments": j.comments})
    prefixes = [{"prefix": p.prefix, "status": _val(p.status), "description": p.description or ""}
                for p in nb.ipam.prefixes.all()]
    services.sort(key=lambda s: (s["name"], s["device"] or ""))
    return {"source": f"NetBox {nb.base_url.rsplit('/api', 1)[0]}", "devices": devices, "cables": cables,
            "prefixes": prefixes, "services": services, "contacts": contacts, "journal": journal, "circuits": circuits}


def fixed_raw(data):
    """The fixture's data as docs-asbuilt leaves it: what the modules after ops-docs publish (docs-generate --fixed)
    and what docs-troubleshooting starts from (nb-seed --fixed).

    docs-asbuilt-tour: priya owns the shop, each shop service depends on all four routers, and each circuit names
    its provider's NOC.
    docs-asbuilt-reconcile: the core1-core2 cable, its addresses and descriptions move from eth5 to eth3 (CHG-0931).
    """
    import copy
    data = copy.deepcopy(data)
    for s in data["services"]:
        if s["name"] == "shop":
            s["depends_on"] = ["core1", "core2", "edge1", "edge2"]
            if ["priya", "Owner"] not in [list(c) for c in s.get("contacts", [])]:
                s["contacts"] = [["priya", "Owner"]] + [list(c) for c in s.get("contacts", [])]
    for c in data.get("circuits", []):
        noc = [f"{c['provider']} NOC", "Provider NOC"]
        if noc not in [list(x) for x in c.get("contacts", [])]:
            c["contacts"] = [list(x) for x in c.get("contacts", [])] + [noc]
    for c in data["cables"]:
        if link_key(c["a"], c["b"]) == (("core1", "eth5"), ("core2", "eth5")):
            c["a"], c["b"] = ["core1", "eth3"], ["core2", "eth3"]
    for d in data["devices"]:
        if d["name"] in ("core1", "core2"):
            ifs = {i["name"]: i for i in d["interfaces"]}
            ifs["eth3"]["description"], ifs["eth5"]["description"] = ifs["eth5"]["description"], ""
            ifs["eth3"]["addresses"], ifs["eth5"]["addresses"] = ifs["eth5"].get("addresses", []), []
    return data


def load(source, as_fixed=False):
    """source: 'netbox' (NETBOX_URL/NETBOX_TOKEN) or a path to the fixture file (as_fixed: with docs-asbuilt's fixes)."""
    if source == "netbox":
        return from_netbox()
    return from_fixture(source, as_fixed)


def link_key(a, b):
    """One key per link whichever end is written first: ((device, interface), (device, interface)), sorted."""
    return tuple(sorted([tuple(a), tuple(b)]))
EOF_DOCSLIB_PY
chmod 644 /opt/copperleaf/tools/docslib.py
# @end
# @embed tools/nb-seed /opt/copperleaf/tools/nb-seed 755
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/nb-seed <<'EOF_NB_SEED'
#!/opt/pyite/venv/bin/python3
"""nb-seed: load Copperleaf's fixture (copperleaf-netbox.yml) into NetBox, from scratch.

    nb-seed [--fixed] [FIXTURE]   default /opt/copperleaf/copperleaf-netbox.yml; NETBOX_URL and NETBOX_TOKEN from env
    --fixed: load the data as docs-asbuilt leaves it (docslib.fixed_raw), for labs that start after it

Safe to run again: it first deletes every object of the kinds it loads (this NetBox holds only Copperleaf), then
creates them all, so a re-run resets NetBox to the fixture. Every write carries a change-log message
("nb-seed: ..."), so NetBox's change log shows where the data came from. When done it writes /run/pyite-nb-seeded
(the seconds it took), which the labs' checks wait for.
"""
import sys
import time

sys.path.insert(0, "/opt/copperleaf/tools")
import docslib  # noqa: E402

MSG = "nb-seed: Copperleaf fixture"
start = time.time()
argv = sys.argv[1:]
as_fixed = "--fixed" in argv
argv = [a for a in argv if a != "--fixed"]
path = argv[0] if argv else docslib.FIXTURE
nb = docslib.connect()
# the seed's own calls may take up to 120 s each: on a busy Windows laptop NetBox's one worker answers a bulk write
# slower than docslib's 20 s, and one timed-out call ended the whole seed (#1999)
import requests.adapters  # noqa: E402
class _SeedTimeout(requests.adapters.HTTPAdapter):
    def send(self, *a, **k):
        k["timeout"] = 120
        return super().send(*a, **k)
nb.http_session.mount("http://", _SeedTimeout(max_retries=3))
docslib.wait_for_netbox(nb)
data = docslib.from_fixture(path, as_fixed)["raw"]


def wipe(endpoint, **flt):
    objs = list(endpoint.filter(**flt)) if flt else list(endpoint.all())
    if objs:
        endpoint.delete(objs)


def bulk(endpoint, items):
    """Create a list of objects in one request; every item gets the change-log message."""
    if not items:
        return []
    for it in items:
        it["changelog_message"] = MSG
    out = endpoint.create(items)
    return out if isinstance(out, list) else [out]


# ---- reset: the newest kinds first, so nothing is still in use when it goes
for ep in (nb.extras.journal_entries, nb.tenancy.contact_assignments, nb.ipam.services, nb.dcim.cables,
           nb.circuits.circuit_terminations, nb.circuits.circuits, nb.circuits.circuit_types, nb.circuits.providers):
    wipe(ep)
for d in nb.dcim.devices.all():                     # the primary address first, or the address can't go
    if d.primary_ip4:
        d.update({"primary_ip4": None})
for ep in (nb.ipam.ip_addresses, nb.dcim.devices, nb.ipam.prefixes, nb.tenancy.contacts, nb.tenancy.contact_roles,
           nb.dcim.platforms, nb.dcim.device_types, nb.dcim.device_roles, nb.dcim.manufacturers, nb.dcim.sites):
    wipe(ep)
wipe(nb.extras.custom_fields, name="depends_on")

# ---- the catalogue
site = {s.name: s.id for s in bulk(nb.dcim.sites, [dict(s) for s in data["sites"]])}
mfr = {m.name: m.id for m in bulk(nb.dcim.manufacturers, [dict(m) for m in data["manufacturers"]])}
dtype = {t.model: t.id for t in bulk(nb.dcim.device_types, [
    {"model": t["model"], "slug": t["slug"], "manufacturer": mfr[t["manufacturer"]]} for t in data["device_types"]])}
role = {r.name: r.id for r in bulk(nb.dcim.device_roles, [dict(r) for r in data["device_roles"]])}
plat = {p.name: p.id for p in bulk(nb.dcim.platforms, [
    {"name": p["name"], "slug": p["slug"], "manufacturer": mfr[p["manufacturer"]]} for p in data["platforms"]])}
crole = {r.name: r.id for r in bulk(nb.tenancy.contact_roles, [dict(r) for r in data["contact_roles"]])}
contact = {c.name: c.id for c in bulk(nb.tenancy.contacts, [dict(c) for c in data["contacts"]])}
nb.extras.custom_fields.create({
    "name": "depends_on", "label": "Depends on", "type": "multiobject", "related_object_type": "dcim.device",
    "object_types": ["ipam.service"], "required": False,
    "description": "the devices this service's traffic needs: if one fails, the service may fail"})

# ---- devices, interfaces, addresses
dev = {d.name: d.id for d in bulk(nb.dcim.devices, [
    {"name": d["name"], "site": site[d["site"]], "role": role[d["role"]], "device_type": dtype[d["device_type"]],
     "platform": plat.get(d.get("platform")), "status": d.get("status", "active"),
     "description": d.get("description", "")} for d in data["devices"]])}
ifs = []
for d in data["devices"]:
    for i in d.get("interfaces", []):
        ifs.append({"device": dev[d["name"]], "name": i["name"], "type": i.get("type", "1000base-t"),
                    "description": i.get("description", "") or "", "mgmt_only": bool(i.get("mgmt_only", False)),
                    "enabled": i.get("enabled", True)})
iface = {}
for i in bulk(nb.dcim.interfaces, ifs):
    iface[(i.device.name, i.name)] = i.id
ips = []
for d in data["devices"]:
    for i in d.get("interfaces", []):
        for a in i.get("addresses", []):
            ips.append({"address": a, "status": "active", "assigned_object_type": "dcim.interface",
                        "assigned_object_id": iface[(d["name"], i["name"])]})
ipid = {(i.assigned_object.device.name, i.address): i.id for i in bulk(nb.ipam.ip_addresses, ips)}
for d in data["devices"]:
    if d.get("primary_ip4"):
        nb.dcim.devices.get(dev[d["name"]]).update(
            {"primary_ip4": ipid[(d["name"], d["primary_ip4"])], "changelog_message": MSG})

# ---- cables, prefixes
bulk(nb.dcim.cables, [
    {"a_terminations": [{"object_type": "dcim.interface", "object_id": iface[tuple(c["a"])]}],
     "b_terminations": [{"object_type": "dcim.interface", "object_id": iface[tuple(c["b"])]}],
     "status": c.get("status", "connected"), "label": c.get("label", ""), "type": "cat6"} for c in data["cables"]])
bulk(nb.ipam.prefixes, [dict(p) for p in data["prefixes"]])

# ---- services (on a device: parent_object_* since NetBox 4.3), their dependencies and contacts
svcs = bulk(nb.ipam.services, [
    {"parent_object_type": "dcim.device", "parent_object_id": dev[s["device"]], "name": s["name"],
     "protocol": s.get("protocol", "tcp"), "ports": s["ports"], "description": s.get("description", ""),
     "custom_fields": {"depends_on": [dev[x] for x in s.get("depends_on", [])]}} for s in data["services"]])
assign = []
for s, obj in zip(data["services"], svcs):
    for c, r in s.get("contacts", []):
        assign.append({"object_type": "ipam.service", "object_id": obj.id, "contact": contact[c], "role": crole[r],
                       "priority": "primary"})
for d in data["devices"]:
    for c, r in d.get("contacts", []):
        assign.append({"object_type": "dcim.device", "object_id": dev[d["name"]], "contact": contact[c],
                       "role": crole[r], "priority": "primary"})
# ---- circuits: the providers, what Copperleaf buys from them, where each one ends, and whom to call (contacts)
prov = {p.name: p.id for p in bulk(nb.circuits.providers, [dict(p) for p in data.get("providers", [])])}
ctype = {t.name: t.id for t in bulk(nb.circuits.circuit_types, [dict(t) for t in data.get("circuit_types", [])])}
ccts = bulk(nb.circuits.circuits, [
    {"cid": c["cid"], "provider": prov[c["provider"]], "type": ctype[c["type"]], "status": c.get("status", "active"),
     "commit_rate": c.get("commit_rate"), "description": c.get("description", "")} for c in data.get("circuits", [])])
bulk(nb.circuits.circuit_terminations, [
    {"circuit": obj.id, "term_side": "A", "termination_type": "dcim.site", "termination_id": site[c["termination"]["site"]],
     "description": c["termination"].get("description", "")}
    for c, obj in zip(data.get("circuits", []), ccts) if c.get("termination")])
for c, obj in zip(data.get("circuits", []), ccts):
    for cc, r in c.get("contacts", []):
        assign.append({"object_type": "circuits.circuit", "object_id": obj.id, "contact": contact[cc], "role": crole[r],
                       "priority": "primary"})
bulk(nb.tenancy.contact_assignments, assign)
bulk(nb.extras.journal_entries, [
    {"assigned_object_type": "dcim.device", "assigned_object_id": dev[j["device"]], "kind": j.get("kind", "info"),
     "comments": j["comments"]} for j in data.get("journal", [])])

took = time.time() - start
with open("/run/pyite-nb-seeded", "w") as f:
    f.write(f"{took:.1f}\n")
print(f"nb-seed: {len(dev)} devices, {len(iface)} interfaces, {len(data['cables'])} cables, {len(ips)} addresses, "
      f"{len(data['prefixes'])} prefixes, {len(svcs)} services, {len(ccts)} circuits, {len(contact)} contacts in {took:.1f} s")
EOF_NB_SEED
chmod 755 /opt/copperleaf/tools/nb-seed
# @end
# @embed tools/docs-collect /opt/copperleaf/tools/docs-collect 755
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docs-collect <<'EOF_DOCS_COLLECT'
#!/opt/pyite/venv/bin/python3
"""docs-collect: ask the running network what it is connected to, and write it down as one file.

    docs-collect [-o discovery.json] [--routers edge1,edge2,core1,core2] [--hosts web1,web2]

Over SSH (as netops, with your key) it runs on each router:
    lldpcli -f json show neighbors      who lldpd hears on each port: the neighbor's name and port
    ip -j addr show                     the router's interfaces, their state and IPv4 addresses
    ip -j neigh show                    the neighbor table: which addresses answer on which interface
    vtysh -c 'show interface json'      FRR's view of each interface, with its description
    vtysh -c 'show ip ospf neighbor json'
and on each host `ip -j addr show`, after one ping to its default gateway (so the router's neighbor table holds the
host even if it has been quiet). eth0 (the lab's own management network) is left out everywhere.

Then it joins the answers into one list of links, each (device, interface, peer device, peer interface), with how
it was seen: "lldp" (the neighbor said its name and port), or "neighbor-table" (an interface where lldpd heard
nobody, but exactly one known device's address answers there: hosts without lldpd, such as web1, are found so).
The raw answers stay in the file too, so you can check every link against what a node really said.
"""
import argparse
import datetime
import json
import subprocess
import sys

p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
p.add_argument("-o", "--output", default="discovery.json")
p.add_argument("--routers", default="edge1,edge2,core1,core2")
p.add_argument("--hosts", default="web1,web2")
args = p.parse_args()
routers = [r for r in args.routers.split(",") if r]
hosts = [h for h in args.hosts.split(",") if h]


def ssh(node, cmd):
    # two tries, 20 s to connect and 60 s to answer each: on a busy machine a login has taken over 5 s (#2750)
    for attempt in (1, 2):
        try:
            r = subprocess.run(["ssh", "-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=20",
                                "-o", "StrictHostKeyChecking=accept-new", "-o", "LogLevel=ERROR", f"netops@{node}", cmd],
                               capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            err = "no answer within 60 s"
        else:
            if r.returncode == 0:
                return json.loads(r.stdout or "null")
            err = r.stderr.strip() or "exit " + str(r.returncode)
    raise RuntimeError(f"{node}: {cmd}: {err}")


def lldp_neighbors(raw):
    """[(local interface, peer system name, peer port)] from lldpcli's json (one neighbor: a dict; more: a list)."""
    out = []
    ifs = ((raw or {}).get("lldp") or {}).get("interface") or []
    if isinstance(ifs, dict):
        ifs = [ifs]
    for entry in ifs:
        for local, n in entry.items():
            chassis = n.get("chassis") or {}
            name = next(iter(chassis), None) if isinstance(chassis, dict) else None
            if name == "id" or name is None:            # a chassis without a system name: no name to record
                continue
            port = n.get("port") or {}
            pid = port.get("id") or {}
            peer_port = pid.get("value") if pid.get("type") == "ifname" else port.get("descr") or pid.get("value")
            out.append((local, name, peer_port))
    return out


raw, errors = {}, []
for node in hosts:          # hosts first: their ping puts them in the routers' neighbor tables
    try:
        ssh(node, "ping -c 1 -W 3 $(ip route show default | awk '{print $3; exit}') >/dev/null 2>&1; echo null")
        raw[node] = {"kind": "host", "addr": ssh(node, "ip -j addr show")}
    except Exception as e:
        errors.append(str(e))
for node in routers:
    try:
        raw[node] = {"kind": "router",
                     "lldp": ssh(node, "lldpcli -f json show neighbors"),
                     "addr": ssh(node, "ip -j addr show"),
                     "neigh": ssh(node, "ip -j neigh show"),
                     "frr_interfaces": ssh(node, "vtysh -c 'show interface json'"),
                     "ospf_neighbors": ssh(node, "vtysh -c 'show ip ospf neighbor json'")}
    except Exception as e:                                # a node that doesn't answer is recorded, not fatal
        errors.append(str(e))

# ---- each node's interfaces: state, IPv4 addresses, and (routers) FRR's description
interfaces = {}
owner = {}                                                # IPv4 address -> (device, interface)
for node, r in raw.items():
    interfaces[node] = {}
    frr = r.get("frr_interfaces") or {}
    for i in r["addr"]:
        name = i["ifname"]
        if name == "eth0" or (name == "lo" and r["kind"] == "host"):
            continue
        addrs = sorted(f"{a['local']}/{a['prefixlen']}" for a in i.get("addr_info", [])
                       if a.get("family") == "inet" and not a["local"].startswith("127."))
        if name == "lo" and not addrs:
            continue
        rec = {"enabled": "UP" in i.get("flags", []), "addresses": addrs}
        if r["kind"] == "router":
            rec["description"] = (frr.get(name) or {}).get("description", "")
        interfaces[node][name] = rec
        for a in addrs:
            owner[a.split("/")[0]] = (node, name)

# ---- links
links = {}


def add(a, b, how):
    key = tuple(sorted([a, b]))
    links.setdefault(key, set()).add(how)


for node, r in raw.items():
    if r["kind"] != "router":
        continue
    heard = set()
    for local, peer, peer_port in lldp_neighbors(r["lldp"]):
        if local == "eth0":
            continue
        heard.add(local)
        add((node, local), (peer, peer_port), "lldp")
    by_if = {}
    for n in r["neigh"]:
        if n.get("dev") in (None, "eth0") or "FAILED" in n.get("state", []) or "INCOMPLETE" in n.get("state", []):
            continue
        if n.get("dst") in owner:
            by_if.setdefault(n["dev"], set()).add(owner[n["dst"]])
    for local, peers in by_if.items():
        if local not in heard and len({d for d, _ in peers}) == 1:
            add((node, local), next(iter(peers)), "neighbor-table")

out = {
    "collected_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "sources": {n: r["kind"] for n, r in raw.items()},
    "lldp_sources": sorted(n for n, r in raw.items() if r["kind"] == "router"),
    "errors": errors,
    "links": [{"a": list(a), "b": list(b), "seen_by": sorted(h)} for (a, b), h in sorted(links.items())],
    "interfaces": interfaces,
    "raw": raw,
}
with open(args.output, "w") as f:
    json.dump(out, f, indent=1, sort_keys=False)
print(f"docs-collect: {len(out['links'])} links from {len(raw)} nodes "
      f"({', '.join(sorted(raw))}) -> {args.output}")
for e in errors:
    print(f"  not collected: {e}", file=sys.stderr)
sys.exit(1 if errors else 0)
EOF_DOCS_COLLECT
chmod 755 /opt/copperleaf/tools/docs-collect
# @end
# @embed tools/docs-reconcile /opt/copperleaf/tools/docs-reconcile 755
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docs-reconcile <<'EOF_DOCS_RECONCILE'
#!/opt/pyite/venv/bin/python3
"""docs-reconcile: compare what NetBox documents with what discovery found, and report every difference.

    docs-reconcile [discovery.json] [--source netbox|FIXTURE] [--json]

Links: each NetBox cable whose status is connected, and each discovered link, sorted into
    in both            documented and seen: nothing to do
    NetBox only        documented, not seen: the cable is gone, moved, down, or recorded on the wrong port
    discovered only    seen, not documented: a link nobody recorded (or recorded on the wrong port)
    not checked        documented, but neither end can be asked (no lldpd, no login): discovery can't confirm it
Interfaces, on every node discovery logged into: the description (routers: FRR's), enabled or not, and the IPv4
addresses, NetBox's value beside the node's.

It never changes anything: which side is wrong is a decision for a person (fix NetBox with a change-log message
naming the ticket, or fix the network through netops/network). Exit 0 when there is nothing to fix (only "in
both" and "not checked"), 1 when there is.
"""
import argparse
import json
import sys

sys.path.insert(0, "/opt/copperleaf/tools")
import docslib  # noqa: E402

p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
p.add_argument("discovery", nargs="?", default="discovery.json")
p.add_argument("--source", default="netbox", help="netbox (default) or the fixture file")
p.add_argument("--json", action="store_true", help="print the report as JSON")
args = p.parse_args()

with open(args.discovery) as f:
    disc = json.load(f)
model = docslib.load(args.source)

documented = {docslib.link_key(c["a"], c["b"]): c for c in model["cables"] if c["status"] == "connected"}
seen = {docslib.link_key(l["a"], l["b"]): l for l in disc["links"]}
askable = set(disc.get("lldp_sources", []))

both, nb_only, disc_only, unchecked = [], [], [], []
for k, c in sorted(documented.items()):
    if k in seen:
        both.append(k)
    elif {k[0][0], k[1][0]} & askable:
        nb_only.append(k)
    else:
        unchecked.append(k)
for k in sorted(seen):
    if k not in documented:
        disc_only.append(k)

diffs = []
for node, ifaces in sorted(disc["interfaces"].items()):
    dev = model["devices"].get(node)
    if dev is None:
        diffs.append({"device": node, "interface": "", "field": "device", "netbox": "(missing)", "network": "present"})
        continue
    for name, real in sorted(ifaces.items()):
        doc = dev["interfaces"].get(name)
        if doc is None:
            diffs.append({"device": node, "interface": name, "field": "interface", "netbox": "(missing)",
                          "network": "present"})
            continue
        if "description" in real and real["description"] != doc["description"]:
            diffs.append({"device": node, "interface": name, "field": "description", "netbox": doc["description"],
                          "network": real["description"]})
        if real["enabled"] != doc["enabled"]:
            diffs.append({"device": node, "interface": name, "field": "enabled", "netbox": doc["enabled"],
                          "network": real["enabled"]})
        if sorted(real["addresses"]) != sorted(doc["addresses"]):
            diffs.append({"device": node, "interface": name, "field": "addresses",
                          "netbox": ", ".join(sorted(doc["addresses"])) or "(none)",
                          "network": ", ".join(sorted(real["addresses"])) or "(none)"})


def fmt(k):
    (a, ai), (b, bi) = k
    return f"{a} {ai} -- {b} {bi}"


drift = bool(nb_only or disc_only or diffs)
if args.json:
    print(json.dumps({"netbox": model["source"], "discovery": disc["collected_at"],
                      "both": [fmt(k) for k in both], "netbox_only": [fmt(k) for k in nb_only],
                      "discovered_only": [fmt(k) for k in disc_only], "not_checked": [fmt(k) for k in unchecked],
                      "interfaces": diffs, "drift": drift}, indent=1))
else:
    print(f"docs-reconcile: {model['source']} against discovery of {disc['collected_at']}")
    print(f"\nlinks in both: {len(both)}")
    for title, rows, how in (("NetBox only (documented, not seen)", nb_only, ""),
                             ("discovered only (seen, not documented)", disc_only, "seen_by"),
                             ("not checked (neither end can be asked)", unchecked, "")):
        print(f"\n{title}: {len(rows)}")
        for k in rows:
            extra = f"   [{', '.join(seen[k]['seen_by'])}]" if how else ""
            print(f"  {fmt(k)}{extra}")
    print(f"\ninterfaces that differ: {len(diffs)}")
    for d in diffs:
        print(f"  {d['device']} {d['interface']} {d['field']}: NetBox {d['netbox']!r}, network {d['network']!r}")
    print("\nnothing to fix" if not drift else "\nto fix: decide for each difference which side is wrong")
sys.exit(1 if drift else 0)
EOF_DOCS_RECONCILE
chmod 755 /opt/copperleaf/tools/docs-reconcile
# @end
# @embed tools/docs-generate /opt/copperleaf/tools/docs-generate 755
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docs-generate <<'EOF_DOCS_GENERATE'
#!/opt/pyite/venv/bin/python3
"""docs-generate: write Copperleaf's network documentation from NetBox (or from the fixture file).

    docs-generate [-o site] [--source netbox|FIXTURE] [--discovery discovery.json]

Writes into the output folder (Markdown and SVG, which Gitea shows as they are):
    README.md           the index: what is here and where it came from
    network.dot/.svg    the diagram: one box per device, grouped by site, one line per connected cable
    devices.md          every device: site, role, platform, management address, operator
    ip-plan.md          every prefix, and every address in it with its device and interface
    services/*.md       one page per service: owner, operators, ports, and its dependency tree (depends_on)
    contacts.md         who to call for what
    circuits.md         every circuit Copperleaf buys: provider, rate, where it ends, and the provider's NOC to call
--fixed (with --source FIXTURE) applies the fixes docs-asbuilt makes, for the modules after ops-docs. And with --discovery also
    discovered.dot/.svg the same diagram drawn from discovery instead of NetBox
    overlay.dot/.svg    both on one drawing: black in both, red dashed NetBox only, blue discovered only
Only cables whose status is connected are drawn: a planned cable is not there yet. The output holds no timestamp,
so it changes only when the network's documentation does (the discovery's time stays in discovery.json). Graphviz's dot draws the SVG files.
"""
import argparse
import ipaddress
import json
import os
import subprocess
import sys

sys.path.insert(0, "/opt/copperleaf/tools")
import docslib  # noqa: E402

p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
p.add_argument("-o", "--output", default="site")
p.add_argument("--source", default="netbox", help="netbox (default) or the fixture file")
p.add_argument("--fixed", action="store_true",
               help="with --source FIXTURE: the data as docs-asbuilt leaves it (what the later modules publish)")
p.add_argument("--discovery", help="discovery.json from docs-collect: also draw the discovered network and the overlay")
args = p.parse_args()

m = docslib.load(args.source, as_fixed=args.fixed)
out = args.output
os.makedirs(os.path.join(out, "services"), exist_ok=True)
written = []


def write(name, text):
    path = os.path.join(out, name)
    with open(path, "w") as f:
        f.write(text)
    written.append(name)


def render(name):
    """network.dot -> network.svg with Graphviz (skipped, with a note, where dot is missing)."""
    try:
        subprocess.run(["dot", "-Tsvg", "-o", os.path.join(out, name + ".svg"), os.path.join(out, name + ".dot")],
                       check=True, capture_output=True, text=True)
        written.append(name + ".svg")
    except FileNotFoundError:
        print(f"docs-generate: no Graphviz (dot) here: {name}.svg not drawn", file=sys.stderr)


def q(s):
    return '"' + str(s).replace('"', '\\"') + '"'


def is_lan(k):
    return any(d == "sw1" for d, _ in k)


def dot(title, edges):
    """edges: {link key: style dict}. Devices grouped by site; ops-LAN links drawn light."""
    used = {d for k in edges for d, _ in k}
    lines = [f"graph {q(title)} {{", '  graph [rankdir=TB, fontname="Helvetica", fontsize=11, labelloc=t, '
             f'label={q(title)}];', '  node [shape=box, style="rounded,filled", fillcolor="#f5f5f5", '
             'fontname="Helvetica", fontsize=10];', '  edge [fontname="Helvetica", fontsize=8];']
    sites = {}
    for name in sorted(used):
        site = m["devices"].get(name, {}).get("site", "not in NetBox")
        sites.setdefault(site, []).append(name)
    for n, (site, names) in enumerate(sorted(sites.items())):
        lines.append(f"  subgraph cluster_{n} {{ label={q(site)}; style=dashed; color=\"#999999\";")
        for name in names:
            d = m["devices"].get(name)
            label = f"{name}\\n{d['role']}" if d else f"{name}\\n(not in NetBox)"
            lines.append(f"    {q(name)} [label={q(label)}];")
        lines.append("  }")
    for k in sorted(edges):
        (a, ai), (b, bi) = k
        st = dict(edges[k])
        if is_lan(k):
            st.setdefault("color", "#bbbbbb")
        attrs = ", ".join(f"{key}={q(v)}" for key, v in sorted(st.items()))
        lines.append(f"  {q(a)} -- {q(b)} [taillabel={q(ai)}, headlabel={q(bi)}{', ' + attrs if attrs else ''}];")
    lines.append("}")
    return "\n".join(lines) + "\n"


documented = {docslib.link_key(c["a"], c["b"]): c for c in m["cables"] if c["status"] == "connected"}
write("network.dot", dot("Copperleaf Outfitters: the network as documented in NetBox", {k: {} for k in documented}))
render("network")

# ---- devices
def mgmt(d):
    return (d["primary_ip4"] or "—").split("/")[0]


def who(pairs, role=None):
    return ", ".join(c for c, r in pairs if role is None or r == role) or "—"


rows = ["# Devices", "", f"From {m['source']}. One row per device; the operator is the first person to ask.", "",
        "| Device | Site | Role | Platform | Management address | Operator | Description |",
        "|---|---|---|---|---|---|---|"]
for name, d in sorted(m["devices"].items()):
    op = who(d["contacts"], "Operator") if who(d["contacts"], "Operator") != "—" else who(d["contacts"])
    rows.append(f"| {name} | {d['site']} | {d['role']} | {d['platform'] or '—'} | {mgmt(d)} | {op} | {d['description']} |")
write("devices.md", "\n".join(rows) + "\n")

# ---- IP plan
addrs = []
for name, d in m["devices"].items():
    for ifn, i in d["interfaces"].items():
        for a in i["addresses"]:
            addrs.append((ipaddress.ip_interface(a), name, ifn))
rows = ["# IP plan", "", f"From {m['source']}. Each prefix, then every address NetBox has inside it (an address shows",
        "under the smallest prefix that holds it; a container lists only the addresses no smaller prefix holds).", ""]
nets = [ipaddress.ip_network(p["prefix"]) for p in m["prefixes"]]


def home(a):
    """The smallest prefix of the plan that holds address a."""
    inside = [n for n in nets if a.ip in n]
    return max(inside, key=lambda n: n.prefixlen) if inside else None


for pfx in sorted(m["prefixes"], key=lambda x: ipaddress.ip_network(x["prefix"])):
    net = ipaddress.ip_network(pfx["prefix"])
    rows += [f"## {pfx['prefix']} ({pfx['status']})", "", pfx["description"] or "", ""]
    inside = sorted((a for a in addrs if home(a[0]) == net), key=lambda a: a[0].ip)
    if inside:
        rows += ["| Address | Device | Interface |", "|---|---|---|"]
        rows += [f"| {a} | {dev} | {ifn} |" for a, dev, ifn in inside]
        rows.append("")
    elif pfx["status"] == "container":
        rows += ["A container: the prefixes inside it hold the addresses.", ""]
outside = sorted((a for a in addrs if home(a[0]) is None), key=lambda a: a[0].ip)
if outside:
    rows += ["## In no prefix of the plan", "", "| Address | Device | Interface |", "|---|---|---|"]
    rows += [f"| {a} | {dev} | {ifn} |" for a, dev, ifn in outside]
    rows.append("")
write("ip-plan.md", "\n".join(rows))

# ---- services, with their dependency trees
svc_pages = []
for s in m["services"]:
    fname = f"{s['name']}-{s['device']}.md"
    svc_pages.append((s, fname))
    tree = [f"{s['name']} (tcp {', '.join(map(str, s['ports']))} on {s['device']})", f"└── runs on {s['device']}"]
    deps = s["depends_on"]
    for n, dep in enumerate(deps):
        d = m["devices"].get(dep, {})
        branch = "└──" if n == len(deps) - 1 else "├──"
        tree.append(f"    {branch} needs {dep} ({d.get('role', '?')}, {d.get('site', '?')}; "
                    f"operator {who(d.get('contacts', []), 'Operator')})")
    text = [f"# Service: {s['name']} on {s['device']}", "", s["description"], "",
            f"- **Owner:** {who(s['contacts'], 'Owner')}",
            f"- **Operators:** {who(s['contacts'], 'Operator')}",
            f"- **Ports:** {s['protocol']} {', '.join(map(str, s['ports']))}",
            f"- **Depends on:** {', '.join(deps) or '— (none recorded)'}", "",
            "## Dependency tree", "", "If a device below fails, this service may fail with it.", "", "```text",
            *tree, "```", ""]
    write(os.path.join("services", fname), "\n".join(text))

# ---- contacts
rows = ["# Contacts", "", f"From {m['source']}: who to call, and for what.", "",
        "| Name | Title | Email | Phone | Owner of | Operator of | Provider NOC for |", "|---|---|---|---|---|---|---|"]
for c, info in sorted(m["contacts"].items()):
    roles = {"Owner": [], "Operator": [], "Provider NOC": []}
    for name, d in sorted(m["devices"].items()):
        for cc, r in d["contacts"]:
            if cc == c and r in roles:
                roles[r].append(name)
    for s in m["services"]:
        for cc, r in s["contacts"]:
            if cc == c and r in roles:
                roles[r].append(f"{s['name']} on {s['device']}")
    for ct in m.get("circuits", []):
        for cc, r in ct["contacts"]:
            if cc == c and r in roles:
                roles[r].append(f"circuit {ct['cid']}")
    rows.append(f"| {c} | {info['title']} | {info['email']} | {info['phone']} | "
                + " | ".join(", ".join(roles[r]) or "—" for r in ("Owner", "Operator", "Provider NOC")) + " |")
write("contacts.md", "\n".join(rows) + "\n")

# ---- circuits, with the provider's NOC to call for each
def rate(kbps):
    if not kbps:
        return "—"
    return f"{kbps / 1000000:g} Gbit/s" if kbps >= 1000000 else f"{kbps / 1000:g} Mbit/s"


rows = ["# Circuits", "", f"From {m['source']}. What Copperleaf buys from its providers, and whom to call when one "
        "fails: the provider's network operations center (NOC), with the circuit ID they will ask for.", "",
        "| Circuit ID | Provider | Type | Status | Commit rate | Ends at | Provider NOC | NOC phone | NOC email |",
        "|---|---|---|---|---|---|---|---|---|"]
for ct in m.get("circuits", []):
    nocs = [cc for cc, r in ct["contacts"] if r == "Provider NOC"]
    info = [m["contacts"].get(cc, {}) for cc in nocs]
    end = ", ".join(x for x in (ct["site"], ct["where"]) if x) or "—"
    rows.append(f"| {ct['cid']} | {ct['provider']} | {ct['type']} | {ct['status']} | {rate(ct['commit_rate'])} | {end} | "
                f"{', '.join(nocs) or '— (none recorded)'} | {', '.join(i.get('phone', '') for i in info) or '—'} | "
                f"{', '.join(i.get('email', '') for i in info) or '—'} |")
write("circuits.md", "\n".join(rows) + "\n")

# ---- discovery and the overlay
if args.discovery:
    with open(args.discovery) as f:
        disc = json.load(f)
    seen = {docslib.link_key(l["a"], l["b"]) for l in disc["links"]}
    write("discovered.dot", dot("Copperleaf: the network as discovered", {k: {} for k in seen}))
    render("discovered")
    askable = set(disc.get("lldp_sources", []))
    over = {}
    for k in set(documented) | seen:
        if k in documented and k in seen:
            over[k] = {}
        elif k in documented:
            if {k[0][0], k[1][0]} & askable:
                over[k] = {"color": "red", "style": "dashed", "penwidth": "2"}
            else:
                over[k] = {"color": "#bbbbbb", "style": "dotted"}
        else:
            over[k] = {"color": "blue", "penwidth": "2"}
    write("overlay.dot", dot("NetBox against discovery: black both, red dashed NetBox only, blue discovered only, "
                             "dotted not checked", over))
    render("overlay")

# ---- the index
idx = ["# Copperleaf Outfitters: network documentation", "",
       f"Generated by docs-generate from {m['source']}. Do not edit these files: change NetBox, and the pipeline "
       "writes them again.", "", "![The network](network.svg)", "",
       "- [Devices](devices.md)", "- [IP plan](ip-plan.md)", "- [Contacts](contacts.md)", "- [Circuits](circuits.md)",
       "- Services:"]
idx += [f"  - [{s['name']} on {s['device']}](services/{f})" for s, f in svc_pages]
if args.discovery:
    idx += ["", "## Discovery", "", "![NetBox against discovery](overlay.svg)", "",
            "- [The discovered network](discovered.svg)"]
write("README.md", "\n".join(idx) + "\n")
print(f"docs-generate: {len(written)} files from {m['source']} -> {out}/")
EOF_DOCS_GENERATE
chmod 755 /opt/copperleaf/tools/docs-generate
# @end
# @embed copperleaf-netbox.yml /opt/copperleaf/copperleaf-netbox.yml 644
mkdir -p /opt/copperleaf
cat > /opt/copperleaf/copperleaf-netbox.yml <<'EOF_COPPERLEAF_NETBOX_YML'
# Copperleaf Outfitters in NetBox: the one source of the IT operations area's documentation.
#
# nb-seed loads this file into NetBox (ops-docs and ops-change, where NetBox runs live); docs-generate reads it
# straight from the file (--fixture) for the modules without NetBox (ops-runbooks, ops-oncall, ops-incident,
# ops-postmortem), so every module's published docs come from the same data. Invented data, written for PYITE.
#
# Format (PYITE's own, kept close to NetBox's objects and field names):
#   sites, manufacturers, device_types, device_roles, platforms, contact_roles, contacts: NetBox's objects as they are
#   devices[].interfaces[]: name, type, description, mgmt_only, enabled (default true), addresses (CIDR list)
#   devices[].contacts / services[].contacts: [contact, role] pairs (NetBox contact assignments)
#   cables[]: a and b are [device, interface]; status connected (default) or planned
#   services[]: on one device; depends_on is the custom field of that name (devices the service's traffic needs)
#   journal[]: journal entries on a device: kind (info, success, warning, danger) and comments
#   providers, circuit_types: NetBox's objects as they are
#   circuits[]: cid, provider, type, status, commit_rate (kbit/s), description, termination (the A end: site, and the
#      edge interface it reaches, as the termination's description) and contacts: [contact, role] pairs
#
# What this fixture holds on purpose (docs-asbuilt-tour and -reconcile; never fix them here):
#   1. The core1-core2 cable is recorded on eth5 at both ends, with its addresses and descriptions: the link was
#      moved to eth3 in CHG-0931 and NetBox was never updated. The network is right.
#   2. edge2 eth4: NetBox (description edge1, cable to edge1 eth4) is right; the router's description says core2.
#   3. The shop's two services list one dependency fewer each than they need, and have no owner yet.
#   4. isp2's circuit has no Provider NOC contact: isp1's has one, so the gap shows only beside it.

sites:
  - {name: Harbor Street, slug: harbor-street, status: active, description: "head office and the first server room: edge1, core1, web1, ctl, git, NetBox"}
  - {name: Millbrook, slug: millbrook, status: active, description: "the second server room, 12 km away: edge2, core2, web2"}
  - {name: isp1 (provider), slug: isp1, status: active, description: "isp1's network, AS 64511: not Copperleaf's, recorded for the circuit"}
  - {name: isp2 (provider), slug: isp2, status: active, description: "isp2's network, AS 64512: not Copperleaf's, recorded for the circuit"}

manufacturers:
  - {name: FRRouting, slug: frrouting}
  - {name: Generic, slug: generic}

device_types:
  - {model: FRR router, slug: frr-router, manufacturer: FRRouting}
  - {model: Linux server, slug: linux-server, manufacturer: Generic}
  - {model: Linux bridge, slug: linux-bridge, manufacturer: Generic}

device_roles:
  - {name: Edge router, slug: edge-router, color: ff9800}
  - {name: Core router, slug: core-router, color: 3f51b5}
  - {name: Provider router, slug: provider-router, color: 9e9e9e}
  - {name: Access switch, slug: access-switch, color: 607d8b}
  - {name: Server, slug: server, color: 4caf50}

platforms:
  - {name: FRR 10.4, slug: frr, manufacturer: FRRouting}
  - {name: Debian 13, slug: debian, manufacturer: Generic}
  - {name: Alpine Linux, slug: alpine, manufacturer: Generic}

contact_roles:
  - {name: Owner, slug: owner, description: "decides what the service or device is for, and approves changes to it"}
  - {name: Operator, slug: operator, description: "runs it day to day: the first person to ask"}
  - {name: Provider NOC, slug: provider-noc, description: "the provider's network operations center, for circuit faults"}

contacts:
  - {name: sam, title: Network engineer, email: sam@copperleaf.test, phone: "+1 555 0101"}
  - {name: priya, title: Shop service owner, email: priya@copperleaf.test, phone: "+1 555 0102"}
  - {name: jo, title: Network engineer (on-call partner), email: jo@copperleaf.test, phone: "+1 555 0103"}
  - {name: lee, title: IT operations manager, email: lee@copperleaf.test, phone: "+1 555 0104"}
  - {name: isp1 NOC, title: isp1 network operations, email: noc@isp1.example, phone: "+1 555 0191"}
  - {name: isp2 NOC, title: isp2 network operations, email: noc@isp2.example, phone: "+1 555 0192"}

devices:
  - name: edge1
    site: Harbor Street
    role: Edge router
    device_type: FRR router
    platform: FRR 10.4
    description: "Internet edge 1: eBGP to isp1, iBGP to edge2, OSPF area 0"
    primary_ip4: 192.168.0.1/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.1/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.1/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [100.64.1.1/31], description: isp1 (AS64511)}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.0/31], description: core1}
      - {name: eth4, type: 1000base-t, addresses: [10.0.0.6/31], description: edge2}
  - name: edge2
    site: Millbrook
    role: Edge router
    device_type: FRR router
    platform: FRR 10.4
    description: "Internet edge 2: eBGP to isp2, iBGP to edge1, OSPF area 0"
    primary_ip4: 192.168.0.2/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.2/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.2/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [100.64.2.1/31], description: isp2 (AS64512)}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.2/31], description: core2}
      - {name: eth4, type: 1000base-t, addresses: [10.0.0.7/31], description: edge1}
  - name: core1
    site: Harbor Street
    role: Core router
    device_type: FRR router
    platform: FRR 10.4
    description: "Harbor Street core: OSPF area 0, the gateway of web1's shop LAN"
    primary_ip4: 192.168.0.3/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.3/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.3/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [10.0.0.1/31], description: edge1}
      - {name: eth3, type: 1000base-t, description: ""}
      - {name: eth4, type: 1000base-t, addresses: [198.51.100.1/26], description: shop LAN (web1)}
      - {name: eth5, type: 1000base-t, addresses: [10.0.0.4/31], description: core2}
  - name: core2
    site: Millbrook
    role: Core router
    device_type: FRR router
    platform: FRR 10.4
    description: "Millbrook core: OSPF area 0, the gateway of web2's shop LAN"
    primary_ip4: 192.168.0.4/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.4/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.4/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [10.0.0.3/31], description: edge2}
      - {name: eth3, type: 1000base-t, description: ""}
      - {name: eth4, type: 1000base-t, addresses: [198.51.100.65/26], description: shop LAN (web2)}
      - {name: eth5, type: 1000base-t, addresses: [10.0.0.5/31], description: core1}
  - name: isp1
    site: isp1 (provider)
    role: Provider router
    device_type: FRR router
    description: "isp1's router on the edge1 circuit (AS 64511); not managed by Copperleaf"
    contacts: [[isp1 NOC, Provider NOC]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [100.64.1.0/31], description: Copperleaf edge1 (AS64500)}
  - name: isp2
    site: isp2 (provider)
    role: Provider router
    device_type: FRR router
    description: "isp2's router on the edge2 circuit (AS 64512); not managed by Copperleaf"
    contacts: [[isp2 NOC, Provider NOC]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [100.64.2.0/31], description: Copperleaf edge2 (AS64500)}
  - name: sw1
    site: Harbor Street
    role: Access switch
    device_type: Linux bridge
    platform: Alpine Linux
    description: "the ops LAN switch (192.168.0.0/24): management only, not routed"
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, description: ctl}
      - {name: eth2, type: 1000base-t, description: git}
      - {name: eth3, type: 1000base-t, description: edge1}
      - {name: eth4, type: 1000base-t, description: edge2}
      - {name: eth5, type: 1000base-t, description: core1}
      - {name: eth6, type: 1000base-t, description: core2}
      - {name: eth7, type: 1000base-t, description: web1}
      - {name: eth8, type: 1000base-t, description: web2}
      - {name: eth9, type: 1000base-t, description: netbox}
      - {name: eth10, type: 1000base-t, description: pg}
      - {name: eth11, type: 1000base-t, description: valkey}
  - name: web1
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the shop, Harbor Street: nginx on 198.51.100.10"
    primary_ip4: 192.168.0.31/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.31/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [198.51.100.10/26], description: shop LAN (core1)}
  - name: web2
    site: Millbrook
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the shop, Millbrook: nginx on 198.51.100.74"
    primary_ip4: 192.168.0.32/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.32/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [198.51.100.74/26], description: shop LAN (core2)}
  - name: ctl
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the network team's workstation: SSH to the routers, the docs tools"
    primary_ip4: 192.168.0.10/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.10/24], description: ops LAN (sw1)}
  - name: git
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "Gitea (netops/network, netops/docs, ops/tracker) and its Actions runner"
    primary_ip4: 192.168.0.11/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.11/24], description: ops LAN (sw1)}
  - name: netbox
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "NetBox 4.7: the source of truth these documents come from"
    primary_ip4: 192.168.0.20/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.20/24], description: ops LAN (sw1)}
  - name: pg
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Alpine Linux
    description: "PostgreSQL 18: NetBox's database"
    primary_ip4: 192.168.0.21/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.21/24], description: ops LAN (sw1)}
  - name: valkey
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Alpine Linux
    description: "Valkey: NetBox's cache and task queue"
    primary_ip4: 192.168.0.22/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.22/24], description: ops LAN (sw1)}

providers:
  - {name: isp1, slug: isp1, description: "Internet transit at Harbor Street, AS 64511"}
  - {name: isp2, slug: isp2, description: "Internet transit at Millbrook, AS 64512"}

circuit_types:
  - {name: Internet transit, slug: internet-transit}

circuits:
  - cid: CL-ISP1-0042
    provider: isp1
    type: Internet transit
    status: active
    commit_rate: 1000000
    description: "edge1's Internet circuit, eBGP AS 64500-AS 64511"
    termination: {site: Harbor Street, description: edge1 eth2}
    contacts: [[isp1 NOC, Provider NOC]]
  - cid: ISP2-MB-7731
    provider: isp2
    type: Internet transit
    status: active
    commit_rate: 500000
    description: "edge2's Internet circuit, eBGP AS 64500-AS 64512"
    termination: {site: Millbrook, description: edge2 eth2}
    contacts: []

cables:
  # the routers' and the providers' links
  - {a: [edge1, eth2], b: [isp1, eth1], label: edge1-isp1 circuit}
  - {a: [edge2, eth2], b: [isp2, eth1], label: edge2-isp2 circuit}
  - {a: [edge1, eth3], b: [core1, eth2], label: edge1-core1}
  - {a: [edge2, eth3], b: [core2, eth2], label: edge2-core2}
  - {a: [edge1, eth4], b: [edge2, eth4], label: edge1-edge2}
  - {a: [core1, eth5], b: [core2, eth5], label: core1-core2}
  - {a: [core1, eth4], b: [web1, eth2], label: core1-web1}
  - {a: [core2, eth4], b: [web2, eth2], label: core2-web2}
  # the ops LAN
  - {a: [ctl, eth1], b: [sw1, eth1], label: ctl-sw1}
  - {a: [git, eth1], b: [sw1, eth2], label: git-sw1}
  - {a: [edge1, eth1], b: [sw1, eth3], label: edge1-sw1}
  - {a: [edge2, eth1], b: [sw1, eth4], label: edge2-sw1}
  - {a: [core1, eth1], b: [sw1, eth5], label: core1-sw1}
  - {a: [core2, eth1], b: [sw1, eth6], label: core2-sw1}
  - {a: [web1, eth1], b: [sw1, eth7], label: web1-sw1}
  - {a: [web2, eth1], b: [sw1, eth8], label: web2-sw1}
  - {a: [netbox, eth1], b: [sw1, eth9], label: netbox-sw1}
  - {a: [pg, eth1], b: [sw1, eth10], label: pg-sw1}
  - {a: [valkey, eth1], b: [sw1, eth11], label: valkey-sw1}

prefixes:
  - {prefix: 192.168.0.0/24, status: active, description: "ops LAN: management only, not routed, not in OSPF"}
  - {prefix: 198.51.100.0/24, status: active, description: "Copperleaf's public block, announced to isp1 and isp2"}
  - {prefix: 198.51.100.0/26, status: active, description: "shop LAN Harbor Street (core1, web1)"}
  - {prefix: 198.51.100.64/26, status: active, description: "shop LAN Millbrook (core2, web2)"}
  - {prefix: 10.0.0.0/24, status: container, description: "router links, one /31 each"}
  - {prefix: 10.0.0.0/31, status: active, description: edge1-core1}
  - {prefix: 10.0.0.2/31, status: active, description: edge2-core2}
  - {prefix: 10.0.0.4/31, status: active, description: core1-core2}
  - {prefix: 10.0.0.6/31, status: active, description: edge1-edge2}
  - {prefix: 10.255.0.0/24, status: container, description: "router loopbacks, one /32 each"}
  - {prefix: 100.64.1.0/31, status: active, description: "edge1-isp1 circuit (isp1's addresses)"}
  - {prefix: 100.64.2.0/31, status: active, description: "edge2-isp2 circuit (isp2's addresses)"}

services:
  - name: shop
    device: web1
    protocol: tcp
    ports: [80]
    description: "Copperleaf's online shop: / and /healthz, on web1 (the shop is up when web1 or web2 answers)"
    depends_on: [core1, edge1, edge2]
    contacts: [[sam, Operator]]
  - name: shop
    device: web2
    protocol: tcp
    ports: [80]
    description: "Copperleaf's online shop: / and /healthz, on web2 (the shop is up when web1 or web2 answers)"
    depends_on: [core1, core2, edge2]
    contacts: [[sam, Operator]]
  - name: netbox
    device: netbox
    protocol: tcp
    ports: [80]
    description: "NetBox's web interface and REST API"
    depends_on: [pg, valkey, sw1]
    contacts: [[sam, Owner]]
  - name: gitea
    device: git
    protocol: tcp
    ports: [3000]
    description: "Gitea: the team's repositories, the ops tracker and the Actions runner"
    depends_on: [sw1]
    contacts: [[lee, Owner], [sam, Operator]]

journal:
  - {device: core1, kind: warning, comments: "eth5's optic logs errors (CRC). CHG-0931 moves the core1-core2 link to eth3 at both ends. — sam"}
  - {device: core1, kind: success, comments: "CHG-0931 done: the core1-core2 link runs on eth3 at both ends, OSPF up. — sam"}
  - {device: edge1, kind: info, comments: "isp1 circuit id CL-ISP1-0042; their NOC is in the contacts. — lee"}
EOF_COPPERLEAF_NETBOX_YML
chmod 644 /opt/copperleaf/copperleaf-netbox.yml
# @end
# @embed tools/docs-check /opt/copperleaf/tools/docs-check 755
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docs-check <<'EOF_DOCS_CHECK'
#!/opt/pyite/venv/bin/python3
"""docs-check NAME: the checks of the docs-asbuilt labs and docs-troubleshooting, read from the system's own records
(NetBox's objects and change log, Gitea's repositories, pull requests and Actions runs, the routers themselves).

Prints "correct" when the check passes, otherwise "not yet: <what is missing>". `docs-check --list` names them.
"""
import base64
import json
import os
import re
import subprocess
import sys
import urllib.request

sys.path.insert(0, "/opt/copperleaf/tools")
import docslib  # noqa: E402

ROUTERS = ["core1", "core2", "edge1", "edge2"]
DOCS = "/root/docs"
# every link the running lab has that discovery can find (the containerlab file's links, less what can't be asked)
REAL_LINKS = {docslib.link_key(*l) for l in [
    (("edge1", "eth2"), ("isp1", "eth1")), (("edge2", "eth2"), ("isp2", "eth1")),
    (("edge1", "eth3"), ("core1", "eth2")), (("edge2", "eth3"), ("core2", "eth2")),
    (("edge1", "eth4"), ("edge2", "eth4")), (("core1", "eth3"), ("core2", "eth3")),
    (("core1", "eth4"), ("web1", "eth2")), (("core2", "eth4"), ("web2", "eth2")),
    (("edge1", "eth1"), ("sw1", "eth3")), (("edge2", "eth1"), ("sw1", "eth4")),
    (("core1", "eth1"), ("sw1", "eth5")), (("core2", "eth1"), ("sw1", "eth6"))]}
CHECKS = {}


def check(fn):
    CHECKS[fn.__name__.replace("_", "-")] = fn
    return fn


class NotYet(Exception):
    pass


def need(cond, why):
    if not cond:
        raise NotYet(why)


def gitea(path):
    req = urllib.request.Request("http://git:3000/api/v1" + path)
    req.add_header("Authorization", "Basic " + base64.b64encode(b"you:you-lab-pw1").decode())
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)


def gitea_text(path):
    """A Gitea API call whose answer is plain text (a job's log), as you; None when Gitea refuses."""
    req = urllib.request.Request("http://git:3000/api/v1" + path)
    req.add_header("Authorization", "Basic " + base64.b64encode(b"you:you-lab-pw1").decode())
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.read().decode(errors="replace")
    except Exception:
        return None


def gitea_file(repo, path, ref="main"):
    try:
        f = gitea(f"/repos/{repo}/contents/{path}?ref={ref}")
    except Exception:
        return None
    return base64.b64decode(f["content"]).decode() if isinstance(f, dict) and f.get("content") else None


def ssh(node, cmd):
    return subprocess.run(["ssh", "-n", node, cmd], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60).stdout


def nb():
    return docslib.connect()


def shop_services(api):
    out = {}
    for s in api.ipam.services.filter(name="shop"):
        dev = s.parent.name if getattr(s, "parent", None) else (s.device.name if getattr(s, "device", None) else "?")
        out[dev] = s
    need(set(out) == {"web1", "web2"}, f"NetBox's shop services are on {sorted(out)}, not web1 and web2")
    return out


def fresh_reconcile():
    """docs-collect and docs-reconcile now, into /tmp: (exit code, report)."""
    subprocess.run(["/opt/copperleaf/tools/docs-collect", "-o", "/tmp/check-discovery.json"], capture_output=True,
                   timeout=180)
    r = subprocess.run(["/opt/copperleaf/tools/docs-reconcile", "/tmp/check-discovery.json"], capture_output=True,
                       text=True, timeout=180)
    return r.returncode, r.stdout


# ---------------------------------------------------------------- docs-asbuilt-tour
@check
def tour_owner():
    api = nb()
    for dev, s in shop_services(api).items():
        owners = [a.contact.name for a in api.tenancy.contact_assignments.filter(object_type="ipam.service", object_id=s.id)
                  if a.role and a.role.name == "Owner"]
        need("priya" in owners, f"the shop on {dev} has no contact priya with the role Owner (owners: {owners or 'none'})")


@check
def tour_deps():
    api = nb()
    for dev, s in shop_services(api).items():
        deps = sorted(x["name"] if isinstance(x, dict) else x.name for x in (s.custom_fields.get("depends_on") or []))
        need(deps == ROUTERS, f"the shop on {dev} depends on {deps}; the shop's traffic can cross {ROUTERS}")


@check
def tour_journal():
    api = nb()
    for dev, s in shop_services(api).items():
        notes = [j.comments for j in api.extras.journal_entries.filter(assigned_object_type="ipam.service",
                                                                       assigned_object_id=s.id)]
        need(any("ops/tracker#2" in n for n in notes),
             f"the shop on {dev} has no journal entry naming lee's ticket ops/tracker#2")


@check
def tour_circuits():
    api = nb()
    ccts = list(api.circuits.circuits.all())
    need(len(ccts) >= 2, f"NetBox has {len(ccts)} circuit(s); Copperleaf buys two")
    rows = {}
    for c in ccts:
        want = f"{c.provider.name} NOC"
        nocs = [a.contact.name for a in api.tenancy.contact_assignments.filter(object_type="circuits.circuit", object_id=c.id)
                if a.role and a.role.name == "Provider NOC"]
        need(want in nocs, f"circuit {c.cid} ({c.provider.name}) has no contact {want!r} in the role Provider NOC "
                           f"(it has {nocs or 'none'})")
        need(set(nocs) == {want}, f"circuit {c.cid} also names {sorted(set(nocs) - {want})}: another provider's NOC")
        rows[c.cid] = want
    p = f"{DOCS}/tour/circuits.md"
    need(os.path.exists(p), f"{p} doesn't exist: generate the pages into /root/docs/tour")
    t = open(p).read()
    for cid, want in rows.items():
        need(re.search(rf"^\| {re.escape(cid)} \|.*\| {re.escape(want)} \|", t, re.M),
             f"{p} doesn't name {want} for circuit {cid}: generate it again, after the assignment")


# ---------------------------------------------------------------- docs-asbuilt-discover
@check
def discover_lldp():
    p = f"{DOCS}/core1-lldp.json"
    need(os.path.exists(p), f"{p} doesn't exist")
    names = set()
    with open(p) as f:
        raw = json.load(f)
    ifs = ((raw or {}).get("lldp") or {}).get("interface") or []
    for e in ([ifs] if isinstance(ifs, dict) else ifs):
        for n in e.values():
            names |= set((n.get("chassis") or {}).keys())
    need({"edge1", "core2", "sw1"} <= names, f"{p} names {sorted(names) or 'no neighbor'}; core1 has three")


@check
def discover_collect():
    p = f"{DOCS}/discovery.json"
    need(os.path.exists(p), f"{p} doesn't exist")
    with open(p) as f:
        d = json.load(f)
    got = {docslib.link_key(l["a"], l["b"]) for l in d["links"]}
    missing, extra = REAL_LINKS - got, got - REAL_LINKS
    need(not missing, "discovery.json lacks " + "; ".join(f"{a[0]} {a[1]} -- {b[0]} {b[1]}" for a, b in sorted(missing)))
    need(not extra, "discovery.json has links the lab hasn't: " + "; ".join(f"{a[0]} {a[1]} -- {b[0]} {b[1]}" for a, b in sorted(extra)))


@check
def discover_publish():
    text = gitea_file("netops/docs", "discovery/discovery.json")
    need(text is not None, "main of netops/docs has no discovery/discovery.json")
    got = {docslib.link_key(l["a"], l["b"]) for l in json.loads(text)["links"]}
    need(REAL_LINKS <= got, "netops/docs' discovery/discovery.json misses links: collect again, then commit and push")


# the ops LAN hosts whose cable to sw1 discovery can't confirm (they send no LLDP), with their eth1 address
OPS_LAN = {"ctl": "192.168.0.10", "git": "192.168.0.11", "netbox": "192.168.0.20", "pg": "192.168.0.21",
           "valkey": "192.168.0.22", "web1": "192.168.0.31", "web2": "192.168.0.32"}


def live_mac(host):
    """The MAC address host's eth1 really has: ctl's own link, else ctl's neighbor table after one ping."""
    run = lambda *a: subprocess.run(list(a), capture_output=True, text=True, timeout=20).stdout
    if host == "ctl":
        return json.loads(run("ip", "-j", "link", "show", "eth1"))[0]["address"].lower()
    run("ping", "-c", "1", "-W", "1", OPS_LAN[host])
    n = json.loads(run("ip", "-j", "neigh", "show", OPS_LAN[host], "dev", "eth1") or "[]")
    return (n[0].get("lladdr") or "").lower() if n else ""


@check
def discover_macs():
    api = nb()
    for h in OPS_LAN:
        i = api.dcim.interfaces.get(device=h, name="eth1")
        need(i is not None, f"NetBox has no interface {h} eth1")
        have = str(i.mac_address or "").lower()
        want = live_mac(h)
        need(want, f"{h} ({OPS_LAN[h]}) doesn't answer on the ops LAN, so its MAC address can't be compared")
        need(have, f"NetBox: {h} eth1 has no primary MAC address (the host's is {want})")
        need(have == want, f"NetBox: {h} eth1's primary MAC address is {have}, the host's is {want}")


# ---------------------------------------------------------------- docs-asbuilt-reconcile
@check
def reconcile_report():
    p = f"{DOCS}/reconcile-before.txt"
    need(os.path.exists(p), f"{p} doesn't exist")
    t = open(p).read()
    for s in ("core1 eth5 -- core2 eth5", "core1 eth3 -- core2 eth3", "edge2 eth4 description"):
        need(s in t, f"{p} doesn't show {s!r}: was it written from a fresh docs-collect, before any fix?")


@check
def reconcile_netbox():
    api = nb()
    m = docslib.from_netbox(api)
    keys = {docslib.link_key(c["a"], c["b"]): c for c in m["cables"]}
    need((("core1", "eth3"), ("core2", "eth3")) in keys, "NetBox has no cable core1 eth3 -- core2 eth3")
    need((("core1", "eth5"), ("core2", "eth5")) not in keys, "NetBox still has the cable core1 eth5 -- core2 eth5")
    for d, peer, addr in (("core1", "core2", "10.0.0.4/31"), ("core2", "core1", "10.0.0.5/31")):
        i = m["devices"][d]["interfaces"]
        need(i["eth3"]["addresses"] == [addr], f"NetBox: {d} eth3 has {i['eth3']['addresses'] or 'no address'}, the router {addr}")
        need(i["eth3"]["description"] == peer, f"NetBox: {d} eth3's description is {i['eth3']['description']!r}, the router's {peer!r}")
        need(not i["eth5"]["addresses"], f"NetBox: {d} eth5 still has {i['eth5']['addresses']}")
    cable = keys[(("core1", "eth3"), ("core2", "eth3"))]
    msgs = [getattr(c, "message", "") or "" for c in
            api.core.object_changes.filter(changed_object_type="dcim.cable", changed_object_id=cable["id"])]
    need(any("CHG-0931" in x for x in msgs), "the cable's change log has no change-log message naming CHG-0931")


@check
def reconcile_router():
    out = ssh("edge2", "vtysh -c 'show interface eth4 json'")
    try:
        desc = json.loads(out)["eth4"].get("description", "")
    except Exception:
        desc = "?"
    need(desc == "edge1", f"edge2 eth4's description on the router is {desc!r}")
    conf = gitea_file("netops/network", "routers/edge2.conf") or ""
    need(re.search(r"interface eth4\n description edge1\n", conf), "main of netops/network: routers/edge2.conf still says another description on eth4")
    prs = [p for p in gitea("/repos/netops/network/pulls?state=closed&limit=50") if p.get("merged")]
    need(prs, "no merged pull request in netops/network")
    need(any(f.get("filename") == "routers/edge2.conf" for p in prs
             for f in gitea(f"/repos/netops/network/pulls/{p['number']}/files")),
         "no merged pull request in netops/network changes routers/edge2.conf")
    rc, rep = fresh_reconcile()
    need(rc == 0, "docs-reconcile still finds differences:\n" + rep)



@check
def reconcile_versions():
    api = nb()
    cf = api.extras.custom_fields.get(name="software_version")
    need(cf is not None, "NetBox has no custom field software_version")
    need("dcim.device" in (cf.object_types or []), "the custom field software_version isn't on devices (dcim.device)")
    for r in ROUTERS:
        first = (ssh(r, "vtysh -c 'show version'").splitlines() or [""])[0]
        m = re.match(r"FRRouting (\S+)", first)
        need(m, f"{r} didn't answer show version")
        release = m.group(1)
        d = api.dcim.devices.get(name=r)
        have = (d.custom_fields or {}).get("software_version") or ""
        need(release in have, f"NetBox: {r}'s software_version is {have!r}; {r} runs FRRouting {release}")
        mm = ".".join(release.split(".")[:2])
        need(d.platform and d.platform.name == f"FRR {mm}", f"NetBox: {r}'s platform is {d.platform}; {r} runs FRR {mm}")
    # the netbox node (image pyite/netbox) runs Ubuntu: its /etc/os-release, read in the lab's captures
    d = api.dcim.devices.get(name="netbox")
    pname = d.platform.name if d.platform else ""
    need(pname.startswith("Ubuntu"), f"NetBox: the device netbox is on the platform {pname or 'none'}; read its /etc/os-release")


# ---------------------------------------------------------------- docs-asbuilt-generate
@check
def generate_site():
    s = f"{DOCS}/site"
    for f in ("README.md", "network.dot", "network.svg", "devices.md", "ip-plan.md", "contacts.md",
              "services/shop-web1.md", "services/shop-web2.md"):
        need(os.path.exists(f"{s}/{f}"), f"{s}/{f} doesn't exist")
    m = docslib.from_netbox()
    dot = open(f"{s}/network.dot").read()
    for c in m["cables"]:
        if c["status"] != "connected":
            continue
        (a, ai), (b, bi) = docslib.link_key(c["a"], c["b"])
        n = len(re.findall(rf'"{a}" -- "{b}" \[taillabel="{ai}", headlabel="{bi}"', dot))
        need(n == 1, f"network.dot draws {a} {ai} -- {b} {bi} {n} times: generate again from NetBox")


@check
def generate_ipplan():
    p = f"{DOCS}/site/ip-plan.md"
    need(os.path.exists(p), f"{p} doesn't exist")
    rows = set(re.findall(r"^\| (\S+) \| (\S+) \| (\S+) \|$", open(p).read(), re.M)) - {("Address", "Device", "Interface")}
    m = docslib.from_netbox()
    nbrows = {(a, d, i) for d, dev in m["devices"].items() for i, x in dev["interfaces"].items() for a in x["addresses"]}
    need(rows == nbrows, "ip-plan.md doesn't list NetBox's addresses as they are now: generate again")
    for r in ROUTERS:
        live = json.loads(ssh(r, "ip -j addr show") or "[]")
        for i in live:
            for a in i.get("addr_info", []):
                if a.get("family") == "inet" and i["ifname"] != "eth0" and not a["local"].startswith("127."):
                    need((f"{a['local']}/{a['prefixlen']}", r, i["ifname"]) in rows,
                         f"{r} {i['ifname']} has {a['local']}/{a['prefixlen']}, which ip-plan.md doesn't show there")


@check
def generate_overlay():
    p = f"{DOCS}/site/overlay.dot"
    need(os.path.exists(p), f"{p} doesn't exist: docs-generate --discovery")
    t = open(p).read()
    need('color="red"' not in t and 'color="blue"' not in t,
         "overlay.dot still draws differences (red or blue): collect again, then generate with --discovery")



def vtysh_json(router, cmd):
    try:
        return json.loads(ssh(router, f"vtysh -c '{cmd}'") or "{}")
    except ValueError:
        return {}


@check
def generate_l3():
    p = f"{DOCS}/site/l3.md"
    need(os.path.exists(p), f"{p} doesn't exist: run /root/docs/l3.py")
    need(os.path.exists(f"{DOCS}/site/l3.svg"), f"{DOCS}/site/l3.svg doesn't exist: is dot run at the end?")
    t = open(p).read()
    name = {vtysh_json(r, "show ip ospf json").get("routerId"): r for r in ROUTERS}
    for r in ROUTERS:
        for rid, adjs in (vtysh_json(r, "show ip ospf neighbor json").get("neighbors") or {}).items():
            for a in adjs:
                i, n = a.get("ifaceName", "").split(":")[0], name.get(rid, rid)
                need(re.search(rf"^\| {r} \| {re.escape(i)} \| {re.escape(n)} \|", t, re.M),
                     f"l3.md has no OSPF row for {r} {i} to {n}: run l3.py again")
        peers = (vtysh_json(r, "show bgp summary json").get("ipv4Unicast") or {}).get("peers") or {}
        for addr, x in peers.items():
            need(re.search(rf"^\| {r} \| [^|]+ \| {re.escape(addr)} \| {x.get('remoteAs')} \|", t, re.M),
                 f"l3.md has no BGP row for {r}'s peer {addr} (AS {x.get('remoteAs')}): run l3.py again")
    rows = len(re.findall(r"^\| (?:edge|core)\d \|", t, re.M))
    need(rows >= 4, f"l3.md has only {rows} rows: did every router answer?")


# ---------------------------------------------------------------- docs-asbuilt-pipeline
def runs():
    try:
        r = gitea("/repos/netops/docs/actions/runs?limit=50")
        return r.get("workflow_runs", [])
    except Exception:
        return []


@check
def pipeline_green():
    wf = gitea("/repos/netops/docs/contents/.gitea/workflows?ref=main") if gitea_file("netops/docs", "README.md") else []
    need(isinstance(wf, list) and wf, "main of netops/docs has no workflow in .gitea/workflows")
    rs = runs()
    need(rs, "netops/docs has no Actions run yet")
    need(any(r.get("conclusion") == "success" for r in rs), "no run of netops/docs' workflow has succeeded yet")
    plan = gitea_file("netops/docs", "site/ip-plan.md") or ""
    need("| 10.0.0.4/31 | core1 | eth3 |" in plan, "site/ip-plan.md on main still shows the old documentation")


RECONCILE_STEP = "NetBox against the network"


def failed_at_reconcile(run):
    """True when the run's job failed in the reconcile step: by the step's name and conclusion, or else by its log
    (docs-reconcile's last line when NetBox and the network differ)."""
    try:
        jobs = gitea(f"/repos/netops/docs/actions/runs/{run['id']}/jobs").get("jobs") or []
    except Exception:
        jobs = []
    for j in jobs:
        if any(s.get("name") == RECONCILE_STEP and s.get("conclusion") == "failure" for s in (j.get("steps") or [])):
            return True
        log = gitea_text(f"/repos/netops/docs/actions/jobs/{j.get('id')}/logs") or ""
        if "to fix: decide for each difference which side is wrong" in log:
            return True
    return False


@check
def pipeline_red():
    rs = [r for r in runs() if r.get("conclusion") == "failure"]
    need(rs, "no run of netops/docs' workflow has failed yet")
    need(any(failed_at_reconcile(r) for r in rs),
         f"no failed run stopped at the step {RECONCILE_STEP!r}: did a run fail for another reason (read its log)?")


def ci_tickets(state="all"):
    issues = gitea(f"/repos/ops/tracker/issues?state={state}&type=issues&limit=50")
    return [i for i in issues if (i.get("user") or {}).get("login") == "ci"]


@check
def pipeline_ticket():
    import yaml
    text = gitea_file("netops/docs", ".gitea/workflows/docs.yaml")
    need(text, "main of netops/docs has no .gitea/workflows/docs.yaml")
    wf = yaml.safe_load(text) or {}
    on = wf.get("on", wf.get(True)) or {}            # YAML 1.1 reads a bare on: as true
    crons = [x.get("cron") for x in (on.get("schedule") or []) if isinstance(x, dict) and x.get("cron")]
    need(crons, "main's docs.yaml has no on.schedule with a cron line")
    steps = [st for job in (wf.get("jobs") or {}).values() for st in (job.get("steps") or [])]
    need(any("failure()" in str(st.get("if", "")) for st in steps), "main's docs.yaml has no step that runs if: failure()")
    mine = ci_tickets()
    need(mine, "ops/tracker has no ticket opened by ci, the pipeline's account")
    failed = {r.get("run_number") for r in runs() if r.get("conclusion") == "failure" and failed_at_reconcile(r)}
    said = []
    for i in mine:
        said.append(i.get("body") or "")
        said += [c.get("body") or "" for c in gitea(f"/repos/ops/tracker/issues/{i['number']}/comments")
                 if (c.get("user") or {}).get("login") == "ci"]
    named = {int(n) for t in said for n in re.findall(r"\b[Rr]un (\d+)", t)}
    need(named & failed, f"ci's ticket names run(s) {sorted(named) or 'none'}; none of them stopped at the reconcile")


@check
def pipeline_fixed():
    rs = sorted(runs(), key=lambda r: r.get("id", 0))
    done = [r for r in rs if r.get("status") == "completed"]
    need(done, "no finished run")
    need(any(r.get("conclusion") == "failure" for r in done), "no failed run: change a cable in NetBox first (Task 2)")
    need(done[-1].get("conclusion") == "success", "the newest run didn't succeed")
    rc, rep = fresh_reconcile()
    need(rc == 0, "NetBox and the network still differ:\n" + rep)
    still = [i["number"] for i in ci_tickets("open")]
    need(not still, f"ci's drift ticket is still open: ops/tracker#{still[0]}" if still else "")


# ---------------------------------------------------------------- docs-troubleshooting
@check
def tshoot_lldp():
    subprocess.run(["/opt/copperleaf/tools/docs-collect", "-o", "/tmp/check-discovery.json"], capture_output=True,
                   timeout=180)
    d = json.load(open("/tmp/check-discovery.json"))
    seen = {docslib.link_key(l["a"], l["b"]): l["seen_by"] for l in d["links"]}
    for k in ((("core2", "eth2"), ("edge2", "eth3")), (("core1", "eth3"), ("core2", "eth3"))):
        need("lldp" in seen.get(k, []), f"discovery doesn't see {k[0][0]} {k[0][1]} -- {k[1][0]} {k[1][1]} over LLDP")
    # and the same after core2's next reboot: what lldpd's start-up files on core2 set, applied in lldpd's order
    files = ssh("core2", "cat /etc/lldpd.conf 2>/dev/null; for f in $(ls /etc/lldpd.d/*.conf 2>/dev/null | sort); "
                         "do cat \"$f\"; done; echo END-OF-FILES")
    need("END-OF-FILES" in files, "can't read lldpd's start-up files on core2 over SSH")
    pattern = "*,!eth0,!lo"    # how the image starts lldpd (-I)
    for line in files.splitlines():
        w = line.split("#", 1)[0].split()
        if w[:4] == ["configure", "system", "interface", "pattern"] and len(w) > 4:
            pattern = w[4].strip("'\"")
        elif w[:4] == ["unconfigure", "system", "interface", "pattern"]:
            pattern = "*"
    for port in ("eth2", "eth3"):
        need(lldpd_uses(pattern, port), "the fix lasts only until lldpd on core2 restarts: its start-up settings "
                                        f"would leave {port} out again")


def lldpd_uses(pattern, port):
    """Whether an lldpd interface pattern (comma-separated, wildcards, ! excludes, !! always includes) takes port."""
    import fnmatch
    take = False
    for p in pattern.split(","):
        if p.startswith("!!"):
            if fnmatch.fnmatch(port, p[2:]):
                return True
        elif p.startswith("!"):
            if fnmatch.fnmatch(port, p[1:]):
                return False
        elif fnmatch.fnmatch(port, p):
            take = True
    return take


def drawn(dot):
    return set(re.findall(r'^  "(\S+)" -- "(\S+)" \[taillabel="(\S+)", headlabel="(\S+)"', dot, re.M))


@check
def tshoot_planned():
    import tempfile
    with tempfile.TemporaryDirectory() as t:
        r = subprocess.run(f"git clone -q http://you:you-lab-pw1@git:3000/netops/docs.git {t}/d && cd {t}/d && "
                           f"tools/docs-generate -o {t}/out", shell=True, capture_output=True, text=True, timeout=180)
        need(r.returncode == 0, "netops/docs' tools/docs-generate fails: " + (r.stderr or r.stdout)[-300:])
        lines = drawn(open(f"{t}/out/network.dot").read())
    m = docslib.from_netbox()
    second = [c for c in m["cables"] if docslib.link_key(c["a"], c["b"]) == (("edge1", "eth5"), ("edge2", "eth5"))]
    need(second and second[0]["status"] == "planned",
         "NetBox no longer records CHG-0950's second edge1-edge2 cable (eth5) as planned: it is still on order, so "
         "NetBox should say so")
    for c in m["cables"]:
        (a, ai), (b, bi) = docslib.link_key(c["a"], c["b"])
        if c["status"] == "connected":
            need((a, b, ai, bi) in lines, f"main's docs-generate doesn't draw the connected cable {a} {ai} -- {b} {bi}")
        else:
            need((a, b, ai, bi) not in lines, f"main's docs-generate draws {a} {ai} -- {b} {bi}, whose status is {c['status']}")


@check
def tshoot_site():
    rs = sorted(runs(), key=lambda r: r.get("id", 0))
    done = [r for r in rs if r.get("status") == "completed"]
    need(done and done[-1].get("conclusion") == "success", "the newest run of netops/docs' workflow didn't succeed")
    # the files readers open were written by a run, not by hand: the newest commit that touched site/ is ci's
    # publish commit, made by a successful run
    try:
        c = gitea("/repos/netops/docs/commits?sha=main&path=site&limit=1&stat=false&verification=false&files=false")[0]
    except Exception:
        c = {}
    msg = (c.get("commit") or {}).get("message", "")
    author = ((c.get("commit") or {}).get("author") or {}).get("name", "")
    m = re.search(r"by run (\d+)", msg)
    need(author == "ci" and m, "the newest commit that changed site/ on main isn't a publish commit of the docs "
                               "pipeline (author ci, \"... by run N\")")
    ok = {r.get("run_number") for r in done if r.get("conclusion") == "success"}
    need(int(m.group(1)) in ok, f"site/ was last changed by run {m.group(1)}, which isn't a successful run")
    plan = gitea_file("netops/docs", "site/ip-plan.md") or ""
    need("| 10.0.0.4/31 | core1 | eth3 |" in plan, "site/ip-plan.md on main still shows the old documentation")
    dot = gitea_file("netops/docs", "site/network.dot") or ""
    need('taillabel="eth5", headlabel="eth5"' not in dot, "site/network.dot on main still draws a cable on eth5")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in CHECKS:
        print("docs-check NAME:", " ".join(sorted(CHECKS)))
        sys.exit(2)
    try:
        CHECKS[sys.argv[1]]()
        print("correct")
    except NotYet as e:
        print(f"not yet: {e}")
    except Exception as e:
        print(f"not yet: {type(e).__name__}: {e}")
EOF_DOCS_CHECK
chmod 755 /opt/copperleaf/tools/docs-check
# @end
# --- end of the copied files
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# SSH: `ssh edge1 lldpcli -f json show neighbors` logs in as netops with your key (a test key pair for this lab
# only; the routers and web1, web2 trust its public half)
mkdir -p /root/.ssh && chmod 700 /root/.ssh
install -m 600 /opt/copperleaf/keys/you /root/.ssh/id_ed25519
install -m 644 /opt/copperleaf/keys/you.pub /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2 web1 web2
  User netops
  BatchMode yes
  ConnectTimeout 5
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# NetBox and Gitea: where they are, and test credentials for this lab only. NetBox's token is the superuser admin's,
# made when pyite/netbox-db's database was built (web login admin / netbox-lab-pw); Gitea's login is you / you-lab-pw1.
mkdir -p /root/docs
cat > /root/docs/env <<'ENV'
# NetBox's address and API token (pynetbox, docs-reconcile, docs-generate); Gitea's address and your login
export NETBOX_URL=http://netbox
export NETBOX_TOKEN=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
export GITEA_URL=http://git:3000
export GITEA_USER=you
export GITEA_PASSWORD=you-lab-pw1
ENV
chmod 600 /root/docs/env
grep -q docs/env /root/.bashrc 2>/dev/null || echo '. /root/docs/env' >> /root/.bashrc
git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
git config --global credential.helper store
printf 'http://you:you-lab-pw1@git:3000\n' > /root/.git-credentials; chmod 600 /root/.git-credentials

# the docs tools (configs/tools, bound read-only at /opt/copperleaf/tools): on the PATH under their own names
for t in nb-seed docs-collect docs-reconcile docs-generate docs-check; do ln -sf /opt/copperleaf/tools/$t /usr/local/bin/$t; done

# nw-deploy ROUTER: apply ROUTER's configuration from main of netops/network (routers/ROUTER.conf) to the router:
# fetched from Gitea, copied over SSH, and loaded with vtysh -f, which adds and changes lines (it removes none).
cat > /usr/local/bin/nw-deploy <<'SH'
#!/bin/sh
# nw-deploy ROUTER: load routers/ROUTER.conf from main of netops/network into ROUTER's FRR (vtysh -f)
set -e
. /root/docs/env
r=${1:?usage: nw-deploy ROUTER}
f=$(mktemp)
curl --max-time 20 --retry 3 -sf -u "$GITEA_USER:$GITEA_PASSWORD" "$GITEA_URL/api/v1/repos/netops/network/raw/routers/$r.conf?ref=main" -o "$f" \
  || { echo "nw-deploy: no routers/$r.conf on main of netops/network" >&2; exit 1; }
scp -q "$f" "$r:/tmp/nw-deploy.conf" </dev/null
ssh -n "$r" 'vtysh -f /tmp/nw-deploy.conf >/dev/null && rm -f /tmp/nw-deploy.conf'
rm -f "$f"
echo "nw-deploy: $r now runs main's routers/$r.conf ($(git ls-remote "$GITEA_URL/netops/network.git" main | cut -c1-10))"
SH
chmod 755 /usr/local/bin/nw-deploy

# docs-wait-run [AFTER_ID]: wait for the next run of netops/docs' workflow (newer than AFTER_ID) to finish; print it
cat > /usr/local/bin/docs-wait-run <<'SH'
#!/bin/sh
# docs-wait-run [AFTER_ID [MAX_SECONDS]]: wait for a run of netops/docs' workflow newer than AFTER_ID to finish.
# Exit 0: it succeeded; 1: it failed (or Gitea refused the call); 2: none finished within MAX_SECONDS (default 600).
. /root/docs/env
after=${1:-0}; max=${2:-600}; end=$(( $(date +%s) + max ))
echo "docs-wait-run: waiting (at most $max s) for a run of netops/docs newer than $after"
while [ "$(date +%s)" -lt "$end" ]; do
  body=$(curl --max-time 20 --retry 3 -sS --fail-with-body -u "$GITEA_USER:$GITEA_PASSWORD" \
    "$GITEA_URL/api/v1/repos/netops/docs/actions/runs?limit=1") || { echo "docs-wait-run: Gitea refused: $body" >&2; exit 1; }
  r=$(echo "$body" | jq -c '.workflow_runs[0] // empty')
  if [ -n "$r" ] && [ "$(echo "$r" | jq .id)" -gt "$after" ] && [ "$(echo "$r" | jq -r .status)" = completed ]; then
    echo "run $(echo "$r" | jq -r .run_number): $(echo "$r" | jq -r .conclusion)"
    [ "$(echo "$r" | jq -r .conclusion)" = success ]; exit
  fi
  sleep 4
done
echo "docs-wait-run: no run of netops/docs newer than $after finished within $max s" >&2; exit 2
SH
chmod 755 /usr/local/bin/docs-wait-run

# gitea-api METHOD PATH [JSON]: one call to Gitea's API (/api/v1 + PATH) as you; prints the reply, and on a
# refused call (HTTP 4xx/5xx) prints it to stderr and exits non-zero. Solutions use it instead of bare curl.
cat > /usr/local/bin/gitea-api <<'SH'
#!/bin/sh
. /root/docs/env
m=${1:?usage: gitea-api METHOD PATH [JSON]}; path=${2:?usage: gitea-api METHOD PATH [JSON]}
if [ $# -ge 3 ]; then
  body=$(curl --max-time 20 --retry 3 -sS --fail-with-body -u "$GITEA_USER:$GITEA_PASSWORD" -X "$m" \
    -H 'Content-Type: application/json' -d "$3" "$GITEA_URL/api/v1$path") || { echo "gitea-api: $m $path refused: $body" >&2; exit 1; }
else
  body=$(curl --max-time 20 --retry 3 -sS --fail-with-body -u "$GITEA_USER:$GITEA_PASSWORD" -X "$m" \
    "$GITEA_URL/api/v1$path") || { echo "gitea-api: $m $path refused: $body" >&2; exit 1; }
fi
printf '%s\n' "$body"
SH
chmod 755 /usr/local/bin/gitea-api

# nb-wait: wait until NetBox has Copperleaf's data (nb-seed wrote /run/pyite-nb-seeded)
cat > /usr/local/bin/nb-wait <<'SH'
#!/bin/sh
# nb-wait [MAX_SECONDS]: wait until NetBox holds Copperleaf's data (/run/pyite-nb-extra); default 300 s
max=${1:-300}; end=$(( $(date +%s) + max ))
while [ "$(date +%s)" -lt "$end" ]; do
  [ -s /run/pyite-nb-extra ] && exit 0
  [ -s /run/pyite-nb-failed ] && { echo "nb-wait: $(cat /run/pyite-nb-failed)" >&2; tail -5 /var/log/nb-seed.log >&2; exit 1; }
  sleep 2
done
echo "nb-wait: NetBox has no Copperleaf data after $max s (nb-seed: /var/log/nb-seed.log)" >&2
tail -3 /var/log/nb-seed.log >&2; exit 1
SH
chmod 755 /usr/local/bin/nb-wait

# load the fixture once NetBox answers, without holding up the rest of the lab
rm -f /run/pyite-nb-seeded
# docs-troubleshooting: NetBox as docs-asbuilt left it (nb-seed --fixed), plus what happened since: a second
# edge1-edge2 link was ordered (CHG-0950), recorded with its new ports and a planned cable. nb-seed-extra adds that
# and writes /run/pyite-nb-extra, which nb-wait waits for here.
cat > /usr/local/bin/nb-seed-extra <<'PY'
#!/opt/pyite/venv/bin/python3
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
# the seed's own calls may take up to 120 s each: on a busy Windows laptop NetBox's one worker answers a bulk write
# slower than docslib's 20 s, and one timed-out call ended the whole seed (#1999)
import requests.adapters  # noqa: E402
class _SeedTimeout(requests.adapters.HTTPAdapter):
    def send(self, *a, **k):
        k["timeout"] = 120
        return super().send(*a, **k)
nb.http_session.mount("http://", _SeedTimeout(max_retries=3))
MSG = "CHG-0950: second edge1-edge2 link ordered; ports reserved, cable planned"
ids = []
for d in ("edge1", "edge2"):
    dev = nb.dcim.devices.get(name=d)
    i = nb.dcim.interfaces.get(device=d, name="eth5") or nb.dcim.interfaces.create(
        {"device": dev.id, "name": "eth5", "type": "1000base-t", "description": "", "changelog_message": MSG})
    ids.append(i.id)
if not nb.dcim.cables.get(label="edge1-edge2 second"):
    nb.dcim.cables.create({"a_terminations": [{"object_type": "dcim.interface", "object_id": ids[0]}],
                           "b_terminations": [{"object_type": "dcim.interface", "object_id": ids[1]}],
                           "status": "planned", "label": "edge1-edge2 second", "type": "cat6", "changelog_message": MSG})
    nb.extras.journal_entries.create({"assigned_object_type": "dcim.device",
                                      "assigned_object_id": nb.dcim.devices.get(name="edge1").id, "kind": "info",
                                      "comments": "CHG-0950: a second edge1-edge2 link is on order (eth5 at both ends); cable recorded as planned. — sam"})
open("/run/pyite-nb-extra", "w").write("done\n")
PY
chmod 755 /usr/local/bin/nb-seed-extra
# up to 3 tries (nb-seed resets NetBox first, so a try after a failed one starts clean), each at most 600 s; out of
# tries it writes /run/pyite-nb-failed, so nb-wait stops at once with the reason instead of waiting out its time (#1999)
rm -f /run/pyite-nb-extra /run/pyite-nb-failed
systemd-run --quiet --collect --unit nb-seed bash -c '. /root/docs/env; : > /var/log/nb-seed.log
  for t in 1 2 3; do
    echo "nb-seed: try $t of 3 ($(date -u +%H:%M:%SZ))" >> /var/log/nb-seed.log
    timeout 600 /opt/copperleaf/tools/nb-seed --fixed >> /var/log/nb-seed.log 2>&1 &&
      timeout 300 nb-seed-extra >> /var/log/nb-seed.log 2>&1 && exit 0
    echo "nb-seed: try $t failed (exit $?)" >> /var/log/nb-seed.log
  done
  echo "the NetBox seed failed 3 times: see /var/log/nb-seed.log" > /run/pyite-nb-failed; exit 1'

# your clone of netops/network, once Gitea has it (git's init makes it)
systemd-run --quiet --collect --unit clone-network --setenv=HOME=/root bash -c 'for i in $(seq 180); do
  git ls-remote --exit-code http://git:3000/netops/network.git main >/dev/null 2>&1 && break; sleep 2; done
  [ -d /root/network/.git ] || git clone -q http://git:3000/netops/network.git /root/network'
true

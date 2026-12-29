#!/bin/bash
# git: Copperleaf's Gitea, with Gitea Actions and its runner on the same machine. Gitea and gitea-runner are in the
# image (pyite/auto, with a git system account); this script gives git its address on the ops LAN, writes Gitea's
# configuration (offline, no web installer), starts it, makes the accounts, the organization netops with its two
# repositories and their history (netops/network: the routers' FRR configurations; netops/docs: the docs tools
# and the documentation published last month), the ticket tracker ops/tracker, protects main of netops/network,
# registers and starts the runner (account ci, which the routers trust for SSH), and starts the colleagues' bot
# (pyite-bots: sam reviews pull requests in netops/network).
# --- files this node needs, copied in by configs/embed.py from their one copy in configs/ (do not edit below)
# @embed keys/ci /opt/copperleaf/keys/ci 600
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/ci <<'EOF_CI'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACDV5OML2/n7HfGqJ4Bze9QdZmDTLxcFbR78w1me1bNXtgAAAJhogmt3aIJr
dwAAAAtzc2gtZWQyNTUxOQAAACDV5OML2/n7HfGqJ4Bze9QdZmDTLxcFbR78w1me1bNXtg
AAAEDq4hcQm2K9h6VPSOHorgddIMKrT+hNOZzdv1zQcxkc8dXk4wvb+fsd8aongHN71B1m
YNMvFwVtHvzDWZ7Vs1e2AAAAFWNpQGdpdCAobGFiIHRlc3Qga2V5KQ==
-----END OPENSSH PRIVATE KEY-----
EOF_CI
chmod 600 /opt/copperleaf/keys/ci
# @end
# @embed keys/ci.pub /opt/copperleaf/keys/ci.pub 644
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/ci.pub <<'EOF_CI_PUB'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINXk4wvb+fsd8aongHN71B1mYNMvFwVtHvzDWZ7Vs1e2 ci@git (lab test key)
EOF_CI_PUB
chmod 644 /opt/copperleaf/keys/ci.pub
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
# @embed edge1.conf /opt/copperleaf/routers/edge1.conf 644
mkdir -p /opt/copperleaf/routers
cat > /opt/copperleaf/routers/edge1.conf <<'EOF_EDGE1_CONF'
frr defaults traditional
hostname edge1
service integrated-vtysh-config
!
! the shop's /24, held here as one route: the cores' two /26s are inside it (OSPF), the rest is dropped
ip route 198.51.100.0/24 blackhole
!
interface eth1
 description ops LAN (sw1)
!
interface lo
 ip address 10.255.0.1/32
 ip ospf area 0
!
interface eth2
 description isp1 (AS64511)
 ip address 100.64.1.1/31
!
interface eth3
 description core1
 ip address 10.0.0.0/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description edge2
 ip address 10.0.0.6/31
 ip ospf network point-to-point
 ip ospf area 0
!
! what we announce to an ISP: our /24 only
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
!
! what we take from an ISP: anything but our own space, nothing longer than a /24
ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
!
router bgp 64500
 bgp router-id 10.255.0.1
 bgp log-neighbor-changes
 neighbor 100.64.1.0 remote-as 64511
 neighbor 100.64.1.0 description isp1
 neighbor 10.255.0.2 remote-as 64500
 neighbor 10.255.0.2 description edge2
 neighbor 10.255.0.2 update-source lo
 !
 address-family ipv4 unicast
  network 198.51.100.0/24
  neighbor 100.64.1.0 prefix-list ISP-IN in
  neighbor 100.64.1.0 prefix-list ISP-OUT out
  neighbor 10.255.0.2 next-hop-self
 exit-address-family
!
router ospf
 ospf router-id 10.255.0.1
 passive-interface lo
 ! the cores follow a default route to the nearest edge
 default-information originate always
!
EOF_EDGE1_CONF
chmod 644 /opt/copperleaf/routers/edge1.conf
# @end
# @embed edge2.conf /opt/copperleaf/routers/edge2.conf 644
mkdir -p /opt/copperleaf/routers
cat > /opt/copperleaf/routers/edge2.conf <<'EOF_EDGE2_CONF'
frr defaults traditional
hostname edge2
service integrated-vtysh-config
!
! the shop's /24, held here as one route: the cores' two /26s are inside it (OSPF), the rest is dropped
ip route 198.51.100.0/24 blackhole
!
interface eth1
 description ops LAN (sw1)
!
interface lo
 ip address 10.255.0.2/32
 ip ospf area 0
!
interface eth2
 description isp2 (AS64512)
 ip address 100.64.2.1/31
!
interface eth3
 description core2
 ip address 10.0.0.2/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description edge1
 ip address 10.0.0.7/31
 ip ospf network point-to-point
 ip ospf area 0
!
! what we announce to an ISP: our /24 only
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
!
! what we take from an ISP: anything but our own space, nothing longer than a /24
ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
!
router bgp 64500
 bgp router-id 10.255.0.2
 bgp log-neighbor-changes
 neighbor 100.64.2.0 remote-as 64512
 neighbor 100.64.2.0 description isp2
 neighbor 10.255.0.1 remote-as 64500
 neighbor 10.255.0.1 description edge1
 neighbor 10.255.0.1 update-source lo
 !
 address-family ipv4 unicast
  network 198.51.100.0/24
  neighbor 100.64.2.0 prefix-list ISP-IN in
  neighbor 100.64.2.0 prefix-list ISP-OUT out
  neighbor 10.255.0.1 next-hop-self
 exit-address-family
!
router ospf
 ospf router-id 10.255.0.2
 passive-interface lo
 ! the cores follow a default route to the nearest edge
 default-information originate always
!
EOF_EDGE2_CONF
chmod 644 /opt/copperleaf/routers/edge2.conf
# @end
# @embed core1.conf /opt/copperleaf/routers/core1.conf 644
mkdir -p /opt/copperleaf/routers
cat > /opt/copperleaf/routers/core1.conf <<'EOF_CORE1_CONF'
frr defaults traditional
hostname core1
service integrated-vtysh-config
!
interface eth1
 description ops LAN (sw1)
!
interface lo
 ip address 10.255.0.3/32
 ip ospf area 0
!
interface eth2
 description edge1
 ip address 10.0.0.1/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth3
 description core2
 ip address 10.0.0.4/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description shop LAN (web1)
 ip address 198.51.100.1/26
 ip ospf area 0
!
router ospf
 ospf router-id 10.255.0.3
 passive-interface lo
 passive-interface eth4
!
EOF_CORE1_CONF
chmod 644 /opt/copperleaf/routers/core1.conf
# @end
# @embed core2.conf /opt/copperleaf/routers/core2.conf 644
mkdir -p /opt/copperleaf/routers
cat > /opt/copperleaf/routers/core2.conf <<'EOF_CORE2_CONF'
frr defaults traditional
hostname core2
service integrated-vtysh-config
!
interface eth1
 description ops LAN (sw1)
!
interface lo
 ip address 10.255.0.4/32
 ip ospf area 0
!
interface eth2
 description edge2
 ip address 10.0.0.3/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth3
 description core1
 ip address 10.0.0.5/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description shop LAN (web2)
 ip address 198.51.100.65/26
 ip ospf area 0
!
router ospf
 ospf router-id 10.255.0.4
 passive-interface lo
 passive-interface eth4
!
EOF_CORE2_CONF
chmod 644 /opt/copperleaf/routers/core2.conf
# @end
# --- end of the copied files
ip addr add 192.168.0.11/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

GITEA=$(command -v gitea || echo /usr/local/bin/gitea)
g() { runuser -u git -- "$GITEA" --config /etc/gitea/app.ini --work-path /var/lib/gitea "$@"; }   # Gitea refuses root
mkdir -p /etc/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log
chown -R git:git /var/lib/gitea && chmod 750 /var/lib/gitea

# app.ini: written here, so Gitea's web installer never runs (INSTALL_LOCK). Each key is in Gitea's configuration
# cheat sheet (docs.gitea.com/administration/config-cheat-sheet).
cat > /etc/gitea/app.ini <<INI
APP_NAME = netops Gitea
RUN_USER = git
RUN_MODE = prod
WORK_PATH = /var/lib/gitea

[server]
HTTP_ADDR = 0.0.0.0
HTTP_PORT = 3000
; the address clones, links and the runner use; the lab names this node git
ROOT_URL = http://git:3000/
; no CDN for the web pages' files and no Gravatar for avatars: nothing is fetched from the internet
OFFLINE_MODE = true
; Git over HTTP only, with access tokens; no SSH server
DISABLE_SSH = true
LFS_START_SERVER = false

[database]
DB_TYPE = sqlite3
PATH = /var/lib/gitea/data/gitea.db

[security]
; the configuration is final: the web installer is never offered
INSTALL_LOCK = true
SECRET_KEY = $(runuser -u git -- "$GITEA" generate secret SECRET_KEY)
INTERNAL_TOKEN = $(runuser -u git -- "$GITEA" generate secret INTERNAL_TOKEN)

[service]
; accounts are made by the administrator, never by visitors
DISABLE_REGISTRATION = true

[repository]
DEFAULT_BRANCH = main
DEFAULT_PRIVATE = private
DISABLE_MIGRATIONS = true

; no check for a newer Gitea release (it would ask dl.gitea.com)
[cron.update_checker]
ENABLED = false

[oauth2]
; Gitea as a sign-in provider for other applications: not used here
ENABLED = false
JWT_SECRET = $(runuser -u git -- "$GITEA" generate secret JWT_SECRET)

[mailer]
ENABLED = false

[packages]
ENABLED = false

; Gitea Actions: workflows in .gitea/workflows run on registered runners. An action named in a uses: line without
; a host would be fetched from this Gitea (self), never from github.com; this lab's workflows use none.
[actions]
ENABLED = true
DEFAULT_ACTIONS_URL = self

[log]
MODE = console
LEVEL = Warn
INI
chown root:git /etc/gitea /etc/gitea/app.ini && chmod 750 /etc/gitea && chmod 640 /etc/gitea/app.ini

# Gitea as a systemd service: the image's gitea.service (left disabled there) runs
# /usr/local/bin/gitea web --config /etc/gitea/app.ini as the git account, in /var/lib/gitea.
systemctl start gitea.service
gitea_wait

# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab series only:
#   admin                the site administrator
#   you                  you: owner of the netops organization
#   sam priya jo lee     your colleagues (pyite-bots acts for them, with the tokens in /root/.gitea-<name>-token)
#   ci                   the pipeline: what a workflow posts on a ticket comes from this account (Actions secret
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@copperleaf.test --must-change-password=false
g admin user create --username you --password you-lab-pw1 --email you@copperleaf.test --must-change-password=false
for u in sam priya jo lee ci; do
  g admin user create --username $u --password $u-lab-pw1 --email $u@copperleaf.test --must-change-password=false
done
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
for u in sam priya jo lee ci; do
  g admin user generate-access-token --username $u --token-name bot --scopes write:issue,write:repository,read:user --raw > /root/.gitea-$u-token
done
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
as() { u=$1; shift; gitea_call "$u" "$@"; }   # one call as user u, with /root/.gitea-u-token
api POST /orgs -d '{"username":"netops","full_name":"Copperleaf network operations","visibility":"private"}'
owners=$(curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/netops/repos -d '{"name":"network","description":"what each router should run: its FRR configuration","private":true}'
api POST /orgs/netops/repos -d '{"name":"docs","description":"the network documentation, published from NetBox","private":true}'
for r in network docs; do
  for u in sam priya jo lee; do api PUT /repos/netops/$r/collaborators/$u -d '{"permission":"write"}'; done
done
# the ticket tracker of the whole of IT operations: organization ops, repository tracker
api POST /orgs -d '{"username":"ops","full_name":"Copperleaf IT operations","visibility":"private"}'
owners=$(curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/ops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/ops/repos -d '{"name":"tracker","description":"tickets: incidents, requests and changes","private":true,"auto_init":true,"readme":"Default"}'
for u in sam priya jo lee ci; do api PUT /repos/ops/tracker/collaborators/$u -d '{"permission":"write"}'; done

api PUT /repos/netops/docs/collaborators/ci -d '{"permission":"write"}'
# the pipeline's Git login: ci's token, as the Actions secret CI_TOKEN of netops/docs (a workflow clones and pushes with it)
api PUT /repos/netops/docs/actions/secrets/NETBOX_TOKEN -d '{"data":"nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq"}'
api PUT /repos/netops/docs/actions/secrets/CI_TOKEN -d "$(jq -n --arg d "$(cat /root/.gitea-ci-token)" '{data: $d}')"
# the docs pipeline's NetBox token (the same lab-only test token as ctl's), as an Actions secret of netops/docs:
# docs-asbuilt-pipeline adds it itself, so here it is only written down for the solution and the checks
echo nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq > /root/.netbox-token; chmod 600 /root/.netbox-token

# The team's history: each repository as it was before this lab, committed by its authors on their own days.
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@copperleaf.test GIT_AUTHOR_DATE="$day 10:00:00 -0800" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@copperleaf.test GIT_COMMITTER_DATE="$day 10:00:00 -0800" \
  git commit -q "$@"; }
put() { mkdir -p "$(dirname "$1")"; cat > "$1"; git add "$1"; }
push() { git push -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/netops/$repo.git" main; }

# netops/network: the configuration each router should run (configs/<router>.conf of this lab, bound read-only at
# /opt/copperleaf/routers), deployed with nw-deploy on ctl
repo=network; S=/var/lib/gitea-seed/$repo
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
put README.md <<'EOF_SEED'
# netops/network

What each Copperleaf router should run: `routers/<router>.conf`, its whole FRR configuration.

A change is a pull request to `main` with one approval (sam reviews them); once merged, `nw-deploy <router>` on
ctl loads the router's file from `main` into its FRR (`vtysh -f`). Never change a router by hand without the
same change here: the next deploy would undo it.
EOF_SEED
for r in edge1 edge2 core1 core2; do mkdir -p routers; cp /opt/copperleaf/routers/$r.conf routers/$r.conf; git add routers/$r.conf; done
commit sam 2026-10-05 -m "The four Copperleaf routers' configurations"
push
cd / && rm -rf $S
# main is protected: no direct push, one approval from someone other than the author
api POST /repos/netops/network/branch_protections -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
  "required_approvals": 1, "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'

# netops/docs: the docs tools and the documentation jo generated by hand last month (from the fixture, before the
# CHG-0931 move: so it shows the core1-core2 link on eth5)
repo=docs; S=/var/lib/gitea-seed/$repo
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
put README.md <<'EOF_SEED'
# netops/docs

Copperleaf's network documentation, generated from NetBox: open [site/README.md](site/README.md).

- `site/`: the published documentation (Markdown and SVG). Generated: never edit it by hand.
- `tools/`: the scripts that make it, also on ctl:
  - `docs-collect`: asks the running network (LLDP, addresses, neighbor tables) and writes `discovery.json`
  - `docs-reconcile`: compares NetBox with `discovery.json`; exit 1 when they differ
  - `docs-generate -o site`: writes the documentation from NetBox
  They read NetBox's address and token from `NETBOX_URL` and `NETBOX_TOKEN`.

To publish by hand: `tools/docs-generate -o site`, commit `site/`, push. (A pipeline should do this.)
EOF_SEED
mkdir -p tools
for t in docslib.py nb-seed docs-collect docs-reconcile docs-generate; do cp /opt/copperleaf/tools/$t tools/$t; git add tools/$t; done
COPPERLEAF_FIXTURE=/opt/copperleaf/copperleaf-netbox.yml /opt/copperleaf/tools/docs-generate -o site \
  --source /opt/copperleaf/copperleaf-netbox.yml >/dev/null
git add site
commit jo 2026-11-18 -m "Publish the network documentation (generated from NetBox by hand)"
push
# sam's commit of last week
sed -i 's/for c in m\["cables"\] if c\["status"\] == "connected"}/for c in m["cables"] if c["status"] != "decommissioning"}/' tools/docs-generate
grep -q 'c\["status"\] != "decommissioning"' tools/docs-generate || echo "git.sh: sam's commit was not made" >&2
git add tools/docs-generate
commit sam 2026-12-15 -m "docs-generate: tidy up before the pipeline" || true
mkdir -p .gitea/workflows
put .gitea/workflows/docs.yaml <<'EOF_SEED'
# The docs pipeline: ask the network, compare it with NetBox, and publish the docs from NetBox when they agree.
name: docs
on:
  push:
    branches: [main]
    paths-ignore: ["site/**", "docs/**", "discovery/**"]   # its own commits don't start it again
  workflow_dispatch:
jobs:
  docs:
    runs-on: pyite
    env:
      NETBOX_URL: http://netbox
      NETBOX_TOKEN: ${{ secrets.NETBOX_TOKEN }}
    steps:
      - name: Check out netops/docs
        run: git clone -q "http://ci:${{ secrets.CI_TOKEN }}@git:3000/netops/docs.git" docs
      - name: Discovery
        run: cd docs && tools/docs-collect -o discovery.json
      - name: NetBox against the network
        run: cd docs && tools/docs-reconcile discovery.json
      - name: Generate the docs from NetBox
        run: cd docs && tools/docs-generate -o docs --discovery discovery.json
      - name: Publish
        run: |
          cd docs
          git config user.name ci && git config user.email ci@copperleaf.test
          git add docs
          git diff --cached --quiet || git commit -q -m "docs: published from NetBox by run ${{ github.run_number }}"
          git push -q origin main
EOF_SEED
commit sam 2026-12-16 -m "The docs pipeline: discovery, reconcile, generate, publish"
push
cd / && rm -rf /var/lib/gitea-seed

# ops/tracker: the change that moved the core1-core2 link (done, closed) and lee's ticket for this series
api POST /repos/ops/tracker/labels -d '{"name":"change","color":"#5319e7","description":"a change to the network (CHG-nnnn)"}'
api POST /repos/ops/tracker/labels -d '{"name":"ticket","color":"#1d76db","description":"work for the network team"}'
lid() { curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/repos/ops/tracker/labels \
        | jq "[.[] | select(.name == \"$1\") | .id]"; }
issue() { u=$1; label=$2; title=$3; body=$4
  curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-$u-token)" -H "Content-Type: application/json" -X POST \
    http://127.0.0.1:3000/api/v1/repos/ops/tracker/issues \
    -d "$(jq -n --argjson l "$(lid $label)" --arg t "$title" --arg b "$body" '{title: $t, body: $b, labels: $l}')" | jq -r .number; }
n=$(issue sam change "CHG-0931 core1-core2: move the link from eth5 to eth3" "core1 eth5 logs CRC errors (its optic). Move the core1-core2 link to eth3 at both ends, same addresses (10.0.0.4/31), in the Wednesday window.

Plan: 1. cost the link out in OSPF; 2. move the patch at both sites; 3. move the addresses and descriptions in netops/network; 4. check OSPF full on eth3; 5. update NetBox.

— sam")
as sam POST /repos/ops/tracker/issues/$n/comments -d '{"body":"Done in the window: the link runs on eth3 at both ends, OSPF full, the configurations in netops/network are merged. Closing."}'
as sam PATCH /repos/ops/tracker/issues/$n -d '{"state":"closed"}'
issue jo ticket "Discovery: core2 has gone quiet on LLDP" "Since this morning's reboot of core2, discovery no longer hears core2 over LLDP: its links to edge2 and core1 come only from the neighbor tables now, and lldpcli on edge2 lists no core2. OSPF on core2 is full on both links, so the cables are there. The reconcile still passes, but only on the weaker evidence. What does LLDP miss?

— jo" >/dev/null
issue priya ticket "The network diagram shows a link that isn't there" "I generated the docs from netops/docs (tools/docs-generate) to show the auditors our network, and the diagram has a second line between edge1 and edge2, on eth5. sam says that link is only on order. Why is it drawn, and can the diagram show only what exists?

— priya" >/dev/null
issue lee ticket "The docs pipeline is green but the site is old" "The pipeline runs green, but look at site/ in netops/docs: the IP plan still has the core1-core2 link on eth5, from before CHG-0931. The run says it published. Where did it publish to?

— lee" >/dev/null

# The runner: gitea-runner in host mode on this machine, as the account ci. Its jobs reach the routers and web1, web2
# over SSH as netops with ci's key (they trust it), and NetBox over HTTP. Test key pair for this lab only.
id ci >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/gitea-runner --shell /bin/bash ci
mkdir -p /var/lib/gitea-runner/.ssh /etc/gitea-runner
install -m 600 /opt/copperleaf/keys/ci /var/lib/gitea-runner/.ssh/id_ed25519
install -m 644 /opt/copperleaf/keys/ci.pub /var/lib/gitea-runner/.ssh/id_ed25519.pub
cat > /var/lib/gitea-runner/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2 web1 web2
  User netops
  BatchMode yes
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF
chmod 700 /var/lib/gitea-runner/.ssh
# Every key is explained in `gitea-runner config generate`, the runner's own commented list of options.
cat > /etc/gitea-runner/config.yaml <<'YAML'
log:
  level: info
runner:
  file: /var/lib/gitea-runner/.runner
  # one job at a time, asking Gitea for one every 2 seconds
  capacity: 1
  fetch_interval: 2s
  fetch_interval_max: 2s
  # run: steps only; never download Node.js
  node_download: false
  # jobs with runs-on: pyite run here, in host mode (straight on this machine, no container)
  labels:
    - "pyite:host"
cache:
  enabled: false
host:
  workdir_parent: /var/lib/gitea-runner/work
YAML
chown -R ci:ci /var/lib/gitea-runner
chmod 644 /etc/gitea-runner/config.yaml
cat > /etc/systemd/system/gitea-runner.service <<'UNIT'
[Unit]
Description=Gitea runner (host mode) for netops
After=gitea.service
ConditionPathExists=/var/lib/gitea-runner/.runner
[Service]
User=ci
WorkingDirectory=/var/lib/gitea-runner
Environment=PATH=/opt/pyite/venv/bin:/usr/local/bin:/usr/bin:/bin
Environment=HOME=/var/lib/gitea-runner
ExecStart=/usr/local/bin/gitea-runner -c /etc/gitea-runner/config.yaml daemon
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
if [ ! -s /var/lib/gitea-runner/.runner ]; then
  TOKEN=$(curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" -X POST \
          http://127.0.0.1:3000/api/v1/orgs/netops/actions/runners/registration-token | jq -r '.token // empty')
  runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register --no-interactive \
    --instance http://git:3000 --token "$TOKEN" --name git >/var/log/gitea-runner-register.log 2>&1
fi
systemctl enable --now gitea-runner.service

# The colleague: pyite-bots plays sam (docs/ITOPS_COMPONENTS.md). He reads every pull request to main of
# netops/network and approves it, saying which routers it changes.
mkdir -p /etc/pyite-bots
cat > /etc/pyite-bots/rules.yaml <<'EOF_RULES'
# sam in lab series docs-asbuilt: approves pull requests to main of netops/network
gitea: http://127.0.0.1:3000
reader_token_file: /root/.gitea-admin-token
poll_seconds: 3
existing: skip
bots:
  sam: {token_file: /root/.gitea-sam-token}
repos: [netops/network]
rules:
  - id: sam-approves
    on: pr_opened
    repo: netops/network
    base: main
    as: sam
    do:
      - approve: "Read it: the change matches what NetBox records. Approved; deploy it with nw-deploy once merged."
  - id: sam-approves-update
    on: pr_updated
    repo: netops/network
    base: main
    as: sam
    do:
      - approve: "Read the update. Still approved."
EOF_RULES
systemctl start pyite-bots.service
sleep 2; echo "git.sh: pyite-bots is $(systemctl is-active pyite-bots.service)"
gitea_require netops/docs netops/network ops/tracker
gitea_setup_done
true

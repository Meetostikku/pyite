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

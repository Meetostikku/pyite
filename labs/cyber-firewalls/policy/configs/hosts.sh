# Every host in the firewall-policy series runs this file at boot (one file, so the flow inventory and the
# flow grid are the same on every node). The node's own part is chosen by its name.
#
#   zone      node       fw1 port  IPv4              IPv6
#   outside   inet-host  (inet)    198.51.100.10/24  2001:db8:100::10/64   (the 1280-byte MTU link)
#   DMZ       web        eth2      192.168.2.10/24   2001:db8:2::10/64
#   staff     staff1     eth3      192.168.3.10/24   2001:db8:3::10/64
#   guest     guest1     eth4      192.168.4.10/24   2001:db8:4::10/64
#   servers   app1       eth5      192.168.5.10/24   2001:db8:5::10/64
#   mgmt      log1       eth6      192.168.6.10/24   2001:db8:6::10/64
h=$(cat /etc/hostname)
pkill lldpd 2>/dev/null
case "$h" in
  inet-host) n=100; v4=198.51.100.10; gw4=198.51.100.1; mtu=1280 ;;
  web)    n=2 ;;
  staff1) n=3 ;;
  guest1) n=4 ;;
  app1)   n=5 ;;
  log1)   n=6 ;;
esac
if [ "$h" != inet-host ]; then v4=192.168.$n.10; gw4=192.168.$n.1; mtu=1500; fi
ip link set eth1 mtu "$mtu"
ip addr add "$v4/24" dev eth1
ip -6 addr add "2001:db8:$n::10/64" dev eth1 nodad
ip link set eth1 up
sysctl -qw net.ipv6.conf.eth1.accept_ra=0
ip route add default via "$gw4"
ip -6 route add default via "2001:db8:$n::1"

# The image's listeners (TCP 22, 80, 443 and UDP 53) answer on IPv4 only. These add the same on IPv6
# (and TCP 8443 on both), so every flow has a target in both IP versions.
(cd /srv && setsid python3 -c 'import http.server, socket
class S(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6
    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        super().server_bind()
S(("::", 80), http.server.SimpleHTTPRequestHandler).serve_forever()' </dev/null >/dev/null 2>&1 &)
for p in 22 443 8443; do
  socat -T5 "TCP6-LISTEN:$p,ipv6only=1,fork,reuseaddr" SYSTEM:"echo $h tcp/$p" >/dev/null 2>&1 &
done
socat -T5 "TCP4-LISTEN:8443,fork,reuseaddr" SYSTEM:"echo $h tcp/8443" >/dev/null 2>&1 &
socat -T5 "UDP6-RECVFROM:53,ipv6only=1,fork,reuseaddr" SYSTEM:"echo $h udp/53" >/dev/null 2>&1 &

# log1 is the central log server: rsyslog collects syslog over TCP 514, one file per sending host
# (the collector from security-detection-central-logging).
if [ "$h" = log1 ]; then
  mkdir -p /etc/rsyslog.d /var/log/remote
  cat > /etc/rsyslog.d/collector.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imtcp")
template(name="PerHost" type="string" string="/var/log/remote/%HOSTNAME%/messages.log")
ruleset(name="remote") {
  action(type="omfile" dynaFile="PerHost")
}
input(type="imtcp" port="514" ruleset="remote")
CONF
  rm -f /var/run/rsyslogd.pid; rsyslogd
fi

# The flow inventory: every flow the business asked for (allow) and the ones the policy must stop (deny).
mkdir -p /etc/flowgrid
cat > /etc/flowgrid/flows.txt <<'FLOWS'
# The flow inventory for fw1 (one line per flow). Columns:
#   id  from-zone:node  to-zone:node  service (tcp/N, udp/N, icmp)  expect (allow|deny)  why
# Required flows
R01  outside:inet-host  dmz:web       tcp/80   allow  the public web site
R02  outside:inet-host  dmz:web       tcp/443  allow  the public web site over HTTPS
R03  outside:inet-host  dmz:web       udp/53   allow  the public DNS server
R04  staff:staff1       outside:inet-host icmp allow  staff may ping the internet when troubleshooting
R05  staff:staff1       servers:app1  tcp/443  allow  staff use the business app
R06  staff:staff1       outside:inet-host tcp/443 allow staff browse the web
R07  guest:guest1       outside:inet-host tcp/443 allow guests browse the web
R08  guest:guest1       outside:inet-host tcp/80  allow guests browse the web
R09  dmz:web            servers:app1  tcp/443  allow  the web site calls the business app
R10  servers:app1       outside:inet-host tcp/443 allow app1 fetches its updates
R11  mgmt:log1          dmz:web       tcp/22   allow  administrators log in to web
R12  mgmt:log1          servers:app1  tcp/22   allow  administrators log in to app1
# Forbidden flows
D01  outside:inet-host  servers:app1  tcp/443  deny   the app is internal only
D02  outside:inet-host  staff:staff1  tcp/22   deny   nobody outside opens staff machines
D03  outside:inet-host  dmz:web       tcp/22   deny   no administration from the internet
D04  guest:guest1       staff:staff1  tcp/22   deny   guests never reach staff
D05  guest:guest1       servers:app1  tcp/443  deny   guests never reach the servers
D06  staff:staff1       guest:guest1  tcp/22   deny   staff never reach guest devices
D07  dmz:web            staff:staff1  tcp/22   deny   a broken-into DMZ server must not reach staff
D08  mgmt:log1          outside:inet-host tcp/443 deny the management zone never browses
D09  servers:app1       staff:staff1  tcp/22   deny   servers never open staff machines
D10  staff:staff1       servers:app1  tcp/22   deny   administration only from the management zone
FLOWS

# The flows CHG-1042 asks for (firewall-policy-order), with the two it must not open
cat > /etc/flowgrid/chg-1042.txt <<'FLOWS'
C01  staff:staff1       servers:app1  tcp/8443 allow  CHG-1042: staff use the pilot app
R05  staff:staff1       servers:app1  tcp/443  allow  staff use the business app
D10  staff:staff1       servers:app1  tcp/22   deny   administration only from the management zone
D11  guest:guest1       servers:app1  tcp/8443 deny   the pilot is for staff only
D12  outside:inet-host  servers:app1  tcp/8443 deny   the pilot is internal
FLOWS

# The flow grid: tests every flow in a flows file that starts on this node and prints a table.
cat > /usr/local/bin/flowgrid <<'PY'
#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 the PYITE authors
#
# flowgrid: test the flows in a flow inventory from this node, and say which ones match.
#
#   flowgrid                       every flow in /etc/flowgrid/flows.txt that starts on this node, over IPv4
#   flowgrid -6                    the same flows over IPv6 (names resolve to the nodes' IPv6 addresses)
#   flowgrid -f FILE               another flows file
#   flowgrid --json                one JSON object per flow, then a summary object
#   flowgrid probe DST SERVICE     one probe, no file: flowgrid probe app1 tcp/22
#
# A flows file has one flow per line: id, from-zone:node, to-zone:node, service, expect, why.
# Services: tcp/PORT (a TCP handshake completes), udp/PORT (an answer comes back), icmp (an echo reply).
# "open" means the probe got through and was answered; anything else (a timeout, a refusal, no
# route) is "closed". Exit status: 0 when every flow is as expected, 1 when one isn't, 2 on bad input.
import argparse, json, socket, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

TIMEOUT = 1.5


def resolve(name, fam):
    try:
        return socket.getaddrinfo(name, None, fam)[0][4][0]
    except socket.gaierror:
        return None


def probe(dst, service, fam):
    """(state, detail): state is open or closed."""
    addr = resolve(dst, fam)
    if addr is None:
        return "closed", "no address"
    if service == "icmp":
        r = subprocess.run(["ping", "-6" if fam == socket.AF_INET6 else "-4", "-c1", "-W1", addr],
                           capture_output=True, text=True)
        return ("open", "echo reply") if r.returncode == 0 else ("closed", "no reply")
    proto, _, port = service.partition("/")
    port = int(port)
    if proto == "tcp":
        s = socket.socket(fam, socket.SOCK_STREAM)
        s.settimeout(TIMEOUT)
        try:
            s.connect((addr, port))
            return "open", "connected"
        except socket.timeout:
            return "closed", "timeout"
        except ConnectionRefusedError:
            return "closed", "refused"
        except OSError as e:
            return "closed", e.strerror or "error"
        finally:
            s.close()
    if proto == "udp":
        s = socket.socket(fam, socket.SOCK_DGRAM)
        s.settimeout(TIMEOUT)
        try:
            s.sendto(b"flowgrid\n", (addr, port))
            s.recvfrom(512)
            return "open", "answered"
        except socket.timeout:
            return "closed", "timeout"
        except OSError as e:
            return "closed", e.strerror or "error"
        finally:
            s.close()
    raise ValueError(f"unknown service {service}")


def read_flows(path):
    flows = []
    for n, line in enumerate(open(path), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        f = line.split(None, 5)
        if len(f) < 5 or f[4] not in ("allow", "deny"):
            sys.exit(f"{path}:{n}: want: id from-zone:node to-zone:node service allow|deny [why]")
        flows.append({"id": f[0], "from": f[1], "to": f[2], "service": f[3], "expect": f[4],
                      "why": f[5] if len(f) > 5 else ""})
    return flows


def main():
    ap = argparse.ArgumentParser(description="Test a flow inventory from this node.")
    ap.add_argument("-f", "--file", default="/etc/flowgrid/flows.txt")
    ap.add_argument("-6", dest="v6", action="store_true", help="IPv6 (default IPv4)")
    ap.add_argument("--from", dest="node", default=socket.gethostname(), help="the source node (default: this one)")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("cmd", nargs="*", help="probe DST SERVICE")
    a = ap.parse_args()
    fam = socket.AF_INET6 if a.v6 else socket.AF_INET
    if a.cmd:
        if len(a.cmd) != 3 or a.cmd[0] != "probe":
            ap.error("use: flowgrid probe DST SERVICE")
        state, detail = probe(a.cmd[1], a.cmd[2], fam)
        print(f"{a.cmd[1]} {a.cmd[2]} IPv{6 if a.v6 else 4}: {state} ({detail})")
        return 0
    mine = [f for f in read_flows(a.file) if f["from"].split(":")[-1] == a.node]
    if not mine:
        sys.exit(f"no flows from {a.node} in {a.file}")
    with ThreadPoolExecutor(max_workers=16) as ex:
        got = list(ex.map(lambda f: probe(f["to"].split(":")[-1], f["service"], fam), mine))
    bad = 0
    if not a.json:
        print(f"{'flow':5} {'from':18} {'to':18} {'service':8} {'expect':6} {'got':6} result")
    for f, (state, detail) in zip(mine, got):
        ok = (state == "open") == (f["expect"] == "allow")
        bad += not ok
        if a.json:
            print(json.dumps({**f, "got": state, "detail": detail, "ok": ok}))
        else:
            print(f"{f['id']:5} {f['from']:18} {f['to']:18} {f['service']:8} {f['expect']:6} {state:6} "
                  f"{'ok' if ok else 'MISMATCH'} ({detail})")
    summary = {"node": a.node, "ip": 6 if a.v6 else 4, "flows": len(mine), "ok": len(mine) - bad, "mismatches": bad}
    if a.json:
        print(json.dumps(summary))
    else:
        print(f"grid {a.node} IPv{summary['ip']}: {len(mine)} flows, {len(mine) - bad} as expected, {bad} mismatches")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
PY
chmod +x /usr/local/bin/flowgrid
true

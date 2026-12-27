# East-west inspection: a route more specific than the local route

## Scenario

The security team bought a firewall appliance, a virtual machine (VM) that filters what it forwards, and wants every Transmission Control Protocol (TCP) connection between the web tier (the public subnet) and the app tier (the private subnet) to pass through it, so it can log and filter what the two tiers say to each other. Until 2021 Amazon Web Services (AWS) could not do that inside one Virtual Private Cloud (VPC): the `local` route always delivered VPC traffic straight to its destination. Now a subnet route table may hold a route *more specific* than `local`. You give the appliance a subnet of its own, with its own Internet Protocol (IP) range, and send both directions of the conversation through it.

| Node | Role | Address | `vrouter` port |
|---|---|---|---|
| `fw` | inspection appliance, a VM with one network interface | `10.20.3.10/24`, inspection subnet | `eth7` (built in Task 1) |
| `web1`, `lb` | public subnet, route table `rt-public` | `10.20.1.10`, `10.20.1.30` | `eth1`, `eth3` |
| `app1`, `app2` | private subnet, route table `rt-private` | `10.20.2.10`, `10.20.2.11` | `eth4`, `eth5` |

## Concepts for this lab

**East-west and north-south.** Traffic in and out of the VPC (to the Internet, to a data center) is *north-south*; the internet gateway, the network address translation (NAT) gateway and the load balancers of the earlier labs sit on that path. Traffic between two subnets of the same VPC is *east-west*. A firewall at the edge never sees it.

**The local route, and what may beat it.** Every route table of a VPC holds a route for the VPC's own range with target `local`; in this series that is rule 10, `to 10.20.0.0/16 lookup main`, read before any subnet's table. Since August 2021 AWS accepts a route *more specific* than `local` in a subnet route table, under two conditions from the VPC User Guide: the destination "must match the entire IPv4 or IPv6 CIDR block of a subnet in your VPC" (Classless Inter-Domain Routing (CIDR): an address range written as prefix and length), and the target must be a network interface, a Gateway Load Balancer endpoint, a NAT gateway or a Network Firewall endpoint. Longest prefix match then does the rest: a `/24` for one subnet is longer than the VPC's `/16`, so it wins.

**What the appliance needs.** AWS lists the conditions under "Appliance considerations":

- The appliance "must be configured in a separate subnet to the source or destination traffic." Hence the inspection subnet `10.20.3.0/24`.
- "You must disable source/destination checking on the appliance." The appliance forwards packets whose source is `web1` or `app1`, not itself, and the check of lab 1 drops exactly those.
- "You cannot route traffic between hosts in the same subnet through an appliance." `app1` to `app2` stays direct.
- The appliance "does not have to perform network address translation (NAT)". `fw` doesn't; `app1` still sees `web1`'s own address.

**Both directions, or neither.** A stateful firewall builds its picture of a connection from the packets it sees: the client's synchronize (SYN) packet, the server's SYN with the acknowledgment (ACK) flag set (the SYN-ACK), then the rest. Route only one direction through it and it sees the client's half of a conversation whose other half went around it. AWS's example therefore puts a route in *each* subnet's table, each pointing at the appliance for the other subnet.

**How this lab builds it.** Linux reads `ip rule` entries in order. A new rule 5, read before rule 10, looks in the subnet's own table first, with `suppress_prefixlength 0`: "ignore any answer whose prefix length is 0 or less", which throws away that table's default route. What is left in the table are the routes for other subnets, and those win over `local`, just as a longer prefix wins in AWS.

```show
title: One request, two route tables
text: Simulated, step by step. web1 opens a connection to app1 once both routes are in place.
start:
  ports:
    vrouter:eth7: {text: "rt-main", tone: muted}
tables:
  "rt-public (web1's subnet)":
    columns: [destination, target]
    rows:
      - [10.20.0.0/16, local]
      - [0.0.0.0/0, igw]
  "rt-private (app1's subnet)":
    columns: [destination, target]
    rows:
      - [10.20.0.0/16, local]
      - [0.0.0.0/0, natgw]
simulate:
  - caption: The security team adds a route for the whole private subnet to rt-public, with fw's network interface as the target. A /24 is longer than the /16 local route.
    tables: {"rt-public (web1's subnet)": {set: [[10.20.2.0/24, "fw (eni)"]]}}
  - caption: web1 sends a SYN to app1. vrouter reads rt-public first, and the /24 sends it to fw instead of straight to app1.
    send:
      - {path: [web1, vrouter, fw], label: "SYN :8080", color: "#e8590c"}
  - caption: fw records a new connection, allows TCP 8080 and hands the packet back. The local route now delivers it to app1; the source is still web1's address.
    send:
      - {path: [fw, vrouter, app1], label: "SYN src 10.20.1.10", color: "#e8590c"}
  - caption: The way back needs its own route. rt-private gets the public subnet, with fw as the target.
    tables: {"rt-private (app1's subnet)": {set: [[10.20.1.0/24, "fw (eni)"]]}}
  - caption: app1's SYN-ACK goes to fw too, so fw sees both halves and the connection is established on it.
    send:
      - {path: [app1, vrouter, fw], label: "SYN-ACK", color: "#c2255c"}
      - {path: [fw, vrouter, web1], label: "SYN-ACK", color: "#c2255c", at: 1.4}
```

## Part 1 — An inspection subnet for the appliance

`fw` is already running: one network interface, an address in `10.20.3.0/24`, IP forwarding on and a stateful policy. Nothing reaches it, because `vrouter` has no port for its subnet yet.

```show
title: A new subnet, one port on the router
text: Simulated, step by step. What Task 1 builds, and the first packet across it.
start:
  links: {vrouter:eth7: down}
  ports:
    vrouter:eth7: {text: "no port yet", tone: muted}
simulate:
  - caption: Today fw's network interface goes nowhere. vrouter has no address on eth7 and no route to 10.20.3.10.
    send:
      - {from: fw, to: vrouter, label: "ping web1", color: "#e8590c", drop: "port down"}
  - caption: Task 1 brings eth7 up with 10.20.3.1/32, a /32 route to fw and proxy Address Resolution Protocol (ARP), like every VM port of lab 1.
    links: {vrouter:eth7: up}
    ports: {vrouter:eth7: {text: "10.20.3.1 · rt-main", tone: info}}
  - caption: fw's address joins eni_addrs, so the source/destination check knows 10.20.3.10 belongs to eth7, and the ping goes through.
    send:
      - {path: [fw, vrouter, web1], label: "echo request", color: "#e8590c"}
      - {path: [web1, vrouter, fw], label: "echo reply", color: "#c2255c", at: 1.4}
```

Read `fw`'s policy first:

```bash on:fw
nft list table inet appliance
```

```text
table inet appliance {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ip saddr 10.20.1.0/24 ip daddr 10.20.2.0/24 counter packets 0 bytes 0 comment "seen: public subnet to private subnet"
		ip saddr 10.20.2.0/24 ip daddr 10.20.1.0/24 counter packets 0 bytes 0 comment "seen: private subnet to public subnet"
		ct state invalid counter packets 0 bytes 0 drop comment "not part of a connection the appliance saw open"
		ct state established,related counter packets 0 bytes 0 accept comment "part of a connection the appliance saw open"
		ct state new tcp dport 8080 counter packets 0 bytes 0 accept comment "new: TCP 8080, the app's port"
		counter packets 0 bytes 0 comment "policy: everything else is dropped"
	}
}
```

**What it says.** The chain hooks *forward*: it judges only packets `fw` passes on, never its own. The two `seen:` rules only count, one per direction. Then `ct state invalid ... drop` drops a packet that belongs to no connection `fw` saw open; `ct state established,related accept` passes the rest of a connection it knows; `ct state new tcp dport 8080` lets new connections to the app's port start; the policy drops everything else.

**Task 1.** On `vrouter`, build the inspection subnet the way lab 1 built the private one: a fixed Media Access Control (MAC) address for `eth7`, `10.20.3.1/32` on it, a `/32` route to `fw`, proxy Address Resolution Protocol (ARP), rules 107 and 907 (associate with `rt-main`, drop what no rule handles), and `fw`'s address in the source/destination check.

```bash on:vrouter
ip link set eth7 address 02:00:00:00:fe:07
ip link set eth7 up
sysctl -qw net.ipv4.conf.eth7.send_redirects=0 net.ipv4.neigh.eth7.proxy_delay=0 net.ipv4.conf.eth7.proxy_arp=1
sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.eth7.rp_filter=0
ip addr replace 10.20.3.1/32 dev eth7
ip route replace 10.20.3.10/32 dev eth7
ip rule add pref 107 iif eth7 lookup rt-main
ip rule add pref 907 iif eth7 blackhole
nft add element inet vpc vm_ports '{ "eth7" }'
nft add element inet vpc eni_addrs '{ "eth7" . 10.20.3.10 }'
```

Each part, briefly: `send_redirects=0` stops `vrouter` telling a VM to go around it; `proxy_delay=0` answers ARP at once; `rp_filter=0` turns off Linux's reverse-path filter, which would otherwise drop a packet that arrives on `eth7` with `web1`'s source address because the route back to `web1` leaves by `eth1` (a VPC has no such filter). The two `nft` lines put the new port under the same source/destination check as every VM port.

```bash on:fw
ping -c 2 -W 1 10.20.1.10
```

```text
PING 10.20.1.10 (10.20.1.10) 56(84) bytes of data.
64 bytes from 10.20.1.10: icmp_seq=1 ttl=63 time=0.114 ms
64 bytes from 10.20.1.10: icmp_seq=2 ttl=63 time=0.078 ms

--- 10.20.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1009ms
rtt min/avg/max/mdev = 0.078/0.096/0.114/0.018 ms
```

A time to live (TTL) of 63: one router, `vrouter`, between `fw` and `web1`, as between any two VMs of this VPC. Before Task 1 the same ping lost both packets.

## Part 2 — Send the web tier's traffic to the appliance

**Predict.** You add only the first route, from the public subnet to the private one. `web1` asks `app1` for the app. Does the request reach `app1`? Which of the checks you already know could stop it on the way?

```show
title: Two ways a one-way route fails
text: Simulated, step by step. Task 2 in two halves; the captions say which check drops the packet.
start:
  ports:
    vrouter:eth7: {text: "src/dst check on", tone: warn}
simulate:
  - caption: With the new route, web1's SYN to app1 goes to fw. fw allows it and sends it back to vrouter, source still 10.20.1.10.
    send:
      - {path: [web1, vrouter, fw], label: "SYN :8080", color: "#e8590c"}
      - {from: fw, to: vrouter, label: "SYN src .1.10", color: "#c92a2a", drop: "src/dst check", at: 1.4}
  - caption: You take eth7 out of the check. Now the SYN reaches app1.
    ports: {vrouter:eth7: {text: "src/dst check off", tone: ok}}
    send:
      - {path: [web1, vrouter, fw, vrouter, app1], label: "SYN :8080", color: "#e8590c"}
  - caption: app1's SYN-ACK follows rt-private, which has no route for the public subnet, so the local route takes it straight to web1.
    send:
      - {path: [app1, vrouter, web1], label: "SYN-ACK", color: "#c2255c"}
  - caption: web1's ACK goes to fw, which never saw the SYN-ACK. For its connection tracking the packet is invalid, and the policy drops it.
    send:
      - {path: [web1, vrouter, fw], label: "ACK", color: "#c92a2a", drop: "ct state invalid"}
```

**Task 2.** Give `rt-public` a route for the whole private subnet with `fw` as the next hop, and rule 5 for the web tier's ports, `eth1` (`web1`) and `eth3` (`lb`):

```bash on:vrouter
ip route replace 10.20.2.0/24 via 10.20.3.10 dev eth7 table rt-public
for i in 1 3; do ip rule add pref 5 iif eth$i lookup rt-public suppress_prefixlength 0; done
ip route get 10.20.2.10 from 10.20.1.10 iif eth1
```

```text
10.20.2.10 from 10.20.1.10 via 10.20.3.10 dev eth7 table rt-public 
    cache iif eth1 
```

Before the route, the same question answered `10.20.2.10 from 10.20.1.10 dev eth4`: straight to `app1`'s port by the local route. `ip route get ... iif eth1` asks the kernel which way it would forward a packet from `web1` to `app1` that arrived on `eth1`, without sending one. The NAT gateway's port, `eth2`, keeps the plain path on purpose: AWS warns not to send traffic from a managed service such as a NAT gateway through an appliance back to its own subnet, and in a real VPC the NAT gateway would sit in a subnet of its own.

```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/; echo "exit $?"
```

```text
exit 28
```

Exit code 28 is curl's "operation timed out": no answer in the 3 seconds `-m 3` allows.

```bash on:vrouter
nft list chain inet vpc prerouting
```

```text
table inet vpc {
	chain prerouting {
		type filter hook prerouting priority raw; policy accept;
		iifname @vm_ports iifname != @srcdst_check_off iifname . ip saddr != @eni_addrs counter packets 72 bytes 4320 drop comment "source/destination check"
	}
}
```

`fw` passed the request on, and `vrouter` dropped it as it came back from `eth7`: its source, `10.20.1.10`, is not `fw`'s address. That is the source/destination check from lab 1, and AWS asks you to turn it off on the appliance. Take `eth7` out of it, the way the NAT gateway's port already is:

```bash on:vrouter
nft add element inet vpc srcdst_check_off '{ "eth7" }'
```

```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/; echo "exit $?"
```

```text
exit 28
```

```bash on:fw
nft list chain inet appliance forward
conntrack -L -p tcp --dport 8080 | head -5
```

```text
table inet appliance {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ip saddr 10.20.1.0/24 ip daddr 10.20.2.0/24 counter packets 272 bytes 17114 comment "seen: public subnet to private subnet"
		ip saddr 10.20.2.0/24 ip daddr 10.20.1.0/24 counter packets 0 bytes 0 comment "seen: private subnet to public subnet"
		ct state invalid counter packets 129 bytes 8834 drop comment "not part of a connection the appliance saw open"
		ct state established,related counter packets 0 bytes 0 accept comment "part of a connection the appliance saw open"
		ct state new tcp dport 8080 counter packets 143 bytes 8280 accept comment "new: TCP 8080, the app's port"
		counter packets 0 bytes 0 comment "policy: everything else is dropped"
	}
}
tcp      6 57 SYN_SENT src=10.20.1.30 dst=10.20.2.10 sport=33876 dport=8080 [UNREPLIED] src=10.20.2.10 dst=10.20.1.30 sport=8080 dport=33876 mark=0 use=1
tcp      6 118 SYN_SENT src=10.20.1.30 dst=10.20.2.11 sport=55818 dport=8080 [UNREPLIED] src=10.20.2.11 dst=10.20.1.30 sport=8080 dport=55818 mark=0 use=1
tcp      6 45 SYN_SENT src=10.20.1.30 dst=10.20.2.10 sport=60578 dport=8080 [UNREPLIED] src=10.20.2.10 dst=10.20.1.30 sport=8080 dport=60578 mark=0 use=1
tcp      6 6 SYN_SENT src=10.20.1.30 dst=10.20.2.11 sport=59940 dport=8080 [UNREPLIED] src=10.20.2.11 dst=10.20.1.30 sport=8080 dport=59940 mark=0 use=1
tcp      6 29 SYN_SENT src=10.20.1.30 dst=10.20.2.10 sport=33562 dport=8080 [UNREPLIED] src=10.20.2.10 dst=10.20.1.30 sport=8080 dport=33562 mark=0 use=1
```

Still no answer. The request reaches `app1` now, but `app1`'s reply follows `rt-private`, which has no route for the public subnet, so the local route delivers it straight to `web1`. `fw` saw `web1`'s SYN, never the SYN-ACK, and then `web1`'s next packet, an ACK for a reply it never saw: for its connection tracking that is `invalid`, and its policy drops it. The counters say exactly that: the `seen:` counter for the private-to-public direction stays at 0, while `ct state invalid` has dropped 129 packets. Every connection listed is `SYN_SENT` and `[UNREPLIED]`. These five come from `10.20.1.30`, `lb`: HAProxy's health checks every 2 seconds cross `fw` one way too, so the load balancer is hit the same way (the counters and the table are from one run; yours will show other numbers and ports):

```bash on:lb
echo "show servers state app" | socat - UNIX:/run/haproxy.sock | awk 'NR>2 && NF>5 {print $4, "op_state=" $6}'
```

```text
app1 op_state=0
app2 op_state=0
```

```bash on:inet
curl -s -m 3 http://198.51.100.30:8080/
```

```text
<html><body><h1>503 Service Unavailable</h1>
No server is available to handle this request.
</body></html>
```

Both app servers are down for HAProxy (operational state `0`), so the Internet gets a 503 from the layer 7 load balancer. One route in one table took the app off the Internet: a reason to change routing in front of a stateful appliance in both directions in one change.

```quiz
question: "After Task 2, web1's request reaches app1 but curl still times out. Why?"
choices:
  - text: "The reply goes around fw, so fw sees an ACK for a connection it never saw answered and drops it as invalid"
    correct: true
    why: "fw's state for the connection stays at SYN sent; the next packet from web1 doesn't fit, and ct state invalid drops it."
  - text: "The source/destination check still drops the packets fw forwards"
    why: "That was the first failure; with eth7 in srcdst_check_off the request reaches app1."
  - text: "app1's security group doesn't allow fw's address"
    why: "fw does no NAT: app1 sees web1's own address, which sg-app allows."
```

## Part 3 — The way back through the same appliance

```show
title: "Live: TCP through the appliance"
text: "Live: TCP on fw's eth1, its only interface, after Task 3. Start the card, then run web1 asks app1 for the app. Every packet of the connection crosses this link twice, once to fw and once back from it."
live:
  link: fw:eth1
  filter: TCP
  after: 3
```

**Task 3.** Give `rt-private` the route for the public subnet through `fw`, and rule 5 for the app tier's ports:

```bash on:vrouter
ip route replace 10.20.1.0/24 via 10.20.3.10 dev eth7 table rt-private
for i in 4 5; do ip rule add pref 5 iif eth$i lookup rt-private suppress_prefixlength 0; done
ip rule show | grep -E '^(5|10):'
```

```text
5:	from all iif eth1 lookup rt-public suppress_prefixlength 0
5:	from all iif eth3 lookup rt-public suppress_prefixlength 0
5:	from all iif eth4 lookup rt-private suppress_prefixlength 0
5:	from all iif eth5 lookup rt-private suppress_prefixlength 0
10:	from all to 10.20.0.0/16 lookup main
```

```bash on:web1
curl -s -m 3 http://10.20.2.10:8080/
traceroute -n -T -p 8080 -q 1 -w 1 -m 5 10.20.2.10
```

```text
server=app1 client=10.20.1.10:56158 xff=-
traceroute to 10.20.2.10 (10.20.2.10), 5 hops max, 60 byte packets
 1  10.20.1.1  0.136 ms
 2  10.20.3.10  0.061 ms
 3  10.20.1.1  0.037 ms
 4  10.20.2.10  0.091 ms
```

`traceroute -T -p 8080` sends TCP SYNs to port 8080 instead of the usual User Datagram Protocol (UDP) probes, which the private subnet's network access control list (ACL) would drop; `-q 1` sends one probe per hop, `-w 1` waits one second for each, `-m 5` stops at five hops. Each hop that answers "time exceeded" is a router on the way. `fw` is hop 2, and `vrouter` appears twice, before and after it. Both times as `10.20.1.1`: Linux sends a time exceeded message from the address of the interface the message leaves by, here the port toward `web1` (the `icmp_errors_use_inbound_ifaddr` setting, off by default, would make it the interface the probe came in on). Before Task 1 the same trace had two hops, `10.20.1.1` and `10.20.2.10`.

```bash on:fw
nft list chain inet appliance forward
conntrack -L -p tcp --dport 8080 | grep 10.20.1.10
```

```text
table inet appliance {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ip saddr 10.20.1.0/24 ip daddr 10.20.2.0/24 counter packets 2471 bytes 167276 comment "seen: public subnet to private subnet"
		ip saddr 10.20.2.0/24 ip daddr 10.20.1.0/24 counter packets 294 bytes 25913 comment "seen: private subnet to public subnet"
		ct state invalid counter packets 1689 bytes 124131 drop comment "not part of a connection the appliance saw open"
		ct state established,related counter packets 491 bytes 37618 accept comment "part of a connection the appliance saw open"
		ct state new tcp dport 8080 counter packets 585 bytes 31440 accept comment "new: TCP 8080, the app's port"
		counter packets 0 bytes 0 comment "policy: everything else is dropped"
	}
}
tcp      6 89 TIME_WAIT src=10.20.1.10 dst=10.20.2.10 sport=56158 dport=8080 src=10.20.2.10 dst=10.20.1.10 sport=8080 dport=56158 [ASSURED] mark=0 use=1
(1 line trimmed: traceroute's probe that expired on fw, SYN_SENT and [UNREPLIED])
```

The counters count since `fw` started, so the `invalid` drops from Part 2 (and every health check of `lb`'s during it) are still there; run the listing twice and only the `seen:`, `established` and `new` counters move now.

Both `seen:` counters move, and the connection table lists `web1`'s connection in `TIME_WAIT` (closed, as `curl` is done), with `[ASSURED]`: `fw` saw traffic both ways. HAProxy's checks pass again too, and both servers are back to operational state `2`. Two things did not change. `app1` still reports `client=10.20.1.10`, as the appliance does no NAT. And `app1` to `app2`, inside one subnet, never touches `fw`.

```quiz
question: "In AWS, sg-app allows TCP 8080 from the security group sg-web. Through the appliance, which rule should it use instead?"
choices:
  - text: "The public subnet's range, 10.20.1.0/24, or web1's own address"
    correct: true
    why: "AWS: through a middlebox, each instance's group must reference the other instance's address or subnet; a reference to the other's security group does not let the traffic through."
  - text: "The appliance's security group"
    why: "The appliance does no NAT, so the packets still carry web1's address as the source."
  - text: "No change; a group reference follows the packet through the appliance"
    why: "AWS says the opposite for traffic routed through a middlebox."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Send traffic between two subnets to an appliance | a route for the other subnet's whole range, more specific than `local`, in each subnet's table (since August 2021) | a user-defined route for the subnet or VNet range, next hop virtual appliance, which overrides the system route | not with a static route inside a subnet route; a policy-based route to an internal passthrough Network Load Balancer | rule 5 and a `/24` in `rt-public` and `rt-private` |
| Allowed targets | network interface, Gateway Load Balancer endpoint, NAT gateway, Network Firewall endpoint | virtual appliance (an IP address) | internal passthrough Network Load Balancer | `fw`'s address |
| The appliance may forward others' packets | source/destination check off | IP forwarding on the network interface | `canIpForward` on the VM | `eth7` in `srcdst_check_off` |
| Appliance's subnet | separate from source and destination | its own subnet in Microsoft's example | — | `10.20.3.0/24` |
| Same-subnet traffic | can't be routed through an appliance | — | — | `app1` to `app2` stays direct |
| Security group references through the appliance | don't match; use addresses or ranges | — | — | `sg-app` matches addresses, so it still works here |

A dash means the vendor page we read doesn't say. In a real design the appliance is rarely one VM: a single instance is a single point of failure for both tiers. AWS's answer is a Gateway Load Balancer endpoint as the target, with a fleet of appliances behind it, and that is the subject of `cloud-inspection`.

## Verify

```console
labctl check platform-cloud-vpc-middlebox
```

This is the last lab of the series.

## Security lens

- An appliance on the east-west path sees every connection between the tiers; it is a place to log and filter, and a place an attacker who owns it can read everything. Keep its management access as tight as its policy.
- Notice it: the appliance's counters (`nft list chain inet appliance forward` here, the firewall's own logs or flow logs in a cloud). A `seen:` counter that stops moving while the app still works means traffic found a way around it.
- A one-way route is the classic mistake, and it fails loudly with a stateful appliance. With a stateless one it would *work* while only half the traffic is inspected. Check both route tables, not just the one you changed.
- Inspection doesn't replace the security groups and network ACLs: each layer still drops what it should, so one wrong change doesn't open the app tier.

## Further consideration

1. You add a third subnet for a database next month. With per-subnet routes, which route tables must change for its traffic to be inspected? What would replacing the target of the `local` route itself (AWS allows it) change, and what could it break?
2. `fw` dropped the web tier's connections as soon as one direction was routed through it. Would you rather have a firewall that fails like that, or one that keeps forwarding unknown packets? What does each choice cost during an incident?

## Reference

- AWS, *Amazon VPC User Guide*: [*Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html) (routes more specific than the local route: whole-subnet destination, target types), [*Example routing options: routing for a middlebox appliance*](https://docs.aws.amazon.com/vpc/latest/userguide/route-table-options.html#route-tables-appliance-routing) (appliance considerations: separate subnet, source/destination check off, no same-subnet routing, no NAT needed, managed services warning; inter-subnet example with a route in each table; security groups by address)
- AWS What's New, [*Amazon VPC announces new routing enhancements to make it easy to deploy virtual appliances between subnets in a VPC*](https://aws.amazon.com/about-aws/whats-new/2021/08/amazon-vpc-subnets) (August 31, 2021)
- Microsoft Learn, [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview#routing-example) (a user-defined route to a virtual appliance overrides the system route; IP forwarding on the appliance's interface)
- Google Cloud, [*Routes*](https://docs.cloud.google.com/vpc/docs/routes) (static routes and subnet routes; policy-based routes to an internal passthrough Network Load Balancer); *Enable IP forwarding for instances* (`canIpForward`)
- ip-rule(8): `pref`, `iif`, `suppress_prefixlength`; ip-route(8): `ip route get ... iif`; nft(8): `ct state`; conntrack(8); traceroute(8): `-T`, `-p`, `-q`, `-w`, `-m`

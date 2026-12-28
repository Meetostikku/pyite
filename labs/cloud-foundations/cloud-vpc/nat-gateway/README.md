# Private subnets and the NAT gateway

## Before you start

- The two earlier labs of this series: the Virtual Private Cloud (VPC) router, route tables per subnet, the internet gateway and elastic addresses.
- The address translation lesson: many-to-one source translation with ports, and how to read the connection tracking table.

## Scenario

The app servers `app1` and `app2` live in the private subnet `10.20.2.0/24` of the Virtual Private Cloud (VPC). They must download updates from the Internet, but nothing on the Internet may ever open a connection to them. In Amazon Web Services (AWS) the answer is a Network Address Translation (NAT) gateway in a public subnet, and a route table for the private subnet that points at it. Here `natgw` (`10.20.1.20`, elastic Internet Protocol (IP) address `198.51.100.20`) plays that gateway.

| Node | Subnet | Route table now | Public address |
|---|---|---|---|
| `web1`, `natgw`, `lb` | public `10.20.1.0/24` | `rt-public` (default via `igw`) | each has one |
| `app1`, `app2` | private `10.20.2.0/24` | `rt-main` (no default route) | none, ever |

## Concepts for this lab

**What makes a subnet private — and the problem a NAT gateway solves.** Application servers and databases should never be directly addressable from the Internet, yet they still need to pull security patches, container images, and external Application Programming Interface (API) responses. Giving every private virtual machine (VM) a public address and relying solely on firewalls violates defense in depth: one permissive rule exposes the host directly. A private subnet therefore omits both the internet-gateway route and any public address, and routes outbound traffic through a Network Address Translation (NAT) gateway instead.

That buys outbound connectivity with zero inbound reachability and a small, predictable set of outbound source addresses that partners can allowlist. The trade-off is state and cost: every outbound flow now consumes a source port and connection-tracking entry on a stateful bottleneck, and unlike an internet gateway, a standard AWS NAT gateway lives in a single Availability Zone (one data center group). A managed gateway replaced the NAT instance, an ordinary VM that customers had to run and scale themselves.

**Why production puts one NAT gateway in each zone.** AWS says that if resources in several zones share one NAT gateway and its zone goes down, the other zones lose internet access; to improve resiliency it advises a NAT gateway in each Availability Zone, with each zone's resources routed to the one in the same zone. The alternative is AWS's Regional NAT Gateway, which expands across zones automatically.

**The NAT gateway.** AWS describes it in one sentence: instances in private subnets "can connect to the internet through a public NAT gateway, but the instances can't receive unsolicited inbound connections from the internet". You "must associate an Elastic IP address with the NAT gateway at creation", and it lives in a public subnet, so its own traffic follows the public route table to the internet gateway.

That gives two translations in a row:

1. `natgw` rewrites the source address of everything it forwards to its own private address, `10.20.1.20`, choosing a new source port if two VMs collide. This is the many-to-one port address translation of `services-nat`, built here with one nftables `masquerade` rule.
2. `igw` then maps `10.20.1.20` to the elastic IP `198.51.100.20`, the one-to-one translation from the last lab.

```figure
type: stack
title: app1's request to inet, hop by hop (45852 is one example ephemeral port)
layers:
  - {name: IPv4, bytes: 20}
  - {name: TCP, bytes: 20}
hops:
  - {at: "app1 → vrouter", values: {IPv4: "10.20.2.10 → .113.10", TCP: "45852 → 8080"}}
  - {at: "natgw → vrouter", values: {IPv4: "10.20.1.20 → .113.10", TCP: "45852 → 8080"}}
  - {at: "igw → inet", values: {IPv4: "198.51.100.20 → .113.10", TCP: "45852 → 8080"}}
```

**Why nothing can come in.** A connection from the Internet would need a destination address. `10.20.2.10` is private and not routed on the Internet; `198.51.100.20` belongs to the NAT gateway, and `natgw` has no rule that sends new inbound connections anywhere. Only replies to connections a VM opened find their way back, through the two `conntrack` entries.

**Limits that come with it.** Stateful translation is not free: every concurrent connection to the same destination requires a unique source port on the gateway's public address. AWS NAT gateways use ports 1024–65535, and "each IPv4 address can support up to 55,000 simultaneous connections to each unique destination" ([AWS, NAT gateway basics](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html)).

Thousands of VMs talking to one busy service through one NAT gateway can exhaust those ports long before bandwidth saturates, causing sudden connection timeouts while central processing unit (CPU) and throughput graphs look quiet; you add elastic IPs to the gateway, add gateways, or reuse connections.

## Part 1 — Route the private subnet through the NAT gateway

**Predict.** After the task, `app1` asks `inet` who it is. Which address will `inet` report? How many `conntrack` entries will carry this one connection, and on which nodes?

```show
title: Two translations on the way out
text: Simulated, step by step. The source changes twice; the replies retrace both changes.
start:
  ports:
    vrouter:eth4: {text: "rt-private", tone: ok}
    vrouter:eth2: {text: "rt-public", tone: ok}
simulate:
  - caption: app1 sends to 203.0.113.10. Its port uses rt-private, whose default route points at the NAT gateway's interface.
    send:
      - {path: [app1, vrouter, natgw], label: "src 10.20.2.10", color: "#e8590c"}
  - caption: natgw masquerades. The packet leaves on the same cable it arrived on, now with natgw's own address as the source.
    send:
      - {from: natgw, to: vrouter, label: "src 10.20.1.20", color: "#e8590c"}
    ports: {natgw:eth1: {text: "masquerade", tone: info}}
  - caption: natgw's port uses rt-public, so vrouter sends it to the internet gateway, which applies natgw's elastic IP.
    send:
      - {path: [vrouter, igw, inet], label: "src 198.51.100.20", color: "#e8590c"}
  - caption: The reply is translated back at igw, then at natgw, and reaches app1.
    send:
      - {path: [inet, igw, vrouter, natgw], label: "dst 10.20.1.20", color: "#c2255c"}
      - {path: [natgw, vrouter, app1], label: "dst 10.20.2.10", color: "#c2255c", at: 2.8}
  - caption: inet tries to open a connection with app1. 10.20.2.10 is not routed on the Internet, so there is no way to address it.
    send:
      - {from: inet, to: igw, label: "SYN to 10.20.2.10", color: "#c92a2a", drop: "no route"}
```

```show
title: Two boxes, two conntrack tables, one connection
text: app1's curl to inet, as natgw's and igw's connection trackers recorded it in Task 1.
simplifies: The protocol, timeout and TIME_WAIT fields are left out; both entries are drawn as they fill, though the run read them after the connection closed.
scene:
  type: table
  from: "platform-cloud-vpc-nat-gateway, conntrack -L on natgw and igw, curl on app1 (Task 1)"
tables:
  "natgw: connections (conntrack)":
    columns: [direction, src, dst]
    rows: []
  "igw: connections (conntrack)":
    columns: [direction, src, dst]
    rows: []
simulate:
  - caption: app1 opens a connection from 10.20.2.10 port 45852 to inet's 203.0.113.10:8080. rt-private sends it to natgw.
    tables: {"natgw: connections (conntrack)": {set: [[original, "10.20.2.10:45852", "203.0.113.10:8080"]]}}
  - caption: natgw masquerades, putting its own address in as the source. The reply it now expects is addressed to its own address, 10.20.1.20.
    tables: {"natgw: connections (conntrack)": {set: [[reply, "203.0.113.10:8080", "10.20.1.20:45852"]]}}
    mark: {"natgw: connections (conntrack)": {reply: {dst: info}}}
  - caption: igw only ever sees 10.20.1.20, and maps it to natgw's elastic IP, 198.51.100.20.
    tables: {"igw: connections (conntrack)": {set: [[original, "10.20.1.20:45852", "203.0.113.10:8080"], [reply, "203.0.113.10:8080", "198.51.100.20:45852"]]}}
    mark: {"igw: connections (conntrack)": {reply: {dst: info}}}
  - caption: inet's server logs client=198.51.100.20:45852. The reply is rewritten at igw, then at natgw, and reaches app1. The port survived both because nothing else used it.
    mark: {"natgw: connections (conntrack)": {reply: ok}, "igw: connections (conntrack)": {reply: ok}}
```

**Task 1.** On `vrouter`, give route table `rt-private` a default route to the NAT gateway's interface, and associate the private subnet's ports `eth4` and `eth5` with it.

```bash on:vrouter
ip route add default via 10.20.1.20 dev eth2 onlink table rt-private
for i in 4 5; do
  ip rule del pref 10$i
  ip rule add pref 10$i iif eth$i lookup rt-private
done
```

`onlink` tells the kernel that `10.20.1.20` is directly behind `eth2` even though no subnet route says so: the VM is a `/32`, as in lab 1. In AWS this route's target would be the NAT gateway's identifier (`nat-…`), not an address.

```bash on:app1
curl -s http://203.0.113.10:8080/
```

```text
server=inet client=198.51.100.20:45852 xff=-
```

`45852` is the ephemeral port `app1`'s kernel picked for this connection; yours will differ, and the same port then appears in both `conntrack` entries below.

Read both translations:

```bash on:natgw
conntrack -L -p tcp --dport 8080
```

```text
conntrack v1.4.8 (conntrack-tools): 2 flow entries have been shown.
tcp      6 109 TIME_WAIT src=10.20.2.10 dst=203.0.113.10 sport=45852 dport=8080 src=203.0.113.10 dst=10.20.1.20 sport=8080 dport=45852 [ASSURED] mark=0 use=1
tcp      6 97 TIME_WAIT src=10.20.2.10 dst=203.0.113.10 sport=45458 dport=8080 src=203.0.113.10 dst=10.20.1.20 sport=8080 dport=45458 [ASSURED] mark=0 use=1
```

```bash on:igw
conntrack -L -p tcp --dport 8080
```

```vendors
ios-xe:
  cmd: |
    access-list 1 permit 10.20.2.0 0.0.0.255
    ip nat inside source list 1 interface GigabitEthernet0/0/1 overload
    show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat source summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

```text
conntrack v1.4.8 (conntrack-tools): 3 flow entries have been shown.
tcp      6 85 TIME_WAIT src=10.20.1.20 dst=203.0.113.10 sport=45458 dport=8080 src=203.0.113.10 dst=198.51.100.20 sport=8080 dport=45458 [ASSURED] mark=0 use=1
tcp      6 98 TIME_WAIT src=10.20.1.20 dst=203.0.113.10 sport=45852 dport=8080 src=203.0.113.10 dst=198.51.100.20 sport=8080 dport=45852 [ASSURED] mark=0 use=1
tcp      6 1 TIME_WAIT src=10.20.1.10 dst=203.0.113.10 sport=48452 dport=8080 src=203.0.113.10 dst=198.51.100.10 sport=8080 dport=48452 [ASSURED] mark=0 use=1
```


```show
title: "Live: app1's request on the Internet side"
text: "Live: TCP on igw's Internet side, after Task 1. Start the card, then run app1 asks the Internet server who it is. The source on this link is the NAT gateway's elastic IP, 198.51.100.20, with a port the NAT gateway chose."
live:
  link: igw:eth2
  filter: TCP
  after: 1
```

### What happened

Find the entry with your `curl`'s port on each node. On `natgw`, the original direction is `app1`'s, and the reply direction is addressed to `10.20.1.20`, which proves the source was rewritten. On `igw`, it only ever saw `10.20.1.20` and mapped it to `198.51.100.20`.

An entry with another port is an older connection: in the lab's run, `45458` is the lab's own check, which fetched the same page a little earlier. Two boxes, two tables, one connection; the client port survived both because nothing else was using it. If you finished the last lab less than two minutes ago, `igw` also still lists its entries for `web1` (`10.20.1.10`): `conntrack` keeps a closed connection in `TIME_WAIT` for 120 seconds.

### What if the Internet tries the other way?

Ask `inet` to open a connection with the NAT gateway's public address:

```bash on:inet
curl -s -m 3 http://198.51.100.20:8080/ || echo no answer
```

`igw` forwards it to `natgw` (the elastic IP is associated), but `natgw` has nothing listening on 8080 and no rule that passes a new connection inward, so it refuses: `no answer`. Nothing reaches `app1`; there is no translation that could point there.

<details class="deeper"><summary>Going deeper: why the NAT gateway's port is exempt from the source check</summary>

After `natgw` translates a reply back, it sends it to `app1` with a source of `203.0.113.10`, an address that isn't assigned to `natgw`'s interface. The source/destination check of lab 1 would drop it. AWS turns that check off for its managed NAT gateway; for a NAT *instance* you run yourself, the documentation says you "must disable source/destination checks". In this lab `eth2` is in the set `srcdst_check_off` from the start.

</details>

```quiz
question: "Why can't inet open a connection with app1, even though app1 can open one with inet?"
choices:
  - text: "app1's address is private and not routed on the Internet, and the NAT gateway only translates replies to connections opened from inside"
    correct: true
    why: "The only public address involved belongs to natgw, and natgw keeps a translation only for connections in its conntrack table."
  - text: "A security group on app1 blocks inbound traffic"
    why: "There is no security group yet in this lab; there is simply no address the Internet could send to."
  - text: "The internet gateway blocks all inbound connections"
    why: "igw forwards inbound connections to any elastic IP, as web1 showed in the last lab."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Egress for private VMs | NAT gateway in a public subnet, with an elastic IP | NAT Gateway resource on the subnet | Cloud NAT, configured on a Cloud Router | `natgw`, nftables masquerade |
| Is it a box in the path? | a managed service, created in one Availability Zone | managed and distributed; Standard is zonal, StandardV2 zone-redundant | no: "not based on proxy VMs or appliances", it configures the Andromeda host software | yes |
| How the subnet uses it | route `0.0.0.0/0` to `nat-…` | attach to the subnet; no route needed | the gateway, configured on a Cloud Router, serves the subnets you list | default via `natgw` in `rt-private` |
| Inbound connections | never | never | never | no rule passes them |
| Scale | 55,000 connections per address per destination | 64,512 ports per public IP; 50,000 connections per IP per destination | ports per VM, configurable | one Linux `conntrack` table |

<details class="deeper"><summary>Going deeper: ports, timers and what a NAT gateway does to idle connections</summary>

The plain idea: a NAT gateway is a connection table with a fixed number of source ports per public address, and every entry has an idle timer. When the timer expires the entry is gone, and the next packet of that "connection" no longer matches anything. The providers document different numbers:

| | AWS NAT gateway | Azure NAT Gateway |
|---|---|---|
| Source ports | 1024–65535 | 64,512 per public IP, shared on demand by every VM in the attached subnets |
| Connections to one destination | 55,000 per public IP | 50,000 per public IP |
| Public IPs per gateway | 2 by default (a quota), up to 8 | up to 16 IPv4 |
| Transmission Control Protocol (TCP) idle timeout | 350 seconds, then the gateway answers further packets with a TCP reset (RST) | 4 minutes by default, configurable up to 120 minutes; RST for traffic on an unknown flow |
| User Datagram Protocol (UDP) idle timeout | — | 4 minutes, not configurable |
| Port reuse to the same destination | — | held for 65 s after a finish (FIN) segment, 16 s after RST, 30 s for a half-open connection |

The "per destination" limit matters because a connection is identified by its 5-tuple: the gateway can reuse the same source port toward different destinations, but toward one destination address and port every connection needs its own source port. Thousands of VMs calling one busy service is the classic way to run out; more public IPs on the gateway is the fix in both clouds.

The idle timer is why a database connection pool behind a NAT gateway fails after a quiet night: the gateway has forgotten the connections, the first query on each gets a reset. TCP keepalives shorter than the timeout keep the entries alive; Microsoft recommends them instead of raising the timeout, because long timeouts hold ports longer.

</details>

Azure also had *default outbound access*: VMs with no explicit method reached the Internet through an address Azure chose. Microsoft has retired it for new virtual networks (`platform-reading-cloud`), so new Azure designs need a NAT Gateway, a public IP or a load balancer outbound rule.


## Summary

- A private subnet has no route to the internet gateway and no public addresses. It reaches the Internet through a NAT gateway in a public subnet.
- You gave the private subnet its own route table with a default route to the NAT gateway, and the Internet server then saw the gateway's elastic IP.
- One connection is translated twice: many-to-one with ports at the NAT gateway, then one-to-one at the internet gateway. You read one entry for it in each connection table.
- Nothing on the Internet can open a connection to a private VM, because no translation points at it; only replies find their way back.
- Each connection to the same destination needs its own source port on the gateway's public address, so many VMs calling one busy service can run out of ports.
- A standard AWS NAT gateway lives in one Availability Zone, so AWS advises one gateway per zone.
- A NAT gateway is not a firewall: a compromised VM can still send anything out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Private subnet | a subnet with no route to the internet gateway and no public addresses | Concepts for this lab |
| NAT gateway | a managed service that gives private VMs outbound connections and refuses unsolicited inbound ones | Concepts for this lab |
| Port address translation | many private addresses share one address, told apart by source port | Concepts for this lab |
| NAT instance | an ordinary VM that does the translation and that you run yourself | Concepts for this lab |
| Availability Zone | one or more discrete data centers in an AWS Region ([AWS](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/availability-zones.html)); a standard NAT gateway lives in one | Concepts for this lab |
| Port exhaustion | no free source port is left toward one destination, so new connections there fail | Concepts for this lab |
| Connection tracking entry | one connection's original and reply direction, as the translating node stores them | Part 1 |
| Idle timeout | how long a quiet connection keeps its entry before the gateway forgets it | The real cloud against what we built |

## Verify

```console
labctl check platform-cloud-vpc-nat-gateway
```

Then go on with **Next lab ▶**.

## Security lens

- A NAT gateway hides addresses; it is not a firewall. A VM that is compromised can still send anything out, which is how stolen data leaves. Outbound filtering is a separate control (security groups, a firewall appliance, a proxy).
- Everything leaves from one public address, so a remote site's logs can't tell your VMs apart. Keep `conntrack` (here) or flow logs (a real cloud) if you'll need to know which VM it was.
- Notice it: watch the count of `natgw`'s translations with `conntrack -C`; a jump means one VM is opening connections in bulk.

## Further consideration

1. Google Cloud NAT has no box in the path at all. What does that change about where you'd capture packets, and about failure: what happens to existing connections if the NAT gateway in AWS's Availability Zone fails?
2. The private subnet sends everything that isn't in the VPC to `natgw`. What happens to traffic for a peered network or an on-premises range in the next series, and which route would you add?

## Background

**Where it came from.** AWS first offered NAT in a VPC on 14 March 2011 as a *NAT instance*: an ordinary Elastic Compute Cloud (EC2) instance running an image AWS supplied, billed at the usual hourly rate ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)). Jeff Barr announced the managed NAT gateway on 17 December 2015. Customers then no longer had to configure, run, monitor and scale a cluster of NAT instances, which needed at least two for high availability; at launch each gateway could handle up to 10 Gbps of bursty Transmission Control Protocol (TCP), User Datagram Protocol (UDP) and Internet Control Message Protocol (ICMP) traffic ([Barr, 2015](https://aws.amazon.com/blogs/aws/new-managed-nat-network-address-translation-gateway-for-aws/)).

Google Cloud NAT went through an alpha in June 2018 and a beta in October 2018, and reached general availability on 30 November 2018 ([Google Cloud, Cloud NAT release notes](https://docs.cloud.google.com/nat/docs/release-notes)).

## Reference

- AWS, *Amazon VPC User Guide*: "NAT gateways" (public NAT gateways, elastic IP at creation, no unsolicited inbound connections), ["NAT gateway basics"](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html) (Availability Zone, zonal isolation best practice of one NAT gateway per Availability Zone, Regional NAT Gateways, ports 1024–65535, 55,000 connections per address per destination, up to 8 addresses on a zonal NAT gateway); [*Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html): Elastic IP addresses per public NAT gateway, default 2, up to 8
- AWS, *Amazon EC2 User Guide*: "Elastic network interfaces" (disable source/destination checks for NAT)
- [Microsoft Learn, *What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): Standard (zonal) and StandardV2 (zone-redundant), no route needed, no unsolicited inbound, idle timers; [*NAT Gateway resource*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-gateway-resource): 64,512 SNAT ports per public IP, up to 16 IPs, 50,000 connections per IP per destination, TCP reset, idle and port reuse timers; *Default outbound access in Azure*
- AWS, [*Troubleshoot NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-troubleshooting.html) (a connection idle for 350 seconds or more times out; the gateway returns an RST to resources that try to continue it)
- [Google Cloud, *Cloud NAT release notes*](https://docs.cloud.google.com/nat/docs/release-notes) (alpha 29 June 2018, beta 11 October 2018, general availability 30 November 2018)
- [Google Cloud, *Cloud NAT overview*](https://docs.cloud.google.com/nat/docs/overview): distributed, software-defined, not proxy VMs, configures Andromeda, control plane on a Cloud Router, serves the subnets you specify, no unsolicited inbound connections
- nft(8): `masquerade`; conntrack(8): `-L`, `-C`
- Jeff Barr, [*A New Approach to Amazon EC2 Networking*](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/), AWS News Blog, 14 March 2011 (route tables, internet gateway, network ACLs, security groups with outbound rules in a VPC, Elastic IP addresses, NAT instances, VPCs without a VPN)
- Jeff Barr, [*New – Managed NAT (Network Address Translation) Gateway for AWS*](https://aws.amazon.com/blogs/aws/new-managed-nat-network-address-translation-gateway-for-aws/), AWS News Blog, 17 December 2015 (replaces customer-run clusters of NAT instances; built-in redundancy; up to 10 Gbps at launch)

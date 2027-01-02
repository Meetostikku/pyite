# Traffic mirroring: a copy of web1's packets for the sensor

## Introduction

**What a traffic mirror is.** A traffic mirror copies the packets of one network interface, whole, and sends
the copies to a sensor that inspects them. In Amazon Web Services (AWS), the copies can go to another
instance's network interface or to a load balancer in front of sensors (AWS, *Traffic mirror targets*). On a switch this is a mirror port;
a cloud has no switch port you can reach, so the copy has to be asked of the provider.

**The problem it solves.** A flow log says who talked to whom, and whether the cloud allowed it. It can't say
*what* was asked: a record has no payload. An intrusion detection system (IDS) needs the packets themselves,
to read a request and raise an alert on it.

**Where it came from.** The reading `cloud-inspection-primer` tells the story of Traffic Mirroring, which AWS
launched in June 2019; its launch post already advised what this lab simplifies away, a fleet of sensors
behind a Network Load Balancer. The copies travel in an older format, Virtual Extensible Local Area Network
(VXLAN); Concepts explains why.

**Where it's used today.** Azure's virtual network Terminal Access Point (TAP), in public preview, and Google
Cloud's Packet Mirroring do the same job ("AWS, Azure and Google Cloud compared", below).

**Where this lab fits.** The second of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*. It starts where `cloud-inspection-path-flow-logs` ended, still only watching:
the sensor sees web1's traffic but stops none of it. The next lab, `cloud-inspection-path-ingress-routing`,
puts a firewall in front of web1.

## Before you start

- `cloud-inspection-path-flow-logs`: finish it first. This lab starts where it ended, with a flow log on web1's network interface and the network access control list (network ACL) of subnet `web-a` fixed.
- `cloud-inspection-primer`, Part 4: the four objects of a mirror, and the encapsulation its copies travel in.
- `security-detection-mirroring`: the same job on a switch.
- `firewall-inspection-ips`: Suricata and its rules, there running inline.
- Reading a packet capture in tcpdump, and writing and applying OpenTofu resources.

## Scenario

Fenwick Pay's flow log says who talked to web1, and whether the cloud allowed it. It can't say *what* was asked. The security team wants its sensor, a virtual machine (VM) in subnet `tools-a`, to read the payment site's web traffic itself and raise an alert when someone asks for the administration pages.

In this lab you mirror web1's network interface to the sensor with OpenTofu, read the copies in `tcpdump`, take them apart, and run Suricata, an IDS, on them.

| Node | Role here | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's application programming interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `web1` | the payment pages; the mirror's **source** | `10.30.1.10` (subnet `web-a`), elastic Internet Protocol (IP) address `198.51.100.10` |
| `sensor` | the security team's sensor; the mirror's **target** | `10.30.9.10` (subnet `tools-a`), security group `sensor`: User Datagram Protocol (UDP) port 4789 from `10.30.0.0/16` |
| `wrouter` | vpc-web's virtual private cloud (VPC) router: where `cloudsync` makes the copies | |
| `igw`, `inet` | the internet gateway and a user on the Internet | `203.0.113.10` |

## Concepts for this lab

**Four objects.** AWS Traffic Mirroring copies the packets of one network interface, the **source**, to a **target**: another instance's network interface, a Network Load Balancer, or a Gateway Load Balancer endpoint (AWS, *Traffic mirror targets*). A **filter** holds numbered inbound and outbound rules; AWS evaluates them "from the lowest value to the highest value", the first match decides, and "if you don't add any rules, then no traffic is mirrored" (AWS, *Traffic mirror filters*).

A **session** ties one source, one filter and one target together. Its session number orders several sessions on one source, and "each packet is mirrored once" (AWS, *Traffic mirror sessions*).

**The copy travels in VXLAN.** Each copy is wrapped in a VXLAN header (Request for Comments (RFC) 7348) and sent to the target on UDP port 4789, "the well known port for VXLAN". The outer source address is the source interface's primary address.

The VXLAN network identifier (VNI) is the one you give the session, or a random one AWS picks; AWS warns that it is a label it doesn't validate, so "do not treat the VNI as a trust boundary" (AWS, *Packet format*).

Because the copy is an ordinary UDP packet, the target's security group must allow UDP 4789 from the source (AWS, *Traffic mirror targets*). `web.tf` already has that rule in security group `sensor`.

**Why VXLAN.** RFC 7348 was written to carry Ethernet frames between virtualized data centers' hosts over a routed network, past the limit of 4094 virtual LANs (VLANs) ([RFC 7348 §1](https://www.rfc-editor.org/rfc/rfc7348.html#section-1)). A copy in VXLAN is an ordinary UDP packet. It can reach a target in another VPC that is peered or connected through a transit gateway ([Barr, 2019](https://aws.amazon.com/blogs/aws/new-vpc-traffic-mirroring/)), and any tool with a VXLAN decoder can open it. Who wrote RFC 7348, and when, is in the Introduction of `platform-cloud-vpc-no-layer2`.

The RFC recommends a hashed outer source port so that routers can spread the traffic over equal-cost paths; likewise, AWS takes each copy's outer source port from a hash of the original flow, so one flow's copies share an outer port (AWS, *Packet format*).

**What the wrapper costs in size.** The wrapper has a price: a copy bigger than a single target instance's maximum transmission unit (MTU) is truncated, so AWS advises a source MTU 54 bytes below the target's for IPv4, 74 for IPv6 (AWS, *Traffic Mirroring limitations*).

**Where the lab's cloud stops.** moto, the lab's mock of the AWS API, stores targets, filters and sessions, but its released versions have no call that adds a filter rule (moto's coverage page for Amazon Elastic Compute Cloud (EC2)). The lab's image adds that call with a patch, so `aws_ec2_traffic_mirror_filter_rule` works here. `cloudsync` then makes the copies on `wrouter` in Linux: `tc` with the `mirred` action copies what crosses web1's port, filtered by the rules, into a VXLAN device toward the sensor (the primer's Part 6).

One difference you will see: the lab's copies leave from the source subnet's router address, `10.30.1.1`, where AWS's leave from the source interface's primary address (`10.30.1.10` here).

**What a mirror costs the source.** The copies leave from web1's own interface, so they share its capacity. "Mirrored traffic counts toward instance bandwidth": mirroring 1 Gbps in and 1 Gbps out makes the instance handle 4 Gbps. When the instance is over its bandwidth or packets-per-second limits, the mirrored copies are dropped first, which "gives production traffic priority when there is traffic congestion" (AWS, *Traffic Mirroring limitations*).

The design choice is plain: the copy is the thing that gives way. A sensor that sees gaps at busy times may be looking at this, not at an attacker.

## Part 1 — A session from web1 to the sensor

**Why.** A sensor in its own subnet sees only traffic addressed to it. A cloud has no switch port you can mirror, so the copy has to be asked of the provider, and the provider sends it over the VPC like any other packet.

```show
title: "One request, one copy"
text: "Simulated: a mirror session on web1's interface with one inbound filter rule, accept TCP to port 80."
simplifies: "The VPC router stands for the provider's network that makes and carries the copy; one copy per packet is drawn for one packet."
stage:
  nodes:
    inet: {at: [80, 160], kind: host, label: "inet 203.0.113.10"}
    vr: {at: [440, 160], kind: router, label: "wrouter (VPC router)"}
    web: {at: [820, 160], kind: host, label: "web1 (source)"}
    sensor: {at: [440, 20], kind: server, label: "sensor (target)"}
  links: [inet-vr, vr-web, vr-sensor]
tables:
  "the sensor received":
    columns: [outer packet, inside]
    rows: []
simulate:
  - caption: "inet's SYN for web1's port 80 crosses the VPC router to web1's interface, as always."
    send: [{path: [inet, vr, web], label: "SYN to :80", color: "#e8590c"}]
  - caption: "It is inbound on web1's interface and matches rule 100, accept TCP to port 80. The router sends a copy to the sensor, wrapped in VXLAN with VNI 4242, on UDP 4789."
    send: [{from: vr, to: sensor, label: "VXLAN vni 4242", color: "#1c7ed6"}]
    tables: {"the sensor received": {set: [["10.30.1.1 > 10.30.9.10:4789, vni 4242", "203.0.113.10 > 10.30.1.10:80 SYN"]]}}
  - caption: "web1 answers with a SYN-ACK. That is outbound on its interface, and the filter has no outbound rule, so no copy is made."
    send: [{path: [web, vr, inet], label: "SYN-ACK", color: "#c2255c"}]
  - caption: "In the end the sensor has every request's packets and none of the answers: the filter decides what leaves the source as a copy."
```

**Predict.** With only the inbound rule, inet fetches web1's page. How many of the Transmission Control Protocol (TCP) packets of that connection will the sensor see a copy of, and which ones?

**Task 1.** On `ctl`, write `/root/cloud/mirror.tf` with a mirror target on the sensor's network interface, a filter with one inbound rule (number 100, accept, TCP, destination port 80, any address), and session 1 from web1's interface with VNI 4242. Then apply it.

```bash on:ctl
cat > /root/cloud/mirror.tf <<'TF'
resource "aws_ec2_traffic_mirror_target" "sensor" {
  description          = "the security team's sensor"
  network_interface_id = aws_network_interface.sensor.id
  tags                 = { Name = "sensor" }
}

resource "aws_ec2_traffic_mirror_filter" "web" {
  description = "web1's web traffic"
  tags        = { Name = "web-http" }
}

resource "aws_ec2_traffic_mirror_filter_rule" "http_in" {
  description              = "requests arriving for port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "ingress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  destination_port_range {
    from_port = 80
    to_port   = 80
  }
}

resource "aws_ec2_traffic_mirror_session" "web1" {
  description              = "web1 to the sensor"
  network_interface_id     = aws_network_interface.web1.id
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_mirror_target_id = aws_ec2_traffic_mirror_target.sensor.id
  session_number           = 1
  virtual_network_id       = 4242
  tags                     = { Name = "web1-to-sensor" }
}
TF
cd /root/cloud && tofu apply
```

Type `yes` at the plan of four resources. The arguments, from the provider's documentation (Terraform AWS provider, *aws_ec2_traffic_mirror_filter_rule*, *aws_ec2_traffic_mirror_session*):

- `traffic_direction`: `ingress` matches what arrives at the source interface, `egress` what leaves it.
- `rule_number`: unique per direction; rules are processed in ascending order.
- `protocol = 6`: TCP, by its Internet Assigned Numbers Authority (IANA) protocol number; port ranges are allowed only for TCP (6) and UDP (17).
- `session_number`: which session wins when several use one interface.
- `virtual_network_id`: the VNI. Leave it out and AWS picks one at random.

Now watch the sensor while inet fetches the page. In a second terminal on `sensor`:

```bash on:sensor
timeout 20 tcpdump -nni eth1 -c 8 udp port 4789
```

```bash on:inet
curl -s http://198.51.100.10/
```

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
02:22:07.215679 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [S], seq 2688823089, win 64240, options [mss 1460,sackOK,TS val 439226860 ecr 0,nop,wscale 7], length 0
02:22:07.215808 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [.], ack 476409602, win 502, options [nop,nop,TS val 439226860 ecr 2695289425], length 0
02:22:07.215925 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [P.], seq 0:77, ack 1, win 502, options [nop,nop,TS val 439226860 ecr 2695289425], length 77: HTTP: GET / HTTP/1.1
02:22:07.217675 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [.], ack 187, win 501, options [nop,nop,TS val 439226862 ecr 2695289427], length 0
02:22:07.217894 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [.], ack 203, win 501, options [nop,nop,TS val 439226862 ecr 2695289427], length 0
02:22:07.218303 IP 10.30.1.1.47830 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.49278 > 10.30.1.10.80: Flags [F.], seq 77, ack 204, win 501, options [nop,nop,TS val 439226862 ecr 2695289427], length 0

6 packets captured
6 packets received by filter
0 packets dropped by kernel
```

From one of the lab's test runs; your times, ports and sequence numbers differ. `tcpdump` stops after 8 copies or 20 seconds, whichever comes first: here the timeout, after 6. Each copy takes two lines: `tcpdump` knows port 4789 as VXLAN, prints the outer packet with its VNI, then the original packet inside it.

### What happened

Each copy's outer header goes to the sensor's address on UDP 4789, with the session's VNI, as AWS's packet format says; its source is web-a's router address, `10.30.1.1`, the lab's choice (AWS would use web1's own `10.30.1.10`). Inside is inet's packet, unchanged: its own source address, `203.0.113.10`, and web1's private address. That answers the Predict: the sensor sees inet's packets (the synchronize (SYN) packet, the acknowledgment (ACK), the request, the closing packets), none of web1's.

In AWS the outer source port comes from a 5-tuple hash of the original packet; the lab's ports are its own.

```show
title: "Copies arriving at the sensor, live"
text: "Run the Tests panel's \"inet asks web1 for /admin\" while this card is live: each dot is a VXLAN copy on UDP 4789, from web-a's router to the sensor, with one of inet's packets inside."
live: {link: "sensor:eth1", filter: VXLAN, label: "VXLAN copy", color: "#1c7ed6", after: 1}
```

**What a filter leaves out.** Ping web1 from inet while `tcpdump` runs on the sensor again:

```bash on:inet
ping -c 3 198.51.100.10
```

The pings are answered, and the sensor sees nothing: web1's security group allows Internet Control Message Protocol (ICMP) traffic, but no filter rule names it. Note that a copy is made only of what the source's interface actually receives: AWS doesn't mirror inbound traffic that the source's security group or network ACL drops (AWS, *Traffic mirror targets*, "Routing and security groups").

```quiz
question: "A teammate adds an inbound rule 50, reject, TCP destination port 80 from 203.0.113.0/24, to the same filter. What does the sensor get from inet's requests?"
choices:
  - text: "Nothing: rule 50 is evaluated before rule 100, matches, and its action is reject"
    correct: true
    why: "Rules are evaluated from the lowest number up and the first match decides."
  - text: "Every request: rule 100 accepts TCP to port 80 from anywhere"
    why: "Rule 100 is never reached for inet's packets; rule 50 matched first."
  - text: "One copy per request, because each packet is mirrored once"
    why: "Mirrored once applies to several sessions on one source; within a filter, a reject means no copy."
```

## Part 2 — The answers need an outbound rule

**Why.** An IDS that sees only requests can't tell whether an attack worked, and it can't follow a TCP connection whose second half is missing. AWS is plain about it: "if you don't add outbound rules, then no outbound traffic is mirrored" (AWS, *Traffic mirror filters*).

```show
title: "An egress rule copies web1's answers"
text: "Simulated: the same session after an outbound rule, accept TCP from source port 80, joins the filter."
simplifies: "One request and one answer stand for the whole connection."
stage:
  nodes:
    inet: {at: [80, 160], kind: host, label: "inet"}
    vr: {at: [440, 160], kind: router, label: "wrouter (VPC router)"}
    web: {at: [820, 160], kind: host, label: "web1 (source)"}
    sensor: {at: [440, 20], kind: server, label: "sensor (target)"}
  links: [inet-vr, vr-web, vr-sensor]
tables:
  "web-http filter":
    columns: [direction, rule, match]
    rows:
      - ["inbound", "100 accept", "TCP to port 80"]
simulate:
  - caption: "You add outbound rule 100: accept TCP whose source port is 80. Rule numbers are unique per direction, so inbound and outbound can both use 100."
    tables: {"web-http filter": {set: [["outbound", "100 accept", "TCP from port 80"]]}}
  - caption: "inet's request arrives at web1 and matches the inbound rule: one copy to the sensor."
    send: [{path: [inet, vr, web], label: "GET /", color: "#e8590c"}, {from: vr, to: sensor, label: "copy", color: "#1c7ed6", at: 1.4}]
  - caption: "web1's answer leaves its interface from port 80 and matches the outbound rule: another copy. In the end the sensor holds both halves of the connection."
    send: [{path: [web, vr, inet], label: "200 OK", color: "#c2255c"}, {from: vr, to: sensor, label: "copy", color: "#1c7ed6", at: 1.4}]
```

**Predict.** Which port range of the outbound rule names 80: the source's or the destination's? Why?

**Task 2.** On `ctl`, add an outbound rule to the filter, in a file of its own, `/root/cloud/mirror-out.tf`: number 100, accept, TCP, source port 80, any address. Apply it.

```bash on:ctl
cat > /root/cloud/mirror-out.tf <<'TF'

resource "aws_ec2_traffic_mirror_filter_rule" "http_out" {
  description              = "web1's answers from port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "egress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  source_port_range {
    from_port = 80
    to_port   = 80
  }
}
TF
cd /root/cloud && tofu apply
```

Run the same `tcpdump` on the sensor and `curl` on inet. Now copies come in both directions:

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
02:48:23.316696 IP 10.30.1.1.49766 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.40770 > 10.30.1.10.80: Flags [S], seq 531896189, win 64240, options [mss 1460,sackOK,TS val 3663805378 ecr 0,nop,wscale 7], length 0
02:48:23.316821 IP 10.30.1.1.49769 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 10.30.1.10.80 > 203.0.113.10.40770: Flags [S.], seq 2334777052, ack 531896190, win 65160, options [mss 1460,sackOK,TS val 4218430259 ecr 3663805378,nop,wscale 7], length 0
02:48:23.316874 IP 10.30.1.1.49766 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.40770 > 10.30.1.10.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 3663805378 ecr 4218430259], length 0
02:48:23.317022 IP 10.30.1.1.49766 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.40770 > 10.30.1.10.80: Flags [P.], seq 1:78, ack 1, win 502, options [nop,nop,TS val 3663805378 ecr 4218430259], length 77: HTTP: GET / HTTP/1.1
02:48:23.317066 IP 10.30.1.1.49769 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 10.30.1.10.80 > 203.0.113.10.40770: Flags [.], ack 78, win 509, options [nop,nop,TS val 4218430259 ecr 3663805378], length 0
02:48:23.318026 IP 10.30.1.1.49769 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 10.30.1.10.80 > 203.0.113.10.40770: Flags [P.], seq 1:187, ack 78, win 509, options [nop,nop,TS val 4218430260 ecr 3663805378], length 186: HTTP: HTTP/1.0 200 OK
02:48:23.318187 IP 10.30.1.1.49766 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 203.0.113.10.40770 > 10.30.1.10.80: Flags [.], ack 187, win 501, options [nop,nop,TS val 3663805380 ecr 4218430260], length 0
02:48:23.318389 IP 10.30.1.1.49769 > 10.30.9.10.4789: VXLAN, flags [I] (0x08), vni 4242
IP 10.30.1.10.80 > 203.0.113.10.40770: Flags [P.], seq 187:203, ack 78, win 509, options [nop,nop,TS val 4218430261 ecr 3663805380], length 16: HTTP
8 packets captured
12 packets received by filter
0 packets dropped by kernel
```

From one of the lab's test runs. This time `tcpdump` stopped at its 8 copies, before the closing packets:
web1's answers (`10.30.1.10.80 >`) now arrive between inet's packets, each in its own copy.

### What happened

The answers leave web1's interface, so they are **egress** for the mirror, and they come *from* port 80: the outbound rule names the source port range. That is the Predict. In AWS a mirrored outbound packet is copied whatever the source's outbound security group rules say (AWS, *Traffic mirror targets*), so the filter alone decides.

```quiz
question: "The filter has inbound rule 100 (TCP to port 80) and outbound rule 100 (TCP from port 80). web1 itself starts a download from a server's port 80. What does the sensor get?"
choices:
  - text: "Only the server's answers, because they come from port 80"
    why: "The answers are inbound, and the inbound rule asks for destination port 80; they carry source port 80."
  - text: "Nothing: web1's requests are outbound to port 80 (the outbound rule wants source port 80), and the answers are inbound from port 80 (the inbound rule wants destination port 80)"
    correct: true
    why: "Each rule matches one direction and one port field; a connection web1 opens has port 80 on the other side."
  - text: "Everything: both rules mention port 80"
    why: "A rule names which port field must be 80, the source's or the destination's, for its direction only."
```

## Part 3 — Taking the copy apart

**Why.** Most tools expect the original packets on an interface, not UDP packets that contain them. The sensor has to strip the outer Ethernet, IP, UDP and VXLAN headers first, as the primer's check question says.

**How.** Linux has a VXLAN device for that. Made with `ip link add <name> type vxlan id <VNI> dstport 4789` (*ip-link(8)*), it listens on the UDP port, and each packet with its VNI comes out of the device as the original frame, as if it had arrived on a wire. The arguments: `id` is the VNI to accept, `dstport` the UDP port (give it explicitly: 4789 is what AWS sends to), `local` and `dev` the address and interface it listens on, and `nolearning` keeps it from building a table of inner addresses, since it never sends.

```show
title: "Outer headers off, original frame out"
text: "Simulated: one mirror copy arriving at the sensor's eth1 and leaving its VXLAN device as the original packet."
simplifies: "The kernel's steps (UDP socket, VXLAN header check, hand-over to the device) are one step each; the original packet is a request from inet."
stage:
  nodes:
    vr: {at: [80, 160], kind: router, label: "wrouter"}
    eth1: {at: [420, 160], kind: switch, label: "sensor eth1 10.30.9.10"}
    vx: {at: [760, 160], kind: server, label: "mirror0, VNI 4242"}
  links: [vr-eth1, eth1-vx]
tables:
  "what tcpdump on each shows":
    columns: [interface, packet]
    rows: []
simulate:
  - caption: "A copy arrives on eth1: an outer IP packet from 10.30.1.1 to 10.30.9.10, UDP port 4789, VNI 4242."
    send: [{from: vr, to: eth1, label: "UDP 4789", color: "#1c7ed6"}]
    tables: {"what tcpdump on each shows": {set: [["eth1", "10.30.1.1 > 10.30.9.10.4789 VXLAN vni 4242"]]}}
  - caption: "The VXLAN device owns UDP 4789. It checks the VNI, 4242 is its own, and removes the outer headers."
    send: [{from: eth1, to: vx, label: "decapsulated", color: "#2b8a3e"}]
  - caption: "In the end mirror0 shows inet's request as inet sent it, ready for any tool that reads an interface."
    tables: {"what tcpdump on each shows": {set: [["mirror0", "203.0.113.10 > 10.30.1.10.80: GET /"]]}}
```

**Predict.** A second session, from another web server, uses VNI 4343 with the same target. What does `mirror0` show of its copies?

**Task 3.** On the sensor, make a VXLAN device `mirror0` for VNI 4242 on UDP 4789, listening on `10.30.9.10` on `eth1`, and bring it up.

```bash on:sensor
ip link add mirror0 type vxlan id 4242 dstport 4789 local 10.30.9.10 dev eth1 nolearning
ip link set mirror0 up
ip -d link show mirror0
timeout 20 tcpdump -nnAi mirror0 tcp port 80
```

While `tcpdump` runs, fetch the page from inet again (`curl -s http://198.51.100.10/`). `-A` prints each packet's payload as text, so the request shows up readable, `GET / HTTP/1.1` and its headers, with no VXLAN line in sight.

### What happened

`ip -d link show mirror0` lists `vxlan id 4242 ... dstport 4789`: the device accepts only packets carrying its VNI. That answers the Predict: copies with VNI 4343 arrive on `eth1` (`tcpdump -i eth1` still shows them) but `mirror0` drops them, and you would make a second device for 4343. A VNI is the sensor's way to sort copies from several sessions, not proof of where they came from: AWS doesn't validate it.

The source's address in the outer header, and the security group on the sensor, are what tell real copies from forged ones.

```quiz
question: "The sensor's security group lost its rule for UDP 4789. What does tcpdump on mirror0 show?"
choices:
  - text: "Nothing: the copies are ordinary UDP packets to the sensor, and its security group drops them before they arrive"
    correct: true
    why: "AWS requires the target's security group to allow UDP 4789 from the source; the copies travel the VPC like any packet."
  - text: "The same requests: mirrored traffic doesn't pass security groups"
    why: "Only the source's outbound rules are skipped for mirrored traffic; the copy still has to enter the target."
  - text: "Only web1's answers"
    why: "The security group judges the copies by their outer header, the same for both directions."
```

## Part 4 — Suricata reads the mirror

**Why.** Reading packets by eye doesn't scale. An IDS reads every flow and raises an alert when a rule matches, the job the security team wants from the sensor: notice when someone asks the payment site for its administration pages. AWS Network Firewall's stateful engine is Suricata too, with Suricata-compatible rules (the primer, Part 7).

**How.** Suricata can do the decapsulation itself. Its VXLAN decoder is on by default and assigned to UDP 4789, "the IANA assigned port" (Suricata 8.0.8, `suricata.yaml`); in its source, the decoder starts enabled on 4789 when the configuration doesn't say otherwise (`decode-vxlan.c`). So Suricata can listen on `eth1` and still see inet's Hypertext Transfer Protocol (HTTP) requests inside the copies.

A Berkeley Packet Filter (BPF) file passed with `-F` limits it to the copies, so the sensor's own traffic on `eth1` isn't mistaken for web1's. The rule:

```text
alert http any any -> any any (msg:"PYITE request for /admin on the payment site"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:attempted-recon; sid:1000201; rev:1;)
```

- `alert http any any -> any any`: raise an alert for HTTP traffic, between any addresses and ports.
- `flow:established,to_server`: only on an established connection, in the client-to-server direction. For TCP, Suricata calls a connection established after the three-way handshake (Suricata, *Flow Keywords*), which takes both directions: that is what Task 2 gave it.
- `http.uri; content:"/admin"; startswith`: the request's path starts with `/admin` (Suricata, *HTTP Keywords*, *Payload Keywords*).
- `sid:1000201`: the rule's own number (this lab's value), which every alert repeats.

```show
title: "From a copy to an alert"
text: "Simulated: a request for /admin from inet, copied to the sensor, decoded and matched by Suricata."
simplifies: "Suricata's decode, stream and detection stages are one step each; one request stands for the connection."
stage:
  nodes:
    inet: {at: [80, 260], kind: host, label: "inet"}
    vr: {at: [440, 260], kind: router, label: "wrouter"}
    web: {at: [820, 260], kind: host, label: "web1"}
    sensor: {at: [440, 60], kind: server, label: "sensor: Suricata on eth1"}
  links: [inet-vr, vr-web, vr-sensor]
tables:
  "eve.json":
    columns: [event, detail]
    rows: []
simulate:
  - caption: "inet asks web1 for /admin. The request reaches web1, which answers 404: it has no such page."
    send: [{path: [inet, vr, web], label: "GET /admin", color: "#e8590c"}]
  - caption: "The request and the answer are copied to the sensor in VXLAN; the BPF filter lets Suricata read only these copies."
    send: [{from: vr, to: sensor, label: "VXLAN 4789", color: "#1c7ed6"}]
  - caption: "Suricata's VXLAN decoder removes the outer headers; the flow inside, inet to web1 port 80, is followed both ways and parsed as HTTP."
  - caption: "The path starts with /admin, so rule 1000201 matches. In the end Suricata writes an alert with inet's own address, though no packet was addressed to the sensor."
    tables: {"eve.json": {set: [["alert", "sid 1000201, 203.0.113.10 > 10.30.1.10:80"]]}}
```

**Predict.** You undo Task 2 for a moment (no outbound rule). Does rule 1000201 still fire for a request to `/admin`?

**Task 4.** On the sensor, write the rule to `/etc/suricata/rules/mirror.rules`, a BPF filter `udp dst port 4789` to `/etc/suricata/mirror.bpf`, and start Suricata in the background on `eth1` with that rule file only.

```bash on:sensor
grep -A3 ' vxlan:' /etc/suricata/suricata.yaml
cat > /etc/suricata/rules/mirror.rules <<'RULES'
alert http any any -> any any (msg:"PYITE request for /admin on the payment site"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:attempted-recon; sid:1000201; rev:1;)
RULES
echo 'udp dst port 4789' > /etc/suricata/mirror.bpf
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single \
  -S /etc/suricata/rules/mirror.rules -F /etc/suricata/mirror.bpf -D
```

The first line shows the image's `decoder:` settings for VXLAN: `enabled: true` and `ports: $VXLAN_PORTS`, which is 4789 at the top of the file. The options: `-c` the configuration file, `--af-packet=eth1` capture on `eth1`, `--runmode=single` one capture thread, `-S` load this rule file exclusively, `-F` the BPF filter from a file, `-D` run in the background (Suricata, *Command Line Options*). Wait a few seconds for it to load, then from inet:

```bash on:inet
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://198.51.100.10/admin
```

```bash on:sensor
tail -n 2 /var/log/suricata/fast.log
jq -c 'select(.event_type=="alert") | {src_ip, dest_ip, dest_port, sig: .alert.signature_id}' /var/log/suricata/eve.json | tail -n 1
```

```text
12/25/2026-02:28:36.117742  [**] [1:1000201:1] PYITE request for /admin on the payment site [**] [Classification: Attempted Information Leak] [Priority: 2] {TCP} 10.30.9.10:41458 -> 10.30.1.10:80
12/25/2026-02:29:25.061046  [**] [1:1000201:1] PYITE request for /admin on the payment site [**] [Classification: Attempted Information Leak] [Priority: 2] {TCP} 203.0.113.10:49018 -> 10.30.1.10:80
{"src_ip":"203.0.113.10","dest_ip":"10.30.1.10","dest_port":80,"sig":1000201}
```

From one of the lab's test runs (`curl` printed `HTTP 404`: web1 has no `/admin` page, and the rule doesn't need
one). The second alert is inet's request. The first is the lab's own Task 4 check, which sends its request from the
sensor; with only your request, `fast.log` has one line.

### What happened

Suricata read UDP 4789 packets on `eth1`, removed their VXLAN headers, and followed the inner TCP connection from inet to web1 with both of its halves. Its HTTP parser found the request line, and the path matched the rule. The alert names inet and web1, not the sensor: the sensor's address appears only in the outer header that Suricata stripped.

For the Predict: no. Without copies of web1's answers Suricata never sees the SYN-ACK, so the handshake that `flow:established` needs (Suricata, *Flow Keywords*) never completes. Suricata can track one-sided streams only with `stream.async-oneside` turned on, and its default is off (Suricata, *Suricata.yaml*, Stream engine). A mirror built for an IDS needs both directions; the Runs tab measures it.

**Measure it.** Open the **Runs** tab. The lever **The filter's outbound rule** moves Task 2's `mirror-out.tf` aside on `ctl`, or puts it back. A run applies it with `tofu apply`, which takes up to a few minutes, and then has `inet` ask for `/admin` eight times while the sensor's copies and alerts are counted.

In the lab's test runs, with the rule in place, six requests raised six alerts. With it removed, six requests brought 38 copies and no alert: the requests arrived, and Suricata never saw a connection established. Pin a run with the rule present, then run with it removed.

```quiz
question: "Suricata on the sensor raises no alert for a request to /admin, but tcpdump on mirror0 shows the request. What do you check first?"
choices:
  - text: "suricata.log: the interface and BPF filter it captures with, and whether the rule loaded"
    correct: true
    why: "The copies arrive; whether Suricata reads them and has the rule is in its own log."
  - text: "The mirror filter's inbound rules"
    why: "mirror0 shows the request, so the filter already copies it."
  - text: "web1's security group"
    why: "The request reached web1 and was copied; the security group decided nothing here."
```

## AWS, Azure and Google Cloud compared

| | AWS Traffic Mirroring | Azure virtual network TAP | Google Cloud Packet Mirroring | This lab |
|---|---|---|---|---|
| Source | a network interface | a VM's network interface | VM instances (mirroring happens on the instance) | web1's network interface |
| Where copies go | a network interface, a Network Load Balancer, or a Gateway Load Balancer endpoint | a VM network interface or a load balancer | an internal passthrough Network Load Balancer in front of collectors | the sensor's network interface |
| What is copied | what the filter's numbered rules accept, by direction; nothing without rules | the VM's traffic | all IPv4 traffic by default, narrowed by protocol, address range and direction | TCP to and from port 80 |
| How copies travel | VXLAN, UDP 4789, the session's VNI | to UDP port 4789 at the destination, which must allow it; Microsoft's demonstration post describes the copies as VXLAN-encapsulated, a port that can't be changed | Packet Mirroring: without encapsulation; the newer out-of-band Network Security Integration: Geneve on UDP 6081 | VXLAN, UDP 4789, VNI 4242 |
| Limits named on the page | no outbound copies without outbound rules | public preview in select regions; no IPv6 | mirroring uses the instance's bandwidth | moto plus a patch for filter rules |

## Summary

- A mirror has four objects: a source interface to copy from, a target to send the copies to, a filter that decides what is copied, and a session that ties the three together.
- You mirrored web1's network interface to the sensor and read each copy in a capture: an outer UDP packet to the sensor on port 4789, with inet's original packet unchanged inside.
- A filter copies only what its rules accept, direction by direction; with no outbound rule the sensor saw every request and none of the answers.
- The outbound rule names source port 80, because web1's answers come from that port.
- A Linux VXLAN device strips the outer headers and shows the original packets, for one VNI only; the VNI sorts copies but proves nothing about where they came from.
- Suricata decoded the copies itself and raised an alert that names inet and web1, not the sensor.
- An IDS needs both directions: without copies of the answers Suricata never saw a connection established, and the rule stayed silent.
- Copies share the source instance's bandwidth and are dropped first under load, so a sensor can miss packets at busy times.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Mirror source | the network interface whose packets are copied | Concepts for this lab |
| Mirror target | where the copies go: a network interface, a Network Load Balancer or a Gateway Load Balancer endpoint | Concepts for this lab |
| Mirror filter | numbered inbound and outbound rules; the lowest number is tried first and the first match decides | Concepts for this lab |
| Mirror session | one source, one filter and one target tied together, with a session number | Concepts for this lab |
| VXLAN | the wrapper each copy travels in, sent on UDP port 4789 | Concepts for this lab |
| VNI | the network identifier in the VXLAN header, given by the session or picked by AWS | Concepts for this lab |
| Egress rule | a filter rule for what leaves the source interface | Part 2 |
| Decapsulation | removing the outer headers to get the original packet back | Part 3 |
| IDS | a system that reads flows and raises an alert when a rule matches | Part 4 |
| BPF filter | the capture filter that limits Suricata to the mirror copies | Part 4 |
| Established flow | for TCP, a connection whose three-way handshake Suricata has seen | Part 4 |

## Verify

```console
labctl check cloud-inspection-path-traffic-mirroring
```

## Security lens

- **The copies are sensitive.** The sensor now holds every request to the payment site, cookies and form fields included, in clear text wherever the application doesn't encrypt. Treat it like a production database: few people with access, and a log of who read what.
- **Forged copies.** Anyone in the VPC who can reach the sensor on UDP 4789 can send it fake "copies" with VNI 4242. In AWS, allow 4789 in the sensor's security group only from the sources' interface addresses (web1's `10.30.1.10/32`, not `10.30.0.0/16`); in this lab the copies come from `10.30.1.1`. Never treat the VNI as proof.
- **Notice a lost mirror.** A mirror that silently stops is the failure an IDS can't report itself. `tcpdump -nni eth1 -c 1 udp port 4789` on the sensor proves copies still arrive; in production, alarm when the sensor's packet rate drops to zero.
- **A filter is a blind spot by design.** Whatever the rules don't accept, the sensor never sees, as the ping showed. Review the filter when the site adds a port.

## Further consideration

1. AWS recommends a Network Load Balancer or a Gateway Load Balancer endpoint as the target for high availability, and warns that copies may then arrive out of order (AWS, *Traffic mirror targets*). For Fenwick Pay, which matters more, and how would Suricata cope with copies out of order?
2. In AWS, which interfaces would you mirror to see traffic between web1 and app1, given that both sit in different VPCs behind a transit gateway, and what would the flow log of `cloud-inspection-path-flow-logs` show of the copies themselves?

## Reference

- [AWS, *Understand traffic mirror target concepts*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-targets.html): target types, the target's security group must allow UDP 4789 from the source, inbound traffic dropped by the source's security group or network ACL is not mirrored, mirrored outbound traffic isn't subject to the source's outbound security group rules, high availability and out-of-order delivery (Introduction, Concepts, Parts 1–3, Further consideration)
- [AWS, *Understand traffic mirror filter concepts*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-filters.html): rules lowest number first, first match decides, no rules means nothing mirrored, no outbound rules means no outbound traffic mirrored (Concepts, Part 2)
- [AWS, *Understand traffic mirror session concepts*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-sessions.html): source, target and filter; ascending session number; each packet mirrored once (Concepts)
- [AWS, *Understanding traffic mirror packet format*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-packet-formats.html): VXLAN, outer source the source interface's primary address, source port from a 5-tuple hash, destination port 4789, VNI not validated (Concepts, Part 1)
- [Terraform AWS provider, *aws_ec2_traffic_mirror_filter_rule*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_traffic_mirror_filter_rule.html.markdown) and [*aws_ec2_traffic_mirror_session*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_traffic_mirror_session.html.markdown): `traffic_direction`, `rule_number`, port ranges for TCP and UDP only, `session_number`, `virtual_network_id` (Part 1)
- [moto, *EC2* coverage](https://docs.getmoto.org/en/latest/docs/services/ec2.html): traffic mirror targets, filters and sessions; no filter-rule call (Concepts)
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): VXLAN; the VLAN limit of 4094 (Section 1), hashed outer source port (Section 5) (Concepts)
- [AWS, *Traffic Mirroring limitations*](https://docs.aws.amazon.com/vpc/latest/mirroring/traffic-mirroring-network-limitations.html): truncation and the 54-byte margin, mirrored traffic counts toward instance bandwidth and is dropped first (Concepts)
- [*ip-link(8)*](https://man7.org/linux/man-pages/man8/ip-link.8.html), VXLAN Type Support: `id`, `dstport`, `local`, `dev`, `nolearning` (Part 3)
- [Suricata 8.0.8, `suricata.yaml.in`](https://github.com/OISF/suricata/blob/suricata-8.0.8/suricata.yaml.in): the VXLAN decoder enabled on the IANA port 4789 by default (Part 4); [`src/decode-vxlan.c`](https://github.com/OISF/suricata/blob/suricata-8.0.8/src/decode-vxlan.c): enabled on 4789 when the configuration doesn't set it (Part 4)
- Suricata 8.0.8 documentation, [*Command Line Options*](https://docs.suricata.io/en/suricata-8.0.8/command-line-options.html) (`-c`, `-S`, `-F`, `--af-packet`, `--runmode`, `-D`); [*HTTP Keywords*](https://docs.suricata.io/en/suricata-8.0.8/rules/http-keywords.html) (`http.uri`); [*Payload Keywords*](https://docs.suricata.io/en/suricata-8.0.8/rules/payload-keywords.html) (`content`, `startswith`); [*Flow Keywords*](https://docs.suricata.io/en/suricata-8.0.8/rules/flow-keywords.html) (`established` after the three-way handshake); [*Suricata.yaml*](https://docs.suricata.io/en/suricata-8.0.8/configuration/suricata-yaml.html) (`stream.async-oneside` defaults to false); [*Eve JSON Output*](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-output.html) (alert records) (Part 4)
- [Microsoft Learn, *Azure virtual network TAP overview*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-tap-overview): public preview, destinations, no IPv6 (comparison)
- [Microsoft Learn, *Create, change, or delete a virtual network TAP - Azure CLI*](https://learn.microsoft.com/en-us/azure/virtual-network/tutorial-tap-virtual-network-cli): the destination must allow traffic to port 4789 (comparison); [Azure Networking Blog, *A demonstration of Virtual Network TAP*](https://techcommunity.microsoft.com/blog/azurenetworkingblog/a-demonstration-of-virtual-network-tap/4479136) (April 15, 2026): copies VXLAN-encapsulated to UDP 4789, port fixed (comparison)
- [Google Cloud, *Out-of-band integration overview*](https://docs.cloud.google.com/network-security-integration/docs/out-of-band/out-of-band-integration-overview): VPC Packet Mirroring mirrors packets without encapsulation; Network Security Integration's mirroring uses Geneve on UDP 6081 (comparison)
- [Google Cloud, *Packet Mirroring*](https://docs.cloud.google.com/vpc/docs/packet-mirroring): payloads and headers, mirroring on the VM instance and its bandwidth, collectors behind an internal passthrough Network Load Balancer, filters by protocol, range and direction (comparison)
- Jeff Barr, [*New – VPC Traffic Mirroring – Capture & Inspect Network Traffic*](https://aws.amazon.com/blogs/aws/new-vpc-traffic-mirroring/), AWS News Blog, June 25, 2019: the launch, the "virtual fiber tap", Nitro instances, a Network Load Balancer target for scale (Introduction, Concepts)

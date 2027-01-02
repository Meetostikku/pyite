# A site-to-site VPN with two tunnels

## Introduction

**Where the series starts.** `cloud-hybrid-primer` told why a data center and a Virtual Private Cloud
(VPC) are joined, and why the Virtual Private Network (VPN) came first at Amazon Web Services (AWS), two years before the private
circuit. This series, `cloud-hybrid-dc`, builds both links for one company's data center, starting with the
VPN.

**The problem it solves.** A site-to-site VPN carries your private packets across the Internet inside Internet Protocol Security (IPsec) tunnels, encrypted between your router and the cloud's. Every tunnel needs shared state at both ends (algorithms, keys), and Request for Comments (RFC) 4306, the first
specification of the Internet Key Exchange version 2 (IKEv2), opens with the problem: "Establishing this shared state in a manual fashion does
not scale well", so a protocol has to negotiate it ([RFC 4306 §1](https://www.rfc-editor.org/rfc/rfc4306.html#section-1)).
The current text, RFC 7296, lists the goals of the revision from IKEv1, among them
replacing "the eight different initial exchanges with a single four-message exchange" and making the
protocol reliable, so that every message is acknowledged
([RFC 7296, Appendix A](https://www.rfc-editor.org/rfc/rfc7296.html#appendix-A)). The software at both ends of this lab's tunnels is
strongSwan.

**Where it came from.** How IKEv2 replaced the three RFCs of IKEv1, first as RFC 4306 in December 2005 and now as RFC 7296, is told in a fold in Concepts of `platform-cloud-connect-hybrid-vpn`. strongSwan was launched in 2005 as a fork of an earlier open-source IPsec project that had been discontinued ([strongSwan, *About*](https://www.strongswan.org/about.html)).

**Where it's used today.** Each of the three clouds this lab compares offers an IPsec site-to-site VPN, and each documents a design
with two tunnels for redundancy: AWS Site-to-Site VPN, Azure VPN Gateway in active-active mode, and Google Cloud
high-availability (HA) VPN (AWS, *Tunnel options*; Microsoft Learn, *Design highly available gateway connectivity*; Google
Cloud, *Cloud VPN topologies*).

**Where this lab fits.** This is the first lab of the series `cloud-hybrid-dc`, in the module "VPN and
private circuits", after the readings `cloud-hybrid-primer` and `cloud-hybrid-reading-circuits`. The next
lab, `vpn-failover`, silences one tunnel's path and measures how long the VPN takes to notice.

## Before you start

- `cloud-hybrid-primer`: the pieces of an AWS site-to-site VPN and why it has two tunnels.
- `platform-cloud-connect-hybrid-vpn`: one tunnel built by hand on both ends; this lab lets the cloud build its end.
- `wan-ipsec-route-based-bgp`: route-based IPsec with Border Gateway Protocol (BGP) over the tunnel, and what a security association is.
- `auto-opentofu`: writing and applying OpenTofu.

## Scenario

Kestrel Water runs its billing application in a VPC, `vpc-app` (`10.20.0.0/16`), attached to a transit gateway. Its own data center still holds the meter-reading database, on the Local Area Network (LAN) `192.168.10.0/24`, and the two must talk. The first link is a site-to-site VPN over the Internet: you create it in the cloud with OpenTofu, then build both of its tunnels on the data center's router, `onprem1`, and run BGP over each. The goal: `lan1` fetches `app1`'s web page through the VPN, over both Internet paths at once.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu, `cloud-show`, `vpn-config` | `10.250.0.10` (provider control network) | |
| `api` | the cloud's Application Programming Interface (API): moto and cloudsync | `10.250.0.5` | |
| `hub` | transit gateway `tgw`, route table `tgw-rt` | tunnel endpoints `203.0.113.11` (`eth2`, through `inet1`) and `203.0.113.13` (`eth3`, through `inet2`) | 64512 |
| `vrouter`, `app1` | the VPC's router and its virtual machine | `app1` `10.20.1.10`, serves "hello from app1" on port 80 | |
| `inet1`, `inet2` | two independent paths through the Internet | `203.0.113.10/31`, `198.51.100.0/31`; `203.0.113.12/31`, `198.51.100.2/31` | |
| `onprem1` | the data center's VPN router, the *customer gateway* | `198.51.100.10` on `lo`; uplinks `eth1` (`198.51.100.1`, to `inet1`) and `eth2` (`198.51.100.3`, to `inet2`); LAN `192.168.10.1` on `eth3` | 65010 |
| `lan1` | a server in the data center | `192.168.10.10` | |
| `onprem2`, `dx1`, `dx2` | the private circuits of the next labs; idle here | | |

## Concepts for this lab

**Three objects make a VPN.** In AWS you describe a VPN through the API with three objects (AWS, *How AWS Site-to-Site VPN works*). The **customer gateway** is your router as the cloud knows it: its public address and its AS. The **VPN connection** joins it to a cloud gateway and always has two tunnels. Put on a **transit gateway**, the connection gets an **attachment**, like a VPC's. The OpenTofu provider exposes it as `transit_gateway_attachment_id` (Terraform AWS provider, *aws_vpn_connection*).

**Association and propagation.** A transit gateway's route tables are separate routing tables. An attachment is *associated* with one route table: packets arriving from it are looked up there. It *propagates* into route tables: its routes are written into them. `transit.tf` does both for the VPC with `tgw-rt`; the VPN needs the same, or the routes BGP learns land nowhere useful.

**Where the lab's cloud stops.** The lab's cloud API is moto, a mock of AWS. moto keeps the VPN connection, its customer gateway and its transit gateway. Out of the box it drops a connection's tunnel options and returns a fixed sample configuration (moto source, `vpn_connections.py`); the lab's moto is patched to keep them, each tunnel's inside range and pre-shared key (PSK), and to change them with `ModifyVpnTunnelOptions`. The `vpn.tf` you write sets neither, so `cloudsync`, the lab's reconciler, picks each tunnel's inside `/30` and key itself, as AWS does when you leave them out; set them, and it uses yours.

Each tunnel's outside address comes from the lab's map: they are the addresses on `hub` that the lab's Internet routes to. `cloudsync` builds the cloud's two endpoints on `hub` with strongSwan (the IPsec software) and FRR (the routing software), and writes a configuration file. `vpn-config` on `ctl` prints it: the lab's **Download configuration**, which AWS offers for each connection (AWS, *Get started with Site-to-Site VPN*).

**Two tunnels, one router.** Each tunnel is its own IKEv2 connection, from `198.51.100.10` to a different cloud address. Each has its own key and its own *inside* addresses, a `/30` from `169.254.0.0/16`: the cloud takes the first usable address, you the second.

Here the tunnels are route-based: a tunnel encrypts whatever is routed into its interface. On Linux that interface is an XFRM (transform) interface, and its interface ID ties it to one tunnel's security associations (SAs), the agreed keys and algorithms. `wan-ipsec-route-based-bgp` builds one in detail; this lab builds two side by side.

<details class="deeper"><summary>Going deeper: why the tunnels take different paths</summary>

`onprem1` has a static route per cloud endpoint in its starting configuration: `203.0.113.11/32` through `inet1` (`eth1`) and `203.0.113.13/32` through `inet2` (`eth2`). The encrypted packets, Encapsulating Security Payload (ESP), from `198.51.100.10` to each endpoint follow those routes, so tunnel 1 rides the first Internet path and tunnel 2 the second. On `hub`, rules by source address do the same for the return direction. In a real data center the two paths would be two Internet providers, or one provider and a backup line; AWS puts the two endpoints in different Availability Zones (AWS, *Tunnel options*).

</details>

## Part 1 — The VPN connection, in OpenTofu

**Why.** The cloud's end of a VPN is a managed service: you don't configure its routers, you ask the API for it. Your code names the customer gateway and the gateway to attach to; the provider builds the rest.

```bash on:ctl
cloud-show vpn
cloud-show tgw
```

`cloud-show` is the lab's stand-in for the AWS command line's `describe-` calls. At the start, there are no VPN connections and one attachment, the VPC's, associated with `tgw-rt` and propagating to it. (moto also lists the transit gateway's default route table, which `transit.tf` turned off; ignore it.)

**Predict.** `vpn.tf` names no tunnel inside range and no key. After `tofu apply`, how many tunnel addresses and keys will `vpn-config` show, and who chose them?

**Task 1.** On `ctl`, write `/root/cloud/vpn.tf` with the customer gateway (`198.51.100.10`, AS 65010, `Name` tag `dc`), a VPN connection on the transit gateway, and its attachment associated with `tgw-rt` and propagating to it. Then apply it.

```bash on:ctl
cat > /root/cloud/vpn.tf <<'TF'
resource "aws_customer_gateway" "dc" {
  bgp_asn    = 65010
  ip_address = "198.51.100.10"
  type       = "ipsec.1"
  tags       = { Name = "dc" }
}

resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-dc" }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && tofu apply
```

Type `yes` when OpenTofu shows its plan of four resources to add. With no `static_routes_only`, the connection uses dynamic routing, BGP; the provider's default is `false` (Terraform AWS provider, *aws_vpn_connection*). Then read the result:

```bash on:ctl
cloud-show vpn
vpn-config
```

```text
vpn-710c49c0acd3c6e1d available: customer gateway dc 198.51.100.10 AS 65010, on tgw-8d51cbe34c40938f1
  attachment tgw-attach-9f09e3acf00857ab2: associated with tgw-rt; propagates to tgw-rt
# vpn-710c49c0acd3c6e1d: site-to-site VPN to customer gateway cgw-aee563d4e9d97cdbe (198.51.100.10, AS 65010) on tgw-8d51cbe34c40938f1 (AS 64512)
# IKEv2, pre-shared key, proposals aes256-sha256-modp2048; route-based (0.0.0.0/0 both ways); BGP over each tunnel's inside addresses

tunnel 1:
  cloud outside address    203.0.113.11
  customer outside address 198.51.100.10
  pre-shared key           kestrel-tunnel1-lab-only-9f2c
  inside range             169.254.10.0/30  (cloud 169.254.10.1, customer 169.254.10.2)
  BGP                      neighbor 169.254.10.1 remote-as 64512; hold time 30

tunnel 2:
  cloud outside address    203.0.113.13
  customer outside address 198.51.100.10
  pre-shared key           kestrel-tunnel2-lab-only-4d7e
  inside range             169.254.10.4/30  (cloud 169.254.10.5, customer 169.254.10.6)
  BGP                      neighbor 169.254.10.5 remote-as 64512; hold time 30
```

Your identifiers differ: moto makes new ones each time. Watch what `cloudsync` built on the cloud's side:

```bash on:hub
tail -n 12 /var/log/cloudsync.log
```

### What happened

```show
title: From tofu apply to a cloud end that waits for you
text: Step through what your apply sets off, from the API call to the configuration file.
simplifies: The API calls are one step; moto's identifiers are shortened, and the provider's own checks and retries are left out.
stage:
  nodes:
    ctl: {at: [60, 60], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [380, 60], kind: cloud, label: "moto + cloudsync"}
    hub: {at: [700, 60], kind: router, label: "hub: transit gateway"}
    onprem1: {at: [700, 260], kind: router, label: "onprem1: not configured"}
  links: [ctl-api, api-hub, hub-onprem1]
tables:
  "what the API holds":
    columns: [object, state]
    rows: []
simulate:
  - caption: "tofu apply creates the customer gateway and the VPN connection on tgw. moto stores both, and gives the connection an attachment."
    send: [{from: ctl, to: api, label: "CreateVpnConnection", color: "#1c7ed6"}]
    tables: {"what the API holds": {set: [["customer gateway dc", "198.51.100.10, AS 65010"], ["VPN connection", "available, on tgw"]]}}
  - caption: "OpenTofu then associates the attachment with tgw-rt and propagates it there, as transit.tf does for the VPC."
    send: [{from: ctl, to: api, label: "Associate, Enable propagation", color: "#1c7ed6"}]
    tables: {"what the API holds": {set: [["VPN attachment", "tgw-rt / tgw-rt"]]}}
  - caption: "vpn.tf sets no tunnel options, so cloudsync picks each tunnel's inside /30 and key itself, and builds both endpoints in hub's VRF tgw-rt: an address, an XFRM interface, strongSwan and a BGP neighbor each."
    send: [{from: api, to: hub, label: "desired state", color: "#2b8a3e"}]
    ports: {hub:api: {text: "vpn0t1, vpn0t2", tone: ok}}
  - caption: "cloudsync writes the configuration file that vpn-config prints. The cloud's end now waits: nothing works until onprem1 builds its half."
    ports: {hub:onprem1: {text: "waiting", tone: warn}}
```

`cloud-show vpn` reads the API, and the check reads the same lines. The answer to the Predict: two tunnels, each with its own outside address, inside `/30` and key, chosen by `cloudsync` because `vpn.tf` set no tunnel options.

In AWS the cloud picks them too unless you set `tunnel1_inside_cidr` and `tunnel1_preshared_key` (and the same for tunnel 2): a `/30` from `169.254.0.0/16`, and a key of 8 to 64 characters that doesn't start with zero (Terraform AWS provider, *aws_vpn_connection*); the lab's `cloudsync` then uses the values you set, as AWS would.

In `cloudsync.log`, each line names the API object it comes from, so you can trace every interface on `hub` back to your code. The BGP hold time of 30 seconds (keepalive 10 s) is AWS's default for its VPN tunnels, and the lab's cloud side uses the same values (AWS networking team, *AWS Site-to-Site VPN zero-downtime operation*).

```quiz
question: "You delete only the propagation resource from vpn.tf and apply again. What changes on hub?"
choices:
  - text: "The tunnels and BGP sessions stay, but the routes they learn are no longer written into tgw-rt"
    correct: true
    why: "Propagation is what copies an attachment's routes into a route table; the association still decides which table the tunnels' traffic is looked up in."
  - text: "Both tunnels are removed"
    why: "The tunnels belong to the VPN connection, which still exists."
  - text: "Traffic from the tunnels can no longer be looked up anywhere"
    why: "That is what removing the association would do; propagation is about routes going into tgw-rt."
```

## Part 2 — Two tunnels from the downloaded configuration

**Why.** The cloud has built its end and is waiting. Your router needs, per tunnel, the cloud's address, the key, and the inside addresses: exactly what the file lists.

**How.** For each tunnel, `onprem1` gets three things:

| Piece | Tunnel 1 | Tunnel 2 | What it does |
|---|---|---|---|
| XFRM interface | `tunnel1`, interface ID 41, on `eth1` | `tunnel2`, interface ID 42, on `eth2` | routes into it are encrypted with that tunnel's SAs |
| inside address | `169.254.10.2/30` | `169.254.10.6/30` | your end of the BGP session |
| IKEv2 connection | to `203.0.113.11`, key 1 | to `203.0.113.13`, key 2 | authenticates and agrees the keys |

Both connections use the proposal the file names, `aes256-sha256-modp2048`: the Advanced Encryption Standard (AES) with a 256-bit key, SHA-256 for integrity, and a 2048-bit modular exponential Diffie-Hellman group (`modp2048`). The other settings:

- Both connections protect `0.0.0.0/0` both ways, and `start_action = start` makes `onprem1` open them.
- `install_routes = no` stops strongSwan from adding routes of its own: BGP will route into the tunnels in Part 3.
- `dpd_delay = 10s` and `dpd_action = restart` are this lab's dead peer detection (DPD) settings, the same as the cloud's side here. The next lab takes DPD apart.

**Predict.** Both tunnels protect `0.0.0.0/0`. When `onprem1` sends a packet to `169.254.10.5`, what decides which tunnel's keys encrypt it?

**Task 2.** On `onprem1`, build both tunnels from `vpn-config`: one XFRM interface per tunnel with its inside address, and one IKEv2 connection per tunnel with its own key. Start strongSwan's daemon, `charon`, and load the configuration. The `swanctl --stats` guard asks `charon` itself whether it is answering, so pasting the block twice doesn't start a second one.

```bash on:onprem1
for t in 1 2; do
  ip link show tunnel$t >/dev/null 2>&1 || ip link add tunnel$t type xfrm dev eth$t if_id $((40 + t))
  ip link set tunnel$t mtu 1500 up
done
ip addr replace 169.254.10.2/30 dev tunnel1
ip addr replace 169.254.10.6/30 dev tunnel2
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/cloud.conf <<'CFG'
connections {
  tunnel1 {
    version = 2
    local_addrs = 198.51.100.10
    remote_addrs = 203.0.113.11
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 198.51.100.10 }
    remote { auth = psk
             id = 203.0.113.11 }
    children {
      tunnel1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 41
        if_id_out = 41
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
  tunnel2 {
    version = 2
    local_addrs = 198.51.100.10
    remote_addrs = 203.0.113.13
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 198.51.100.10 }
    remote { auth = psk
             id = 203.0.113.13 }
    children {
      tunnel2 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 42
        if_id_out = 42
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-tunnel1 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.11
    secret = "kestrel-tunnel1-lab-only-9f2c"
  }
  ike-tunnel2 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.13
    secret = "kestrel-tunnel2-lab-only-4d7e"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
swanctl --load-all
```

Then look at what came up, and ping the cloud's end of each tunnel:

```bash on:onprem1
swanctl --list-sas
ping -c 2 169.254.10.1
ping -c 2 169.254.10.5
```

```text
tunnel1: #1, ESTABLISHED, IKEv2, 11893809f22ff26d_i* c7b68c90d04fa96a_r
  local  '198.51.100.10' @ 198.51.100.10[4500]
  remote '203.0.113.11' @ 203.0.113.11[4500]
  AES_CBC-256/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/MODP_2048
  tunnel1: #1, reqid 1, INSTALLED, TUNNEL, ESP:AES_CBC-256/HMAC_SHA2_256_128
    in  ca8fe419 (-|0x00000029),    316 bytes,     4 packets,    10s ago
    out ccd75e81 (-|0x00000029),    152 bytes,     3 packets,    11s ago
tunnel2: #2, ESTABLISHED, IKEv2, cbc61e1efeaab3b2_i* ab7447fb978210bb_r
  local  '198.51.100.10' @ 198.51.100.10[4500]
  remote '203.0.113.13' @ 203.0.113.13[4500]
  tunnel2: #2, reqid 2, INSTALLED, TUNNEL, ESP:AES_CBC-256/HMAC_SHA2_256_128
    in  cc186fd6 (-|0x0000002a),    316 bytes,     4 packets,    10s ago
    out c264b315 (-|0x0000002a),    152 bytes,     3 packets,    11s ago
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
```

The output is trimmed to the lines that matter. The SPIs, the Security Parameter Indexes that name each direction's SA, differ in your lab.

### What happened

```show
title: Two IKEv2 negotiations over two Internet paths
text: Step through onprem1 opening both tunnels, then a ping inside each.
simplifies: Each IKEv2 negotiation (two request and response pairs) is one step; wan-ipsec takes it apart. The ESP packets are drawn along the outside path they take.
stage:
  nodes:
    lan1: {at: [40, 160], kind: host}
    onprem1: {at: [240, 160], kind: router, label: "198.51.100.10"}
    inet1: {at: [500, 50], kind: router, label: "Internet path 1"}
    inet2: {at: [500, 270], kind: router, label: "Internet path 2"}
    hub: {at: [760, 160], kind: router, label: "tgw, AS 64512"}
  links:
    - lan1-onprem1
    - {a: onprem1, b: inet1, a_if: eth1}
    - {a: onprem1, b: inet2, a_if: eth2}
    - {inet1-hub: 203.0.113.11}
    - {inet2-hub: 203.0.113.13}
start:
  ports: {onprem1:eth1: {text: down, tone: muted}, onprem1:eth2: {text: down, tone: muted}}
tables:
  "onprem1: tunnels":
    columns: [interface, interface ID, IKE SA, child SA]
    rows: [[tunnel1, "41 (0x29)", none, none], [tunnel2, "42 (0x2a)", none, none]]
simulate:
  - caption: "onprem1 starts IKEv2 to 203.0.113.11. Its static route sends it out eth1, through inet1. The key is tunnel 1's."
    send: [{path: [onprem1, inet1, hub], label: "IKE tunnel 1", color: "#1c7ed6"}]
    tables: {"onprem1: tunnels": {set: [[tunnel1, "41 (0x29)", ESTABLISHED, INSTALLED]]}}
    ports: {onprem1:eth1: {text: "tunnel 1 up", tone: ok}}
  - caption: "At the same time it starts IKEv2 to 203.0.113.13, out eth2 through inet2, with tunnel 2's key."
    send: [{path: [onprem1, inet2, hub], label: "IKE tunnel 2", color: "#1c7ed6"}]
    tables: {"onprem1: tunnels": {set: [[tunnel2, "42 (0x2a)", ESTABLISHED, INSTALLED]]}}
    ports: {onprem1:eth2: {text: "tunnel 2 up", tone: ok}}
  - caption: "A ping to 169.254.10.1 is routed into tunnel1, whose interface ID 41 picks tunnel 1's child SA. It leaves as ESP on path 1."
    send: [{path: [onprem1, inet1, hub], label: "ESP, ping .10.1", color: "#e8590c"}]
  - caption: "A ping to 169.254.10.5 is routed into tunnel2, so it is encrypted with tunnel 2's keys and crosses path 2. Each tunnel answers on its own path."
    send: [{path: [onprem1, inet2, hub], label: "ESP, ping .10.5", color: "#e8590c"}]
```

Each tunnel is an IKE SA (`ESTABLISHED`) with a child SA (`INSTALLED`), the pair of SAs that carry data. The value after each SPI, `(-|0x00000029)`, reads as no mark, then interface ID 41: tunnel 1's SAs apply only to packets routed into `tunnel1`. That answers the Predict: the routing table picks the interface (`169.254.10.4/30` is on `tunnel2`), and the interface ID picks the SAs. The `[4500]` after each address is IKE's port after it moves from 500, as `platform-cloud-connect-hybrid-vpn` explains.

<details class="deeper"><summary>Going deeper: two IKE SAs for one tunnel</summary>

`swanctl --list-sas` may show each tunnel twice, for example `tunnel1: #1` with `_i*` after your SPI and `tunnel1: #3` with `_r*`. The star marks your side: `_i*` means `onprem1` started that one, `_r*` means it answered. In this lab the cloud's side also starts a tunnel when it has traffic for it, so both ends can start at once, and strongSwan keeps both (its default `unique = no` in `swanctl.conf`).

AWS's own advice is to let both exist: it recommends disabling a device's "IKE unique IDs" setting, which keeps one per tunnel, because it "can result in inconsistent Phase 2 states" (AWS, *Best practices for a customer gateway device*). AWS's own default is that the customer gateway starts the tunnel (AWS, *How AWS Site-to-Site VPN works*); `cloudsync`'s endpoint also starts on traffic.

</details>

```quiz
question: "You gave both XFRM interfaces interface ID 41, and both connections if_id 41. What goes wrong?"
choices:
  - text: "Packets routed into either interface match both tunnels' policies, so the kernel can't tell which tunnel's keys to use"
    correct: true
    why: "The interface ID is part of the policy selector; with the same ID and the same 0.0.0.0/0 selectors, the two tunnels' policies overlap."
  - text: "Nothing: the outside addresses keep the tunnels apart"
    why: "The outside addresses come from the SA once it is chosen; choosing it is the policy's job, and the policies would be the same."
  - text: "IKE fails to negotiate tunnel 2"
    why: "IKE doesn't exchange interface IDs; they are local to onprem1, so both negotiations succeed and the problem shows up in forwarding."
```

## Part 3 — BGP over each tunnel, and two paths at once

**Why.** The tunnels are up, but nothing routes into them except their own `/30`s. BGP fills the routing tables: the cloud tells `onprem1` about `10.20.0.0/16`, `onprem1` tells the cloud about `192.168.10.0/24`, and when a tunnel dies its routes go with it.

**How.** One external BGP (eBGP) session per tunnel, between its inside addresses. Two equal routes to the same prefix, the same length, the same AS path, are what Equal-Cost Multi-Path (ECMP) routing needs: the router installs both next hops and spreads flows over them. Which gateway the VPN is on decides whether the cloud does this toward you (AWS, *Route tables and Site-to-Site VPN route priority*):

| Gateway | Toward the data center | What AWS says |
|---|---|---|
| transit gateway | both tunnels, by ECMP | supported with dynamic routing; with **VPN ECMP support** on, the advertised AS and AS path must be the same on each (AWS, *Create a transit gateway*) |
| virtual private gateway | one tunnel | "one tunnel across all Site-to-Site VPN connections on the gateway will be selected"; ECMP is not supported |

Toward AWS, using both tunnels is your router's choice. AWS strongly recommends that the customer gateway allow asymmetric routing, since its primary tunnel "may change at times".

**Predict.** `hub` will hear `192.168.10.0/24` from `169.254.10.2` and from `169.254.10.6`. How many next hops will its route in `tgw-rt` have, and what would a virtual private gateway install?

**Task 3.** On `onprem1`, add a BGP neighbor for the cloud's address on each tunnel, AS 64512, and announce the data center LAN, `192.168.10.0/24`. (`onprem1` already announces it to `onprem2` over internal BGP (iBGP); the `network` line is the same one.)

```on:onprem1
configure terminal
router bgp 65010
 neighbor 169.254.10.1 remote-as 64512
 neighbor 169.254.10.1 description cloud VPN, tunnel 1
 neighbor 169.254.10.5 remote-as 64512
 neighbor 169.254.10.5 description cloud VPN, tunnel 2
 address-family ipv4 unicast
  network 192.168.10.0/24
 exit-address-family
end
show bgp ipv4 unicast summary
show ip route 10.20.0.0/16
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.10.1    4      64512         8         8        2    0    0 00:00:32            1        2 cloud VPN, tunnel 1
169.254.10.5    4      64512         8         8        2    0    0 00:00:32            1        2 cloud VPN, tunnel 2
192.168.255.1   4      65010         6         9        2    0    0 00:03:01            0        2 onprem2, the
Routing entry for 10.20.0.0/16
  Known via "bgp", distance 20, metric 0, best
  * 169.254.10.1, via tunnel1, weight 1
  * 169.254.10.5, via tunnel2, weight 1
```

Now the cloud's side, in the route table's Virtual Routing and Forwarding (VRF) instance:

```bash on:hub
vtysh -c "show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24"
ip route show vrf tgw-rt 192.168.10.0/24
```

```text
Paths: (2 available, best #1, vrf tgw-rt)
  65010
    169.254.10.2 from 169.254.10.2 (192.168.255.0)
      Origin IGP, metric 0, valid, external, multipath, best (Neighbor IP)
  65010
    169.254.10.6 from 169.254.10.6 (192.168.255.0)
      Origin IGP, metric 0, valid, external, multipath
192.168.10.0/24 nhid 71 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
```

```show
title: Tunnel 1 on the wire, live
text: "Live after Task 3: run lan1 reaches app1 (ping and the web page) in Tests. On onprem1–inet1 only ESP crosses for tunnel 1: the pings, the web page and the BGP session inside it all look the same from outside."
live: {link: "onprem1:eth1", filter: ESP, label: "ESP", color: "#2b8a3e", after: 3}
```

### What happened

```show
title: Two sessions, two next hops
text: Step through BGP in each tunnel, then the two gateways' choices for traffic toward the data center.
simplifies: OPEN, KEEPALIVE and UPDATE are one step per tunnel; the last step is drawn, not run, since the lab's hub is a transit gateway.
stage:
  nodes:
    lan1: {at: [40, 160], kind: host}
    onprem1: {at: [250, 160], kind: router, label: "AS 65010"}
    hub: {at: [600, 160], kind: router, label: "tgw-rt, AS 64512"}
    app1: {at: [900, 160], kind: host}
  links:
    - lan1-onprem1
    - {a: onprem1, b: hub, a_if: tunnel1, b_if: vpn0t1}
    - hub-app1
tables:
  "hub, tgw-rt: 192.168.10.0/24":
    columns: [next hop, path]
    rows: []
simulate:
  - caption: "Inside tunnel 1, onprem1 and hub open BGP between 169.254.10.2 and .1 and exchange routes: onprem1 announces 192.168.10.0/24, hub announces 10.20.0.0/16."
    send: [{from: onprem1, to: hub, label: "UPDATE 192.168.10.0/24", color: "#2b8a3e"}]
    tables: {"hub, tgw-rt: 192.168.10.0/24": {set: [["169.254.10.2", "65010, tunnel 1"]]}}
  - caption: "The same in tunnel 2, between .6 and .5. The second path has the same length and the same AS path, 65010."
    send: [{from: onprem1, to: hub, label: "UPDATE (tunnel 2)", color: "#2b8a3e"}]
    tables: {"hub, tgw-rt: 192.168.10.0/24": {set: [["169.254.10.6", "65010, tunnel 2"]]}}
  - caption: "A transit gateway installs both as next hops, ECMP: hub hashes each packet's addresses onto one tunnel, so one conversation stays on one tunnel while others can use the other."
    send: [{path: [app1, hub, onprem1, lan1], label: "flow A", color: "#e8590c"}]
    ports: {hub:vpn0t1: {text: "2 next hops", tone: ok}}
  - caption: "On a virtual private gateway, one tunnel would carry all traffic toward you, across every VPN connection on it; the other waits as a backup."
    ports: {hub:vpn0t1: {text: "1 tunnel only", tone: warn}}
```

**Why per flow, not per packet.** Spreading packets in turn over the tunnels would balance them more
evenly, so why hash? RFC 2992 gives the reason, with the Transmission Control Protocol (TCP) as its example:
"Protocols such as TCP perform better if the path they flow along does not change while the stream is
connected", and an algorithm such as round-robin is disruptive "regardless of any change in the router"
([RFC 2992 §2.2](https://www.rfc-editor.org/rfc/rfc2992.html#section-2.2)). The
cost of hashing is balance: one large transfer stays on one tunnel, whatever the other is doing.

Who wrote RFC 2992, on hashing flows over equal paths, is in the Introduction of `cloud-transit-hub-nva-ecmp`.

Both paths are `multipath`: FRR found them equal, chose one as `best` by a tie-breaker (`Neighbor IP`, the lower address), and installed both in the kernel. That's the Predict: two next hops on a transit gateway, one tunnel on a virtual private gateway. `onprem1` does the same toward the cloud, which is your router's side of the same choice.

### What if Internet path 1 fails?

```bash on:inet1
ip link set eth1 down
```

Wait about 40 seconds (the hold time is 30 s, AWS's default, which the lab's cloud side copies), then look on `hub`:

```bash on:hub
vtysh -c "show bgp vrf tgw-rt summary"
ip route show vrf tgw-rt 192.168.10.0/24
```

```text
169.254.10.2    4      65010        18        23        0    0    0 00:00:23      Connect        0 N/A
169.254.10.6    4      65010        23        24        3    0    0 00:03:03            1        2 N/A
192.168.10.0/24 nhid 73 via 169.254.10.6 dev vpn0t2 proto bgp metric 20
```

The session over tunnel 1 has gone back to `Connect`, and the route has one next hop left. `lan1` still fetches the page. In our run, `swanctl --list-sas` on `onprem1` still listed tunnel 1 as `ESTABLISHED` at that point: dead peer detection was still retrying, and BGP's hold timer noticed first. Bring the path back with `ip link set eth1 up` on `inet1`; the session comes back once IKE and BGP reconnect over it.

### What if this were a virtual private gateway?

You can make `hub` behave like one for this prefix: let BGP install only one path.

```on:hub
configure terminal
router bgp 64512 vrf tgw-rt
 address-family ipv4 unicast
  maximum-paths 1
 end
```

`ip route show vrf tgw-rt 192.168.10.0/24` now shows one `via`, and the BGP entry shows one path `best` without `multipath`. Undo it with `no maximum-paths 1` in the same place before you run the checks.

```quiz
question: "Kestrel adds a second VPN connection to the same virtual private gateway, four tunnels in all. How many tunnels carry traffic from AWS to the data center?"
choices:
  - text: "One"
    correct: true
    why: "A virtual private gateway selects one tunnel across all its VPN connections and doesn't support ECMP."
  - text: "Two, one per connection"
    why: "The selection is across all connections on the gateway, not per connection."
  - text: "Four, if every tunnel announces the same prefix"
    why: "That is what a transit gateway with VPN ECMP support and BGP can do."
```

## Part 4 — Clamping TCP's segment size

**Why.** The tunnel adds headers to every packet, but the Internet links still carry at most 1,500 bytes: the maximum transmission unit (MTU). So the largest packet that fits *inside* a tunnel is smaller. Transmission Control Protocol (TCP) picks its segment size at connection setup: each side announces a maximum segment size (MSS) in its synchronize (SYN) packet, the first of the connection, and the other side never sends more data than that per segment. If both announce 1,460 (1,500 minus 40 bytes of IP and TCP headers), full segments don't fit the tunnel.

**How.** Path MTU Discovery (PMTUD) is the usual fix: a router that can't forward a packet with Don't Fragment (DF) set returns an Internet Control Message Protocol (ICMP) "fragmentation needed" message with the size that fits. AWS says its VPN doesn't support Path MTU Discovery (AWS, *Site-to-Site VPN quotas*). So the routers at the tunnel's ends rewrite the MSS option in every SYN that passes them: *MSS clamping*.

**What clamping can't do.** RFC 4459 describes MSS clamping and calls it a technique "or rather a 'hack'". It works only for TCP, since the User Datagram Protocol (UDP) carries no MSS: it "does not work for UDP or other protocols that have no MSS". It also assumes all the traffic passes through endpoints that clamp ([RFC 4459 §3.2](https://www.rfc-editor.org/rfc/rfc4459.html#section-3.2)). That is its trade-off here: it saves the TCP web page lan1 fetches, and would do nothing for a large UDP packet.

This lab's tunnels use AES in Cipher Block Chaining (CBC) mode with SHA-256, and ESP travels as plain IP protocol 50, not inside User Datagram Protocol (UDP), because no Network Address Translation (NAT) sits between the two ends: NAT Traversal is off. AWS documents the values per cipher suite (AWS, *Best practices for a customer gateway device*); this lab's is the bold row, MTU 1438 and MSS 1398:

| Encryption | Integrity | NAT Traversal | MTU | MSS (IPv4) |
|---|---|---|---|---|
| AES-GCM-16 | (built in) | disabled | 1446 | 1406 |
| **AES-CBC** | **SHA1/SHA2-256** | **disabled** | **1438** | **1398** |
| AES-CBC | SHA1/SHA2-256 | enabled | 1422 | 1382 |

**Why NAT Traversal costs 8 bytes.** ESP has no ports, and a NAT device needs something to tell connections apart. RFC 3715 lists the problem among the intrinsic incompatibilities: "Since IPsec ESP traffic is encrypted and thus opaque to the NAT", the device must demultiplex on the destination address, the protocol and the SPI, and it can't learn which incoming SPI belongs to which host ([RFC 3715 §2.1](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.1)).

RFC 3948 answers by wrapping ESP in UDP "for traversing Network Address Translators", on the same UDP ports as IKE ([RFC 3948 §1](https://www.rfc-editor.org/rfc/rfc3948.html#section-1)). The UDP header is the 8 bytes. With no NAT between onprem1 and the cloud, the lab leaves it off and keeps them.

<details class="deeper"><summary>Going deeper: Path MTU Discovery, MSS clamping and NAT Traversal, and who wrote them</summary>

Where Path MTU Discovery, RFC 1191, came from is told in a fold in Part 2 of `cloud-hybrid-primer`. RFC 4459, which describes MSS clamping, is by P. Savola (April 2006).

RFC 3715, on IPsec and NAT, is by B. Aboba and W. Dixon of Microsoft (March 2004). RFC 3948, on ESP inside UDP, is by A. Huttunen and others (January 2005).

</details>

<details class="deeper"><summary>Going deeper: where 1438 comes from</summary>

Take a 1,438-byte inner packet in ESP tunnel mode with AES-CBC and HMAC-SHA-256-128:

| Piece | Bytes |
|---|---|
| outer IPv4 header | 20 |
| ESP header (SPI and sequence number) | 8 |
| initialization vector | 16 |
| the inner packet plus 2 trailer bytes: exactly 90 AES blocks, so no padding | 1,440 |
| integrity check value | 16 |
| total, the Internet link's MTU | 1,500 |

The sizes are from Request for Comments (RFC) 4303 §2, RFC 3602 §3 and RFC 4868 §2.3. One byte more inside would need a whole extra 16-byte block.

With NAT Traversal, an 8-byte UDP header joins the outside, and the padding pushes the inside down a full block, to 1,422.

The MSS is the MTU minus 20 bytes of IPv4 and 20 of TCP: 1,438 − 40 = 1,398. Linux works out the same number: on `lan1`, `ping -M do -s 1472 10.20.1.10` gets "Frag needed and DF set (mtu = 1438)" from `onprem1`.

</details>

**Predict.** Before you clamp, `curl http://10.20.1.10/` from `lan1` already works, and so does a 300,000-byte file, if you make one on `app1` with `head -c 300000 /dev/urandom > /srv/big.bin`. Which mechanism saves the large transfer in this lab, and why can't you count on it with AWS?

**Task 4.** On `onprem1`, clamp the MSS of TCP SYNs that leave by either tunnel interface to 1398, with one nftables rule per tunnel.

```bash on:onprem1
nft add table inet mss
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }'
nft add rule inet mss forward oifname '"tunnel1"' tcp flags syn tcp option maxseg size set 1398
nft add rule inet mss forward oifname '"tunnel2"' tcp flags syn tcp option maxseg size set 1398
nft list table inet mss
```

```vendors
junos:
  cmd: |
    # SRX: the MSS of TCP packets about to enter an IPsec VPN tunnel
    set security flow tcp-mss ipsec-vpn mss 1398
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.1x46/topics/reference/configuration-statement/security-edit-tcp-mss.html
```

Watch one connection's SYN arrive from the LAN and leave by a tunnel, in a second terminal on `onprem1`:

```bash on:onprem1
timeout 15 tcpdump -c 4 -vnni any "tcp[tcpflags] & tcp-syn != 0 and port 80"
```

```bash on:lan1
curl -s http://10.20.1.10/
```

```text
eth3  In  IP ... 192.168.10.10.41944 > 10.20.1.10.80: Flags [S], ... options [mss 1460,sackOK,TS val 3592656912 ecr 0,nop,wscale 7], length 0
tunnel1 Out IP ... 192.168.10.10.41944 > 10.20.1.10.80: Flags [S], ... options [mss 1398,sackOK,TS val 3592656912 ecr 0,nop,wscale 7], length 0
tunnel1 In  IP ... 10.20.1.10.80 > 192.168.10.10.41944: Flags [S.], ... options [mss 1460,sackOK,TS val 4246223518 ecr 3592656912,nop,wscale 7], length 0
eth3  Out IP ... 10.20.1.10.80 > 192.168.10.10.41944: Flags [S.], ... options [mss 1460,sackOK,TS val 4246223518 ecr 3592656912,nop,wscale 7], length 0
```

Yours may show `tunnel2`: ECMP picks the tunnel by a hash of the addresses.

```show
title: The SYN before the clamp, live
text: "Live after Task 4: run lan1 reaches app1 (ping and the web page) in Tests. On lan1–onprem1 lan1's SYN still offers MSS 1460; onprem1 rewrites it to 1398 only as it enters a tunnel, where no link of the lab can be captured."
live: {link: "lan1:eth1", filter: "tcp dst port 80 and tcp[tcpflags] & tcp-syn != 0", label: "SYN, MSS 1460", color: "#1c7ed6", after: 4}
```

### What happened

```show
title: One SYN rewritten on its way into the tunnel
text: Step through the handshake as onprem1's rule rewrites lan1's MSS.
simplifies: One TCP connection, one tunnel; the ACK and the request are left out. Byte counts are the bold row of AWS's table.
stage:
  nodes:
    lan1: {at: [40, 160], kind: host}
    onprem1: {at: [300, 160], kind: router}
    hub: {at: [600, 160], kind: router}
    app1: {at: [900, 160], kind: host}
  links:
    - lan1-onprem1
    - {a: onprem1, b: hub, a_if: tunnel1, b_if: vpn0t1}
    - hub-app1
start:
  ports: {onprem1:tunnel1: {text: "inner MTU 1438", tone: info}}
simulate:
  - caption: "lan1 opens a connection to app1. Its LAN has an MTU of 1,500, so its SYN announces MSS 1460."
    send: [{from: lan1, to: onprem1, label: "SYN mss 1460", color: "#1c7ed6"}]
  - caption: "The SYN leaves onprem1 by tunnel1, so the nftables rule matches and rewrites the option to 1398 before encryption."
    send: [{path: [onprem1, hub, app1], label: "SYN mss 1398", color: "#1c7ed6"}]
    ports: {onprem1:tunnel1: {text: "MSS → 1398", tone: ok}}
  - caption: "app1 answers with its own MSS, 1460. The rule only matches SYNs leaving by a tunnel, so this one passes unchanged."
    send: [{path: [app1, hub, onprem1, lan1], label: "SYN-ACK mss 1460", color: "#2b8a3e"}]
  - caption: "app1 now sends at most 1,398 bytes of data per segment: 1,438 bytes with headers, which encrypts to exactly 1,500 on the Internet link."
    send: [{path: [app1, hub, onprem1, lan1], label: "data, 1398 bytes", color: "#e8590c"}]
```

The answer to the Predict: Path MTU Discovery. The lab's cloud end is a Linux router, and it does what the textbook says: when `app1`'s first full-size segment doesn't fit `vpn0t1`, `hub` sends "fragmentation needed" back, and `app1` remembers the smaller size (`ip route get 192.168.10.10` on `app1` then shows `mtu 1438` in its cache). AWS's endpoint doesn't support Path MTU Discovery, so there the same transfer depends on the clamp.

With the clamp, `app1` never sends a segment too large in the first place. `app1` learns the smaller MSS only because `onprem1` rewrote `lan1`'s SYN on the way out; the SYN-ACK keeps 1460 and only limits what `lan1` sends. That direction is covered differently: a too-large packet from `lan1` meets `onprem1` first, and `onprem1`'s own "fragmentation needed" reaches `lan1` inside the data center.

> **Think about it:** Azure's VPN gateway clamps in both directions itself. What would you add on `onprem1` to clamp the SYN-ACKs that arrive from the tunnels too, and would it change anything here?

```quiz
question: "Kestrel later turns on NAT Traversal (ESP inside UDP) on both tunnels. What should the clamp become, by AWS's table?"
choices:
  - text: "1382: the 8-byte UDP header plus AES-CBC's 16-byte padding steps lower the inner MTU to 1422"
    correct: true
    why: "AWS's row for AES-CBC with SHA2-256 and NAT Traversal enabled gives MTU 1422 and MSS 1382."
  - text: "1390: 1398 minus the 8 bytes of UDP"
    why: "AES-CBC pads to whole 16-byte blocks, so losing 8 bytes outside costs a full block inside."
  - text: "Unchanged: NAT Traversal doesn't touch the inner packet"
    why: "The inner packet doesn't change, but the outside grows, so less of the 1,500 bytes is left for it."
```

## The real cloud against what we built

| | AWS Site-to-Site VPN | Azure VPN Gateway | Google Cloud high availability (HA) VPN | This lab |
|---|---|---|---|---|
| Tunnels | two per connection, each with its own public address | two gateway instances, active-standby by default; in active-active, each instance has its own public address and its own tunnel, both part of one connection | two interfaces; a tunnel on each interface is needed for the 99.99% availability SLA (service level agreement) | two, `hub` `eth2` and `eth3` |
| Both tunnels toward you | transit gateway: ECMP with dynamic routing; virtual private gateway: one tunnel | active-active: both tunnels at once, one flow kept on one tunnel | active-active (the same multi-exit discriminator (MED) on both tunnels): ECMP; active-passive (different MEDs): one | ECMP (Part 3) |
| Choosing a primary tunnel | AWS sets a MED on each tunnel; AS path prepending only for devices without asymmetric routing | — | different MEDs per tunnel | `maximum-paths 1` as a what-if |
| Packet size | you clamp: MSS 1398 for this lab's suite, 1406 at best (AES-GCM); no Path MTU Discovery | the gateway clamps both directions to 1360 over the Internet | gateway MTU 1460; Cloud VPN clamps the MSS; no fragmentation after encapsulation | nftables clamp to 1398 on `onprem1` |
| Inside addresses | a `/30` from `169.254.0.0/16`, yours or AWS's | | | chosen by `cloudsync` |

## Summary

- You described a VPN to the cloud with a customer gateway and a VPN connection on a transit gateway, then associated and propagated its attachment in the gateway's route table.
- Association decides where packets arriving from the VPN are looked up; propagation writes the routes the VPN learns into a route table.
- You built two route-based tunnels from the downloaded configuration, each with its own key, inside addresses and Internet path, and the interface ID tied each interface to its own security associations.
- One BGP session runs inside each tunnel, so when an Internet path fails its session times out, its route is withdrawn and the other tunnel carries on.
- Two equal routes gave ECMP in both directions here, because the VPN is on a transit gateway; a virtual private gateway would use one tunnel toward the data center.
- ECMP keeps each flow on one tunnel, so one large transfer never uses both.
- A tunnel's headers leave 1,438 bytes for the inner packet with this lab's ciphers, so you clamped the MSS of TCP SYNs that leave by a tunnel to 1398.
- The clamp helps TCP only, and you can't count on Path MTU Discovery instead, because AWS's VPN doesn't support it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Customer gateway | your router as the cloud knows it: its public address and its AS | Concepts for this lab |
| VPN connection | the object that joins a customer gateway to a cloud gateway; it always has two tunnels | Concepts for this lab |
| Association | which route table looks up the packets that arrive from an attachment | Concepts for this lab |
| Propagation | which route tables an attachment's routes are written into | Concepts for this lab |
| Inside addresses | a tunnel's own pair of addresses, a /30 from 169.254.0.0/16, between which BGP runs | Concepts for this lab |
| Route-based tunnel | a tunnel that encrypts whatever is routed into its interface | Concepts for this lab |
| XFRM interface | the Linux interface of a route-based tunnel; its interface ID picks one tunnel's security associations | Concepts for this lab |
| Security association (SA) | the keys and algorithms agreed for a tunnel | Concepts for this lab |
| Equal-Cost Multi-Path (ECMP) | installing several equal routes and spreading flows over them | Part 3 |
| Maximum segment size (MSS) | the most data one TCP segment may carry, announced by each side in its SYN | Part 4 |
| MSS clamping | routers at the tunnel's ends rewriting the MSS option in every SYN that passes | Part 4 |

## Verify

```console
labctl check cloud-hybrid-dc-vpn-two-tunnels
```

## Security lens

- **The keys.** The pre-shared keys here are lab values in a file anyone on `onprem1` can read. In production keep them in a secret store, give each tunnel its own, and rotate them; AWS lets you set them per tunnel.
- **What the data center may announce.** BGP over the VPN lets `onprem1` announce anything, including a more specific route that pulls a VPC's traffic into the data center. AWS caps a transit gateway VPN at 1,000 dynamic routes from you (AWS, *Site-to-Site VPN quotas*); filter on your side what you announce, with a prefix list on each neighbor.
- **Notice it.** `vtysh -c "show bgp vrf tgw-rt summary"` on `hub` and `swanctl --list-sas` on `onprem1` show a tunnel up with its BGP session down, which carries no traffic. In a real cloud, alarm on each tunnel's state, not the connection's.
- **The exposed end.** `onprem1` answers IKE on a public address. Accept UDP 500 and 4500 and ESP on its uplinks only from the two cloud addresses in `vpn-config`.

## Further consideration

1. The failover what-if waited for a 30-second hold timer. What would make the hub notice a dead tunnel faster, and what does the faster detection cost if a path only loses a few packets? `platform-cloud-connect-hybrid-vpn` lists the tunnel options AWS lets you tune.
2. The next labs in this module add a Direct Connect circuit at two locations behind `onprem2`, then keep this VPN as the circuit's backup. When `10.20.0.0/16` arrives at `onprem1` over both the circuit and the VPN, and `192.168.10.0/24` reaches `tgw-rt` both ways, which path should win in each direction, and what decides it (`cloud-hybrid-reading-circuits`, Part 4)?

## Reference

- AWS networking team (in Korean), [AWS Site-to-Site VPN 무중단 운영의 정석](https://aws.amazon.com/ko/blogs/tech/aws-s2s-vpn-zero-downtime-operation/) (July 2026): default BGP keepalive 10 s and hold time 30 s on the VPN tunnels (Part 1, what-if)
- [AWS, *How AWS Site-to-Site VPN works*](https://docs.aws.amazon.com/vpn/latest/s2svpn/how_it_works.html): customer gateway, VPN connection, virtual private gateway and transit gateway; the customer device starts IKE by default (Concepts, Part 2)
- [AWS, *Tunnel options for your Site-to-Site VPN connection*](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): two tunnels with their own public addresses, in different Availability Zones (Concepts, comparison)
- [AWS, *Get started with Site-to-Site VPN*](https://docs.aws.amazon.com/vpn/latest/s2svpn/SetUpVPNConnections.html): inside `/30` from `169.254.0.0/16`, the downloadable configuration (Concepts)
- [AWS, *Route tables and Site-to-Site VPN route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): one tunnel on a virtual private gateway, no ECMP there, ECMP on a transit gateway, asymmetric routing, MED and AS path prepending (Part 3, comparison)
- [AWS, *Create a transit gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/create-tgw.html): VPN ECMP support, same ASN and AS path, dynamic routing only (Part 3)
- [AWS, *Best practices for a customer gateway device*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-best-practice.html): the MTU and MSS table, row AES-CBC, SHA1/SHA2-256, NAT Traversal disabled: 1438 and 1398 (Part 4); disabling IKE unique IDs (Part 2)
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): no Path MTU Discovery, MTU 1446 and MSS 1406 at most, 1,000 dynamic routes to a transit gateway (Part 4, Security lens)
- [Terraform AWS provider, *aws_vpn_connection*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpn_connection.html.markdown): `transit_gateway_attachment_id`, `tunnel1_inside_cidr`, `tunnel1_preshared_key` rules, `static_routes_only` default `false` (Part 1)
- [moto source, `vpn_connections.py`](https://github.com/getmoto/moto/blob/master/moto/ec2/models/vpn_connections.py): upstream moto stores no tunnel options and returns a fixed sample configuration; the lab's moto is patched to keep them (Concepts)
- [Microsoft Learn, *About VPN devices*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpn-devices): MSS clamping on both directions, 1360 bytes over the Internet (comparison)
- [Microsoft Learn, *Design highly available gateway connectivity*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-highlyavailable): active-standby by default, active-active with two tunnels in one connection, one flow per tunnel (comparison)
- [Google Cloud, *Cloud VPN topologies*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/topologies): a tunnel per HA VPN interface for the SLA, active-active with equal MEDs and ECMP, active-passive (comparison)
- [Google Cloud, *MTU considerations*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/mtu-considerations): gateway MTU 1460, MSS clamping, no fragmentation after encapsulation (comparison)
- [strongSwan, *swanctl.conf*](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `if_id_in`/`if_id_out`, `start_action`, `dpd_delay`, `dpd_action`, `unique` (Part 2); [*Route-based VPNs*](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html): XFRM interfaces and `install_routes` (Concepts)
- [RFC 4303 §2](https://www.rfc-editor.org/rfc/rfc4303.html#section-2) (ESP packet format), [RFC 3602 §3](https://www.rfc-editor.org/rfc/rfc3602.html#section-3) (AES-CBC IV and padding), [RFC 4868 §2.3](https://www.rfc-editor.org/rfc/rfc4868.html#section-2.3) (HMAC-SHA-256-128): the byte count behind 1438 (Part 4)
- [RFC 4306 §1](https://www.rfc-editor.org/rfc/rfc4306.html#section-1) and [RFC 7296, Appendix A](https://www.rfc-editor.org/rfc/rfc7296.html#appendix-A): why a key exchange protocol, IKEv2 replacing IKEv1's three RFCs, and the goals of the revision; authors and dates (Introduction)
- [strongSwan, *About*](https://www.strongswan.org/about.html): launched in 2005 as a fork of a discontinued project (Introduction)
- [RFC 2992 §2.2](https://www.rfc-editor.org/rfc/rfc2992.html#section-2.2): why ECMP keeps a flow on one path; round-robin is disruptive (Part 3)
- [RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, the 576-byte practice before it, the case against fragmentation (Part 4)
- [RFC 4459 §3.2](https://www.rfc-editor.org/rfc/rfc4459.html#section-3.2): MSS clamping, TCP only, every packet through a clamping endpoint (Part 4)
- [RFC 3715 §2.1](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.1) and [RFC 3948 §1](https://www.rfc-editor.org/rfc/rfc3948.html#section-1): why ESP and NAT don't mix, and ESP inside UDP as the answer (Part 4)
- [nftables, *nft(8)*](https://www.netfilter.org/projects/nftables/manpage.html), Extension Header Statement: `tcp flags syn tcp option maxseg size set`, like iptables' TCPMSS target (Part 4)

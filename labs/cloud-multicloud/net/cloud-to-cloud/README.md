# Two clouds, two tunnels: a VPN between AWS and Azure

## Introduction

**What a cloud-to-cloud VPN is.** A site-to-site Virtual Private Network (VPN) joins two networks across
the Internet through encrypted Internet Protocol Security (IPsec) tunnels, with Border Gateway Protocol
(BGP) inside them to tell each side which addresses lie behind the other. Between two clouds, both ends are
a provider's gateway: Amazon Web Services (AWS) on one side, Microsoft Azure on the other. Neither provider
sells a "VPN to another cloud", so each one treats the other's gateway as a customer's router, and you
can log in to neither end. Every value, from addresses to keys, must match through the settings each side
publishes.

**Where it came from.** `cloud-multicloud-primer` tells where the pieces come from: the private
Autonomous System (AS) numbers both clouds default to, and the link-local addresses the BGP sessions run
on. The tunnels themselves are keyed by the Internet Key Exchange, version 2 (IKEv2), published in 2005 to
replace version 1's three documents; today's IKEv2 is Request for Comments (RFC) 7296 of October 2014 ([RFC 4306 §1, Appendix
A](https://www.rfc-editor.org/rfc/rfc4306.html); [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html)).
The fold on IKE version 2 in Concepts gives its goals.

**Where it's used today.** Microsoft publishes exactly this design as a tutorial, a BGP-enabled connection
between an Azure VPN gateway and AWS, with four tunnels when Azure's gateway is active-active (Microsoft
Learn, *Configure a BGP-enabled connection between Azure and AWS*). Google publishes the same for its high
availability (HA) VPN to AWS, also with four tunnels (Google Cloud, *Connect HA VPN to AWS peer gateways*).

**Where this lab fits.** This is the first hands-on lab of `cloud-multicloud`, the Cloud area's last
module, and the first of four in its `cloud-multicloud-net` series. You build the tunnels and the BGP
sessions between the clouds and follow which side learns which prefixes. The labs after it keep this
network: `cloud-multicloud-net-mtu-path` finds why large transfers across it hang,
`cloud-multicloud-net-as-code` turns the AWS side into modules, and `cloud-multicloud-net-cloud-dns` adds
names between the clouds.

## Before you start

- `cloud-multicloud-primer`, Parts 2 and 4: the two clouds' default Autonomous System Numbers (ASNs), the link-local range Azure accepts, and who learns which prefix through a transit gateway. This lab builds what those Parts describe.
- `cloud-hybrid-dc-vpn-two-tunnels`: a VPN connection on a transit gateway, `vpn-config`, and two tunnels built on a router with strongSwan and FRR. This lab does the same with another cloud as the "router".
- `wan-ipsec-route-based-bgp`: route-based IPsec with XFRM (transform) interfaces and BGP over the tunnel.
- `auto-opentofu`: writing, planning and applying OpenTofu.

## Scenario

Kestrel Water's billing application runs on `app1`, a virtual machine (VM) in an Amazon Web Services (AWS) Virtual Private Cloud (VPC), `vpc-app` (`10.20.0.0/16`), on a transit gateway that its data center already reaches by site-to-site Virtual Private Network (VPN). Now the analytics team has moved to Microsoft Azure: `azvm` lives in the hub virtual network `vnet-hub` (`10.30.0.0/16`), and must reach `app1` privately.

Your job: join the two clouds gateway to gateway, with two Internet Protocol Security (IPsec) tunnels and Border Gateway Protocol (BGP) in each. The AWS side you build in OpenTofu. The Azure side has no Application Programming Interface (API) here, so you build its gateway by hand, as Azure would from its portal settings.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `vpn-config` | `10.250.0.10` (the AWS side's control network) | |
| `api` | the AWS side's Application Programming Interface (API): moto, a mock of AWS that stores what you create, and cloudsync, which builds the network from it | `10.250.0.5` | |
| `hub` | the transit gateway `tgw`, route table `tgw-rt` (a Virtual Routing and Forwarding (VRF) table on `hub`) | tunnel endpoints on `eth2`: `203.0.113.11`, `.13` (data center), `203.0.113.21`, `.23` (Azure) | 64512 |
| `vrouter`, `app1` | `vpc-app`'s router and its VM | `app1` `10.20.1.10`, serves "hello from app1" on port 80 | |
| `inet` | the Internet between the three sites | `203.0.113.1`, `198.51.100.0`, `192.0.2.0` | |
| `onprem1`, `lan1` | the data center's VPN router (the first customer gateway) and a server behind it | `onprem1` `198.51.100.10`, office network `192.168.10.0/24`; `lan1` `192.168.10.10` | 65010 |
| `azgw` | Azure: `vnet-hub`'s routing and instance 0 of its VPN gateway, **built by hand** | public `192.0.2.10` on `lo`; `10.30.1.1`, the workload subnet's gateway | 65515 |
| `azvm` | a VM in `vnet-hub`, subnet `workload` `10.30.1.0/24` | `10.30.1.10`, serves "hello from azvm" on port 80 | |

## Concepts for this lab

**Each cloud is the other's customer.** Neither provider has a product called "VPN to another cloud". Each one offers a site-to-site VPN to a customer's router, and you point it at the other cloud's gateway.

- **On AWS**, Azure's gateway becomes a **customer gateway**: an object that holds its public address and its AS.
- **On Azure**, each AWS tunnel becomes a **local network gateway**, holding the tunnel's outside address, the AWS side's BGP address and AS 64512, plus a **connection** to it with the pre-shared key.

Microsoft publishes exactly this design (Microsoft Learn, *Configure a BGP-enabled connection between Azure and AWS*). You can log in to neither end: every value must match through settings.

<details class="deeper"><summary>Going deeper: four tunnels in the real design, two here</summary>

One AWS VPN connection always has two tunnels, "each with their own outside IP address and inside IPv4 CIDR", in Microsoft's words: a Classless Inter-Domain Routing (CIDR) block, an address range.

An Azure VPN gateway has two instances when it is active-active, each with its own public address. So Microsoft's tutorial makes two customer gateways and two VPN connections on AWS, four local network gateways and four connections on Azure: four tunnels in all. This lab builds the half that goes to Azure's **instance 0**, `192.0.2.10`: one customer gateway, one VPN connection, two tunnels. Instance 1 would repeat Tasks 1 to 3 with its own address and two more ranges.

</details>

**Inside addresses both clouds accept.** BGP runs between each tunnel's *inside* addresses, a `/30` from the link-local range `169.254.0.0/16` (Request for Comments (RFC) 3927). Each provider puts its own limits on the range:

| | AWS | Azure |
|---|---|---|
| range | a `/30` from `169.254.0.0/16`, except seven reserved blocks: `169.254.0.0/30` to `169.254.5.0/30`, and `169.254.169.252/30` | APIPA (Automatic Private IP Addressing) BGP addresses for VPN only from `169.254.21.0` to `169.254.22.255` |
| who takes which address | AWS uses the first usable address of the `/30` | Azure uses the second |
| if you choose nothing | AWS picks a `/30` for each tunnel | an active-passive gateway "only supports one custom BGP APIPA" |

So you choose the ranges yourself, from Azure's part, and give them to AWS in the VPN connection's tunnel options: in OpenTofu, `tunnel1_inside_cidr` and `tunnel2_inside_cidr`, with each tunnel's pre-shared key beside them (Microsoft: "Choose a secure key"). Microsoft's tutorial uses `169.254.21.0/30` and `169.254.22.0/30` toward instance 0: AWS is `.21.1` and `.22.1`, Azure `.21.2` and `.22.2`. Two custom APIPA addresses on one instance is also why Azure must be active-active even for this half.

<details class="deeper"><summary>Going deeper: where each rule in the table comes from</summary>

The reserved blocks are from AWS's *VpnTunnelOptionsSpecification*, AWS's own pick when you choose nothing from the Terraform provider's *aws_vpn_connection*, the Azure range and the first and second addresses from Microsoft's tutorial.

</details>

**Two ASNs and Azure's fixed timers.** The transit gateway keeps AWS's default, AS 64512. Azure's gateway has AS 65515 "whether BGP is enabled or not"; Azure reserves 65515 and 65517 to 65520 for itself, so the AWS side may not use them, and the two ends of an external BGP session must differ anyway (Microsoft Learn, *Azure VPN Gateway FAQ*, Microsoft's frequently asked questions (FAQ) page).

The same FAQ says Azure's BGP keepalive is 60 seconds and its hold timer 180, "fixed timer values" you can't change, and asks the other side to match them. You configure `azgw` with those values.

**Who learns what.** Two rules on the AWS side decide it (AWS, *How AWS Transit Gateway works*):

- An attachment that *propagates* to a route table installs its routes there. For a VPN with dynamic routing, those are the routes learned from the customer gateway by BGP.
- Over BGP, a VPN attachment *advertises* the routes in the route table it is *associated* with.

Both VPNs and the VPC are associated with `tgw-rt` and propagate to it. So `tgw-rt` will hold all three prefixes, and both VPNs hear all of them: Azure learns the VPC and the data center, the data center learns the VPC and Azure. AWS adds "You can't filter on advertised routes": to keep a prefix from one side you need separate route tables. Azure's gateway advertises its virtual network's prefixes and what its BGP peers give it (Microsoft Learn, *Azure VPN Gateway FAQ*).

<details class="deeper"><summary>Going deeper: what BGP never touches</summary>

BGP fills the transit gateway's route table, not the VPC's. A VPC route table learns routes by propagation only from a virtual private gateway (AWS, *Manage subnet route tables*), and AWS's own transit gateway example gives each VPC a route to the transit gateway by hand.

Then the packet still has to pass `app1`'s **security group**, a set of allow rules: anything no rule allows is dropped (AWS, *Control traffic to your AWS resources using security groups*). The starting code allows only the data center's `192.168.0.0/16`. So even with every BGP session up, `azvm` won't reach `app1` until the VPC's own code changes.

</details>

<details class="deeper"><summary>Going deeper: why the tunnels speak IKE version 2</summary>

Each tunnel's keys are agreed by the Internet Key Exchange (IKE) before a single packet is encrypted. RFC 4306 explains why a protocol is needed at all: setting up that shared state by hand "does not scale well". How IKE version 2 (IKEv2) replaced the three documents of version 1 is told in a fold in Concepts of `platform-cloud-connect-hybrid-vpn`.

Its appendix lists the goals. There is one document instead of three, and a single four-message exchange in place of version 1's eight different initial exchanges. In the common case that exchange takes two round trips and can set up the first child security association (SA) along the way, the one that carries traffic. And the protocol acknowledges every message, to cut down the number of possible error states ([RFC 4306 §1, Appendix A](https://www.rfc-editor.org/rfc/rfc4306.html)).

</details>

<details class="deeper"><summary>Going deeper: what the lab simplifies</summary>

moto, the AWS side's mock API, keeps the tunnel options your code sets: each tunnel's inside `/30` and pre-shared key (PSK). (Upstream moto drops them; this lab's image carries a patch.) `cloudsync`, the lab's reconciler, builds the AWS end of each tunnel from them.

Only the tunnels' outside addresses come from the lab's map, `203.0.113.21` and `.23`: moto makes up placeholder outside addresses that no lab node holds, and `vpn-config` prints the map's. If your code set no inside ranges, `cloudsync` would pick ranges of its own, outside Azure's part, as AWS picks one at random.

Azure has no mock: `azgw` starts with only its addresses, and you build what Azure's gateway would, two tunnels with APIPA addresses, two Internet Key Exchange (IKE) connections and BGP, with strongSwan and FRR. Only Azure's instance 0 is modeled.

</details>

## Part 1 — Azure's gateway as a customer gateway, in OpenTofu

**Why.** The AWS end of the VPN is a managed service: you don't configure its routers, you ask the API for one. To the API, Azure's gateway is just another customer's router, at `192.0.2.10` with AS 65515.

**How.** The same four resources as the data center's VPN in `vpn-dc.tf`, with Azure's values:

| Resource | What it is | Here |
|---|---|---|
| `aws_customer_gateway` | the other end as AWS knows it | Azure instance 0: `192.0.2.10`, AS 65515, Name `azure` |
| `aws_vpn_connection` | two tunnels from the transit gateway to it, each with the inside range and key you chose | on `tgw`, Name `vpn-azure`; `169.254.21.0/30` and `169.254.22.0/30` |
| `aws_ec2_transit_gateway_route_table_association` | the table this VPN's traffic is looked up in, and whose routes it hears | `tgw-rt` |
| `aws_ec2_transit_gateway_route_table_propagation` | the table this VPN's BGP routes are written into | `tgw-rt` |

First, look at what is there:

```bash on:ctl
cloud-show vpn
cloud-show rt
```

```text
vpn-659dfdae74b03f9b5 available: customer gateway dc 198.51.100.10 AS 65010, on tgw-da43ee13c361e9944
  attachment tgw-attach-3c1430335625e23be: associated with tgw-rt; propagates to tgw-rt
...
rtb-afe56f1cdfb6c9941 rt-app on vpc-940b3a669f4cad060, subnets: subnet-ad8bf3caa14ea0e72
  10.20.0.0/16       -> local (active)
  192.168.0.0/16     -> tgw-da43ee13c361e9944 (active)
```

One VPN, the data center's, and `rt-app`, which sends only `192.168.0.0/16` to the transit gateway. Your identifiers differ; two main route tables with only local routes are trimmed.

```show
title: From tofu apply to a second VPN on the transit gateway
text: Step through what Task 1 adds on the AWS side, from the API call to the configuration Azure needs.
simplifies: The API calls are one step each; the data center's VPN is drawn as one link; moto's identifiers are left out. Azure's gateway does nothing yet.
stage:
  nodes:
    ctl: {at: [60, 60], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [380, 60], kind: cloud, label: "moto + cloudsync"}
    hub: {at: [380, 260], kind: router, label: "tgw, AS 64512"}
    onprem1: {at: [80, 260], kind: router, label: "data center"}
    azgw: {at: [760, 260], kind: gateway, label: "azgw 192.0.2.10"}
  links: [ctl-api, api-hub, {onprem1-hub: "VPN, up"}, hub-azgw]
tables:
  "tgw-rt: attachments":
    columns: [attachment, associated, propagates]
    rows:
      - ["vpc-app", "yes", "yes"]
      - ["vpn-dc", "yes", "yes"]
simulate:
  - caption: "tofu apply creates the customer gateway azure (192.0.2.10, AS 65515) and the VPN connection vpn-azure on tgw. The connection gets an attachment of its own."
    send: [{from: ctl, to: api, label: "CreateVpnConnection", color: "#1c7ed6"}]
  - caption: "OpenTofu associates the new attachment with tgw-rt and turns on its propagation, like the data center's."
    send: [{from: ctl, to: api, label: "Associate, Enable propagation", color: "#1c7ed6"}]
    tables: {"tgw-rt: attachments": {set: [["vpn-azure", "yes", "yes"]]}}
  - caption: "cloudsync builds AWS's two tunnel ends on hub: 203.0.113.21 with 169.254.21.1, and 203.0.113.23 with 169.254.22.1, each with its key and a BGP neighbor."
    send: [{from: api, to: hub, label: "desired state", color: "#2b8a3e"}]
    ports: {hub:azgw: {text: "waiting", tone: warn}}
  - caption: "It writes the configuration file vpn-config prints. AWS's end now waits for Azure: nothing on azgw knows about these tunnels yet."
```

**Predict.** After Task 1, how many BGP sessions will `hub` have in `tgw-rt`, and in which state will the new ones be?

**Task 1.** On `ctl`, write `/root/cloud/vpn-azure.tf` with the customer gateway for Azure's instance 0, a VPN connection on the transit gateway with Microsoft's two inside ranges for instance 0 and a key per tunnel, and its attachment associated with `tgw-rt` and propagating to it. Then apply it.

```bash on:ctl
cat > /root/cloud/vpn-azure.tf <<'TF'
# Azure's VPN gateway, instance 0, as the AWS side knows it: its public address and Azure's AS
resource "aws_customer_gateway" "azure" {
  bgp_asn    = 65515
  ip_address = "192.0.2.10"
  type       = "ipsec.1"
  tags       = { Name = "azure" }
}

# A site-to-site VPN connection on the transit gateway: two tunnels, dynamic routing (BGP). Each tunnel's inside
# range comes from the part of 169.254.0.0/16 Azure accepts for BGP (169.254.21.0 to 169.254.22.255)
resource "aws_vpn_connection" "azure" {
  customer_gateway_id   = aws_customer_gateway.azure.id
  transit_gateway_id    = aws_ec2_transit_gateway.tgw.id
  type                  = "ipsec.1"
  tunnel1_inside_cidr   = "169.254.21.0/30"
  tunnel1_preshared_key = "kestrel_azure1_lab_only_6c1a"
  tunnel2_inside_cidr   = "169.254.22.0/30"
  tunnel2_preshared_key = "kestrel_azure2_lab_only_2f9d"
  tags                  = { Name = "vpn-azure" }
}

resource "aws_ec2_transit_gateway_route_table_association" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && tofu apply
```

| Argument | What it says |
|---|---|
| `bgp_asn = 65515` | the other end's AS: Azure's default for a VPN gateway |
| `ip_address = "192.0.2.10"` | instance 0's public address, where the tunnels end |
| `type = "ipsec.1"` | the only value the API accepts for a customer gateway's type, and for a VPN connection's (AWS, *CreateCustomerGateway*) |
| `tags = { Name = "azure" }` | the name `cloud-show` prints; the lab's map finds this VPN's tunnels by it |
| `customer_gateway_id` | which customer gateway the tunnels go to; the reference makes OpenTofu create it first |
| `transit_gateway_id` | which AWS gateway the tunnels start from, `tgw` in `transit.tf`; a virtual private gateway would take `vpn_gateway_id` instead |
| `tunnel1_inside_cidr = "169.254.21.0/30"` | tunnel 1's inside range: a `/30` from `169.254.0.0/16`, not one of AWS's seven reserved blocks, and here also inside Azure's `169.254.21.0` to `169.254.22.255`. AWS takes `.1`, Azure `.2` |
| `tunnel2_inside_cidr = "169.254.22.0/30"` | tunnel 2's, from Microsoft's table for instance 0: AWS `.22.1`, Azure `.22.2` |
| `tunnel1_preshared_key`, `tunnel2_preshared_key` | each tunnel's key, typed into Azure's connection too. AWS allows 8 to 64 letters, digits, periods and underscores, not starting with zero, so no hyphens (AWS, *VpnTunnelOptionsSpecification*). The provider marks both as sensitive: `tofu plan` prints `(sensitive value)`, the state file holds them in plain text |
| (no `static_routes_only`) | the default, `false`: the connection routes with BGP |
| `transit_gateway_attachment_id` | the attachment AWS makes for the VPN connection, exported by `aws_vpn_connection` |
| `transit_gateway_route_table_id` | `tgw-rt`, the resource `main` in `transit.tf` |

`tofu apply` shows its plan for the four new resources and asks; type `yes`. Then read the result, and the file AWS's console would let you download:

```bash on:ctl
cloud-show vpn
vpn-config
```

```text
vpn-659dfdae74b03f9b5 available: customer gateway dc 198.51.100.10 AS 65010, on tgw-da43ee13c361e9944
  attachment tgw-attach-3c1430335625e23be: associated with tgw-rt; propagates to tgw-rt
vpn-e5ce44f81ee60d7b1 available: customer gateway azure 192.0.2.10 AS 65515, on tgw-da43ee13c361e9944
  attachment tgw-attach-2e82a0e6c38d4602b: associated with tgw-rt; propagates to tgw-rt
...
# vpn-e5ce44f81ee60d7b1: site-to-site VPN to customer gateway cgw-b9c11be5bfd65d2ac (192.0.2.10, AS 65515) on tgw-da43ee13c361e9944 (AS 64512)
# IKEv2, pre-shared key, proposals aes256-sha256-modp2048; route-based (0.0.0.0/0 both ways); BGP over each tunnel's inside addresses

tunnel 1:
  cloud outside address    203.0.113.21
  customer outside address 192.0.2.10
  pre-shared key           kestrel_azure1_lab_only_6c1a
  inside range             169.254.21.0/30  (cloud 169.254.21.1, customer 169.254.21.2)
  BGP                      neighbor 169.254.21.1 remote-as 64512; hold time 30

tunnel 2:
  cloud outside address    203.0.113.23
  customer outside address 192.0.2.10
  pre-shared key           kestrel_azure2_lab_only_2f9d
  inside range             169.254.22.0/30  (cloud 169.254.22.1, customer 169.254.22.2)
  BGP                      neighbor 169.254.22.1 remote-as 64512; hold time 30
```

`vpn-config` prints the data center's file first; it is trimmed here to the Azure VPN's. What the API holds for the connection, as OpenTofu read it back:

```bash on:ctl
cd /root/cloud && tofu state show -no-color aws_vpn_connection.azure | grep -E '^ +tunnel[12]_(address|inside_cidr|cgw_inside_address|vgw_inside_address|preshared_key) '
```

| Part of the command | What it does |
|---|---|
| `tofu state show -no-color aws_vpn_connection.azure` | every attribute of that one resource, as the last apply or refresh stored it |
| `grep -E '^ +tunnel[12]_(…) '` | keeps the outside address, inside range, both inside addresses and the key of each tunnel |

```text
    tunnel1_address                         = "203.0.113.243"
    tunnel1_cgw_inside_address              = "169.254.21.2"
    tunnel1_inside_cidr                     = "169.254.21.0/30"
    tunnel1_preshared_key                   = (sensitive value)
    tunnel1_vgw_inside_address              = "169.254.21.1"
    tunnel2_address                         = "203.0.113.244"
    tunnel2_cgw_inside_address              = "169.254.22.2"
    tunnel2_inside_cidr                     = "169.254.22.0/30"
    tunnel2_preshared_key                   = (sensitive value)
    tunnel2_vgw_inside_address              = "169.254.22.1"
```

On `hub`, see what cloudsync built from it, and the BGP sessions:

```bash on:hub
tail -n 25 /var/log/cloudsync.log
```

```on:hub
show bgp vrf tgw-rt summary
```

```text
2026-12-26 00:32:53 generation 4: 21 items
2026-12-26 00:32:53 apply vpn outside 203.0.113.21  (vpn-e5ce44f81ee60d7b1 tunnel 1)
2026-12-26 00:32:53 apply vpn tunnel vpn1t1  (vpn-e5ce44f81ee60d7b1 tunnel 1 (tgw-attach-2e82a0e6c38d4602b, associated with tgw-rtb-c5cac8d))
...
2026-12-26 00:33:03 apply vpn tunnel vpn1t1  (vpn-e5ce44f81ee60d7b1 tunnel 1 (tgw-attach-2e82a0e6c38d4602b, associated with tgw-rt))
2026-12-26 00:33:03 apply vpn tunnel vpn1t2  (vpn-e5ce44f81ee60d7b1 tunnel 2 (tgw-attach-2e82a0e6c38d4602b, associated with tgw-rt))
...
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.10.2    4      65010        38        38        2    0    0 00:05:38            1        2 N/A
169.254.10.6    4      65010        38        38        2    0    0 00:05:38            1        2 N/A
169.254.21.2    4      65515         0         0        0    0    0    never      Connect        0 N/A
169.254.22.2    4      65515         0         0        0    0    0    never      Connect        0 N/A
```

### What happened

The Predict: four sessions, the data center's two `Established` and Azure's two in `Connect`, never up: `169.254.21.2` and `.22.2` don't exist yet. `vpn-config` and the state show the ranges and keys your code chose, `.1` for AWS (`vgw`) and `.2` for Azure (`cgw`). `tunnel1_address` and `tunnel2_address` are moto's placeholders (see the fold in Concepts). The log's first lines name `tgw-rtb-c5cac8d`, a default route table moto keeps although `transit.tf` turned it off; ten seconds later cloudsync moves both tunnels to `tgw-rt`.

```quiz
question: "Suppose tunnel2_inside_cidr had said 169.254.30.0/30. AWS accepts it: a /30 from 169.254.0.0/16, not reserved. What happens to tunnel 2's BGP session with Azure?"
choices:
  - text: "It never forms: AWS's end would be 169.254.30.1, and Azure accepts custom BGP addresses only from 169.254.21.0 to 169.254.22.255, so its end can't be 169.254.30.2"
    correct: true
    why: "Each side's address must be in the other side's settings. Azure's gateway can't hold an address outside its APIPA range, so the AWS end talks to an address that isn't there. IKE may still come up: the inside range plays no part in it."
  - text: "It forms on 169.254.22.x anyway: Azure tells AWS which addresses to use"
    why: "No setting crosses between the clouds. AWS uses what the VPN connection says; nothing on Azure's side can change it."
  - text: "The IPsec tunnel itself fails to come up"
    why: "IKE authenticates the outside addresses and the key. The inside addresses are only on the tunnel interfaces, for BGP."
```

## Part 2 — Azure's two tunnels, by hand

**Why.** AWS's end is waiting. In Azure you would now create two local network gateways (one per AWS tunnel: its outside address, AWS's BGP address, AS 64512) and two connections with the keys and custom BGP addresses. Behind those portal fields, Azure's gateway builds a route-based tunnel per connection. With no Azure API in the lab, you build those tunnels on `azgw` yourself.

**How.** An XFRM interface is Linux's route-based tunnel: whatever is routed into it is encrypted with the security associations (SAs, the agreed keys and algorithms) that carry the same interface ID. For each tunnel, `azgw` gets three things, from the Azure VPN's part of `vpn-config`:

| Piece | Tunnel 1 | Tunnel 2 | Azure's portal field |
|---|---|---|---|
| XFRM interface | `aws1`, interface ID 51 | `aws2`, interface ID 52 | (the gateway builds it) |
| inside address | `169.254.21.2/30` | `169.254.22.2/30` | Custom Azure APIPA BGP IP address |
| IKEv2 connection | `192.0.2.10` to `203.0.113.21`, key 1 | `192.0.2.10` to `203.0.113.23`, key 2 | local network gateway's IP address; connection's shared key |

Both tunnels leave by `eth1`, `azgw`'s only Internet link; the interface IDs, not the outside port, keep them apart.

```show
title: Two IKEv2 negotiations from one public address
text: Step through azgw opening both tunnels to the AWS side, then a ping inside each.
simplifies: Each IKEv2 negotiation is one step; the Internet is one node. The keys are drawn, not their exchange.
stage:
  nodes:
    azvm: {at: [920, 160], kind: host, label: "azvm 10.30.1.10"}
    azgw: {at: [680, 160], kind: gateway, label: "azgw 192.0.2.10"}
    inet: {at: [430, 160], kind: cloud, label: "the Internet"}
    hub: {at: [140, 160], kind: router, label: "hub .21 / .23"}
  links: [azvm-azgw, {a: azgw, b: inet, a_if: eth1}, inet-hub]
tables:
  "azgw: tunnels":
    columns: [interface, ID, inside, IKE SA, child SA]
    rows:
      - [aws1, "51", "169.254.21.2/30", none, none]
      - [aws2, "52", "169.254.22.2/30", none, none]
simulate:
  - caption: "azgw starts IKEv2 from 192.0.2.10 to 203.0.113.21 with tunnel 1's key. AWS's end checks the key and the identity, and both agree on keys for the tunnel."
    send: [{path: [azgw, inet, hub], label: "IKE to .21", color: "#1c7ed6"}]
    tables: {"azgw: tunnels": {set: [[aws1, "51", "169.254.21.2/30", ESTABLISHED, INSTALLED]]}}
  - caption: "The same to 203.0.113.23 with tunnel 2's key. Same outside link, same source address: two separate tunnels."
    send: [{path: [azgw, inet, hub], label: "IKE to .23", color: "#1c7ed6"}]
    tables: {"azgw: tunnels": {set: [[aws2, "52", "169.254.22.2/30", ESTABLISHED, INSTALLED]]}}
  - caption: "A ping to 169.254.21.1 is routed into aws1, whose ID 51 picks tunnel 1's SAs: it leaves as ESP to 203.0.113.21."
    send: [{path: [azgw, inet, hub], label: "ESP, ping .21.1", color: "#e8590c"}]
  - caption: "A ping to 169.254.22.1 goes into aws2 and leaves as ESP to 203.0.113.23. No BGP yet: nothing else is routed into the tunnels."
    send: [{path: [azgw, inet, hub], label: "ESP, ping .22.1", color: "#e8590c"}]
```

**Predict.** Both tunnels leave by the same port, from the same address, and protect `0.0.0.0/0`. When `azgw` sends a packet to `169.254.22.1`, what decides that tunnel 2's keys encrypt it?

**Task 2.** On `azgw`, build both tunnels from `vpn-config`: one XFRM interface per tunnel with Azure's inside address, and one IKEv2 connection per tunnel, from `192.0.2.10`, with its own key. Start strongSwan's daemon, `charon`, and load the configuration.

```bash on:azgw
for t in 1 2; do
  ip link show aws$t >/dev/null 2>&1 || ip link add aws$t type xfrm dev eth1 if_id $((50 + t))
  ip link set aws$t mtu 1500 up
done
ip addr replace 169.254.21.2/30 dev aws1
ip addr replace 169.254.22.2/30 dev aws2
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/aws.conf <<'CFG'
connections {
  aws1 {
    version = 2
    local_addrs = 192.0.2.10
    remote_addrs = 203.0.113.21
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 192.0.2.10 }
    remote { auth = psk
             id = 203.0.113.21 }
    children {
      aws1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 51
        if_id_out = 51
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
    keyingtries = 0
  }
  aws2 {
    version = 2
    local_addrs = 192.0.2.10
    remote_addrs = 203.0.113.23
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 192.0.2.10 }
    remote { auth = psk
             id = 203.0.113.23 }
    children {
      aws2 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 52
        if_id_out = 52
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
    keyingtries = 0
  }
}
secrets {
  ike-aws1 {
    id-1 = 192.0.2.10
    id-2 = 203.0.113.21
    secret = "kestrel_azure1_lab_only_6c1a"
  }
  ike-aws2 {
    id-1 = 192.0.2.10
    id-2 = 203.0.113.23
    secret = "kestrel_azure2_lab_only_2f9d"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
for i in $(seq 20); do swanctl --stats >/dev/null 2>&1 && break; sleep 0.5; done
swanctl --load-all
```

| Line or setting | What it does |
|---|---|
| `ip link add aws$t type xfrm dev eth1 if_id $((50 + t))` | a new interface `aws1` (then `aws2`) of type `xfrm`; `dev eth1` is the link its encrypted packets leave by; `if_id` is the ID, 51 or 52, that ties it to one tunnel's SAs. The `ip link show aws$t` test in front skips an interface that exists |
| `ip link set aws$t mtu 1500 up` | the largest packet the interface takes, its maximum transmission unit (MTU), and up; `mtu-path` is about this number |
| `ip addr replace 169.254.21.2/30 dev aws1` | Azure's inside address on tunnel 1, the second of the `/30`; `replace` adds it or keeps it |
| `install_routes = no` | strongSwan adds no routes of its own: BGP routes into the tunnels in Part 3 |
| `version = 2` | IKEv2 |
| `local_addrs`, `remote_addrs` | the two outside addresses: `192.0.2.10` and the AWS tunnel's |
| `proposals`, `esp_proposals` | the suite `vpn-config` names, for IKE and for the Encapsulating Security Payload (ESP): the Advanced Encryption Standard (AES) with a 256-bit key, SHA-256 for integrity, and the 2048-bit Diffie-Hellman group `modp2048` |
| `local { auth = psk  id = … }`, `remote { … }` | both sides prove themselves with the pre-shared key and name themselves by their outside address |
| `local_ts`, `remote_ts = 0.0.0.0/0` | the child SA protects any address both ways; the routing table decides what enters the tunnel |
| `if_id_in`, `if_id_out` | the child SAs carry the interface's ID |
| `start_action = start` | `azgw` opens the tunnel as soon as it is loaded |
| `dpd_delay = 10s`, `dpd_action = restart` | dead peer detection (DPD) every 10 seconds; if AWS's end stops answering, start again |
| `keyingtries = 0` | keep trying for ever |
| `secrets { ike-aws1 { id-1 id-2 secret } }` | one key per tunnel, for that pair of identities |
| the `swanctl --stats` guard | starts `charon` only if it isn't answering; the loop waits up to 10 seconds for it |
| `swanctl --load-all` | loads connections and keys, which starts both tunnels |

Then look at what came up, and ping AWS's end of each tunnel:

```bash on:azgw
swanctl --list-sas
ping -c 2 -W 1 169.254.21.1
ping -c 2 -W 1 169.254.22.1
```

```text
aws2: #4, ESTABLISHED, IKEv2, 4c0e328083451633_i b3dc77b5f7587a64_r*
  local  '192.0.2.10' @ 192.0.2.10[4500]
  remote '203.0.113.23' @ 203.0.113.23[4500]
  AES_CBC-256/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/MODP_2048
  aws2: #3, reqid 2, INSTALLED, TUNNEL, ESP:AES_CBC-256/HMAC_SHA2_256_128
    in  ce7f0de4 (-|0x00000034),     60 bytes,     1 packets,    89s ago
    out cd4ad10b (-|0x00000034),     40 bytes,     1 packets,    89s ago
aws1: #3, ESTABLISHED, IKEv2, 213a83dd21d1233d_i 7ef45e7adb7d15fe_r*
  local  '192.0.2.10' @ 192.0.2.10[4500]
  remote '203.0.113.21' @ 203.0.113.21[4500]
  AES_CBC-256/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/MODP_2048
  aws1: #4, reqid 1, INSTALLED, TUNNEL, ESP:AES_CBC-256/HMAC_SHA2_256_128
    in  cb9e2245 (-|0x00000033),     60 bytes,     1 packets,    89s ago
    out c46d6a2e (-|0x00000033),     40 bytes,     1 packets,    89s ago
...
2 packets transmitted, 2 received, 0% packet loss, time 1021ms
2 packets transmitted, 2 received, 0% packet loss, time 1055ms
```

The output is trimmed: in our run each tunnel was listed twice (see below). The SPIs, the Security Parameter Indexes that name each direction's SA, differ in your lab.

```show
title: IKE and ESP on azgw's Internet link
text: 'Live, after Task 2. The two tunnels on inet–azgw. With nothing to carry yet, what crosses is dead peer detection, an IKE message on UDP port 4500 every 10 seconds per tunnel; ping 169.254.21.1 from azgw to see ESP. Both tunnels look alike from here: only the outside addresses tell them apart.'
live: {link: "azgw:eth1", filter: "udp port 500 or udp port 4500 or esp", label: "IKE / ESP", color: "#2b8a3e", after: 2}
```

### What happened

Each tunnel is an IKE SA (`ESTABLISHED`) with a child SA (`INSTALLED`). The Predict: `(-|0x00000033)` reads as no mark, then interface ID `0x33`, which is 51: tunnel 1's SAs apply only to packets routed into `aws1`. The routing table picks the interface (`169.254.22.0/30` is on `aws2`), and the interface ID picks the SAs. `[4500]` is the port IKE moved to after its first exchange on port 500. On `hub`, the BGP summary now shows Azure's two sessions in `Active`: nothing on `azgw` speaks BGP yet.

<details class="deeper"><summary>Going deeper: two IKE SAs for one tunnel</summary>

`swanctl --list-sas` showed `aws1: #1` with `_i*` and `aws1: #3` with `_r*`. The star marks `azgw`'s own SPI: `_i*` means `azgw` started that IKE SA, `_r*` that it answered one. The lab's AWS end also starts a tunnel when it has traffic for it, so both ends started at once and strongSwan kept both. AWS recommends letting both exist, and advises against a device setting that keeps one per peer, since it "can result in inconsistent Phase 2 states" (AWS, *Best practices for a customer gateway device*).

</details>

```quiz
question: "On Azure, tunnel 2's connection has the wrong shared key. What do you see on azgw, and what on hub's BGP?"
choices:
  - text: "aws1 comes up, aws2's IKE authentication fails and keeps retrying; only tunnel 1's session can ever form"
    correct: true
    why: "Each tunnel is its own IKE connection with its own key, so one wrong key breaks only that tunnel."
  - text: "Neither tunnel comes up, because both belong to one VPN connection"
    why: "One AWS VPN connection holds two independent tunnels, each negotiated on its own."
  - text: "Both come up; the key is checked only when BGP starts"
    why: "The pre-shared key authenticates IKE, before any SA, let alone BGP."
```

## Part 3 — BGP between AS 64512 and AS 65515: who learns what

**Why.** The tunnels carry only their own `/30`s. BGP fills the routing tables on both sides, and with the data center on the same transit gateway route table, more prefixes cross than you might expect.

**How.** One external BGP (eBGP) session per tunnel, from Azure's inside address to AWS's, with Azure's fixed timers, and `vnet-hub`'s address space announced:

| Setting | Value | Why |
|---|---|---|
| **router bgp 65515** | Azure's AS | the default Azure gives a VPN gateway |
| **bgp router-id 192.0.2.10** | the gateway's public address | a stable 32-bit name for this router |
| **no bgp ebgp-requires-policy** | off | FRR, following RFC 8212, by default accepts and sends nothing on eBGP without a policy; Azure's gateway has no such default |
| `neighbor 169.254.21.1 remote-as 64512` (and `.22.1`) | AWS's inside address on each tunnel, AWS's AS | what Azure's local network gateway holds as BGP peer address and ASN |
| `neighbor … timers 60 180` | keepalive 60 s, hold 180 s | Azure's fixed values |
| `network 10.30.0.0/16` | `vnet-hub`'s address space | Azure advertises its virtual network's prefixes; `azgw.conf` has a route for it so BGP can announce it |

**Why FRR stays silent unless you say otherwise.** Many BGP speakers send and accept every route by default. RFC 8212 turned that around: with no policy on an eBGP session, nothing is imported or exported. It says route leaks are part of the problem, and software defects or operator misconfiguration can also contribute ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

You switch the safeguard off here so that every prefix crosses and you can see it. On a router you run in production, writing the policy is what gives you the filter that the transit gateway doesn't have.

<details class="deeper"><summary>Going deeper: the eBGP default that RFC 8212 changed</summary>

The practice of sending and accepting every route by default dates back, RFC 8212 says, to "the early days of the Internet", when operators were permissive in sending routing information. The RFC is by J. Mauch of Akamai, J. Snijders of NTT and G. Hankins of Nokia, July 2017 ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

</details>

```show
title: Three prefixes, one route table, everyone hears everything
text: Step through the BGP updates once azgw's sessions come up, and where each prefix ends up.
simplifies: One BGP session per site instead of two tunnels; the data center's sessions were already up. OPEN and KEEPALIVE are left out.
stage:
  nodes:
    vpc: {at: [80, 200], kind: router, label: "vpc-app 10.20/16"}
    hub: {at: [440, 200], kind: router, label: "tgw-rt, AS 64512"}
    onprem1: {at: [840, 60], kind: router, label: "onprem1, AS 65010"}
    azgw: {at: [840, 340], kind: gateway, label: "azgw, AS 65515"}
  links: [vpc-hub, {hub-onprem1: "VPN dc"}, {hub-azgw: "VPN azure"}]
tables:
  "tgw-rt":
    columns: [prefix, from]
    rows:
      - ["10.20.0.0/16", "vpc-app (propagated)"]
      - ["192.168.10.0/24", "vpn-dc (BGP)"]
  "azgw learns":
    columns: [prefix, AS path]
    rows: []
simulate:
  - caption: "azgw's sessions come up and it announces 10.30.0.0/16. vpn-azure propagates to tgw-rt, so the route is written there, over both tunnels."
    send: [{from: azgw, to: hub, label: "UPDATE 10.30/16", color: "#1c7ed6"}]
    tables: {"tgw-rt": {set: [["10.30.0.0/16", "vpn-azure (BGP)"]]}}
  - caption: "vpn-azure is associated with tgw-rt, so hub advertises tgw-rt's routes to Azure: the VPC's range and the data center's LAN, both with AS 64512 in front."
    send: [{from: hub, to: azgw, label: "10.20/16, 192.168.10/24", color: "#2b8a3e"}]
    tables: {"azgw learns": {set: [["10.20.0.0/16", "64512"], ["192.168.10.0/24", "64512 65010"]]}}
  - caption: "vpn-dc is associated with tgw-rt too, so the data center now hears 10.30.0.0/16, AS path 64512 65515. No one asked for it: no filter exists on propagation."
    send: [{from: hub, to: onprem1, label: "10.30/16", color: "#2b8a3e"}]
  - caption: "lan1's request to azvm goes up the data center's tunnel, through tgw-rt and down Azure's. azvm's reply finds 192.168.10.0/24 on azgw. It works both ways."
    send: [{path: [onprem1, hub, azgw], label: "lan1 > azvm", color: "#e8590c"}, {path: [azgw, hub, onprem1], label: "reply", color: "#e8590c", at: 1.0}]
  - caption: "A packet from azvm to app1 reaches the VPC, but the VPC's own route table and app1's security group know only 192.168.0.0/16. Part 4."
    send: [{path: [azgw, hub, vpc], label: "azvm > app1", color: "#c92a2a", drop: "VPC route table, security group"}]
```

**Predict.** After Task 3, which prefixes will `azgw` learn, over how many sessions each, and with which AS paths? Which prefix does `onprem1` gain? And will `azvm` reach `app1`?

**Task 3.** On `azgw`, run BGP over each tunnel with AWS's inside address, AS 64512, with Azure's timers, and announce `vnet-hub`'s address space.

```on:azgw
configure terminal
router bgp 65515
 bgp router-id 192.0.2.10
 no bgp ebgp-requires-policy
 neighbor 169.254.21.1 remote-as 64512
 neighbor 169.254.21.1 description AWS, tunnel 1
 neighbor 169.254.21.1 timers 60 180
 neighbor 169.254.22.1 remote-as 64512
 neighbor 169.254.22.1 description AWS, tunnel 2
 neighbor 169.254.22.1 timers 60 180
 address-family ipv4 unicast
  network 10.30.0.0/16
 exit-address-family
end
```

`description` is free text for the summary's last column. `address-family ipv4 unicast` opens the IPv4 part of the BGP configuration, where `network` lists what this router announces; `exit-address-family` and `end` close it. Give the sessions a moment to come up, then look on `azgw`:

```on:azgw
show bgp ipv4 unicast summary
show bgp ipv4 unicast
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.21.1    4      64512        25        25        3    0    0 00:03:13            2        3 AWS, tunnel 1
169.254.22.1    4      64512        25        25        3    0    0 00:03:13            2        3 AWS, tunnel 2
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.20.0.0/16     169.254.21.1             0             0 64512 ?
 *=                   169.254.22.1             0             0 64512 ?
 *>  10.30.0.0/16     0.0.0.0                  0         32768 i
 *>  192.168.10.0/24  169.254.21.1                           0 64512 65010 i
 *=                   169.254.22.1                           0 64512 65010 i
```

Now the AWS side, the data center, and two fetches:

```on:hub
show bgp vrf tgw-rt summary
show bgp vrf tgw-rt ipv4 unicast
```

```text
169.254.10.2    4      65010        95        95        3    0    0 00:14:55            1        3 N/A
169.254.10.6    4      65010        95        95        3    0    0 00:14:55            1        3 N/A
169.254.21.2    4      65515        28        28        3    0    0 00:03:47            1        3 N/A
169.254.22.2    4      65515        28        28        3    0    0 00:03:47            1        3 N/A
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.20.0.0/16     10.255.1.0               0         32768 ?
 *>  10.30.0.0/16     169.254.21.2             0             0 65515 i
 *=                   169.254.22.2             0             0 65515 i
 *>  192.168.10.0/24  169.254.10.2             0             0 65010 i
 *=                   169.254.10.6             0             0 65010 i
```

```on:onprem1
show ip route bgp
```

```text
B>* 10.20.0.0/16 [20/0] via 169.254.10.1, tunnel1, weight 1, 00:15:11
  *                     via 169.254.10.5, tunnel2, weight 1, 00:15:11
B>* 10.30.0.0/16 [20/0] via 169.254.10.1, tunnel1, weight 1, 00:04:02
  *                     via 169.254.10.5, tunnel2, weight 1, 00:04:02
```

```bash on:lan1
curl -s -m 5 http://10.30.1.10/
```

```bash on:azvm
curl -s -m 5 http://10.20.1.10/ || echo "no answer"
```

```text
hello from azvm
no answer
```

```show
title: The data center reaches Azure through AWS
text: 'Live, after Task 3. Run the test "lan1 reaches app1 and azvm" and watch azvm–azgw: echo requests from 192.168.10.10, the data center''s lan1, arrive at azvm after crossing the data center''s tunnel, tgw-rt and an Azure tunnel. No one planned this path.'
live: {link: "azvm:eth1", filter: ICMP, label: "ICMP", color: "#e8590c", after: 3}
```

### What happened

The Predict: `azgw` learns two prefixes over each session, `10.20.0.0/16` with AS path `64512` and `192.168.10.0/24` with `64512 65010`, and installs both tunnels as next hops (`=` marks the second, equal path). `onprem1` gains `10.30.0.0/16`, and `lan1` reaches `azvm`: Azure and the data center now talk through AWS.

`azvm` still gets no answer from `app1`. `hub` sends Azure three prefixes, yet `azgw` counts two received: the third is `10.30.0.0/16` coming back with `65515` in its path, which BGP's loop check rejects (RFC 4271, section 9.1.2). The `?` is the origin "incomplete": `hub` redistributes the VPC's range instead of using a `network` statement.

<details class="deeper"><summary>Going deeper: whose timers win</summary>

`azgw` offers a hold time of 180 seconds, Azure's fixed value; this lab's AWS side offers 30, as `vpn-config` said. Each side announces its hold time as the session opens, and both use the smaller of the two (RFC 4271, section 4.2), so these sessions run on 30 seconds. Azure's FAQ asks the other side to match its 60 and 180 "as mismatched settings may result in BGP instability"; a real Azure gateway can't be configured otherwise.

Why two timers? BGP doesn't rely on the keepalives of the Transmission Control Protocol (TCP) to tell whether a peer is still there. Instead each side sends KEEPALIVE messages "often enough not to cause the Hold Timer to expire". The RFC suggests one third of the hold time as a reasonable maximum gap, and never more than one a second ([RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4)). Azure's 60 and 180 follow that ratio exactly. The trade-off: a longer hold time rides out a few lost keepalives, and a shorter one notices a dead path sooner, which Part 5 measures.

</details>

```quiz
question: "Kestrel doesn't want the data center to use AWS as its path to Azure. What could you change on the AWS side, given that a transit gateway can't filter on propagation?"
choices:
  - text: "Give vpn-azure and vpn-dc separate route tables: each with the VPC's range, neither propagating into the other's"
    correct: true
    why: "A VPN attachment hears the routes of the table it is associated with. With separate tables, Azure's and the data center's prefixes never meet."
  - text: "Add a prefix filter to vpn-azure's propagation"
    why: "AWS says you can't filter on advertised routes."
  - text: "Take vpn-dc's propagation away from tgw-rt"
    why: "Then tgw-rt loses 192.168.10.0/24, and the VPC can't reach the data center either."
```

## Part 4 — The route and the rules that no BGP session gives you

**Why.** Everything BGP can do is done: `tgw-rt` knows `10.30.0.0/16`, and Azure knows `10.20.0.0/16`. What stops `azvm` now lives in the VPC itself. Its route table, `rt-app`, sends only `192.168.0.0/16` to the transit gateway, so `app1`'s replies to `10.30.1.10` have no route. And `app1`'s security group, `app`, allows ping and port 80 only from `192.168.0.0/16`.

**How.** Three changes in `network.tf`, the file the VPC lives in: a route, and two rules, for the Internet Control Message Protocol (ICMP) that ping uses and for the Transmission Control Protocol (TCP) port 80 of the web service.

| Where | Add | Why |
|---|---|---|
| `aws_route_table.app` (`rt-app`) | a `route` block: `10.30.0.0/16` to the transit gateway | the way back to Azure |
| `aws_security_group.app` | an `ingress` block: ICMP from `10.30.0.0/16` | ping from `vnet-hub` |
| `aws_security_group.app` | an `ingress` block: TCP 80 from `10.30.0.0/16` | the web service from `vnet-hub` |

Security groups are stateful: a reply to an allowed connection goes out whatever the outbound rules say, so only inbound rules are needed (AWS, *Control traffic to your AWS resources using security groups*).

```show
title: One request, three tables
text: Step through azvm's request to app1 before and after Task 4.
simplifies: The TCP handshake and the reply are one arrow each; vrouter's route table and security group are drawn as two tables on one node.
stage:
  nodes:
    azvm: {at: [940, 160], kind: host, label: "azvm 10.30.1.10"}
    azgw: {at: [720, 160], kind: gateway, label: "azgw"}
    hub: {at: [480, 160], kind: router, label: "tgw-rt"}
    vrouter: {at: [250, 160], kind: router, label: "VPC router"}
    app1: {at: [50, 160], kind: server, label: "app1 10.20.1.10"}
  links: [azvm-azgw, {azgw-hub: "2 tunnels"}, hub-vrouter, vrouter-app1]
tables:
  "rt-app":
    columns: [destination, target]
    rows:
      - ["10.20.0.0/16", local]
      - ["192.168.0.0/16", "tgw"]
  "sg app, inbound":
    columns: [protocol, source]
    rows:
      - ["icmp", "192.168.0.0/16"]
      - ["tcp 80", "192.168.0.0/16"]
simulate:
  - caption: "Before Task 4: azvm's request crosses a tunnel and tgw-rt, and reaches the VPC router. app1's security group allows nothing from 10.30.0.0/16: dropped."
    send: [{path: [azvm, azgw, hub, vrouter], label: "GET from 10.30.1.10", color: "#1c7ed6"}, {from: vrouter, to: app1, label: "GET", color: "#c92a2a", drop: "security group"}]
  - caption: "Task 4 adds the route and the two rules in network.tf; tofu apply sends them to the API, and cloudsync applies them on vrouter."
    tables:
      "rt-app": {set: [["10.30.0.0/16", "tgw"]]}
      "sg app, inbound": {set: [["icmp", "10.30.0.0/16"], ["tcp 80", "10.30.0.0/16"]]}
  - caption: "The request passes the new rule and reaches app1."
    send: [{path: [azvm, azgw, hub, vrouter, app1], label: "GET from 10.30.1.10", color: "#1c7ed6"}]
  - caption: "app1's reply to 10.30.1.10 now matches rt-app's new route to the transit gateway, and tgw-rt sends it into one of Azure's tunnels."
    send: [{path: [app1, vrouter, hub, azgw, azvm], label: "hello from app1", color: "#2b8a3e"}]
```

**Predict.** Suppose you add only the two security group rules and not the route. What does `azvm`'s `curl` do, and where does its first packet's reply die?

**Task 4.** On `ctl`, edit `/root/cloud/network.tf`: in the route table `rt-app`, after its existing `route` block, add

```hcl
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
```

and in the security group `app`, before its `egress` block, add

```hcl
  ingress {
    description = "ping from the Azure vnet-hub"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  ingress {
    description = "the web service from the Azure vnet-hub"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/16"]
  }
```

Then apply it:

```bash on:ctl
cd /root/cloud && tofu apply
```

| Argument | What it says |
|---|---|
| `route { cidr_block }` | the destination: `vnet-hub`'s whole address space |
| `route { transit_gateway_id }` | the target: the VPC router hands those packets to the transit gateway, which looks them up in `tgw-rt` |
| `ingress { description }` | text the API keeps with the rule; AWS allows letters, digits, spaces and a short list of symbols, no apostrophe (AWS, *IpRange*) |
| `protocol` | `icmp`, or `tcp` for the web service |
| `from_port`, `to_port` | the port range, 80 to 80; for ICMP the type and code, `-1` for all |
| `cidr_blocks` | who may send: `vnet-hub`'s range |

`tofu apply` shows its plan and asks; type `yes`. Look at the result in the API, then from `azvm`:

```bash on:ctl
cloud-show rt
cloud-show sg
```

```bash on:azvm
curl -s -m 5 http://10.20.1.10/
ping -c 2 -W 1 10.20.1.10
traceroute -n -q1 -w1 10.20.1.10
```

```text
rtb-afe56f1cdfb6c9941 rt-app on vpc-940b3a669f4cad060, subnets: subnet-ad8bf3caa14ea0e72
  10.20.0.0/16       -> local (active)
  192.168.0.0/16     -> tgw-da43ee13c361e9944 (active)
  10.30.0.0/16       -> tgw-da43ee13c361e9944 (active)
sg-649488da383008b4e app on vpc-940b3a669f4cad060
  inbound  icmp -1--1 source 192.168.0.0/16, 10.30.0.0/16
  inbound  tcp 80-80 source 192.168.0.0/16, 10.30.0.0/16
  outbound all destination 0.0.0.0/0
hello from app1
2 packets transmitted, 2 received, 0% packet loss, time 1019ms
traceroute to 10.20.1.10 (10.20.1.10), 30 hops max, 60 byte packets
 1  10.30.1.1  0.347 ms
 2  169.254.21.1  0.281 ms
 3  *
 4  *
...
30  *
```

```show
title: azvm and app1, both ways
text: 'Live, after Task 4. Run the test "azvm reaches app1 (ping and the web page)" and watch azvm–azgw: azvm''s echo requests to 10.20.1.10 leave, and app1''s replies come back now that rt-app has a route to 10.30.0.0/16 and the security group admits ICMP.'
live: {link: "azvm:eth1", filter: ICMP, label: "ICMP", color: "#2b8a3e", after: 4}
```

### What happened

The Predict: with the rules but not the route, `azvm`'s request would reach `app1`, and `app1`'s reply to `10.30.1.10` would die at the VPC router, which had no route for it; `curl` would wait and give up. The trace shows the way: `azgw` (`10.30.1.1`), then `hub` at its end of tunnel 1, `169.254.21.1`; yours may show `169.254.22.1`, as Equal-Cost Multi-Path (ECMP) routing hashes each flow onto one tunnel. After that nothing answers (see below). `tofu plan` now prints "No changes", which is the second check.

<details class="deeper"><summary>Going deeper: why the trace stops after the tunnel</summary>

The VPC router here sends no reply to traceroute's expiring probes, and `app1`'s security group lets in ICMP and TCP port 80, not traceroute's User Datagram Protocol (UDP) probes.

</details>

```quiz
question: "Why does the security group rule name 10.30.0.0/16 and not the tunnel's inside range or Azure's public address?"
choices:
  - text: "The VPC sees the packet as azvm sent it: source 10.30.1.10. The tunnel's outside and inside addresses never reach the VPC"
    correct: true
    why: "ESP and the outside addresses end at the transit gateway, and the inside /30 is used only by the BGP sessions themselves."
  - text: "Security groups can't hold link-local addresses"
    why: "Whether they could doesn't matter: no packet from azvm carries one."
  - text: "Because the transit gateway translates the source to the VPC's range"
    why: "No translation happens anywhere on this path; that is what Kestrel's address plan avoids."
```

## Part 5 — One tunnel goes silent: how long until the clouds notice

**Why.** A tunnel can fail without anything going down: its path stops carrying packets while every interface stays up. Azure's FAQ says its VPN gateway doesn't support Bidirectional Forwarding Detection (BFD) on these connections, so here BGP's hold time decides how long a flow on the silent tunnel is lost.

**Why BFD exists, and what its absence costs.** BFD's specification, RFC 5880, describes the problem. Some media, Ethernet among them, give no hardware signal when a path fails. Networks then fall back on routing protocols' "relatively slow" hello mechanisms, whose detection times are "no better than a second", "far too long for some applications" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

The tunnel in this Part has the same problem: nothing goes down when packets stop arriving. Without BFD, the hold time is the only clock, and the lab's Runs show what it costs in lost pings.

**How.** Open **Experiments → Runs**. Each run silences tunnel 1's path 5 seconds in: `inet` drops everything between its outside addresses, `192.0.2.10` and `203.0.113.21`, with an `nftables` rule (family `inet`). Once a second it reads both ends' routes while `azvm` pings `app1` and `lan1` pings `azvm`; at 205 seconds it heals the path. One lever:

| Lever | Choices | What it changes |
|---|---|---|
| **Hold time hub offers azgw** | `30 s, this lab's AWS side` (the start) or `180 s, Azure's on both ends` | `neighbor … timers` for both Azure sessions in `hub`'s `tgw-rt`; the run resets each session so the two ends agree again |

| Tile | What it reads |
|---|---|
| **Hold time agreed** | tunnel 1's session on `hub` |
| **hub off tunnel 1 after**, **azgw off tunnel 1 after** | seconds from the silence to the first second each end's route no longer names tunnel 1's far end |
| **azvm's pings lost**, **lan1's pings lost** | one ping a second each, 1 s to answer |
| **Tunnel 1 back in use after the path** | from 205 s, until `azgw` routes into tunnel 1 again |

**Reset** puts back the 30-second hold time.

```show
title: A silent path, and the hold timer that notices it
text: Step through one tunnel's path going silent while both clouds still spread traffic over two tunnels.
simplifies: The Internet is one node; keepalives are drawn once, not every 10 seconds; the hold timer is drawn as a table, not to scale.
stage:
  nodes:
    hub: {at: [120, 180], kind: router, label: "hub, tgw-rt"}
    inet: {at: [440, 180], kind: cloud, label: "inet"}
    azgw: {at: [760, 180], kind: gateway, label: "azgw"}
  links: [{hub-inet: "2 tunnels"}, {inet-azgw: "2 tunnels"}]
tables:
  "tunnel 1's BGP session":
    columns: [end, last keepalive heard, hold time, state]
    rows:
      - [hub, "0 s ago", "30 s", Established]
      - [azgw, "0 s ago", "30 s", Established]
simulate:
  - caption: "Both tunnels carry keepalives every 10 seconds, the interval both ends agreed with the 30-second hold time. Each end routes vnet-hub's and vpc-app's ranges over both (ECMP)."
    send: [{path: [hub, inet, azgw], label: "keepalive t1", color: "#1c7ed6"}, {path: [azgw, inet, hub], label: "keepalive t2", color: "#2b8a3e", at: 0.6}]
  - caption: "inet starts dropping everything between 192.0.2.10 and 203.0.113.21. Every interface stays up: nothing on hub or azgw changes."
    send: [{path: [hub, inet], label: "ESP t1", color: "#c92a2a", drop: "path silent"}]
    ports: {inet:hub: {text: "t1 silent", tone: warn}}
  - caption: "Tunnel 2's keepalives still arrive. Tunnel 1's don't, and each end's timer for that session runs on. A flow hashed onto tunnel 1 is lost meanwhile."
    send: [{path: [azgw, inet, hub], label: "keepalive t2", color: "#2b8a3e"}]
    tables: {"tunnel 1's BGP session": {set: [[hub, "20 s ago", "30 s", Established], [azgw, "20 s ago", "30 s", Established]]}}
  - caption: "30 seconds after the last keepalive, each end declares tunnel 1's session dead and withdraws its routes: only tunnel 2 is left in both routes."
    tables: {"tunnel 1's BGP session": {set: [[hub, "30 s ago", "30 s", "Idle (hold timer expired)"], [azgw, "30 s ago", "30 s", "Idle (hold timer expired)"]]}}
  - caption: "With Azure's 180 seconds on both ends, the same silence costs up to six times as long before anything moves."
```

**Predict.** With the hold time at 30 seconds, about how long after the silence will each end stop using tunnel 1, and will the two ends move at the same moment? Will every ping flow lose packets? And with 180 seconds?

Press **Run** with the lever as it starts, and pin the result. Then set the lever to `180 s, Azure's on both ends` and run again.

In our test run, the same silence by hand, with the 30-second hold time. We printed each end's route to the other cloud every second (the silence began at Unix time `1798246200`):

| Route | Before | Changed to | When |
|---|---|---|---|
| `hub`, to `10.30.0.0/16` | via `169.254.21.2` and `169.254.22.2` | via `169.254.22.2` only | 15 s after the silence |
| `azgw`, to `10.20.0.0/16` | via `169.254.21.1` and `169.254.22.1` | via `169.254.22.1` only | at `1798246222`, 22 s after |

The two ping flows, `azvm` to `app1` and `lan1` to `azvm`:

```text
60 packets transmitted, 40 received, 33.3333% packet loss, time 60073ms
60 packets transmitted, 40 received, 33.3333% packet loss, time 60179ms
```

With the hold time at 180 seconds on both ends, tunnel 1's session on `hub` was still up 89 seconds into the same silence:

```text
  BGP state = Established, up for 00:01:29
  Hold time is 180 seconds, keepalive interval is 60 seconds
```

Trimmed: the commands, the route lines and `azvm`'s ping lines.

### What happened

The Predict: with 30 seconds, `hub` dropped tunnel 1 after 15 seconds and `azgw` after 22. Each end counts from the last keepalive *it* heard, so the two ends move at different moments, both within the hold time. Both flows lost 20 of 60 pings: each was hashed onto tunnel 1 in at least one direction; a flow on tunnel 2 loses nothing. With 180 seconds, nothing had moved after 89 seconds: a flow on tunnel 1 can be lost for three minutes. Your numbers will differ.

```quiz
question: "Azure's gateway always offers a hold time of 180 seconds; this lab's AWS side offers 30. Which hold time does tunnel 1's session use, and who decides?"
choices:
  - text: "30 seconds, on both ends: each side offers its hold time in its OPEN message, and both use the smaller"
    correct: true
    why: "RFC 4271, section 4.2: the hold time is the smaller of the configured one and the one received in the OPEN. Azure's 180 can't be changed, but it never forces a longer timer on a peer that offers less."
  - text: "180 seconds, because Azure's timers are fixed"
    why: "Fixed means Azure won't offer anything else; the session still takes the smaller offer."
  - text: "Each end uses its own: hub 30, azgw 180"
    why: "The hold time is agreed for the session; both ends then use the same value."
```

## The real cloud against what we built

| | Real AWS and Azure | This lab |
|---|---|---|
| Azure's VPN gateway | active-active: two instances, each with its own public address | instance 0 only, `azgw`, `192.0.2.10` |
| tunnels | four: two AWS VPN connections, one per Azure instance, two tunnels each | two: one VPN connection to instance 0 |
| Azure's configuration | a gateway with custom APIPA addresses, a local network gateway and a connection per AWS tunnel, in the portal or an API | strongSwan and FRR on `azgw`, by hand |
| inside ranges and keys | set in your code (`tunnel1_inside_cidr`, `tunnel1_preshared_key`, and the same for tunnel 2), or chosen by AWS | set in your code the same way; moto keeps them (with this lab's patch) and `cloudsync` builds the AWS end from them |
| the tunnels' outside addresses | chosen by AWS, shown in the downloaded configuration and in `tunnel1_address` | the lab's map: `203.0.113.21` and `.23`, which `vpn-config` prints; the state's `tunnel1_address` is a placeholder from moto |
| BGP timers | Azure fixed at 60 and 180 seconds; the session takes the smaller hold time | set on `azgw` to Azure's values; the AWS side offers 30, so the sessions run on 30 (Part 5) |
| a silent tunnel | noticed by BGP's hold time and each side's dead peer detection; no BFD on Azure's VPN connections | `inet` drops tunnel 1's packets in the Runs tab |
| Azure's routes in the subnet | system routes plus a route per learned prefix, next hop the virtual network gateway | `azgw`'s own routing table; `azvm`'s default route points at it |
| the Internet between the clouds | real distances and two providers' networks | one node, `inet`, with 1,500-byte links |

## One job, three clouds

Google's gateway is called high availability (HA) VPN.

| A VPN between clouds | AWS Site-to-Site VPN | Azure VPN Gateway | Google Cloud HA VPN |
|---|---|---|---|
| the gateway | virtual private gateway or transit gateway | route-based VPN gateway; active-active for more than one APIPA peer address | HA VPN gateway: two interfaces, each with its own external address |
| the other cloud as | a customer gateway: public address and AS | a local network gateway per remote tunnel: address, BGP peer address, AS | an external VPN gateway, with four interfaces for AWS's four tunnel addresses |
| tunnels | two per VPN connection | one connection per local network gateway | to AWS: four tunnels, two AWS customer gateways and VPN connections |
| routing | static or BGP; ECMP across tunnels only on a transit gateway | BGP on route-based gateways; supports BGP transit between peers | dynamic (BGP) only, through Cloud Router |
| inside addresses | a `/30` from `169.254.0.0/16`, seven blocks reserved; AWS takes the first | APIPA `169.254.21.0` to `169.254.22.255`; Azure takes the second with AWS | the BGP addresses from AWS's downloaded configuration |
| default AS | 64512 | 65515, reserved; 65517 to 65520 reserved too | Cloud Router: a private ASN you choose |
| BGP timers | | keepalive 60 s, hold 180 s, fixed | |
| IKE | IKEv1 or IKEv2 per tunnel | IKEv2 by default; IKEv1 on most current gateway sizes | IKEv1 and IKEv2; Google's AWS guide says use IKEv2 |

Empty cells: the pages in Reference don't state it.

## Summary

- Each cloud treats the other's gateway as a customer's router. On AWS that is a customer gateway and a VPN connection; on Azure it is a local network gateway and a connection for each AWS tunnel.
- You choose the tunnels' inside ranges yourself, from the part of 169.254.0.0/16 that Azure accepts. AWS takes the first address of each range and Azure the second.
- You built both of Azure's tunnels by hand, each with its own interface, interface ID and key, so a wrong key breaks only its own tunnel.
- A VPN attachment writes the routes it learns into the tables it propagates to, and advertises the routes of the table it is associated with. With one shared table, the data center and Azure reached each other through AWS, a path nobody planned.
- BGP fills the transit gateway's route table, not the VPC's. The application answered Azure only after you added a route to the VPC's table and two rules to its security group.
- When a path goes silent and no interface goes down, BGP's hold time decides how long traffic is lost. Both ends use the smaller of the two hold times offered.
- In the test run with a 30-second hold time, the two ends left the silent tunnel after 15 and 22 seconds; with 180 seconds, nothing had moved after 89.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Customer gateway | the AWS object that holds the other end's public address and AS | Concepts for this lab |
| Local network gateway | the Azure object that holds an AWS tunnel's outside address, BGP address and AS | Concepts for this lab |
| Inside address | the link-local address at each end of a tunnel, between which BGP runs | Concepts for this lab |
| Propagation | installs the routes an attachment brings into a transit gateway route table | Concepts for this lab |
| Association | the route table an attachment uses, whose routes a VPN attachment advertises over BGP | Concepts for this lab |
| Security group | a set of allow rules; anything no rule allows is dropped | Concepts for this lab |
| XFRM interface | Linux's route-based tunnel: what is routed into it is encrypted with the SAs that carry its interface ID | Part 2 — Azure's two tunnels, by hand |
| Security association (SA) | the agreed keys and algorithms that protect a tunnel's traffic | Part 2 — Azure's two tunnels, by hand |
| Hold time | how long a BGP session survives without hearing from its peer; the smaller of the two offers is used | Part 5 — One tunnel goes silent: how long until the clouds notice |
| BFD | the failure detection protocol Azure's VPN gateway doesn't support on these connections | Part 5 — One tunnel goes silent: how long until the clouds notice |

## Verify

```console
labctl check cloud-multicloud-net-cloud-to-cloud
```

## Security lens

- **Four keys, two consoles.** Every tunnel has its own pre-shared key, typed into AWS and into Azure. Here they sit in plain text in `vpn-azure.tf` and in the state file. In production generate them, keep them in a secret store both teams' code reads, and rotate them.
- **Transit you didn't plan.** The moment Azure's VPN joined `tgw-rt`, the data center and Azure could reach each other through AWS. If Kestrel didn't want that, it is a path no firewall rule knew about: decide the route tables first.
- **What the other cloud may announce.** Azure's gateway also announces what its other peers give it; a more specific prefix would pull Kestrel's own traffic into Azure. Watch what each side learns.
- **Narrow rules.** Task 4 opens ping and port 80 to `vnet-hub`'s `/16`, not to `0.0.0.0/0`. When the analytics service lives in one subnet, `10.30.1.0/24` is narrower still.
- **The exposed end.** `azgw` answers IKE on a public address. On a gateway you run, accept UDP ports 500 and 4500 and ESP only from the other cloud's tunnel addresses.

## Further consideration

1. Add instance 1 of Azure's gateway: what would you write in OpenTofu (a second customer gateway and VPN connection), which inside ranges would its tunnels get from Microsoft's table, and how many next hops would `tgw-rt` then have for `10.30.0.0/16`?
2. Part 5 measured a silent tunnel with both hold times. Dead peer detection (DPD) also watches each tunnel, every 10 seconds on `azgw`. Why didn't it move traffic sooner here, and what would a tunnel interface that goes down with its IKE SA change? (`cloud-hybrid-dc-vpn-failover` builds one on the data center's side.)
3. Sketch the transit gateway route tables that let both the data center and Azure reach `vpc-app`, but not each other. Which associations and propagations does each attachment need?

## Reference

- [Microsoft Learn, *Configure a BGP-enabled connection between Azure and AWS*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-howto-aws-bgp): active-active, the four-tunnel design, two customer gateways and VPN connections on AWS, four local network gateways and connections on Azure, the APIPA table, AWS first address and Azure second, one custom APIPA on active-passive, the inside IPv4 CIDR and "Choose a secure key" for each AWS tunnel, local network gateway and connection settings (Introduction, Concepts, Parts 1–3, comparison)
- [Microsoft Learn, *Azure VPN Gateway FAQ*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-vpn-faq): default ASN 65515, reserved ASNs, BGP keepalive 60 s and hold 180 s fixed, what the gateway advertises, BGP transit, 4,000 prefixes, IKEv1 and IKEv2, no BFD (Concepts, Parts 3 and 5, comparison, Security lens)
- [AWS, *VpnTunnelOptionsSpecification*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_VpnTunnelOptionsSpecification.html): `TunnelInsideCidr` a `/30` from `169.254.0.0/16` and its seven reserved blocks, `PreSharedKey` rules, IKE versions (Concepts, Part 1, comparison, Security lens)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): propagation of BGP routes from a VPN attachment, the associated route table advertised to the customer gateway, no filtering on advertised routes, ECMP for VPN attachments (Concepts, Part 3)
- [AWS, *Manage subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/WorkWithRouteTables.html): route propagation into VPC route tables from a virtual private gateway only (Concepts, Part 4)
- [AWS, *Control traffic to your AWS resources using security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html): allow rules only, stateful (Concepts, Part 4)
- [AWS, *IpRange*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_IpRange.html): the characters a rule's description may hold (Part 4)
- [AWS, *CreateCustomerGateway*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_CreateCustomerGateway.html): the outside address, the BGP ASN, `ipsec.1` as the only type (Part 1)
- [AWS, *How AWS Site-to-Site VPN works*](https://docs.aws.amazon.com/vpn/latest/s2svpn/how_it_works.html): customer gateway, VPN connection, transit gateway; default ASN 64512 (Concepts, comparison)
- [AWS, *Best practices for a customer gateway device*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-best-practice.html): disabling IKE unique IDs, inconsistent Phase 2 states (Part 2)
- [Terraform AWS provider, *aws_vpn_connection*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpn_connection.html.markdown): `transit_gateway_attachment_id`, `tunnel1_inside_cidr`, `tunnel1_preshared_key`, `static_routes_only` default `false` (Part 1, real cloud table)
- [moto source, `vpn_connections.py`](https://github.com/getmoto/moto/blob/master/moto/ec2/models/vpn_connections.py): upstream moto keeps no tunnel options and has one fixed customer gateway configuration; this lab's image patches both (`images/auto/moto-patches/20-vpn-tunnel-options.patch`) (Concepts, real cloud table)
- [Microsoft Learn, *Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): system routes, a route per BGP-learned prefix with next hop the virtual network gateway (real cloud table)
- [Google Cloud, *Connect HA VPN to AWS peer gateways*](https://docs.cloud.google.com/network-connectivity/docs/vpn/how-to/connect-ha-vpn-aws-peer-gateway): four tunnels, two AWS customer gateways and VPN connections, an external VPN gateway with four interfaces, BGP addresses from AWS's configuration, ECMP only on a transit gateway, use IKEv2 (Introduction, comparison, Further consideration)
- [Google Cloud, *Cloud VPN overview*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/overview): HA VPN two interfaces and external addresses, dynamic routing only, IKEv1 and IKEv2 (comparison)
- [Google Cloud, *Create a Cloud Router*](https://docs.cloud.google.com/network-connectivity/docs/router/how-to/creating-routers): private ASN ranges (comparison)
- [strongSwan, *swanctl.conf*](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `if_id_in`/`if_id_out`, `start_action`, `dpd_delay`, `dpd_action`, `keyingtries` (Part 2); [*Route-based VPNs*](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html): XFRM interfaces and `install_routes` (Part 2)
- [FRR documentation, BGP](https://docs.frrouting.org/en/latest/bgp.html): `ebgp-requires-policy` and the RFC 8212 default, `neighbor … timers`, the BGP summary (Part 3)
- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html) (IPv4 link-local addresses, `169.254.0.0/16`), [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) (BGP-4: the smaller hold time wins, section 4.2; the hold timer, section 10; AS path loop detection, section 9.1.2), [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html) (J. Mauch, J. Snijders, G. Hankins, July 2017: default eBGP route propagation behavior without policies, and why, section 1), [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html) (IKEv2) (Introduction, Concepts, Parts 2–3)
- [RFC 4306](https://www.rfc-editor.org/rfc/rfc4306.html) (C. Kaufman, ed., December 2005), §1 and Appendix A: why a key exchange protocol, IKEv2 replacing RFCs 2407–2409, and its goals (Introduction, Concepts); [RFC 2409](https://www.rfc-editor.org/rfc/rfc2409.html) (D. Harkins, D. Carrel, November 1998): IKE version 1 (Concepts)
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): KEEPALIVE messages instead of TCP keepalives, one third of the hold time (Part 3)
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) (D. Katz, D. Ward, June 2010): the problem BFD was designed to solve, slow hello-based detection (Part 5)

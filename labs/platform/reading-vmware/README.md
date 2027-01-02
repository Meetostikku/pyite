# VMware vSphere and NSX networking

## Introduction

**What it is.** In a large share of enterprise data centers, the first "switch" a server's packet meets isn't a box in a rack. It's software inside a VMware ESXi hypervisor, forwarding between virtual machines (VMs) and a handful of physical Network Interface Cards (NICs). When an application team says "the network is slow", the problem is as likely to be a teaming policy or a port group's Virtual LAN (VLAN) setting on the host as a router in the core. A network engineer who can read a vSphere host's switching configuration can settle those arguments in minutes.

**The problem: why the first switch moved into software.** A physical server that runs one application often has capacity to spare, but putting two applications on one operating system means they share its failures, its patches and its settings. Virtualization offers a way out: several complete operating systems on one machine, each believing it has the hardware to itself. Mainframes did this long before PCs, using a method called **trap-and-emulate**. The guest runs directly on the processor with reduced privilege, and whenever it touches something privileged, the processor stops it and lets the hypervisor act on its behalf.

**Where it came from.** The PC's x86 processor broke that method. Some of its privileged instructions don't stop when run without privilege; they quietly do something else, so the hypervisor never learns the guest tried ([Agesen and others, 2010, §3](https://web.mit.edu/6.033/2012/wwwdocs/papers/agesen.pdf)). In 1998 the x86 was generally considered impossible to virtualize ([Agesen and others, 2010, §3](https://web.mit.edu/6.033/2012/wwwdocs/papers/agesen.pdf)). Diane Greene, Mendel Rosenblum, Scott Devine, Edward Wang and Edouard Bugnion started VMware that year ([TechTarget](https://www.techtarget.com/searchvmware/feature/Tracking-VMwares-expansion-from-humble-beginnings)). VMware's answer was **binary translation**: rewriting the troublesome guest code into safe code as it runs. Later processors added built-in support for virtualization; Intel began shipping processors with it in 2005.

**What it means for the network.** For the network, the consequence is simple. Once one server holds many virtual machines, they need to reach each other and the outside world through a few shared network cards. Something must decide which frame goes where, and that is a switch's job. Doing it in the hypervisor means two VMs on one host can talk without using a cable at all. The cost (the lesson's own reasoning) is that part of your network now runs on the server team's machines, uses the host's processor, and can't be seen from the physical switches.

**Where NSX came from.** The 2014 paper behind the overlay section, below, describes the Network Virtualization Platform (NVP). It came from Nicira, whose platform VMware announced in July 2012 it would buy ([Data Center Knowledge, July 23, 2012](https://www.datacenterknowledge.com/next-gen-data-centers/vmware-buys-nicira-in-1-2-billion-embrace-of-sdn)). Martin Casado was a co-founder with his doctoral advisors, Nick McKeown of Stanford and Scott Shenker of Berkeley, and the company set up shop in Palo Alto in 2007 ([Computerworld, 2012](https://www.computerworld.com/article/1423949/nicira-a-classic-silicon-valley-story-complete-with-big-payday.html)).

**Where this reading fits.** This reading builds on the Linux bridge from `hostnet-linux-namespaces`: a vSphere switch does the same job, with different rules. It then adds VMware NSX, which builds an overlay network across hosts with Geneve tunnels, a router present on every host and a firewall on every virtual NIC. PYITE can't run ESXi inside its Linux virtual machine, so this is a reading; the facts come from Broadcom's vSphere and NSX documentation, named in the Reference list, and command output is described rather than pasted. It is the second of three readings in the module "OS and platform networking". `platform-reading-windows`, the first, maps a host's own stack onto Linux and ends with the Hyper-V switch; this one follows a hypervisor switch into a whole data center. `platform-reading-macos` comes next.

## Before you start

This lesson assumes these ideas from earlier ones:

- The lesson on Linux namespaces and bridges: a bridge that filters by VLAN, its forwarding table, and separate network stacks on one host.
- The switching lessons on VLANs and link aggregation: access ports, 802.1Q trunks, Link Aggregation Control Protocol (LACP), and why a loop needs Spanning Tree.
- The reading on Virtual Extensible LAN (VXLAN) and Ethernet Virtual Private Network (EVPN) at Layer 2: a tunnel endpoint, a network identifier, and an outer header around a frame.

## Concepts for this lesson

- **ESXi** is VMware's bare-metal hypervisor: a small operating system whose kernel (the VMkernel) runs VMs and does their networking. **vCenter Server** is the management system that controls many ESXi hosts as a cluster. **vSphere** is the product name for the two together.
- **Physical uplinks** are the host's real NICs, named `vmnic0`, `vmnic1` and so on. A virtual switch uses them to reach the physical network.
- **A virtual switch (vSwitch)** connects VM virtual NICs and host services to uplinks. Think of it as the Linux bridge `br0` with the physical NICs as bridge ports, plus policies.
- **A port group** is a named template for switch ports: VLAN, security, teaming and shaping settings. A VM's virtual NIC is "connected to port group `web-vlan10`", never to a VLAN directly. On Linux, the nearest thing is a set of bridge ports that all share the same `bridge vlan` settings.
- **A VMkernel port** (`vmk0`, `vmk1`…) is an interface for the hypervisor's own traffic (management, storage, and live migration, which VMware calls **vMotion**), like a host address on a Linux bridge. Each one has its own Internet Protocol (IP) address and belongs to a Transmission Control Protocol/Internet Protocol (TCP/IP) stack, described below.
- **Overlay** means VM frames are carried inside tunnels across a routed physical network, so VMs can share a Layer 2 segment that the physical network knows nothing about. You met the idea with Virtual Extensible LAN (VXLAN) in `dc-reading-vxlan-evpn-l2`; VMware NSX uses Geneve (Generic Network Virtualization Encapsulation) instead.

## Standard and distributed switches

vSphere has two kinds of virtual switch, and the difference is about *management*, not forwarding.

A **vSphere Standard Switch** lives on one host and is configured on that host. If you have 32 hosts, you configure 32 standard switches, and if one of them has port group `web` on VLAN 10 while another has VLAN 11, live migration of a VM between them quietly breaks its network.

A **vSphere Distributed Switch** is configured once in vCenter and pushed to every host that joins it. Each host still forwards locally (its "host proxy switch" holds a copy of the configuration), so if vCenter goes down, traffic keeps flowing; you just can't change the configuration until it returns. The distributed switch adds features the standard switch lacks, among them Link Aggregation Control Protocol (LACP), port mirroring, NetFlow export, private VLANs, inbound traffic shaping, Network I/O Control (bandwidth shares per traffic type) and the "Route based on physical NIC load" teaming policy.

The reason this works is a deliberate split. VMware's documentation separates the **management plane**, which lives in vCenter and is where you make changes, from the **data plane**, which switches, filters and tags packets and stays on each host ([vSphere 8.0, *vSphere Distributed Switches*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/basic-networking-with-vnetwork-distributed-switches.html)).

In this lesson's own reasoning, you gain one place to configure many hosts, without making that place a single point of failure for traffic, and you pay with a wider reach for mistakes: a wrong setting on a standard switch hurts one host, while the same mistake on a distributed port group reaches every host at once.

```show
title: A distributed switch keeps forwarding without vCenter
text: vCenter pushes one distributed switch configuration to two ESXi hosts, then goes offline.
simplifies: Two hosts and one port group; the host proxy switch is drawn as each host's vSwitch.
stage:
  nodes:
    vc: {at: [500, 60], kind: host, label: vCenter}
    sw1: {at: [250, 220], kind: switch, label: host 1 proxy switch}
    sw2: {at: [750, 220], kind: switch, label: host 2 proxy switch}
    web1: {at: [250, 380], kind: host, label: VM web1}
    web2: {at: [750, 380], kind: host, label: VM web2}
    tor: {at: [500, 300], kind: switch, label: physical switch}
  links: [vc-sw1, vc-sw2, sw1-web1, sw2-web2, sw1-tor, sw2-tor]
simulate:
  - caption: vCenter pushes the port group web (VLAN 10) once, and both hosts store an identical copy.
    send: [{from: vc, to: sw1, label: "dvs config: web=VLAN 10", color: "#1c7ed6"}, {from: vc, to: sw2, label: "dvs config: web=VLAN 10", color: "#1c7ed6"}]
  - caption: vCenter goes offline. The management link is down, but each host still holds its copy.
    links: {vc:sw1: down, vc:sw2: down}
  - caption: Traffic between web1 and web2 keeps flowing, because each host forwards locally with its stored configuration. Only changes have to wait.
    send: [{path: [web1, sw1, tor, sw2, web2], label: VLAN 10, color: "#e8590c"}]
```

```mermaid
flowchart TB
  VC["vCenter<br/>distributed switch config"] -.-> H1
  VC -.-> H2
  subgraph H1["ESXi host 1"]
    VM1["VM web1"] --> PG1["port group web<br/>VLAN 10"]
    VMK1["vmk0 mgmt"] --> PG1M["port group mgmt"]
    PG1 --> U1["uplinks vmnic0, vmnic1"]
    PG1M --> U1
  end
  subgraph H2["ESXi host 2"]
    VM2["VM web2"] --> PG2["port group web<br/>VLAN 10"]
    PG2 --> U2["uplinks vmnic0, vmnic1"]
  end
  U1 --> SW["physical switches<br/>(802.1Q trunks)"]
  U2 --> SW
```

Both kinds of vSwitch differ from a physical switch and the Linux bridge in three ways that matter:

1. **No Spanning Tree Protocol (STP).** A vSwitch never forwards a frame that arrived on one uplink out of another uplink. That rule alone makes a loop through the host impossible, so it neither runs nor needs STP. Configure the physical switch ports facing ESXi as edge ports (PortFast) so they forward immediately.
2. **It knows its VMs' addresses.** A vSwitch knows the Media Access Control (MAC) address of every virtual NIC from the VM's configuration, so it doesn't learn VM addresses by flooding the way the Linux bridge's Forwarding Database (FDB) does.
3. **Security policies per port group.** Three settings control what a VM may do:
   - **Promiscuous mode**: may the VM see frames not addressed to it?
   - **MAC address changes**: may the guest change its own MAC and still receive?
   - **Forged transmits**: may the guest send frames with a source MAC other than its configured one?

   Distributed port groups default all three to Reject; check your version's defaults for standard switches. Nested hypervisors (a hypervisor running inside a VM) and some load balancers need them relaxed, or the newer MAC learning policy on the distributed switch.

The first two differences have the same root, in this lesson's own reading. A physical switch is plugged into the unknown: any port may lead to another switch, so it must learn addresses by watching traffic and must run a protocol to find loops. A vSwitch knows more. The hypervisor created every virtual NIC, so it already knows their addresses, and the only ports that lead elsewhere are the uplinks.

That knowledge lets a simple rule replace a protocol, and all uplinks can carry traffic, because none is ever blocked by STP ([Pepelnjak, 2010](https://blog.ipspace.net/2010/11/vmware-virtual-switch-no-need-for-stp/)). One limit, again the lesson's own reasoning: a guest that bridges two of its own virtual NICs together. The vSwitch's rule covers its uplinks, not what happens inside a VM.

The third difference exists because a guest's administrator isn't always the host's administrator. VMware states the purpose of the security policy as protection against MAC address impersonation and unwanted port scanning ([vSphere 8.0, *Security Policy*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/networking-policies/security-policy.html)). VMware's vSphere Security guide says the guest isn't told when a forged transmit is refused ([vSphere 7.0, *Forged Transmits*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/7-0/vsphere-security/securing-vsphere-networking/securing-vsphere-standard-switches/forged-transmissions.html)), so from the guest the failure looks like packet loss, not like a policy.

<details class="deeper"><summary>Going deeper: how a vSwitch decides where a frame goes</summary>

A vSwitch's forwarding table is built from configuration, not from traffic. When a VM powers on, the host registers each virtual NIC's MAC address on its virtual port. A frame from a VM is then handled in this order:

1. **Security policy at ingress.** If Forged transmits is Reject and the source MAC isn't the virtual NIC's own, the frame is dropped here, silently.
2. **Destination lookup.** If the destination MAC belongs to a virtual port on the same vSwitch and port group VLAN, the frame is delivered locally and never touches an uplink.
3. **Uplink choice.** Any other unicast destination goes out one uplink, picked by the teaming policy. The vSwitch doesn't need to know where the destination is; the physical network does.
4. **Broadcast and multicast** go to the local virtual ports in the same VLAN and out *one* uplink, chosen by the teaming policy like a unicast frame, not flooded out every uplink.

A frame arriving on an uplink goes only to virtual ports, never to another uplink (split horizon). Unknown unicast arriving on an uplink (a destination MAC the host doesn't own) is dropped rather than flooded, and a frame arriving on an uplink with one of the host's own VM MACs as its source is dropped too, because it can only be a copy the physical network flooded back. This description of the standard vSwitch comes from a 2010 analysis by Ivan Pepelnjak (see Reference); check your version's documentation before relying on the details.

That rule is why the Promiscuous mode, MAC changes and Forged transmits settings matter for nested labs: a nested ESXi or a container host inside a VM uses MAC addresses the outer host never registered, so replies addressed to them arrive as unknown unicast. The distributed switch's **MAC learning** policy, configurable since vSphere 6.7 (through the vSphere application programming interface, API, at first), solves this properly: the port learns extra source MACs as a physical switch port would, without making the VM promiscuous.

vSphere 8 documents a per-port limit (default and maximum 4096 learned addresses), a choice of dropping or accepting frames from new MACs once the limit is reached, and a separate unknown unicast flooding setting.

</details>

```show
title: Why a vSwitch can't make a loop
text: A broadcast enters an ESXi host on one uplink of a two-uplink vSwitch.
simplifies: One host, two uplinks to two connected physical switches, one VM.
stage:
  nodes:
    tor1: {at: [250, 60], kind: switch, label: physical switch A}
    tor2: {at: [750, 60], kind: switch, label: physical switch B}
    vsw: {at: [500, 240], kind: switch, label: vSwitch}
    vm: {at: [500, 400], kind: host, label: VM web1}
  links:
    - tor1-tor2
    - {a: tor1, b: vsw, label: vmnic0}
    - {a: tor2, b: vsw, label: vmnic1}
    - vsw-vm
simulate:
  - caption: A broadcast arrives at ingress uplink vmnic0, the link with switch A.
    send: [{from: tor1, to: vsw, label: ARP broadcast, color: "#1c7ed6"}]
  - caption: The vSwitch delivers it to its VMs but never out of vmnic1. A frame that entered on an uplink never leaves on another uplink, so the loop A, host, B can't form and no STP is needed.
    send: [{from: vsw, to: vm, label: ARP broadcast, color: "#1c7ed6"}]
    ports: {vsw:tor2: {text: "uplink → uplink: never", tone: bad}}
```

```quiz
question: "vCenter is down for an hour. What happens to VMs on a distributed switch?"
choices:
  - text: "They keep forwarding normally; you just can't change the switch configuration"
    correct: true
    why: "Each host's proxy switch holds a copy and forwards locally."
  - text: "They lose network access until vCenter returns"
    why: "vCenter is the management plane, not in the forwarding path."
  - text: "They fall back to a standard switch automatically"
    why: "Nothing converts the switch; the distributed switch keeps running on each host."
```

```quiz
question: "Why should the physical switch ports facing ESXi be edge ports (PortFast)?"
choices:
  - text: "The vSwitch runs no STP and can't loop, so waiting through STP listening and learning only delays traffic"
    correct: true
    why: "A vSwitch never forwards uplink to uplink, so the port is safe to forward at once."
  - text: "The vSwitch runs Rapid STP and needs the switch to agree"
    why: "A vSwitch runs no STP at all."
  - text: "Edge ports allow IP hash teaming"
    why: "IP hash teaming needs the physical ports bundled (see NIC teaming); PortFast is about STP timing."
```

```quiz
question: "A guest runs a nested hypervisor whose own VMs send frames with their own source MACs. Which port group setting decides whether those frames leave the host?"
choices:
  - text: "Forged transmits"
    correct: true
    why: "It controls frames whose source MAC differs from the virtual NIC's MAC."
  - text: "Promiscuous mode"
    why: "That controls what the VM may receive, not send."
  - text: "MAC address changes"
    why: "That controls receive after the guest changes its own MAC."
```

## Port groups and VLAN tagging

The VLAN setting on a port group decides who adds and removes the Institute of Electrical and Electronics Engineers (IEEE) 802.1Q tag. There are three patterns, and each needs a matching physical switch configuration:

| Port group VLAN setting | Who tags | Physical switch port | Linux bridge equivalent (`hostnet-linux-namespaces`) |
|---|---|---|---|
| None (VLAN ID 0 on a standard switch) | The physical switch: frames leave the host untagged | Access port in one VLAN | Bridge port with no VLAN filtering |
| A VLAN ID, 1–4094 | The vSwitch adds the tag on egress via the uplink and strips it before delivery to the VM | Trunk carrying that VLAN | `bridge vlan add dev vethX vid 10 pvid untagged` |
| Trunk (VLAN ID 4095 on a standard switch; "VLAN trunking" with a range on a distributed switch) | The guest OS tags its own frames | Trunk carrying the VLANs | Bridge port with several tagged VLANs |

The question behind the table is who should be trusted to know about VLANs (the lesson's own reasoning, not a vendor statement). If the physical switch tags, every VLAN needs its own cable or port, which wastes the few NICs a host has. If the guest tags, one VM can reach many VLANs, which suits a virtual router or firewall but puts the network's separation in the guest's hands.

If the vSwitch tags, a handful of uplinks carry every VLAN and the guest never knows. The price is that the VLAN list now exists in two places, on the port group and on the physical trunk, often run by two different teams.

The middle row is by far the most common: the uplinks are 802.1Q trunks, and each port group picks one VLAN. A frequent misconfiguration is a port group on VLAN 20 while the physical trunk only allows VLANs 10–19. VMs on that port group can talk to each other on the same host (the vSwitch forwards locally) but not to anything beyond it. The distributed switch's **health check** feature detects exactly this mismatch, and also Maximum Transmission Unit (MTU) mismatches, by sending probe frames on each VLAN.

```show
title: A port group VLAN the trunk doesn't allow
text: Port group app is on VLAN 20, but the physical trunk allows only VLANs 10–19.
simplifies: Two hosts, one trunk each; the VM names are examples.
stage:
  nodes:
    tor: {at: [500, 60], kind: switch, label: "trunk allows 10-19"}
    sw1: {at: [250, 220], kind: switch, label: host 1 vSwitch}
    sw2: {at: [750, 220], kind: switch, label: host 2 vSwitch}
    a1: {at: [150, 380], kind: host, label: VM app1}
    a2: {at: [350, 380], kind: host, label: VM app2}
    a3: {at: [750, 380], kind: host, label: VM app3}
  links: [tor-sw1, tor-sw2, sw1-a1, sw1-a2, sw2-a3]
simulate:
  - caption: app1 and app2 sit on the same host, so the vSwitch forwards between them directly. The physical switch is never involved.
    send: [{path: [a1, sw1, a2], label: untagged, color: "#e8590c"}]
  - caption: For app3 on host 2, the vSwitch adds tag 20 at egress uplink. The physical switch drops it, because VLAN 20 isn't allowed on that trunk.
    send: [{path: [a1, sw1, tor], label: "802.1Q tag 20", color: "#e8590c", drop: VLAN 20 not allowed, pdu: {proto: 802.1Q frame, VLAN ID: 20, Src MAC: app1, Dst MAC: app3}}]
  - caption: So the VMs work on one host and fail across hosts, which looks like a vMotion problem but is a trunk list problem.
    ports: {tor:sw1: {text: "allowed 10-19", tone: bad}}
```

```quiz
question: "A port group has VLAN ID 10. Where is the 802.1Q tag added for a VM's outgoing frame?"
choices:
  - text: "By the vSwitch, at egress on the uplink"
    correct: true
    why: "The vSwitch tags on the uplink and strips the tag before delivery to the VM."
  - text: "By the guest OS"
    why: "That's the trunk pattern (VLAN 4095 or a trunk range)."
  - text: "By the physical switch"
    why: "That's the VLAN 0 pattern, with an access port."
```

```quiz
question: "VMs on a port group reach each other only when they share a host. What's the likely cause?"
choices:
  - text: "The port group's VLAN isn't allowed on the physical trunk"
    correct: true
    why: "Same-host traffic never touches the trunk, so only cross-host traffic fails."
  - text: "Promiscuous mode is off"
    why: "Normal unicast between VMs doesn't need promiscuous mode."
  - text: "STP is blocking an uplink"
    why: "A vSwitch runs no STP."
```

## VMkernel ports and TCP/IP stacks

VMs aren't the only things that need the network. The hypervisor itself has traffic: management (the host client and vCenter talking to the host), vMotion (live migration, which copies a running VM's memory between hosts), storage (Internet Small Computer Systems Interface (iSCSI), network file shares, vSAN, Non-Volatile Memory Express (NVMe) over TCP), Fault Tolerance logging and replication. Each runs over a **VMkernel adapter**, `vmk0` through `vmkN`, attached to a port group with its own IP address. When you create one, you tick which services it carries.

Live migration shows why the hypervisor needs a network of its own. The method is to copy the VM's memory to the new host while the VM keeps running, copy again whatever changed in the meantime, and repeat until so little is left that a very short pause can finish the job.

Because the virtual NIC has its own MAC address, separate from the physical card's, the VM keeps its connections as long as both hosts are on the same subnet ([Nelson, Lim and Hutchins, 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/short_papers/nelson/nelson_html/)). The benefit is maintenance without downtime. The cost, in this lesson's own reasoning, is a burst of traffic about the size of the VM's memory or more, so it is often kept on its own network.

<details class="deeper"><summary>Going deeper: where live migration came from</summary>

**Live migration.** Michael Nelson, Beng-Hong Lim and Greg Hutchins of VMware described the method in 2005 ([Nelson, Lim and Hutchins, 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/short_papers/nelson/nelson_html/)).

</details>

VMkernel adapters also belong to a **TCP/IP stack**: `defaultTcpipStack`, `vmotion`, `vSphereProvisioning`, or custom stacks. Each stack can have its own default gateway and routes; VMware describes the vMotion stack as better isolation for vMotion traffic and the provisioning stack as a way to isolate traffic on a separate gateway ([vSphere 8.0, *VMkernel Networking Layer*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/setting-up-vmkernel-networking/the-vmkernel-networking-layer.html)).

That solves the problem of a host with one default gateway but several networks: vMotion traffic on its own stack can have its own gateway and cross a routed network without bending the management network's routing. It is the same idea as a Virtual Routing and Forwarding (VRF) instance or a network namespace in `hostnet-linux-namespaces`.

A separate stack isn't free of surprises. Once a host has an adapter on the vMotion stack, vMotion uses only that stack, and adapters on the default stack no longer serve it ([vSphere 8.0, *VMkernel Networking Layer*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/setting-up-vmkernel-networking/the-vmkernel-networking-layer.html)). The lesson's own inference: a host that was half converted can look correctly configured and still fail to migrate.

The standard test of a VMkernel network is `vmkping`, which pings with the VMkernel's stack rather than through a VM. Two options make it useful: `-I vmk1` chooses the egress interface, and `-d -s 8972` sends a full 9,000-byte packet with Don't Fragment set (8,972 bytes of payload plus 8 bytes of Internet Control Message Protocol (ICMP) header plus 20 bytes of IP header), which proves that jumbo frames really work end to end.

A vMotion network configured for an MTU of 9,000 on the host but 1,500 on one physical switch passes ordinary pings and fails this one.

```show
title: vmkping proves the jumbo path for vMotion
text: Host 1's vMotion interface vmk1 tests jumbo frames across the vMotion network, where one physical switch port still has MTU 1500.
simplifies: One switch in the path; addresses are examples.
stage:
  nodes:
    h1: {at: [120, 200], kind: host, label: "host 1 vmk1 (9000)"}
    tor: {at: [500, 200], kind: switch, label: "switch port MTU 1500"}
    h2: {at: [880, 200], kind: host, label: "host 2 vmk1 (9000)"}
  links: [h1-tor, tor-h2]
simulate:
  - caption: An ordinary vmkping -I vmk1 is small, so it passes, and the network looks fine.
    send: [{path: [h1, tor, h2], label: 64-byte ping, color: "#e8590c"}, {path: [h2, tor, h1], label: reply, color: "#c2255c", at: 0.5}]
  - caption: vmkping -I vmk1 -d -s 8972 sends a 9,000-byte packet with Don't Fragment set. The 1500-byte port can't carry it and can't fragment it, so it's dropped.
    send: [{from: h1, to: tor, label: "9000 bytes, DF", color: "#e8590c", drop: exceeds MTU 1500, pdu: {proto: ICMP echo, Size: 9000 bytes, DF: set, Egress: vmk1}}]
  - caption: That is how vMotion stalls while pings work. Fix the MTU on every hop of the path.
    ports: {tor:h1: {text: MTU 1500, tone: bad}}
```

```quiz
question: "Why does ESXi give vMotion its own TCP/IP stack?"
choices:
  - text: "So vMotion traffic can have its own default gateway and routing table, separate from management"
    correct: true
    why: "Each stack has its own routes, gateway and ARP table."
  - text: "To encrypt vMotion traffic"
    why: "Stacks separate routing, not encryption."
  - text: "Because VMs share the vMotion stack"
    why: "VMkernel stacks are for the hypervisor's traffic, not VMs."
```

```quiz
question: "Why is 8972 the payload size for a 9,000-byte jumbo test?"
choices:
  - text: "8,972 bytes plus 8 bytes of ICMP header plus 20 bytes of IP header makes 9,000"
    correct: true
    why: "The size option sets the ICMP payload, not the whole packet."
  - text: "Ethernet needs 28 bytes of preamble"
    why: "The preamble isn't counted in the IP MTU."
  - text: "VXLAN overhead is 28 bytes"
    why: "There's no overlay in a plain vmkping test."
```

## NIC teaming

Every production host has at least two uplinks per switch. The teaming policy decides which uplink each VM's traffic uses, and whether the physical switch must cooperate.

| Load-balancing policy | How an uplink is chosen | Physical switch config | Notes |
|---|---|---|---|
| Route based on originating virtual port (default) | Each virtual port is pinned to one uplink | Nothing special | Simple, safe. One VM never exceeds one uplink's speed |
| Route based on source MAC hash | Hash of the VM's MAC | Nothing special | Similar to the default, rarely chosen |
| Route based on IP hash | Hash of source and destination IP address per packet | Static link aggregation (EtherChannel) on a standard switch, or LACP on a distributed switch | One VM can use several uplinks, across different destinations |
| Route based on physical NIC load (distributed switch only) | Starts like virtual port; moves ports off an uplink above 75% use for 30 seconds | Nothing special | The common choice when you have a distributed switch |
| Use explicit failover order | Always the first active uplink | Nothing special | For storage or management paths you want fixed |

Link aggregation, EtherChannel and LACP all name ways to bundle several physical ports into one logical port. This lesson calls such a bundle a **port channel**, however it is built.

Why isn't the policy that spreads traffic best also the default? Because spreading has a price. Pinning a virtual port to an uplink is calculated once, costs almost nothing afterwards, and needs nothing from the physical switch; its limits are that one VM gets one uplink's speed and that nobody checks how busy that uplink is.

IP hash spreads better, but VMware lists it as the policy with the highest resource use, requiring changes to the physical network and complex to troubleshoot ([vSphere 8.0, *Route Based on IP Hash*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/networking-policies/teaming-and-failover-policy/load-balancing-algorithms-for-virtual-switches/route-based-on-ip-hash.html)). It also helps only when a VM talks to many addresses: one application server talking to one database still uses one uplink.

Two more settings complete teaming. **Failure detection** is either link status (the NIC's carrier) or beacon probing, where the host sends probe frames between its own uplinks and notices when one can no longer hear the others, catching upstream failures that leave the link light on.

**Notify switches** makes the host send Reverse Address Resolution Protocol (RARP) frames carrying each affected VM's MAC address when it moves VMs to another uplink, so physical switches update their MAC tables immediately instead of waiting for the VM to speak. This is the same job a gratuitous Address Resolution Protocol (ARP) message does for an address move.

A **RARP frame** is an old Ethernet protocol message (EtherType `0x8035`) that nothing on a modern network answers. ESXi uses it because a broadcast frame with the VM's MAC as its source is all a physical switch needs to relearn the port; it doesn't need the VM's IP address and it doesn't disturb any host's ARP cache.

vMotion uses the same trick: when a VM finishes moving, the destination host sends a RARP for the VM (Broadcom knowledge base article 343401), so the physical switches relearn the MAC on the new host's port as soon as that frame arrives, instead of waiting for the VM to send something.

<details class="deeper"><summary>Going deeper: beacon probing, LACP on a distributed switch, and Network I/O Control</summary>

**Beacon probing** sends beacon frames out of every uplink in the team and checks which uplinks hear the others' beacons. An uplink that stops receiving them is marked failed even with its link light on. VMware recommends at least three uplinks: with two, when beacons stop the host can't tell which side is broken, so it sends on both uplinks ("shotgun" mode), and Broadcom documents duplicate traffic as a side effect of beacon probing with too few uplinks.

Link state tracking on the physical switch is an alternative: the switch shuts the downlink to the host when its own uplinks fail, so plain link status detection sees it.

**LACP on a distributed switch** is configured as a Link Aggregation Group (LAG) object: you create the LAG with a number of ports, a mode (Active sends LACP data units, Passive only answers) and a hashing algorithm, then make it the only active uplink of the port groups that use it; the LAG then overrides the port group's teaming policy. The mode must suit the physical switch (at least one end Active), and the hashing algorithm should match the one configured on the physical switch. LACP is available only on the distributed switch.

LACP itself has two rates: vendor documentation (Oracle and Extreme Networks, see Reference) describes the fast rate as one data unit per second with a 3-second timeout and the slow rate as one per 30 seconds with a 90-second timeout; which rate a switch uses by default differs between vendors, so check both ends.

**Network I/O Control** shares an uplink's bandwidth between traffic types (VM, vMotion, management, storage) when the uplink is congested. Each type gets **shares** (a relative weight from 1 to 100, applied only when the uplink is congested), optionally a **reservation** (a minimum bandwidth guaranteed on each uplink) and a **limit** (a maximum it may use). Without it, a vMotion transfer can take bandwidth that storage traffic on the same NIC needs; with it, storage keeps its share under contention.

</details>

The single most common teaming outage: someone sets IP hash on a port group whose physical switch ports are *not* bundled. The physical switch sees the same VM MAC arriving on two independent ports, its MAC table flaps between them, and the VM sees intermittent loss.

```show
title: IP hash without a port channel makes MACs flap
text: A port group uses IP hash teaming, but the physical switch ports are two independent ports.
simplifies: One VM, two uplinks, two destinations.
tables:
  "physical switch MAC table":
    columns: [MAC, port]
    rows: []
stage:
  nodes:
    vm: {at: [500, 400], kind: host, label: VM web1}
    vsw: {at: [500, 260], kind: switch, label: vSwitch (IP hash)}
    p1: {at: [300, 100], kind: switch, label: switch port Gi1/0/1}
    p2: {at: [700, 100], kind: switch, label: switch port Gi1/0/2}
  links:
    - {a: vsw, b: p1, label: vmnic0}
    - {a: vsw, b: p2, label: vmnic1}
    - {a: p1, b: p2, label: no bundle}
    - vm-vsw
simulate:
  - caption: web1's traffic with destination A hashes onto egress uplink vmnic0. The physical switch learns web1's MAC on that port.
    send: [{path: [vm, vsw, p1], label: dst A via vmnic0, color: "#e8590c"}]
    tables: {"physical switch MAC table": {set: [[web1, Gi1/0/1]]}}
  - caption: Traffic with destination B hashes onto egress uplink vmnic1. The switch sees the same source MAC on another port and moves it.
    send: [{path: [vm, vsw, p2], label: dst B via vmnic1, color: "#e8590c"}]
    tables: {"physical switch MAC table": {set: [[web1, Gi1/0/2]]}}
  - caption: The entry flaps between ports, and replies sometimes go out the wrong one. Bundle the ports (EtherChannel or LACP) or use originating virtual port.
    ports: {p1:vsw: {text: MAC flapping, tone: bad}, p2:vsw: {text: MAC flapping, tone: bad}}
```

```quiz
question: "With the default policy, route based on originating virtual port, can one VM use both 10 Gb uplinks at once?"
choices:
  - text: "No, each virtual port is pinned to one uplink, so one VM tops out at 10 Gb"
    correct: true
    why: "Spreading is per VM port, not per flow."
  - text: "Yes, it hashes each flow over both"
    why: "That's IP hash, which needs a port channel."
  - text: "Yes, if the physical switch runs LACP"
    why: "LACP alone doesn't change the virtual port policy."
```

```quiz
question: "An upstream link beyond the top-of-rack switch fails, but the host's NIC link stays up. Which failure detection notices?"
choices:
  - text: "Beacon probing"
    correct: true
    why: "Probes between the host's uplinks stop arriving even though the carrier is up."
  - text: "Link status only"
    why: "Link status sees only the NIC's own carrier, which is still up."
  - text: "Notify switches"
    why: "That sends RARP after a failover; it doesn't detect failures."
```

## VMware NSX: overlay segments

VMware engineers wrote that, in their experience with customer environments, compute provisioning takes minutes while network provisioning can take months. Server virtualization had freed the machine from its hardware, but a VM still took its address from the physical subnet it was attached to, so it couldn't move just anywhere, and every change meant configuring many boxes one by one ([Koponen and others, 2014, §1](https://www.usenix.org/conference/nsdi14/technical-sessions/presentation/koponen)). VLANs didn't solve this, because they too are configured box by box.

The paper's central idea is the one you'll see below in NSX: make nearly every forwarding decision in the virtual switch where the packet starts, then tunnel it to the destination host, so the physical network sees only ordinary IP traffic between hosts.

Everything above is VLAN-backed: every VM network must exist as a VLAN on the physical switches. VMware NSX decouples the two. Hosts become **transport nodes**, each with one or more **tunnel endpoint (TEP)** VMkernel interfaces on a routed **underlay**, the physical network that carries the tunnels. An **overlay segment** is a Layer 2 network that exists only in NSX.

When two VMs on one segment run on different hosts, the source host wraps the frame in Geneve (User Datagram Protocol (UDP) port 6081, Request for Comments (RFC) 8926), with the destination host's TEP as the outer destination address. Each segment has a 24-bit Virtual Network Identifier (VNI), just like a VXLAN segment.

Why a new tunnel format when VXLAN existed? The RFC says Geneve is a pure tunnel format that deliberately selects no control plane, which reduces the chance of obsolescence as control planes change ([RFC 8926 §2.1](https://www.rfc-editor.org/rfc/rfc8926.html#section-2.1)). It also needs metadata on data packets, for example input-port-based security policy. Geneve therefore has a small fixed header followed by variable-length options that can be defined, deployed and retired ([RFC 8926 §2.2](https://www.rfc-editor.org/rfc/rfc8926.html#section-2.2)). The cost is a variable-length header, and the RFC itself takes up the question of whether that can be implemented efficiently in hardware ([§2.2.1](https://www.rfc-editor.org/rfc/rfc8926.html#section-2.2.1)).

An overlay as a whole has a cost too, in this lesson's own reasoning. There are now two networks to troubleshoot. A fault in the physical network can appear as a fault in any segment, and a tool on the physical side sees only tunnels between hosts unless it can look inside them.

```show
title: An NSX overlay segment carries a VM frame in Geneve
text: VM web1 on host 1 (source) sends a frame with destination VM web2 on host 2; both sit on overlay segment web, VNI 71680.
simplifies: The underlay is one router; addresses and the VNI are examples.
stage:
  nodes:
    web1: {at: [100, 340], kind: host, label: VM web1}
    tep1: {at: [300, 200], kind: switch, label: host 1 TEP 172.16.0.11}
    und: {at: [500, 60], kind: router, label: routed underlay}
    tep2: {at: [700, 200], kind: switch, label: host 2 TEP 172.16.0.12}
    web2: {at: [900, 340], kind: host, label: VM web2}
  links: [web1-tep1, tep1-und, und-tep2, tep2-web2]
simulate:
  - caption: web1 sends an ordinary Ethernet frame. It has no idea the segment is an overlay.
    send: [{from: web1, to: tep1, label: Ethernet frame, color: "#e8590c"}]
  - caption: Host 1 knows web2 lives behind TEP 172.16.0.12, so it wraps the frame in Geneve with VNI 71680 inside UDP 6081 and routes it across the underlay.
    send: [{path: [tep1, und, tep2], label: Geneve VNI 71680, color: "#e8590c", pdu: {proto: Geneve, VNI: "71680", Protocol Type: "0x6558", Outer src: 172.16.0.11, Outer dst: 172.16.0.12, UDP dst port: "6081"}}]
  - caption: Host 2 strips the outer headers and delivers the original frame. The underlay only ever saw TEP addresses.
    send: [{from: tep2, to: web2, label: Ethernet frame, color: "#e8590c"}]
```

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IPv4<br/>20 B<br/>TEP→TEP"] OU["Outer UDP<br/>8 B<br/>dst 6081"] GN["Geneve<br/>8 B + options<br/>VNI"] IN["VM frame<br/>src/dst MAC + payload"]
```

```figure
type: header
title: Geneve base header as NSX uses it
note: "Layout from RFC 8926 §3.4."
fields:
  - {name: Version, short: Ver, bits: 2, value: 0, about: "Geneve version, currently 0"}
  - {name: Options Length, short: Opt Len, bits: 6, about: "Length of the options that follow, in 4-byte words; NSX carries metadata in options"}
  - {name: OAM flag, short: O, bits: 1, about: "Set on control packets for operations and maintenance"}
  - {name: Critical options flag, short: C, bits: 1, about: "Set if an option must be understood by the receiver"}
  - {name: Reserved, short: Rsvd, bits: 6, about: "Sent as zero"}
  - {name: Protocol Type, bits: 16, value: "0x6558", about: "0x6558 means the payload is an Ethernet frame"}
  - {name: Virtual Network Identifier, short: VNI, bits: 24, highlight: true, about: "Which overlay segment the VM frame belongs to"}
  - {name: Reserved, bits: 8, about: "Sent as zero"}
```

Because Geneve options vary in length, the overhead is larger than VXLAN's 50 bytes. NSX documentation requires an underlay MTU of at least 1,600 bytes, and the NSX 4.1 installation guide recommends 1,700 or more to leave room for future Geneve header growth ([NSX 4.1 Installation Guide](https://docs.vmware.com/en/VMware-NSX/4.1/installation/GUID-19C1973E-8D20-4302-B3CC-CD610F79D5F6.html)), so that a full 1,500-byte VM frame fits. The documented test, from a host, is `vmkping ++netstack=vxlan -d -s 1572 <remote TEP>` (the overlay stack keeps its historical name `vxlan` even though it carries Geneve).

The control plane is NSX's own: the NSX Manager cluster holds the configuration and the central control plane, and each host's local control plane learns which VM MAC and IP address lives behind which TEP. Hosts use that table to suppress ARP broadcasts locally and to send unicast with the right TEP as the outer destination address.

**ARP suppression**, step by step: web1 broadcasts "who has 172.16.10.12?". Host 1's switch checks its local table, learned from the control plane, finds web2's MAC, and answers web1 itself, as if web2 had replied. The broadcast never leaves host 1. Only when the table has no entry does the request travel as Broadcast, Unknown Unicast, and Multicast (BUM) traffic (below) to the other hosts.

A stale table entry has the opposite problem: the host keeps answering with an old MAC until that entry is removed from its table (Broadcom knowledge base article 399902 describes a known issue where the removal never arrives).

For BUM traffic, a segment uses either **hierarchical two-tier** replication (the default: one copy per remote TEP subnet, which a proxy host there fans out) or **head** replication (the source host itself sends one copy per remote TEP).

```quiz
question: "Overlay VMs can ping each other with small packets but large transfers hang. What do you suspect?"
choices:
  - text: "The underlay MTU is below what Geneve needs (at least 1,600)"
    correct: true
    why: "A full 1,500-byte VM frame plus Geneve overhead won't fit a 1,500-byte underlay."
  - text: "The distributed firewall blocks large packets"
    why: "Firewall rules match addresses, ports and groups, not packet size."
  - text: "The VNI is wrong"
    why: "A wrong VNI would break small packets too."
```

```quiz
question: "How does an NSX host know which TEP is the outer destination for web2's frames?"
choices:
  - text: "The NSX control plane tells each host's local control plane which MAC and IP address live behind which TEP"
    correct: true
    why: "That table also lets hosts answer ARP locally."
  - text: "It floods every frame on all TEPs and learns from replies"
    why: "NSX uses a control-plane table, which is why it can suppress ARP broadcasts."
  - text: "The physical switches learn the VM MACs"
    why: "The underlay sees only TEP addresses, never VM MACs."
```

## The distributed router and the distributed firewall

NSX routing uses two tiers of **gateways**. A **Tier-1 gateway** connects a tenant's or application's segments; a **Tier-0 gateway** connects Tier-1 gateways to the physical network, usually with Border Gateway Protocol (BGP) or static routes. Each gateway is split into two components:

- **The distributed router** component exists in the kernel of *every* transport node. The gateway's interface on each segment (the VMs' default gateway address) is present on every host with the same MAC address, so a VM's default gateway is always on its own host.
- **The service router** component runs only on NSX Edge nodes, and handles what can't be distributed: the uplinks to physical routers, Network Address Translation (NAT), Virtual Private Network (VPN) termination, load balancing and the gateway firewall.

Why split a router in two? This is the lesson's own explanation. Forwarding between two subnets only needs a table, and a table can be copied to every host. Address translation, VPN termination and load balancing are different: they remember each connection, and that memory has to be where the connection's packets pass in both directions.

So the part that can be copied runs everywhere, and the part that can't runs on a few Edge nodes. The gain is that traffic between VMs takes the short path and routing capacity grows with every host you add. The price is that traffic leaving for the physical network still meets at the Edge, which must be sized for it and made redundant.

```mermaid
sequenceDiagram
  participant A as VM web1 (host 1)
  participant DR1 as distributed router (host 1)
  participant DR2 as host 2 switch
  participant B as VM app1 (host 2)
  A->>DR1: frame, dst MAC = gateway, dst IP 172.16.20.11
  Note over DR1: routes locally: web segment to app segment
  DR1->>DR2: Geneve, VNI of app segment, outer dst TEP of host 2
  DR2->>B: frame on the app segment
```

So a packet between VMs on different segments is routed on the source host and travels across the underlay once, already on the destination segment. Without the distributed router, it would hairpin through a central router, which is how traditional VLAN-routed designs work and why their east-west (server to server) traffic crosses the core twice.

```show
title: The distributed router routes on the source host
text: web1 (segment web, host 1) sends a packet with destination app1 (segment app, host 2). Both segments attach to one Tier-1 gateway.
simplifies: The distributed router is drawn once per host; the underlay is one link.
stage:
  nodes:
    web1: {at: [100, 340], kind: host, label: VM web1 (web)}
    dr1: {at: [350, 200], kind: router, label: host 1 distrib. router}
    dr2: {at: [650, 200], kind: router, label: host 2 distrib. router}
    app1: {at: [900, 340], kind: host, label: VM app1 (app)}
  links: [web1-dr1, dr1-dr2, dr2-app1]
simulate:
  - caption: web1 sends the packet with its default gateway's MAC as destination. The gateway's MAC and address exist on every host, so the frame never leaves host 1 to find it.
    send: [{from: web1, to: dr1, label: to gateway MAC, color: "#e8590c"}]
  - caption: Host 1's distributed router routes the packet onto segment app and encapsulates it with host 2's TEP as outer destination. It crosses the underlay once.
    send: [{from: dr1, to: dr2, label: "Geneve, segment app", color: "#e8590c"}]
  - caption: Host 2 delivers it on segment app, with app1 as destination. No central router, no hairpin.
    send: [{from: dr2, to: app1, label: delivered, color: "#e8590c"}]
```

**The distributed firewall (DFW)** applies rules at each VM's virtual NIC, in the ESXi kernel, before a packet even reaches the virtual switch. Rules are stateful and written against **groups** (by VM tag, name, segment or address) rather than subnets, so a rule like "the `app` tier accepts TCP 8443 only with a source address in the `web` tier" follows VMs wherever they move. The "Applied To" field limits which virtual NICs receive a rule, keeping per-host rule tables small.

This is micro-segmentation: two VMs on the same segment and even the same host can be firewalled from each other, which a physical firewall can never see.

The problem this solves, in the lesson's own words, is what happens after a break-in. A firewall at the edge of the data center inspects traffic coming in and going out, but traffic from server to server never passes it, so an attacker who controls one server can try its neighbors freely. You could send all internal traffic through a central firewall, but then every packet takes a detour and the firewall becomes a bottleneck. Filtering at every virtual NIC avoids that detour.

The cost, again in the lesson's own reasoning, is knowledge. To write such rules you must know which applications talk to which, and that list often doesn't exist until someone builds it. A missing rule then looks like a network fault: two VMs on one segment, both healthy, that can't connect.

<details class="deeper"><summary>Going deeper: where micro-segmentation came from</summary>

**Micro-segmentation.** VMware dates its micro-segmentation to the release of NSX in 2013. Its 2020 marketing for the later Service-defined Firewall makes a related claim: filtering in the hypervisor secures east-west traffic without additional firewalls and with "zero inspection bottlenecks" ([VMware Security Blog, 2020](https://blogs.vmware.com/security/2020/07/micro-segmentation-to-internal-firewall.html)).

</details>

<details class="deeper"><summary>Going deeper: how distributed firewall rules are evaluated</summary>

Rules are organized in **categories**, evaluated in a fixed order: Ethernet (Layer 2 rules), then Emergency, Infrastructure, Environment and Application for Layer 3 and above. Inside the categories, policies and their rules are read top to bottom and the **first match** wins; a default rule at the very end catches the rest. The categories let a security team keep quarantine rules (Emergency) above everything an application team writes (Application), whatever order the rules were added in.

Stateful rules create entries in a **flow table**: once a connection is allowed, its later packets match the flow entry. Stateless rules create no flow entries. Broadcom documents a consequence: after a flow entry is removed (the connection closed or its timer expired), late non-SYN packets of that connection no longer match the flow and may hit a lower rule, such as the default, instead of the one you expected.

</details>

```show
title: The distributed firewall drops at the source virtual NIC
text: A rule lets only the web group reach the app tier on TCP 8443. db1 tries to reach app1.
simplifies: Both VMs on one host and one segment, to show no router is needed for the rule to apply.
stage:
  nodes:
    web1: {at: [150, 100], kind: host, label: VM web1 (group web)}
    db1: {at: [150, 340], kind: host, label: VM db1 (group db)}
    vsw: {at: [500, 220], kind: switch, label: vSwitch}
    app1: {at: [850, 220], kind: host, label: VM app1 (group app)}
  links: [web1-vsw, db1-vsw, vsw-app1]
simulate:
  - caption: web1 opens TCP 8443 with destination app1. The rule matches group web, so the firewall at web1's virtual NIC allows it.
    send: [{path: [web1, vsw, app1], label: TCP 8443 SYN, color: "#e8590c", pdu: {proto: TCP, Src group: web, Dst port: "8443", Flags: SYN}}]
  - caption: db1 tries the same. The filter at db1's virtual NIC drops it before the vSwitch ever sees it, even though db1 and app1 share a segment and a host.
    send: [{from: db1, to: vsw, label: TCP 8443 SYN, color: "#e8590c", drop: "DFW: db not allowed", pdu: {proto: TCP, Src group: db, Dst port: "8443", Flags: SYN}}]
```

<details class="deeper"><summary>NSX troubleshooting tools</summary>

**Traceflow**, in the NSX Manager interface, injects a synthetic packet at a VM's port and reports every component it passes and where it was dropped, including the distributed firewall rule that dropped it. On a host, `summarize-dvfilter` lists the firewall filters attached to each virtual NIC, and `vsipioctl getrules -f <filter>` lists the rules in one filter; both appear in NSX troubleshooting guides. `pktcap-uw` (below) can capture both the VM's frame and the encapsulated Geneve packet on the uplink.

</details>

```quiz
question: "Which NSX component performs NAT for traffic leaving for the physical network?"
choices:
  - text: "The service router on an NSX Edge node"
    correct: true
    why: "NAT, VPN, load balancing and uplinks can't be distributed, so they run on the Edge."
  - text: "The distributed router on every host"
    why: "The distributed router does only routing that can run everywhere."
  - text: "The distributed firewall"
    why: "The firewall filters; it doesn't translate."
```

```quiz
question: "web1 and app1 are on different segments of the same Tier-1 gateway, on different hosts. How many times does their traffic cross the underlay one way?"
choices:
  - text: "Once, because host 1's distributed router routes it locally"
    correct: true
    why: "The packet leaves host 1 already on the destination segment."
  - text: "Twice, via an Edge node"
    why: "East-west routing between Tier-1 segments doesn't need the service router."
  - text: "Zero, routed traffic never uses the underlay"
    why: "The VMs are on different hosts, so it must cross once."
```

```quiz
question: "Two VMs on the same segment and host can't talk. Where does a distributed firewall rule act?"
choices:
  - text: "At each VM's virtual NIC, before the vSwitch"
    correct: true
    why: "So it filters even traffic that never leaves the host or crosses a router."
  - text: "Only on the Tier-0 gateway"
    why: "That's the gateway firewall, for traffic in and out of the data center."
  - text: "Only between segments"
    why: "Rules apply per virtual NIC, inside a segment too."
```

## The ESXi commands you'd use, against Linux

An ESXi host has a shell (enabled for troubleshooting) with `esxcli`, the classic `esxcfg-*` tools and a few specialist utilities.

| Question | Linux (`hostnet-linux-stack`, `hostnet-linux-namespaces`) | ESXi |
|---|---|---|
| Physical NICs, speed, driver | `ip -br link`, `ethtool eth0` | `esxcli network nic list`, `esxcli network nic get -n vmnic0` |
| NIC counters and drops | `ip -s link`, `ethtool -S` | `esxcli network nic stats get -n vmnic0` |
| Switches and their uplinks | `bridge link` | `esxcli network vswitch standard list`, `esxcli network vswitch dvs vmware list` |
| Port groups and VLANs | `bridge vlan show` | `esxcli network vswitch standard portgroup list` |
| Host interfaces and addresses | `ip -br addr` | `esxcli network ip interface ipv4 get`, `esxcfg-vmknic -l` |
| Isolated stacks | `ip netns`, `ip vrf` | `esxcli network ip netstack list` |
| Routing table | `ip route` | `esxcli network ip route ipv4 list` |
| ARP table | `ip neigh` | `esxcli network ip neighbor list` |
| Sockets | `ss -tan` | `esxcli network ip connection list` |
| Which VM is on which port | `bridge fdb` | `esxcli network vm list`, `net-stats -l` |
| Ping with a chosen interface and size | `ping -I eth1 -M do -s 8972` | `vmkping -I vmk1 -d -s 8972` |
| Live throughput per port | `nstat`, `sar -n DEV` | `esxtop`, then `n` for the network view |
| Packet capture | `tcpdump -i eth1 -w f.pcap` | `pktcap-uw --uplink vmnic0 -o /tmp/f.pcap`, or `--vmk vmk0`, or `--switchport <id>` |

`pktcap-uw` can capture at a chosen point inside the vSwitch, for example before and after the firewall filter on a VM's port, which helps prove whether the host or the guest dropped a packet.

```show
title: pktcap-uw shows where a packet died
text: A packet from VM web1 never reaches the wire. pktcap-uw captures at three points on host 1.
simplifies: Three capture points along one host's path.
stage:
  nodes:
    vm: {at: [100, 200], kind: host, label: VM web1}
    dvf: {at: [350, 200], kind: switch, label: port filter (firewall)}
    vsw: {at: [600, 200], kind: switch, label: vSwitch}
    nic: {at: [850, 200], kind: switch, label: uplink vmnic0}
  links: [vm-dvf, dvf-vsw, vsw-nic]
simulate:
  - caption: A capture at the switchport, before the filter, shows the packet, so the guest did send it.
    send: [{from: vm, to: dvf, label: seen, color: "#e8590c"}]
  - caption: A capture after the filter shows nothing. The host's firewall dropped it, not the guest or the network.
    send: [{from: dvf, to: vsw, label: not seen, color: "#e8590c", drop: dropped at filter}]
  - caption: A capture on the uplink with --uplink vmnic0 confirms nothing left the host.
    ports: {nic:vsw: {text: 0 packets, tone: bad}}
```

```quiz
question: "Which ESXi command is the equivalent of ip route?"
choices:
  - text: "esxcli network ip route ipv4 list"
    correct: true
    why: "It lists the VMkernel routing table."
  - text: "esxcli network ip netstack list"
    why: "That lists TCP/IP stacks, like ip netns."
  - text: "esxcfg-vmknic -l"
    why: "That lists VMkernel interfaces and addresses."
```

```quiz
question: "Why is pktcap-uw more useful than tcpdump in a guest for proving who dropped a packet?"
choices:
  - text: "It can capture at chosen points inside the vSwitch, such as before and after a port's filter"
    correct: true
    why: "Comparing two points shows which component dropped it."
  - text: "It decrypts traffic"
    why: "It captures; it doesn't decrypt."
  - text: "It runs faster"
    why: "Speed isn't the point; the capture location is."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| VMs on one port group talk only to VMs on the same host | Port group VLAN not allowed on the physical trunk | Distributed switch health check; physical trunk allowed list |
| One VM has intermittent loss, MAC flapping in physical switch logs | IP hash teaming without a matching port channel | Port group teaming policy against the physical switch config |
| vMotion fails or stalls, ordinary pings work | Jumbo MTU not set everywhere on the path | `vmkping -I vmkX -d -s 8972` |
| Overlay VMs reach each other with small packets only | Underlay MTU below NSX's minimum | `vmkping ++netstack=vxlan -d -s 1572 <TEP>` |
| A VM can't reach another VM on the same segment and host | Distributed firewall rule | Traceflow; distributed firewall rule hit counts |

```quiz
question: "vMotion stalls, but ordinary vmkping works. What's the first test?"
choices:
  - text: "vmkping -I vmkX -d -s 8972 to check the jumbo MTU path"
    correct: true
    why: "Small pings pass even when one hop has MTU 1500."
  - text: "Check the distributed firewall"
    why: "The firewall acts on VM virtual NICs, not VMkernel vMotion traffic."
  - text: "Reboot vCenter"
    why: "vCenter isn't in the vMotion data path."
```

```quiz
question: "One VM has intermittent loss and the physical switch logs MAC flapping. What do you compare?"
choices:
  - text: "The port group's teaming policy against the physical switch's port channel configuration"
    correct: true
    why: "IP hash without a matching port channel makes the VM's MAC move between ports."
  - text: "The VM's VLAN ID against the trunk"
    why: "A VLAN mismatch fails consistently, not intermittently with flapping."
  - text: "The underlay MTU"
    why: "MTU problems don't make MACs flap."
```

## Seen in a running lab

In `hostnet-linux-namespaces` (Task 3), a VLAN-filtering Linux bridge `br0` connects three namespaces,
the way a vSwitch connects VMs: `ns1` and `ns2` on ports in VLAN 10, `ns3` on a port in VLAN 20, all
three addressed in the same `10.20.0.0/24` subnet. Each port's VLAN setting plays the part of a port
group with a VLAN ID:

```text
labhost# bridge vlan show
port              vlan-id
br0               1 PVID Egress Untagged
veth-b1           10 PVID Egress Untagged
veth-b2           10 PVID Egress Untagged
veth-b3           20 PVID Egress Untagged
labhost# ip netns exec ns1 ping -c1 -W1 10.20.0.2
...
1 packets transmitted, 1 received, 0% packet loss, time 0ms
labhost# ip netns exec ns1 ping -c1 -W1 10.20.0.3
...
1 packets transmitted, 0 received, 100% packet loss, time 0ms
labhost# bridge fdb show br br0 | grep -v permanent
06:b1:7e:42:02:73 dev veth-b1 vlan 10 master br0
f2:ae:97:88:75:bc dev veth-b2 vlan 10 master br0
42:7f:6d:af:5d:fa dev veth-b3 vlan 20 master br0
```

`PVID Egress Untagged` on each namespace's port is the middle row of the table above: the bridge puts
untagged frames from the namespace into that VLAN and strips the tag on the way back, so the guest
never sees a tag. ns1 reaches ns2, on the same VLAN, but not ns3: the subnet is the same, yet ns1's
ARP broadcast stays in VLAN 10 and never reaches ns3's port. The learned MAC addresses are filed per
VLAN, as a vSwitch files them per port group.

## Summary

- The first switch a VM's frame meets is software in the hypervisor, so part of the network is configured on the servers and can't be seen from the physical switches.
- A standard switch is configured on each host. A distributed switch is configured once in vCenter, and each host keeps forwarding from its own copy if vCenter is down.
- A vSwitch never sends a frame from one uplink out of another, so it can't form a loop and runs no Spanning Tree.
- The port group's VLAN setting decides who tags: the physical switch, the vSwitch or the guest. The physical port has to match.
- The hypervisor's own traffic uses VMkernel ports, and a separate TCP/IP stack gives vMotion its own gateway and routes.
- Only IP hash teaming needs the physical ports bundled. Without the bundle, the VM's MAC address flaps between two switch ports.
- NSX wraps VM frames in Geneve between hosts, so the physical network sees only tunnel endpoints and needs an MTU of at least 1,600 bytes.
- The distributed router routes on the source host, and the distributed firewall filters at each virtual NIC, even between two VMs on one host.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ESXi | VMware's bare-metal hypervisor, whose kernel runs the VMs and does their networking | Concepts for this lesson |
| Distributed switch | a virtual switch configured once in vCenter and copied to every host that joins it | Standard and distributed switches |
| Uplink | a physical NIC of the host that a virtual switch uses to reach the physical network | Concepts for this lesson |
| Port group | a named template of VLAN, security, teaming and shaping settings for switch ports | Port groups and VLAN tagging |
| VMkernel port | an interface with its own IP address for the hypervisor's own traffic | VMkernel ports and TCP/IP stacks |
| vMotion | live migration: copying a running VM's memory to another host | VMkernel ports and TCP/IP stacks |
| Teaming policy | the rule that decides which uplink a VM's traffic uses | NIC teaming |
| Port channel | several physical ports bundled into one logical port | NIC teaming |
| Overlay segment | a Layer 2 network that exists only in NSX and is carried in tunnels between hosts | VMware NSX: overlay segments |
| Tunnel endpoint (TEP) | the host interface that sends and receives the Geneve tunnels | VMware NSX: overlay segments |
| Distributed router | the part of a gateway that runs in the kernel of every transport node | The distributed router and the distributed firewall |
| Service router | the part of a gateway that runs only on NSX Edge nodes, for functions that can't be distributed | The distributed router and the distributed firewall |

## Check your understanding

1. A vSwitch has two uplinks, both connected to the same physical VLAN. Why doesn't this create a bridging loop, even though the vSwitch runs no STP?

   <details class="deeper"><summary>Answer</summary>

   A vSwitch never forwards a frame that arrived on one uplink out of another uplink. Frames received on an uplink are only delivered to local virtual ports, so no path through the host can carry a frame back onto the physical network.

   </details>

2. A guest operating system runs its own 802.1Q tagging with VLANs 100–110. What port group VLAN setting does it need on a standard switch, and on a distributed switch?

   <details class="deeper"><summary>Answer</summary>

   VLAN ID 4095 on a standard switch; "VLAN trunking" with range 100–110 on a distributed port group. The physical uplinks must also trunk those VLANs.

   </details>

3. Why does vMotion often get its own TCP/IP stack rather than just a VMkernel port on the default stack?

   <details class="deeper"><summary>Answer</summary>

   Each stack has its own routing table and default gateway. A dedicated stack lets vMotion use a gateway on its own routed network without disturbing the management network's single default route, the same reason you'd put a service in its own VRF.

   </details>

4. Which teaming policies require configuration on the physical switch, and what goes wrong if it's missing?

   <details class="deeper"><summary>Answer</summary>

   Route based on IP hash (static port channel on a standard switch, or LACP on a distributed switch). Without the port channel, the physical switch sees one MAC on two independent ports, its MAC table flaps, and traffic is lost intermittently.

   </details>

5. VM `web1` (segment `web`, host 1) sends a packet with destination address of VM `app1` (segment `app`, host 2). Where is it routed, and how many times does it cross the underlay?

   <details class="deeper"><summary>Answer</summary>

   It is routed on host 1 by the Tier-1 gateway's distributed router, then sent once across the underlay in Geneve, with the `app` segment's VNI and host 2's TEP as the outer destination address. The distributed firewall checks it at `web1`'s virtual NIC and again at `app1`'s.

   </details>

## Where you'll see this

- `hostnet-linux-namespaces`: the Linux bridge, VLAN filtering and VRFs that vSwitches, port groups and TCP/IP stacks echo.
- `switching-vlans` and `switching-lacp-lldp`: 802.1Q trunks and link aggregation, the physical side of every port group and teaming policy.
- `dc-reading-vxlan-evpn-l2`: overlay segments with VXLAN and a BGP control plane, a close cousin of NSX segments.
- `k8sops-reading-openshift`: another Geneve overlay, built by OVN-Kubernetes.
- `platform-reading-cloud`: what replaces the vSwitch when your VMs run in a public cloud.

## Reference

- [Broadcom TechDocs: vSphere Networking](https://techdocs.broadcom.com/) (VMware vSphere 8.0): standard and distributed switches, port groups, VLAN tagging modes (VLAN ID 0, 1–4094, 4095), security policies, VMkernel adapters and TCP/IP stacks, NIC teaming policies, failure detection, notify switches, health check
- Broadcom KB 1003806, *VLAN configuration on virtual switches, physical switches, and virtual machines*: external, virtual switch and virtual guest tagging
- Broadcom TechDocs, *vSphere Command-Line Interface reference* and *ESXCLI reference*: `esxcli network` namespaces, `vmkping`, `pktcap-uw`, `net-stats`
- Broadcom TechDocs: *VMware NSX Installation Guide* and *Administration Guide*: transport nodes, TEPs, overlay transport zones, MTU requirements, replication modes, Tier-0 and Tier-1 gateways, distributed and service router components, distributed firewall, Traceflow
- [RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html): Geneve header and UDP port 6081
- Broadcom KB 1005577, *What is beacon probing?*: beacon behavior and the three-uplink recommendation
- Broadcom TechDocs, *LACP Support on a vSphere Distributed Switch*, *MAC Learning Policy* and *Network I/O Control*: LAG modes and hashing, MAC learning limits, shares, reservations and limits
- [Ivan Pepelnjak, *VMware virtual switch: no need for STP*](https://blog.ipspace.net/2010/11/vmware-virtual-switch-no-need-for-stp/) (ipSpace, 2010): split horizon between uplinks, broadcasts out one uplink, unknown unicast and own-source-MAC frames from uplinks dropped, no MAC learning
- [Broadcom KB 1005577, *What is beacon probing?*](https://knowledge.broadcom.com/external/article?legacyId=1005577), [Broadcom article 429588](https://knowledge.broadcom.com/external/article/429588) and [Broadcom article 380882](https://knowledge.broadcom.com/external/article/380882): three-uplink recommendation, shotgun mode sending on all uplinks, duplicate traffic
- [VMware vSphere 8.0 Networking, *MAC Learning Policy*](https://docs.vmware.com/en/VMware-vSphere/8.0/vsphere-networking/GUID-E0246B3D-9FB1-4976-8217-5C085863EA9A.html): learning limit (default and maximum 4096), limit policy, unknown unicast flooding; [William Lam, *Native MAC Learning in vSphere 6.7*](https://williamlam.com/tag/mac-learning): availability from 6.7 through the API
- [Broadcom KB 2051826, *Enhanced LACP support on a vSphere Distributed Switch*](https://knowledge.broadcom.com/external/article?legacyId=2051826) and vSphere 8.0 Networking, *LACP Support on a vSphere Distributed Switch*: LAG mode, hashing to match the physical switch, LAG overriding teaming, distributed switch only
- [Extreme Networks SLX-OS, *Configuring the LACP timeout period*](https://documentation.extremenetworks.com/slxos/sw/20xx/20.5.1/l2config/GUID-67DF739B-2115-4055-92BE-D1DB02F72B70.shtml): timeout three times the rate, fast 1 s / 3 s, slow 30 s / 90 s; [Juniper, *periodic* (QFX)](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/configuration-statement/periodic-edit-interfaces-qfx-series.html): fast is the Junos default; [Fortinet community, *LACP between FortiGate and Juniper*](https://community.fortinet.com/t5/FortiGate/Technical-Tip-How-to-setup-LACP-between-FortiGate-and-Juniper/ta-p/337346): FortiGate defaults to slow
- vSphere 7.0/8.0 Networking, *Network I/O Control*: shares 1–100, reservation, limit
- [VMware NSX 4.0 Administration Guide, *Distributed Firewall* rule categories](https://docs.vmware.com/en/VMware-NSX/4.0/administration/GUID-6AB240DB-949C-4E95-A9A7-4AC6EF5E3036.html): category order Ethernet, Emergency, Infrastructure, Environment, Application; top-down first match; default rule last
- [Broadcom KB 343357, *DFW packets hitting Default/Lower Rule instead of expected rule*](https://knowledge.broadcom.com/external/article/343357): flow table entries for stateful rules only; late non-SYN packets after a flow is deleted
- [Broadcom KB 343401, *IP to MAC mapping, GARP, RARP and Notify Switch setting*](https://knowledge.broadcom.com/external/article/343401) and [KB 318873](https://knowledge.broadcom.com/external/article/318873): RARP after vMotion and Notify Switches
- [VMware NSX 4.0 Administration Guide, segment replication modes](https://docs.vmware.com/en/VMware-NSX/4.0/administration/GUID-C3BCEE09-B361-41C0-8FA3-46412D08BCF8.html): hierarchical two-tier (default) and head replication
- [NSX Data Center for vSphere 6.4 Troubleshooting Guide, *DLR ARP Suppression*](https://web.archive.org/web/20241218073033/https://docs.vmware.com/en/VMware-NSX-Data-Center-for-vSphere/6.4/com.vmware.nsx.troubleshooting.doc/GUID-4491F110-F7DE-465E-8714-F25B6DB12335.html) (archived copy: NSX for vSphere is no longer in Broadcom TechDocs) and [Broadcom KB 399902](https://knowledge.broadcom.com/external/article/399902/arp-learning-issues-caused-due-to-stale.html): ARP answered from the control-plane table, re-broadcast when no entry exists, stale entries answering with an old MAC
- [RFC 903](https://www.rfc-editor.org/rfc/rfc903.html): Reverse Address Resolution Protocol, EtherType 0x8035
- Ole Agesen, Alex Garthwaite, Jeffrey Sheldon and Pratap Subrahmanyam, [*The Evolution of an x86 Virtual Machine Monitor*](https://web.mit.edu/6.033/2012/wwwdocs/papers/agesen.pdf), VMware, 2010: trap-and-emulate, why the x86 was considered impossible to virtualize in 1998, binary translation, hardware support from 2005
- TechTarget, [*Tracking VMware's expansion from humble beginnings*](https://www.techtarget.com/searchvmware/feature/Tracking-VMwares-expansion-from-humble-beginnings): VMware's founders and founding year
- Broadcom TechDocs, vSphere 8.0 Networking: [*vSphere Distributed Switches*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/basic-networking-with-vnetwork-distributed-switches.html) (management and data planes), [*Security Policy*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/networking-policies/security-policy.html) (purpose), [*VMkernel Networking Layer*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/setting-up-vmkernel-networking/the-vmkernel-networking-layer.html) (the vMotion stack); vSphere 7.0 Security, [*Forged Transmits*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/7-0/vsphere-security/securing-vsphere-networking/securing-vsphere-standard-switches/forged-transmissions.html) (the guest isn't told)
- Broadcom TechDocs, vSphere 8.0 Networking: [*Route Based on Originating Virtual Port*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/networking-policies/teaming-and-failover-policy/load-balancing-algorithms-for-virtual-switches/route-based-on-originating-virtual-port.html) and [*Route Based on IP Hash*](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-networking/networking-policies/teaming-and-failover-policy/load-balancing-algorithms-for-virtual-switches/route-based-on-ip-hash.html): advantages and disadvantages of each policy
- Michael Nelson, Beng-Hong Lim and Greg Hutchins, [*Fast Transparent Migration for Virtual Machines*](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/short_papers/nelson/nelson_html/), USENIX Annual Technical Conference, 2005: copying memory while the VM runs, the virtual NIC's own MAC address
- Teemu Koponen and others, [*Network Virtualization in Multi-tenant Datacenters*](https://www.usenix.org/conference/nsdi14/technical-sessions/presentation/koponen), USENIX Symposium on Networked Systems Design and Implementation, 2014: the provisioning problem, forwarding decided at the source host, tunnels
- Data Center Knowledge, [*VMware Buys Nicira in $1.2 Billion Embrace of SDN*](https://www.datacenterknowledge.com/next-gen-data-centers/vmware-buys-nicira-in-1-2-billion-embrace-of-sdn), July 23, 2012 (SDN is software-defined networking): the acquisition, and Nicira as the maker of the Network Virtualization Platform
- Computerworld, [*Nicira: a classic Silicon Valley story, complete with big payday*](https://www.computerworld.com/article/1423949/nicira-a-classic-silicon-valley-story-complete-with-big-payday.html), 2012: Nicira's founding and founders
- [RFC 8926 §2.1, §2.2 and §2.2.1](https://www.rfc-editor.org/rfc/rfc8926.html#section-2.1), *Control Plane Independence*, *Data Plane Extensibility* and *Efficient Implementation*: why Geneve carries options, and the discussion of hardware
- [VMware NSX 4.1 Installation Guide, MTU requirements](https://docs.vmware.com/en/VMware-NSX/4.1/installation/GUID-19C1973E-8D20-4302-B3CC-CD610F79D5F6.html): minimum 1,600, recommended 1,700 or more, and the reason for the extra room
- VMware Security Blog, [*Micro-segmentation to internal firewall*](https://blogs.vmware.com/security/2020/07/micro-segmentation-to-internal-firewall.html), 2020: micro-segmentation dated to 2013, filtering without extra appliances

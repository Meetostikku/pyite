// What happened here (user, 2026-12-02: "an explanation of what happened at each hop... highly
// informative"). Every hop of every flow gets numbered steps in plain words, built from what the flow
// says the hop does to the packet (arrived, popped, looked up, rewritten, pushed, left) and the node's
// role, with links to the lookup tab that shows each step live. The hop's own `say:` stays the headline.
// Wording (user, 2026-12-02): the headers' own terms, always. Source and destination address, source
// and destination port, source and destination MAC, ingress and egress interface; never "from"/"to".
// Loaded after viewer.js; uses its esc(), protoOf() and ipEnds().

function explainHop(f, i, pk, c) {
  const h = f.hops[i], S = [];
  const T = n => (c.tabs || []).includes(n) ? ` <a class="tabref" data-ltabref="${n}">see ${n}</a>` : "";
  const A = pk.arrived || [], L = pk.left || [];
  const first = !pk.arrived, last = !!pk.delivered;
  const nonEth = x => !/^(eth|vlan|802)/.test(x.proto || "");
  const isIp = x => x.proto === "ipv4" || x.proto === "ipv6";
  const pushed = L.filter(x => x.op === "push"), popped = A.filter(x => x.op === "pop"), rew = L.filter(x => x.op === "rewrite");
  const prev = i > 0 ? f.hops[i - 1].at : null, next = c.next;
  const out = c.dev && h.out ? c.dev : [].concat(h.out || [])[0];
  const isGroup = x => /^2(2[4-9]|3\d)\./.test(x || "");
  const nd = (V.nodes[h.at] || {});
  const B = s => `<b>${esc(s)}</b>`;
  const realEth = side => {
    const r = c.reals && (c.reals[side] || []).find(x => x && x.proto === "eth");
    return r ? Object.fromEntries(r.fields) : null;
  };
  const ctl = (first ? L : A).find(x => x.proto === "igmp" || x.proto === "pim");
  const ip = (first ? L : A).find(isIp);
  const ends = ip ? ipEnds(ip) : {};
  const v6 = ip && ip.proto === "ipv6", fam = v6 ? "IPv6" : "IPv4";
  // the address this hop reads: a literal, or the flow's own words for it ("pe2's VPN SID in fc00:0:6::/48")
  const words = ip ? String(ip.text).split("→")[1] : null;
  const dst = ends.dst || (words && words.trim()) || f.to.ip, src = ends.src || f.from.ip;
  const mcast = !v6 && isGroup(dst) && !/^224\.0\.0\./.test(dst);
  const tp = L.concat(A).find(x => x.proto === "tcp" || x.proto === "udp");
  // "tcp → 5432" (destination port only), "tcp 5432 →" (source port only), "udp 40209 → 27015"
  const ports = (() => {
    if (!tp) return {};
    const [a, b] = String(tp.text).replace(/^(tcp|udp)\s*/i, "").split("→");
    const n = x => (/\b(\d{1,5})\b/.exec(x || "") || [])[1];
    return {sport: n(a), dport: n(b)};
  })();
  const dport = ports.dport || (ports.sport ? null : f.traffic && f.traffic.port);
  const app = f.traffic && f.traffic.app;
  const P = tp ? tp.proto.toUpperCase() : "";
  // both ends in one subnet (a VLAN stretched by EVPN): no router ever rewrites the end-to-end IP header,
  // so every switch and VTEP on the way bridges the frame rather than routing the packet
  const fIp = (f.hops[0].packet && f.hops[0].packet.left || []).find(t => /^ipv4/.test(t)) || "";
  const fe = ipEnds({text: fIp});
  const sameNet = !!(fe.src && fe.dst && fe.src.split(".").slice(0, 3).join() === fe.dst.split(".").slice(0, 3).join()
    && !f.hops.some(x => (x.packet && x.packet.rewrite || []).some(r => /^ipv4\s+ttl/.test(r))));
  const pIdx = A.reduce((m, x, k) => x.op === "pop" ? k : m, -1);
  const innerIp = A.slice(pIdx + 1).find(isIp), inner = innerIp ? ipEnds(innerIp) : {};
  const portLine = () => [ports.sport ? `source port ${B(ports.sport)}` : "", dport ? `destination port ${B(dport)}` : ""].filter(Boolean).join(", ");

  // ---- the sending host
  if (first) {
    if (ctl) S.push(`This isn't data: it's a control message, ${B(ctl.text)}. ${ctl.proto === "igmp"
      ? "IGMP is how a host tells the routers on its link which multicast groups it wants. Its destination address is a link-local group, so it never goes past the first router."
      : "PIM is how routers ask each other for a multicast group, one hop at a time towards the source."}`);
    else S.push(`${app ? `The program (${esc(app)})` : "A program"} hands its data to the operating system${tp ? `, which puts it in a ${B(P)} segment${portLine() ? ` with ${portLine()}` : ""}${ports.sport ? "" : " (the source port is a free one the operating system picks)"}. ${tp.proto === "tcp"
      ? "TCP numbers every byte, waits for acknowledgements and retransmits what is lost."
      : "UDP has no connection, no acknowledgements and no retransmission, which is why games, video and DNS use it."}` : "."}`);
    if (ip && /^224\.0\.0\./.test(dst)) S.push(`${fam} header: source address ${B(src)}, destination address ${B(dst)}, a link-local group every multicast router listens on. No routing lookup is needed: the destination is whichever router shares the host's link.`);
    else if (ip) S.push(mcast
      ? `${fam} header: source address ${B(src)}, destination address ${B(dst)}, a multicast group. The source doesn't know who is listening: the network copies the packet to every receiver that joined the group.`
      : sameNet
        ? `${fam} header: source address ${B(src)}, destination address ${B(dst)}. The host's routing table${T("L3")} says ${B(dst)} is in its own subnet, so no router is involved: the frame's destination MAC is ${B(f.to.node)}'s own, even though ${B(f.to.node)} may be in another rack or another building.`
        : `${fam} header: source address ${B(src)}, destination address ${B(dst)}. The host looks the destination address up in its routing table${T("L3")}: it isn't in the host's own subnet, so the default route matches, and its next hop is the host's gateway.`);
    S.push(sameNet && !mcast
      ? `Ethernet header: source MAC ${B(h.at)}'s, destination MAC ${B(f.to.node)}'s, which ${v6 ? "Neighbour Discovery" : "ARP"} resolved${T("L2")}. Egress interface ${B(out || "?")}, towards ${B(next || "?")}, the switch it is plugged into. This Ethernet header now travels end to end: no router will replace it.`
      : leaveStep());
    return S;
  }

  // ---- arriving
  const eIn = realEth("a");
  const switching = !last && !pushed.length && !popped.length && !rew.length && (nd.kind === "host" || (h.why || []).some(w => /fdb|bridge/.test(w.cmd)));
  if (switching) {
    S.push(`The frame arrives on ingress interface ${B(h.in || "?")}; the previous hop is ${B(prev)}. ${B(h.at)} is a switch here, not a router: it reads only the Ethernet header.`);
    S.push(`It looks the destination MAC${eIn ? ` ${B(eIn.Destination)}` : ""} up in its bridge table, which it builds by recording the source MAC and ingress interface of every frame it receives${T("L2")}. The table says that MAC is behind ${B(out || "?")}.`);
    S.push(`The frame leaves by egress interface ${B(out || "?")}, towards ${B(next || "?")}, unchanged: same source and destination MAC, same TTL. To the routers on either side, the switch is invisible.`);
    return S;
  }
  S.push(`The frame arrives on ingress interface ${B(h.in || "?")}; the previous hop is ${B(prev)}. ${mcast && !ctl
    ? `Its destination MAC is a multicast MAC (01:00:5e plus the low 23 bits of the group address), so ${B(h.at)} accepts it`
    : `Its destination MAC${eIn ? `, ${B(eIn.Destination)},` : ""} is ${B(h.at)}'s own MAC on that interface, so it accepts it`} and removes the Ethernet header.`);

  const inOuter = A.find(nonEth);
  // ---- label switching
  if (inOuter && inOuter.proto === "mpls") {
    const labels = A.filter(x => x.proto === "mpls");
    const top = labels[0], lab = (/\b(\d{2,7})\b/.exec(top.text) || [])[1];
    S.push(`The top of the packet is an MPLS label${lab ? `, ${B(lab)}` : ""}, not an IP header. ${B(h.at)} doesn't read the destination address at all: it looks the incoming label up in its label table (LFIB)${T("MPLS")}, an exact match that doesn't depend on how many routes the Internet has.`);
    if (top.op === "pop") {
      if (labels.length > 1) S.push(`The label table says pop: it removes ${B(top.text)}, and the label below, ${B(labels[1].text)}, is now the top label.`);
      if (/vpn/i.test(top.text) && labels.length === 1) S.push(`This last label is the VPN label ${B(h.at)} itself advertised in BGP: it identifies the customer's VRF. It pops it and looks the inner destination address ${B(dst)} up in that VRF's routing table${T("L3")}.`);
      else if (labels.length === 1) S.push(`The outgoing label is implicit-null: ${B(next || "the next router")} advertised no label because the label-switched path ends there. So ${B(h.at)} pops the label one hop early (penultimate-hop popping), and ${B(next || "the next router")} receives a plain IP packet and does a single lookup.`);
    } else if (rew.some(x => x.proto === "mpls")) {
      S.push(`The label table says swap: the incoming label is replaced by the outgoing label ${B(next || "the next router")} advertised for the same FEC, and the MPLS TTL is decremented by one.`);
    } else S.push(`It forwards it on the label, towards ${B(next || "the next router")}.`);
  } else if (popped.some(x => x.proto === "vxlan")) {
    // ---- a VTEP unwrapping VXLAN
    const vni = (/vni\s*(\d+)/.exec(popped.find(x => x.proto === "vxlan").text) || [])[1];
    const outerIp = popped.find(isIp), oe = outerIp ? ipEnds(outerIp) : {};
    const routed = pushed.some(x => x.proto === "vxlan") || rew.some(x => isIp(x)) || A.slice(A.indexOf(popped[popped.length - 1]) + 1).some(x => x.proto === "eth" && /gateway/.test(x.text));
    S.push(`The outer IP header's destination address${oe.dst ? `, ${B(oe.dst)},` : ""} is ${B(h.at)}'s own VTEP address, and the UDP destination port is 4789: VXLAN. It removes the outer IP, UDP and VXLAN headers; what is left is the original Ethernet frame the server sent.`);
    S.push(routed
      ? `VNI ${B(vni || "?")} is a layer-3 VNI: it identifies the customer's VRF, not a VLAN (symmetric IRB). ${B(h.at)} routes the inner packet, destination address ${B(inner.dst || "?")}, in that VRF${T("L3")}.`
      : `VNI ${B(vni || "?")} is a layer-2 VNI: it identifies the bridge (the VLAN) the frame belongs to${T("VXLAN")}. ${B(h.at)} looks the frame's destination MAC up in that bridge's table and forwards it out of the local interface where that MAC was learned${T("L2")}.`);
    if (!routed && !pushed.length) {
      S.push(`The frame leaves by egress interface ${B(out || "?")}, towards ${B(next || "?")}, exactly as ${B(f.hops[0].at)} built it: same source and destination MAC, same TTL. Across the whole fabric, the two servers behave as if they shared one cable.`);
      return S;
    }
  } else if (popped.some(x => x.proto === "ipv6")) {
    // ---- an SRv6 end point
    S.push(`The outer IPv6 header's destination address is one of ${B(h.at)}'s SRv6 SIDs. The SID itself is the instruction (End.DT4: remove the outer header and look the inner packet up in a customer VRF)${T("SRv6")}. It removes the outer header and routes the inner packet on its destination address, ${B(dst)}${T("L3")}.`);
  } else if (ctl) {
    // ---- a join arriving at a router
    S.push(ctl.proto === "igmp"
      ? `It is an IGMP report, ${B(ctl.text)}: a host on ${B(h.in || "?")} wants the group. ${B(h.at)} adds ${B(h.in || "?")} to the group's outgoing interface list${T("Multicast")}.`
      : `It is a PIM message, ${B(ctl.text)}: the downstream router wants the group. ${B(h.at)} adds ${B(h.in || "?")} to the group's outgoing interface list${T("Multicast")}.`);
    S.push(last
      ? `${B(h.at)} already receives the group or is where the join ends, so the join stops here.`
      : `If it doesn't already receive the group, it sends its own PIM join one hop further, out of its RPF interface: the interface it uses to reach the source address or the rendezvous point${T("L3")}. Hop by hop, the joins build the distribution tree the data flows down.`);
    if (!last) S.push(leaveStep());
    return S;
  } else if (mcast && !last) {
    S.push(`Multicast data: source address ${B(src)}, destination address ${B(dst)} (the group). First the RPF check: is the ingress interface, ${B(h.in || "?")}, the interface ${B(h.at)} uses to reach the source address ${B(src)}${T("L3")}? Only then is the packet accepted; a copy arriving on any other interface is dropped, which is what keeps multicast from looping.`);
    S.push(`Then it is replicated out of every interface in the group's outgoing interface list, the ones where receivers or downstream routers joined${T("Multicast")}. One packet in, one copy out per branch of the tree.`);
  } else if (ip && !last) {
    const underlay = A.some(x => x.proto === "vxlan");
    if (sameNet && !A.some(x => x.proto === "vxlan" || x.proto === "mpls")) S.push(`Source address ${B(src)} and destination address ${B(dst)} are in the same subnet, so ${B(h.at)} doesn't route: it looks the destination MAC up in the VLAN's bridge table${T("L2")}. That MAC isn't on a local interface: EVPN learned it behind another switch's VTEP, so the frame has to be carried there.`);
    else S.push(`It looks the ${fam} destination address, ${B(dst)}, up in its routing table and takes the longest matching prefix${T("L3")}. The route gives the next hop, ${B(next || "?")}, and the egress interface, ${B(out || "?")}.${underlay ? ` This is the VXLAN outer header: ${B(h.at)} routes on the VTEP addresses only and never reads the server's packet inside.` : ""}`);
  }

  // ---- delivered
  if (last) {
    if (mcast) S.push(`A program on ${B(h.at)} joined the group ${B(dst)}, so the host accepts the packet and removes the IP header.`);
    else if (ip) S.push(`The ${fam} destination address, ${B(dst)}, is one of ${B(h.at)}'s own addresses: the packet is for this host. The kernel removes the IP header.`);
    if (tp) {
      const lp = dport || ports.sport;
      S.push(tp.proto === "tcp"
        ? `TCP destination port ${B(lp || "?")}: the kernel puts the bytes back in sequence and hands them to the program listening on that port${app ? ` (${esc(app)})` : ""}, and acknowledges them so the sender can send more.`
        : `UDP destination port ${B(lp || "?")}: the kernel hands the data straight to the program listening on that port${app ? ` (${esc(app)})` : ""}. UDP itself acknowledges nothing; anything the program needs, it does itself.`);
    }
    return S;
  }

  // ---- what it changes
  // from the flow's own rewrite list: several rewrites of one header each keep their words
  const nat = (h.packet && h.packet.rewrite || []).some(r => /^ipv[46]\s+(src|dst)/.test(r));
  for (const r of (h.packet && h.packet.rewrite || [])) {
    const proto = protoOf(r), note = String(r).trim().replace(/^outer\s+/i, "").split(/\s+/).slice(1).join(" ");
    const x = {proto};
    if (isIp(x) && /ttl|hop/i.test(note)) S.push(x.proto === "ipv6"
      ? `Hop limit decremented by one: a packet caught in a loop is discarded after at most 255 routers. IPv6 has no header checksum, so nothing else changes.`
      : `TTL decremented by one: a packet caught in a loop is discarded after at most 255 routers. The TTL is part of the IPv4 header, so the header checksum is recalculated.`);
    else if (isIp(x) && /^src/.test(note)) S.push(`NAT rewrites the source address: ${esc(note.replace(/^src\s*/, ""))}. Many homes share each public address, so ${B(h.at)} records the mapping (inside source address and source port ↔ public source address and source port) in its connection-tracking table${T("NAT")}. A reply, whose destination address and destination port are that public pair, is translated back and sent to the right home; anything arriving unasked has no mapping and is dropped.`);
    else if (isIp(x) && /^dst/.test(note)) S.push(`NAT rewrites the destination address: ${esc(note.replace(/^dst\s*/, ""))}, and records the mapping for the replies${T("NAT")}.`);
    else if (proto === "eth") S.push(`The Ethernet header is rewritten (${esc(note)}): source MAC ${B(h.at)}'s own, destination MAC the next machine's.`);
    else if ((proto === "tcp" || proto === "udp") && nat) S.push(`${proto.toUpperCase()} source port: NAT keeps it if it is free on the public address, and picks a free one if another home behind the same public address already uses it. The public source address and source port together are what tell the homes apart.`);
    else if (proto !== "mpls" && proto !== "copied") S.push(`${esc(proto.toUpperCase())}: ${esc(note)}.`);
  }
  // ---- what it adds
  const pm = pushed.filter(x => x.proto === "mpls");
  if (pm.length > 1) S.push(`It pushes two MPLS labels${T("MPLS")}. The bottom label, ${B(pm[pm.length - 1].text)}, is the VPN label the egress PE advertised in BGP: it tells that PE which customer VRF the packet is for. The top label, ${B(pm[0].text)}, is the transport label that carries the packet to that PE across the core. The core routers only ever read the top label.`);
  else if (pm.length === 1) {
    const t = pm[0].text;
    S.push(/vpn/i.test(t)
      ? `It pushes only the VPN label, ${B(t)}${T("MPLS")}: the egress PE is its direct neighbour and advertised implicit-null for its loopback, so no transport label is needed.`
      : /sid|16\d{3}/i.test(t)
        ? `It pushes ${B(t)}${T("MPLS")}: with segment routing every router has a label (its prefix SID) that means the same on every router in the domain. From here the core switches on that label and never needs the Internet's routes.`
        : `It pushes ${B(t)}${T("MPLS")}: the label the next hop advertised (by LDP) for the egress router's loopback. From here the core switches on the label.`);
  }
  const pv = pushed.find(x => x.proto === "vxlan");
  if (pv) {
    const vni = (/vni\s*(\d+)/.exec(pv.text) || [])[1];
    const oip = pushed.find(isIp), oe = oip ? ipEnds(oip) : {};
    S.push(`It encapsulates the whole Ethernet frame in VXLAN: a VXLAN header with VNI ${B(vni || "?")}; a UDP header with destination port 4789 and a source port hashed from the inner flow (so the fabric's ECMP spreads different flows across the spines); and a new outer IP header with source address ${B(oe.src || "?")} (its own VTEP) and destination address ${B(oe.dst || "?")} (the remote VTEP).`);
    S.push(`It knew the inner destination is behind ${B(oe.dst || "that VTEP")} because EVPN told it: BGP carries every MAC and IP address together with the VTEP it is behind${T("L2")}${T("VXLAN")}.`);
  }
  const p6 = pushed.find(x => x.proto === "ipv6");
  if (p6) S.push(`It encapsulates the packet in a new outer IPv6 header, ${B(p6.text)}${T("SRv6")}. The core routes on that destination address alone; the address itself (a SID) tells the egress router what to do with the packet.`);
  for (const x of pushed.filter(x => x.proto === "pim")) S.push(`It encapsulates the data in a ${B("PIM Register")} whose destination address is the rendezvous point's (unicast), until the RP joins the source's tree directly.`);
  for (const x of pushed.filter(x => !["mpls", "vxlan", "ipv6", "ipv4", "udp", "pim", "eth"].includes(x.proto))) S.push(`It adds ${B(x.text)}.`);

  // ---- which of several ways
  const outs = [].concat(h.out || []);
  if (outs.length > 1 && mcast && !ctl) S.push(`The group's outgoing interface list has ${outs.length} interfaces here (${outs.map(esc).join(", ")}): a copy leaves by each of them, not one or the other. The map follows one branch.`);
  else if (outs.length > 1) S.push(`${outs.length} equal-cost paths lead on (egress interfaces ${outs.map(esc).join(", ")}). A hash of the source and destination addresses and ports picks one, so every packet of this connection takes the same path and arrives in order${f.ecmp ? `; here the choice is pinned by ${esc(f.ecmp.pinned_by)}` : ""}.`);
  S.push(leaveStep());
  return S;

  function leaveStep() {
    const eOut = realEth("l");
    const outTop = L.find(nonEth);
    const et = outTop && outTop.proto === "mpls" ? ", EtherType 0x8847 (MPLS)" : outTop && outTop.proto === "ipv6" ? ", EtherType 0x86DD (IPv6)" : "";
    if (pushed.some(x => x.proto === "pim")) return `The Register leaves by egress interface ${B(out || "?")} as an ordinary unicast packet, in a new Ethernet frame whose destination MAC is ${B(next || "the next router")}'s${T("L2")}: the routers on the way don't know there is multicast inside.`;
    if (mcast && !ctl) return `It leaves by egress interface ${B(out || "?")} in a new Ethernet frame whose destination MAC is the group's multicast MAC: no ARP is needed, the MAC is derived from the group address.`;
    const lip = L.find(isIp), ld = lip ? ipEnds(lip).dst : null;
    if (/^224\.0\.0\./.test(ld || "")) return `It leaves by egress interface ${B(out || "?")}, destination address ${B(ld)}${ld === "224.0.0.13" ? " (all PIM routers)" : ld === "224.0.0.22" ? " (all IGMPv3 routers)" : ""}, TTL 1: only the routers on that one link receive it, and it is never forwarded further.`;
    return `A new Ethernet header: source MAC ${eOut ? B(eOut.Source) : `${B(h.at)}'s own`} on egress interface ${B(out || "?")}, destination MAC ${eOut ? `${B(eOut.Destination)} (${B(next || "the next hop")}'s)` : `${B(next || "the next hop")}'s`}, which ${v6 ? "Neighbour Discovery" : "ARP"} resolved and cached${T("L2")}${et}. Every hop builds a new Ethernet header; the source and destination addresses in the IP header stay the same end to end.`;
  }
}

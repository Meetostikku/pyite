#!/bin/sh
# EVPN multihoming helper for FRR on a stock Linux kernel. Runs in the background on every FRR node and
# does nothing until the node has a VXLAN device. It fills two gaps between FRR 10.4 and upstream Linux:
#
# 1. Remote ES MACs. zebra installs a MAC behind a remote Ethernet segment as a *dynamic* VXLAN FDB
#    entry that points at the ES nexthop group; current kernels reject that ("A nexthop fdb cannot be
#    dynamic"), so the MAC is flooded to every VTEP instead (duplicate packets). This installs the same
#    entry as static. zebra's own delete still removes it, and the group follows ES membership.
# 2. DF filtering and split horizon. FRR elects the designated forwarder, but upstream Linux has no
#    hook to apply it. Per local ES port, tc drops flooded (multicast-destination) frames that arrived
#    over VXLAN from a peer of the same ES (split horizon, local bias), and on a non-DF also those from
#    any other VTEP.
# 3. Neighbor sync. A host's ARP reply can land on the other leaf of its ES; zebra then installs the
#    neighbor on this leaf as a synced entry, which the kernel rejects ("reserved bit set"). Without it a
#    routed packet that arrives here for the host is dropped. This installs it as a NOARP entry and
#    removes it when zebra forgets the neighbor.
#
# Marks: VXLAN packets entering an uplink get skb mark 2 (from an ES peer) or 1 (from another VTEP);
# the mark survives decapsulation and bridging, so the ES port's egress filter can see where a frame
# came from. State is re-read every 2 seconds and tc is only touched when it changes.
STATE=/tmp/pyite-evpn-mh.state
INTERVAL=2

uplinks() {   # data interfaces (eth1, eth2, ...) not enslaved to a bridge or bond
  for d in /sys/class/net/eth*; do
    i=${d##*/}
    [ "$i" = eth0 ] || [ -e "$d/master" ] || echo "$i"
  done
}

fix_fdb() {   # static nhid entries for MACs behind a remote ES
  vtysh -c "show evpn es detail json" -c "show evpn mac vni all json" -c "show evpn vni json" 2>/dev/null | jq -rs '
    (.[0] | map({key: .esi, value: .nexthopGroup}) | from_entries) as $nhg
    | (.[2] | to_entries | map({key: .key, value: .value.vxlanIf}) | from_entries) as $dev
    | .[1] | to_entries[] | .key as $vni | (.value.macs // {}) | to_entries[]
    | select(.value.type == "remote" and .value.remoteEs and $nhg[.value.remoteEs] and $dev[$vni])
    | "\(.key) \($dev[$vni]) \($nhg[.value.remoteEs])"' |
  while read -r mac dev nhg; do
    bridge fdb show dev "$dev" 2>/dev/null | grep -q "^$mac nhid $nhg self" ||
      bridge fdb replace "$mac" dev "$dev" nhid "$nhg" self extern_learn static 2>/dev/null
  done
}

SYNCED=/tmp/pyite-evpn-mh.neigh
sync_neigh() {   # neighbors an ES peer learned (zebra's own sync install is rejected: "reserved bit set")
  want=$(vtysh -c "show evpn es detail json" -c "show evpn mac vni all json" -c "show evpn arp-cache vni all json" \
           -c "show evpn vni json" 2>/dev/null | jq -rs '
    ([.[0][]? | select(.accessPort) | .accessPort]) as $ports
    | (.[3] | to_entries | map({key: .key, value: .value.vxlanIf}) | from_entries) as $dev
    | .[1] as $macs
    | .[2] | to_entries[] | .key as $vni | .value | to_entries[]
    | select(.value | type == "object") | select(.value.type == "local" and (.key | test("^fe80") | not))
    | select(($macs[$vni].macs[.value.mac].intf // "") as $i | $ports | index($i))
    | "\(.key) \(.value.mac) \($dev[$vni])"')
  printf '%s\n' "$want" | while read -r ip mac vx; do
    [ -n "$ip" ] || continue
    br=$(basename "$(readlink "/sys/class/net/$vx/master" 2>/dev/null)" 2>/dev/null)
    [ -n "$br" ] || continue
    # only where the kernel tried and failed (the reply went to the ES peer); a leaf that never needs the
    # host is left alone, so zebra and the helper don't fight over an unused entry
    ip neigh show "$ip" dev "$br" 2>/dev/null | grep -q -E "FAILED|INCOMPLETE" || continue
    ip neigh replace "$ip" lladdr "$mac" dev "$br" nud noarp 2>/dev/null &&
      { grep -qx "$ip $br" "$SYNCED" 2>/dev/null || echo "$ip $br" >> "$SYNCED"; }
  done
  [ -s "$SYNCED" ] || return
  cat "$SYNCED" | while read -r ip br; do   # drop the ones zebra no longer knows
    printf '%s\n' "$want" | grep -q "^$ip " || { ip neigh del "$ip" dev "$br" 2>/dev/null; sed -i "\#^$ip $br\$#d" "$SYNCED"; }
  done
}

apply_tc() {   # $1 = desired state lines: "<es-port> <df|nondf> <peer-vtep> ..."
  printf '%s\n' "$1" > "$STATE.new"
  cmp -s "$STATE.new" "$STATE" && return
  for u in $(uplinks); do
    tc qdisc replace dev "$u" clsact 2>/dev/null
    tc filter del dev "$u" ingress 2>/dev/null
  done
  printf '%s\n' "$1" | while read -r port role peers; do
    [ -n "$port" ] || continue
    for u in $(uplinks); do
      for p in $peers; do
        tc filter add dev "$u" ingress pref 1 protocol ip flower ip_proto udp dst_port 4789 src_ip "$p" action skbedit mark 2
      done
      tc filter show dev "$u" ingress pref 2 2>/dev/null | grep -q flower ||
        tc filter add dev "$u" ingress pref 2 protocol ip flower ip_proto udp dst_port 4789 action skbedit mark 1
    done
    tc qdisc replace dev "$port" clsact 2>/dev/null
    tc filter del dev "$port" egress 2>/dev/null
    tc filter add dev "$port" egress pref 1 chain 10 protocol all flower dst_mac 01:00:00:00:00:00/01:00:00:00:00:00 action drop
    tc filter add dev "$port" egress pref 2 protocol all handle 2 fw action goto chain 10
    [ "$role" = nondf ] && tc filter add dev "$port" egress pref 3 protocol all handle 1 fw action goto chain 10
  done
  mv "$STATE.new" "$STATE"
}

# Waiting must cost nothing on the routers of a lab without VXLAN (#62): no process per tick. `sleep` is
# a separate binary in this image, so the timer is the shell's own `read -t` on a FIFO nobody writes to,
# and the VXLAN test reads sysfs with builtins (a VXLAN device's uevent says DEVTYPE=vxlan), only when
# the list of interfaces has changed since the last tick.
LINKS=- VX=1
has_vxlan() {
  now=
  for d in /sys/class/net/*; do now="$now ${d##*/}"; done
  [ "$now" = "$LINKS" ] && return $VX
  LINKS=$now VX=1
  for d in /sys/class/net/*; do
    while read -r l; do [ "$l" = DEVTYPE=vxlan ] && VX=0; done < "$d/uevent"
  done
  return $VX
}
FIFO=/tmp/pyite-evpn-mh.fifo
if rm -f "$FIFO" && mkfifo "$FIFO" && exec 3<>"$FIFO"; then
  nap() { read -r -t "$INTERVAL" _ <&3; }
else
  nap() { sleep "$INTERVAL"; }   # never a busy loop
fi

while nap || :; do
  has_vxlan 2>/dev/null || continue
  fix_fdb
  sync_neigh
  want=$(vtysh -c "show evpn es detail json" 2>/dev/null | jq -r '
    .[]? | select(.accessPort and ((.flags // []) | index("local")))
    | "\(.accessPort) \(if ((.flags // []) | index("nonDF")) then "nondf" else "df" end) \([.vteps[]?.vtep] | join(" "))"')
  apply_tc "$want"
done

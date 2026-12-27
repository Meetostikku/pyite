#!/bin/sh
# hub: the transit gateway's Linux side. Ports: eth1 the VPC's attachment, eth2 and eth3 the VPN's two tunnel
# endpoints (each on its own path through the Internet), eth4 and eth5 the Direct Connect gateway's links to the
# two circuit locations (dx1, dx2), eth6 the provider's control network.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.23/24 dev eth6
ip link set eth6 mtu 1500 up
for p in eth1 eth2 eth3 eth4 eth5; do ip link set "$p" mtu 1500 up; done
# Each tunnel's packets leave by its own path: by source address, tunnel 1 (203.0.113.11) through inet1 and
# tunnel 2 (203.0.113.13) through inet2. cloudsync puts the addresses on eth2 and eth3; these are the Internet's
# routes back to the customer gateway, which no cloud API holds.
ip route replace default via 203.0.113.10 dev eth2 onlink table 211
ip route replace default via 203.0.113.12 dev eth3 onlink table 213
ip rule add pref 50 from 203.0.113.11 lookup 211 2>/dev/null
ip rule add pref 51 from 203.0.113.13 lookup 213 2>/dev/null
cat > /usr/local/bin/dxgw-association <<'SH'
#!/bin/sh
# dxgw-association: the Direct Connect gateway's association with the transit gateway, which moto has no API for
# (it has no Direct Connect at all). Once cloudsync has made the route table tgw-rt (a VRF), the DX gateway's two
# links (eth4 to dx1, eth5 to dx2) join it, with an iBGP session to each circuit location. Routes the DX gateway
# brings are propagated into tgw-rt. Toward the circuits, the cloud's ranges (10.0.0.0/8 here) go out only if they
# are in the association's allowed prefixes, which `dx-gateway` on ctl sets and serves on the control network
# (http://10.250.0.10:8079/allowed-prefixes); the list starts as the VPC's range, 10.20.0.0/16.
applied=""
while sleep 3; do
  ip link show tgw-rt >/dev/null 2>&1 || continue
  for p in eth4:10.255.101.1 eth5:10.255.102.1; do
    dev=${p%%:*}; addr=${p#*:}
    ip -o link show "$dev" | grep -q "master tgw-rt" || { ip link set "$dev" master tgw-rt && echo "$(date +%T) $dev joins tgw-rt"; }
    ip -o addr show dev "$dev" | grep -q " $addr/31" || ip addr replace "$addr/31" dev "$dev"
  done
  if ! vtysh -c "show bgp vrf tgw-rt neighbors 10.255.101.0 json" 2>/dev/null | grep -q '"remoteAs"'; then
    vtysh -c 'configure terminal' \
      -c 'ip prefix-list DXGW-ALLOWED seq 10 permit 10.20.0.0/16' \
      -c 'ip prefix-list CLOUD-RANGES seq 10 permit 10.0.0.0/8 le 32' \
      -c 'route-map TO-DXGW permit 10' -c 'match ip address prefix-list DXGW-ALLOWED' -c 'exit' \
      -c 'route-map TO-DXGW deny 20' -c 'match ip address prefix-list CLOUD-RANGES' -c 'exit' \
      -c 'route-map TO-DXGW permit 30' -c 'exit' \
      -c 'router bgp 64512 vrf tgw-rt' -c 'no bgp ebgp-requires-policy' \
      -c 'neighbor DXGW peer-group' -c 'neighbor DXGW remote-as internal' \
      -c 'neighbor DXGW description Direct Connect gateway (circuit locations)' \
      -c 'neighbor 10.255.101.0 peer-group DXGW' -c 'neighbor 10.255.102.0 peer-group DXGW' \
      -c 'address-family ipv4 unicast' -c 'redistribute kernel' -c 'neighbor DXGW route-map TO-DXGW out' \
      -c 'exit-address-family' \
      && echo "$(date +%T) BGP to the DX gateway's locations in tgw-rt" && applied="10.20.0.0/16"
  fi
  # the association's allowed prefixes, as dx-gateway on ctl last set them (kept as they are if ctl doesn't answer)
  want=$(wget -q -T 2 -O - http://10.250.0.10:8079/allowed-prefixes 2>/dev/null \
    | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$' | sort -u | tr '\n' ' ')
  [ -n "$want" ] && [ -n "$applied" ] && [ "$want" != "$applied " ] && [ "$want" != "$applied" ] || continue
  set -- -c 'configure terminal' -c 'no ip prefix-list DXGW-ALLOWED'
  i=10; for c in $want; do set -- "$@" -c "ip prefix-list DXGW-ALLOWED seq $i permit $c"; i=$((i+10)); done
  vtysh "$@" -c 'end' -c 'clear bgp vrf tgw-rt 10.255.101.0 soft out' -c 'clear bgp vrf tgw-rt 10.255.102.0 soft out' \
    && echo "$(date +%T) allowed prefixes now: $want" && applied="$want"
done
SH
chmod 755 /usr/local/bin/dxgw-association
setsid nohup /usr/local/bin/dxgw-association >/var/log/dxgw.log 2>&1 < /dev/null &
setsid nohup pyite-cloudsync-agent --node hub >/dev/null 2>&1 < /dev/null &

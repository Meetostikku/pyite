# hq: head office's edge. Its servers have private addresses only, it hides them behind its one public address
# (masquerade), and its firewall lets nothing in from the Internet that it didn't ask for: no port is open
# (counter inbound_dropped counts what it turned away).
ip route del default dev eth0 2>/dev/null
for _ in $(seq 60); do ip link show eth4 >/dev/null 2>&1 && break; sleep 0.5; done
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; done
# FRR sets the interface addresses from start.conf; a route via a gateway needs them, so wait for them
for _ in $(seq 120); do ip -4 addr show eth4 | grep -q 'inet 198\.51\.100\.10/' && break; sleep 0.5; done
ip addr add 198.51.100.10/30 dev eth4 2>/dev/null   # the same address FRR sets: in place even if FRR is late
ip route replace default via 198.51.100.9
nft -f - <<'NFT'
table inet hq {
  counter inbound_dropped { }
  chain input {
    type filter hook input priority filter; policy accept;
    iifname "eth4" ct state established,related accept
    iifname "eth4" counter name inbound_dropped drop
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname "eth4" ct state established,related accept
    iifname "eth4" counter name inbound_dropped drop
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth4" masquerade
  }
}
NFT

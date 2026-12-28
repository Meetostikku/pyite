# br1: branch 1's edge. It sends the branch straight out of its broadband, with source NAT (masquerade) to its
# one public address, as a small office router does. Its WireGuard key is a test value for this lab only.
ip route del default dev eth0 2>/dev/null
for _ in $(seq 60); do ip link show eth2 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500; ip link set eth2 mtu 1500
# FRR sets the interface addresses from start.conf; a route via a gateway needs them, so wait for them
for _ in $(seq 120); do ip -4 addr show eth2 | grep -q 'inet 203\.0\.113\.2/' && break; sleep 0.5; done
ip addr add 203.0.113.2/30 dev eth2 2>/dev/null   # the same address FRR sets: in place even if FRR is late
ip route replace default via 203.0.113.1
mkdir -p /etc/wireguard && (umask 077; echo 'mPkNhLCYxmE/+z+b42Rr9wKtbNrbSEluDwMHRXUCUEc=' > /etc/wireguard/private.key)
nft -f - <<'NFT'
table ip branch {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" masquerade
  }
}
NFT
# pop-watch PEER MARK TABLE: every second, ping the PoP's end of the tunnel. After three misses in a row, packets
# carrying MARK leave by TABLE (an `ip rule`): that class fails open. After three answers in a row, the rule goes
# and the class is back in the tunnel. Every change is a line in its log. (Used in sse-pop-pop-outage.)
cat > /usr/local/bin/pop-watch <<'WATCH'
#!/bin/sh
peer=$1 mark=$2 table=$3 miss=0 ok=0 state=tunnel
echo "$(date +%T) watching $peer: mark $mark fails open to table $table"
while :; do
  if ping -c1 -W1 "$peer" >/dev/null 2>&1; then ok=$((ok+1)); miss=0; else miss=$((miss+1)); ok=0; fi
  if [ $state = tunnel ] && [ $miss -ge 3 ]; then
    ip rule add fwmark "$mark" lookup "$table" priority 100 2>/dev/null; state=open
    echo "$(date +%T) $peer missed 3 probes: mark $mark fails open (local breakout)"
  elif [ $state = open ] && [ $ok -ge 3 ]; then
    while ip rule del fwmark "$mark" lookup "$table" priority 100 2>/dev/null; do :; done; state=tunnel
    echo "$(date +%T) $peer answers again: mark $mark back in the tunnel"
  fi
  sleep 1
done
WATCH
chmod 755 /usr/local/bin/pop-watch

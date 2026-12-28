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

# --- sse-pop fwaas task1 ---
ip link add wg-pop1 type wireguard 2>/dev/null
wg set wg-pop1 private-key /etc/wireguard/private.key listen-port 51820 \
  peer k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E= endpoint 198.51.100.2:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr replace 10.250.0.3/31 dev wg-pop1
ip link set wg-pop1 mtu 1420 up
ip route replace 198.51.100.2/32 via 203.0.113.1
ip route replace default dev wg-pop1
nft delete table ip branch 2>/dev/null; true

# --- sse-pop two-pops task1 ---
ip link add wg-pop2 type wireguard 2>/dev/null
wg set wg-pop2 private-key /etc/wireguard/private.key listen-port 51830 \
  peer ht3+0VmHjV6nqLmMhWHskiu6L/+5atAHBrgR5e9Objc= endpoint 198.51.100.6:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr replace 10.250.1.3/31 dev wg-pop2
ip link set wg-pop2 mtu 1420 up
ip route replace 198.51.100.6/32 via 203.0.113.1

# --- sse-pop two-pops task2 ---
ip route replace default dev wg-pop2

# --- sse-pop pop-outage task1 ---
nft -f - <<'NFT'
table ip branch
delete table ip branch
table ip branch {
  # the class that fails open: the SaaS application, and the DNS server the branch needs to find it
  set fail_open { type ipv4_addr; elements = { 192.0.2.16, 192.0.2.53 } }
  chain prerouting {
    type filter hook prerouting priority mangle; policy accept;
    iifname "eth1" ip daddr @fail_open meta mark set 0x10
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" ip saddr 10.1.0.0/24 masquerade
  }
}
NFT
# table 10: the branch's own way out, its broadband
ip route replace default via 203.0.113.1 table 10
pkill -f 'pop-watch ' 2>/dev/null; sleep 0.2
setsid pop-watch 10.250.1.2 0x10 10 </dev/null >/var/log/pop-watch.log 2>&1 &

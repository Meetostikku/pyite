# hq, e1 and e2: each one's WireGuard key and tunnels (the keys are fixed test values for this lab only),
# the edges' firewall from the overlay into the LAN, and overlay-track, which Task 2 starts.
ip route del default dev eth0 2>/dev/null
mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
HQ=PuC/KmgT8ZruqbInqLmUV44RwuoFdjzVYTkeVDOdNys=
E1=jDQJV4z/sQnT1bmv5VlIBGicFEMYfbE50ym3LuE5hgI=
E2=G1nAOOC50ymGPBRojvBaQoY5yjbKDkMWWjjyFs0eEGg=
tunnel() {   # tunnel NAME ADDRESS/31 LISTEN-PORT PEER-KEY ENDPOINT
  ip link add "$1" type wireguard
  wg set "$1" listen-port "$3" private-key /etc/wireguard/private.key peer "$4" allowed-ips 0.0.0.0/0 endpoint "$5"
  ip addr replace "$2" dev "$1"
  ip link set "$1" up
}
case "$(hostname)" in
  hq)
    (umask 077; echo yKaoSEcGN59GaDZwdkMzsDg0qS5xEVNx2/TZNpR6x1s= > /etc/wireguard/private.key)
    tunnel wgm-e1 10.201.0.10/31 51005 $E1 172.16.5.2:51000      # to e1 over the private WAN
    tunnel wgi-e2 10.202.0.10/31 52005 $E2 203.0.113.18:52000    # to e2 over the Internet
    ;;
  e1)
    (umask 077; echo MEl1b+YecXtF5oq9e0Q/WIWWvoK58hr4yQFbZwnOb0M= > /etc/wireguard/private.key)
    tunnel wgm-hq 10.201.0.11/31 51000 $HQ 172.16.0.2:51005
    ;;
  e2)
    (umask 077; echo sEB1df0wxvCWcRL4TSBgl1HH9JSZgMBwe5Urkft/6Eg= > /etc/wireguard/private.key)
    tunnel wgi-hq 10.202.0.11/31 52000 $HQ 198.51.100.2:52005
    ;;
esac
[ "$(hostname)" = hq ] && exit 0

# vrrp4-5, the gateway's virtual MAC, must stay down until vrrpd makes this edge the master (Task 1): the
# node's exec set it protodown. But when eth1, its lower device, gets its carrier later (sw brings its ports
# up in its own time), vrrp4-5 can take the carrier over from eth1 and answer for 10.5.0.1 while ip link still
# says protodown on, so pc had a gateway with no VRRP at all (Gitea #2883). So wait until eth1 is up, and
# until vrrp4-5 has no carrier and zebra shows it protodown, three seconds in a row; setting protodown off
# and on again takes the carrier away. A lab that can't get there fails its setup instead of starting wrong.
n=0 ok=0
while [ $ok -lt 3 ]; do
  [ $n -ge 90 ] && { echo "edge.sh: vrrp4-5 still answers for the gateway after 90 s (eth1 carrier $(cat /sys/class/net/eth1/carrier 2>/dev/null), vrrp4-5 carrier $(cat /sys/class/net/vrrp4-5/carrier 2>/dev/null))" >&2; exit 1; }
  if [ "$(cat /sys/class/net/eth1/carrier 2>/dev/null)" = 1 ] &&
     [ "$(cat /sys/class/net/vrrp4-5/carrier 2>/dev/null)" = 0 ] &&
     ip -d link show vrrp4-5 | grep -q 'protodown on' &&
     vtysh -c 'show interface vrrp4-5' 2>/dev/null | grep -q 'protodown: on'; then
    ok=$((ok + 1))
  else
    ok=0
    if [ "$(cat /sys/class/net/vrrp4-5/carrier 2>/dev/null)" = 1 ] && vtysh -c 'show interface vrrp4-5' >/dev/null 2>&1; then
      echo "edge.sh: vrrp4-5 had a carrier with no VRRP: protodown again" >&2
      ip link set vrrp4-5 protodown off; ip link set vrrp4-5 protodown on
    fi
  fi
  sleep 1; n=$((n + 1))
done

# The edge's firewall between the overlay and the LAN, stateful like most branch firewalls: the LAN may open
# connections to the overlay; from the overlay, only packets of connections this edge has already seen
# start (ct state established,related) go on to the LAN.
nft -f - <<'NFT'
table inet edge_fw {
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname "wg*" oifname "eth1" ct state established,related accept
    iifname "wg*" oifname "eth1" counter drop comment "from the overlay into the LAN: replies only"
  }
}
NFT

# overlay-track: VRRP tracking of the overlay for FRR's vrrpd, which has no tracking of its own
cat > /usr/local/bin/overlay-track <<'SH'
#!/bin/sh
# overlay-track: lower a VRRP group's priority while this edge's overlay is down: while its BGP session to
# the hub, over the tunnel, is not Established. routing-vrrp's vrrp-track does the same for a link.
#   overlay-track NEIGHBOR VRID DECREMENT   track the BGP session to NEIGHBOR (runs in the background)
#   overlay-track                           show what is tracked, and the log
#   overlay-track stop                      stop tracking and put the configured priority back
# It asks bgpd once a second (show bgp neighbors NEIGHBOR json: bgpState), and every change goes through
# vtysh as "vrrp VRID priority N" on the group's interface, so show vrrp and show running-config show it.
# The log is /var/log/overlay-track.log, with milliseconds.
STATE=/run/overlay-track
LOG=/var/log/overlay-track.log
stamp() { python3 -c 'import datetime; print(datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3])'; }
bgp_state() {
  vtysh -c "show bgp neighbors $1 json" 2>/dev/null | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
except ValueError:
    d = {}
print(next(iter(d.values()), {}).get("bgpState", "unknown") if d else "unknown")'
}
set_prio() {   # set_prio LAN VRID PRIO
  vtysh -c 'configure terminal' -c "interface $1" -c "vrrp $2 priority $3" -c end >/dev/null
}

case "$1" in
  "")
    if [ -f $STATE/args ] && kill -0 "$(cat $STATE/pid)" 2>/dev/null; then
      read -r nb vrid dec base lan < $STATE/args
      low=$((base - dec)); [ $low -lt 1 ] && low=1
      echo "tracking BGP to $nb for VRRP group $vrid on $lan: priority $base while established, $low while not"
    else
      echo "not tracking anything"
    fi
    [ -f $LOG ] && { echo "log:"; tail -n 8 $LOG; }
    exit 0 ;;
  stop)
    [ -f $STATE/pid ] || { echo "not tracking anything"; exit 0; }
    read -r nb vrid dec base lan < $STATE/args
    kill -TERM -- "-$(cat $STATE/pid)" 2>/dev/null
    set_prio "$lan" "$vrid" "$base"
    echo "$(stamp) stopped; vrrp $vrid priority $base" >> $LOG
    rm -rf $STATE
    echo "stopped tracking $nb; VRRP group $vrid is back at priority $base"
    exit 0 ;;
  --watch)
    shift; nb=$1 vrid=$2 dec=$3 base=$4 lan=$5
    low=$((base - dec)); [ $low -lt 1 ] && low=1
    last=""
    while :; do
      st=$(bgp_state "$nb")
      if [ "$st" = Established ]; then s=up p=$base; else s=down p=$low; fi
      if [ "$s" != "$last" ]; then
        last=$s
        set_prio "$lan" "$vrid" "$p"
        echo "$(stamp) BGP to $nb $st: vrrp $vrid priority $p" >> $LOG
      fi
      sleep 1
    done ;;
esac

[ $# -eq 3 ] || { echo "usage: overlay-track NEIGHBOR VRID DECREMENT | overlay-track | overlay-track stop"; exit 2; }
nb=$1 vrid=$2 dec=$3
set -- $(vtysh -c "show vrrp $vrid json" | python3 -c 'import json, sys
g = (json.load(sys.stdin) or [{}])[0]
print(g.get("interface", ""), g.get("priority", ""))' 2>/dev/null)
lan=$1 base=$2
[ -n "$lan" ] && [ -n "$base" ] || { echo "no VRRP group $vrid here (show vrrp)"; exit 1; }
[ "$(bgp_state "$nb")" = unknown ] && { echo "no BGP neighbor $nb here (show bgp summary)"; exit 1; }
[ -f $STATE/pid ] && "$0" stop >/dev/null
mkdir -p $STATE
echo "$nb $vrid $dec $base $lan" > $STATE/args
setsid "$0" --watch "$nb" "$vrid" "$dec" "$base" "$lan" </dev/null >/dev/null 2>&1 &
echo $! > $STATE/pid
echo "$(stamp) tracking BGP to $nb for vrrp $vrid on $lan, decrement $dec (priority $base)" >> $LOG
sleep 1
"$0"
SH
chmod 755 /usr/local/bin/overlay-track
true

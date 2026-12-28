# Installs vrrp-track on r1 and r2: interface tracking for FRR's vrrpd, which has none of its own
# (its VRRP commands are only priority, preempt, interval, addresses, version and shutdown).
# Nothing is tracked until you run it (Task 4).
cat > /usr/local/bin/vrrp-track <<'SH'
#!/bin/sh
# vrrp-track: lower a VRRP group's priority while an interface is down, the way a vendor's
# "track interface ... decrement N" does.
#   vrrp-track IFACE VRID DECREMENT   start tracking IFACE for VRRP group VRID (runs in the background)
#   vrrp-track                        show what is tracked, and the log
#   vrrp-track stop                   stop tracking and put the configured priority back
# Every change goes through vtysh as "vrrp VRID priority N" on the group's interface, so
# `show vrrp` and `show running-config` show it. The log is /var/log/vrrp-track.log.
STATE=/run/vrrp-track
LOG=/var/log/vrrp-track.log
stamp() { date '+%H:%M:%S'; }
is_up() { ip -o link show dev "$1" 2>/dev/null | grep -q 'LOWER_UP'; }
set_prio() {   # set_prio LAN VRID PRIO
  vtysh -c 'configure terminal' -c "interface $1" -c "vrrp $2 priority $3" -c end >/dev/null
}

case "$1" in
  "")
    if [ -f $STATE/args ] && kill -0 "$(cat $STATE/pid)" 2>/dev/null; then
      read -r iface vrid dec base lan < $STATE/args
      low=$((base - dec)); [ $low -lt 1 ] && low=1
      echo "tracking $iface for VRRP group $vrid on $lan: priority $base while $iface is up, $low while it is down"
    else
      echo "not tracking anything"
    fi
    [ -f $LOG ] && { echo "log:"; tail -n 8 $LOG; }
    exit 0 ;;
  stop)
    [ -f $STATE/pid ] || { echo "not tracking anything"; exit 0; }
    read -r iface vrid dec base lan < $STATE/args
    kill -TERM -- "-$(cat $STATE/pid)" 2>/dev/null
    set_prio "$lan" "$vrid" "$base"
    echo "$(stamp) stopped; vrrp $vrid priority $base" >> $LOG
    rm -rf $STATE
    echo "stopped tracking $iface; VRRP group $vrid is back at priority $base"
    exit 0 ;;
  --watch)
    shift; iface=$1 vrid=$2 dec=$3 base=$4 lan=$5
    low=$((base - dec)); [ $low -lt 1 ] && low=1
    last=""
    check() {
      if is_up "$iface"; then s=up p=$base; else s=down p=$low; fi
      [ "$s" = "$last" ] && return
      last=$s
      set_prio "$lan" "$vrid" "$p"
      echo "$(stamp) $iface $s: vrrp $vrid priority $p" >> $LOG
    }
    check
    ip monitor link | while read -r line; do check; done
    exit 0 ;;
esac

[ $# -eq 3 ] || { echo "usage: vrrp-track IFACE VRID DECREMENT | vrrp-track | vrrp-track stop"; exit 2; }
iface=$1 vrid=$2 dec=$3
ip link show dev "$iface" >/dev/null 2>&1 || { echo "no interface $iface"; exit 1; }
set -- $(vtysh -c "show vrrp $vrid json" | python3 -c 'import json, sys
g = (json.load(sys.stdin) or [{}])[0]
print(g.get("interface", ""), g.get("priority", ""))' 2>/dev/null)
lan=$1 base=$2
[ -n "$lan" ] && [ -n "$base" ] || { echo "no VRRP group $vrid here (show vrrp)"; exit 1; }
[ -f $STATE/pid ] && "$0" stop >/dev/null
mkdir -p $STATE
echo "$iface $vrid $dec $base $lan" > $STATE/args
setsid "$0" --watch "$iface" "$vrid" "$dec" "$base" "$lan" </dev/null >/dev/null 2>&1 &
echo $! > $STATE/pid
echo "$(stamp) tracking $iface for vrrp $vrid on $lan, decrement $dec (priority $base)" >> $LOG
sleep 1
"$0"
SH
chmod 755 /usr/local/bin/vrrp-track

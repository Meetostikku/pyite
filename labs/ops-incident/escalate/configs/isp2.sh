#!/bin/sh
# isp2: the other provider's router (AS 64512). Its routing is configs/isp2.conf. This script only installs
# isp2-trouble, the lab's stand-in for a fault inside isp2's network that Copperleaf can't see or fix: Part 2's
# Tests entry (and the reference solution) starts it.
#
#   isp2-trouble start [CYCLES]   from now on, CYCLES times (default 15, about 15 minutes): for 40 s isp2 sends
#                                 nothing out of its two BGP links (to edge2 and to isp1), not even its own BGP
#                                 keepalives, so both sessions time out after 9 s (its hold time); then for 20 s it
#                                 works again and the sessions come back. Started twice, the second start does nothing.
#   isp2-trouble status           running or not, and the log
#   isp2-trouble stop             ends it at once (isp2's NOC fixes it early)
# Every change goes to /var/log/isp2-trouble.log with its time in UTC. The drop is an nftables table of its own
# (inet isp2trouble): `nft list ruleset` on isp2 shows it while it is in place.
cat > /usr/local/bin/isp2-trouble <<'SH'
#!/bin/sh
log=/var/log/isp2-trouble.log; pid=/run/isp2-trouble.pid
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
running() { [ -s $pid ] && kill -0 "$(cat $pid)" 2>/dev/null; }
drop() {
  nft add table inet isp2trouble
  nft add chain inet isp2trouble out '{ type filter hook output priority 0; }'
  nft add chain inet isp2trouble fwd '{ type filter hook forward priority 0; }'
  nft add rule inet isp2trouble out oifname '{ "eth1", "eth2" }' drop
  nft add rule inet isp2trouble fwd oifname '{ "eth1", "eth2" }' drop
}
clear() { nft delete table inet isp2trouble 2>/dev/null; }
case ${1:-} in
  start)
    if running || [ -f /run/isp2-trouble.done ]; then echo "isp2-trouble: already started (isp2-trouble status)"; exit 0; fi
    n=${2:-15}
    setsid sh -c '
      echo $$ > '$pid'
      i=0
      while [ $i -lt '$n' ]; do
        i=$((i + 1))
        /usr/local/bin/isp2-trouble _drop; echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) cycle $i/'$n': isp2 drops everything it sends to edge2 and isp1" >> '$log'
        sleep 40
        /usr/local/bin/isp2-trouble _clear; echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) cycle $i/'$n': isp2 forwards again" >> '$log'
        sleep 20
      done
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) over: isp2 is stable again" >> '$log'
      touch /run/isp2-trouble.done; rm -f '$pid'
    ' </dev/null >/dev/null 2>&1 &
    echo "isp2-trouble: started, $n cycles of 40 s down and 20 s up (log: $log)" ;;
  _drop) clear; drop ;;
  _clear) clear ;;
  stop)
    running && kill "$(cat $pid)"; rm -f $pid; clear; touch /run/isp2-trouble.done
    echo "$(now) stopped: isp2 is stable again" >> $log; echo "isp2-trouble: stopped" ;;
  status)
    if running; then echo "isp2-trouble: running"; elif [ -f /run/isp2-trouble.done ]; then echo "isp2-trouble: over"; else echo "isp2-trouble: not started"; fi
    tail -n 6 $log 2>/dev/null ;;
  *) sed -n '5,12p' /pyite-init.sh; exit 2 ;;
esac
SH
chmod 755 /usr/local/bin/isp2-trouble
touch /var/log/isp2-trouble.log

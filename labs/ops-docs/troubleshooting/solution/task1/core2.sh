# Ticket 1: core2's lldpd start-up file limits it to eth1 (an interface pattern): drop that line, then restart lldpd
# as the image starts it, so its settings come from the files exactly as after the next reboot
set -eu
echo "solution: Ticket 1, step 1/3, core2's /etc/lldpd.d/copperleaf.conf"
sed -i '/^configure system interface pattern/d' /etc/lldpd.d/copperleaf.conf
echo "solution: Ticket 1, step 2/3, restart lldpd (it reads the file at start)"
# lldpd's processes, by pid file, by name and by command line (whichever this system's tools find)
pids="$(cat /run/lldpd.pid /var/run/lldpd.pid 2>/dev/null || true) $(pidof lldpd 2>/dev/null || true)"
pids="$pids $(ps -o pid,args 2>/dev/null | awk '/lldpd/ && !/awk/ {print $1}' || true)"
for p in $pids; do kill "$p" 2>/dev/null || true; done
for i in $(seq 20); do lldpcli show configuration </dev/null >/dev/null 2>&1 || break; sleep 0.5; done
if lldpcli show configuration </dev/null >/dev/null 2>&1; then echo "lldpd did not stop (pids: $pids)" >&2; exit 1; fi
lldpd -I '*,!eth0,!lo' -M 4 </dev/null >/dev/null 2>&1 || { echo "lldpd did not start" >&2; exit 1; }
for i in $(seq 20); do lldpcli show configuration </dev/null >/dev/null 2>&1 && break; sleep 0.5; done
chmod 666 /var/run/lldpd.socket /run/lldpd.socket 2>/dev/null || true
lldpcli show configuration </dev/null | grep -E 'Interface pattern:|Port ID TLV subtype'

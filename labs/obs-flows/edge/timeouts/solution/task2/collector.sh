# Task 1: wait until the collector holds three or more records of cli1's transfer, at most 240 s, rather than
# a fixed time that races a loaded machine (#1818). The same query as the check.
i=0
while [ $i -lt 48 ]; do
  n=$(nfdump -R /var/lib/flows -N -q -A srcip,srcport,dstip,dstport -o 'fmt:%fl' 'src ip 192.168.11.10 and dst ip 203.0.113.10 and dst port 5201' 2>/dev/null | sort -n | tail -n 1 | tr -d ' ')
  [ "${n:-0}" -ge 3 ] 2>/dev/null && break
  sleep 5; i=$((i + 1))
done
echo "records of the transfer: ${n:-0} after $((i * 5)) s"

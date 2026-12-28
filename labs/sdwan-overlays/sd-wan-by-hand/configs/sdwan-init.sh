# An SD-WAN edge built from parts: two WireGuard tunnels (wgm over the private WAN, wgi over the
# Internet) and the sla-steer script. The keys are fixed test values for this lab only.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
case "$(hostname)" in
  edge1) key=6NJaslxc1YxrZ7y7u1b52emG1DKJRhtKHdPf5Z2zxnI= ; peer=JXlh0q+aVIr9JOl/Qev3hMdTepyl+0mj5nBU922po1U=
         me_m=10.200.1.1 me_i=10.200.2.1 far_m=172.16.2.2 far_i=198.51.100.2 lan=10.9.0.0/24 ;;
  edge2) key=ELkBxlfzWJCyiSPcRX31biACo6xkmHiwJzckKqh6138= ; peer=XaLhyPJft1H03MRMjG+CjHRmG9HtM0FhyttaHIbwJEM=
         me_m=10.200.1.2 me_i=10.200.2.2 far_m=172.16.1.2 far_i=203.0.113.2 lan=10.1.0.0/24 ;;
esac
(umask 077; echo "$key" > /etc/wireguard/private.key)
ip link add wgm type wireguard
wg set wgm listen-port 51821 private-key /etc/wireguard/private.key \
   peer "$peer" endpoint "$far_m:51821" allowed-ips "10.200.1.0/30,$lan" persistent-keepalive 10
ip addr add "$me_m/30" dev wgm
ip link set wgm up
ip link add wgi type wireguard
wg set wgi listen-port 51822 private-key /etc/wireguard/private.key \
   peer "$peer" endpoint "$far_i:51822" allowed-ips "10.200.2.0/30,$lan" persistent-keepalive 10
ip addr add "$me_i/30" dev wgi
ip link set wgi up
# sla-steer: the "brain" of this home-made SD-WAN. Configured in Task 2, not running yet.
cat > /usr/local/bin/sla-steer <<'SCRIPT'
#!/bin/sh
# sla-steer: probe each WAN path once a second and keep each traffic class on a path that
# meets its service level (SLA). Reads /etc/sla-steer.conf:
#   path  <interface> <probe address>
#   class <name> <route table> <preferred interface> <fallback interface> <max rtt ms> <max loss %>
# Keeps the last 5 probes per path. Writes what it decided to /run/sla-steer/status.
CONF=/etc/sla-steer.conf
STATE=/run/sla-steer
WINDOW=5
mkdir -p "$STATE"
# meets <interface> <max rtt> <max loss>: is this path inside the SLA right now?
meets() {
  awk -v rtt="$2" -v loss="$3" '
    { n++; if ($1 == "lost") lost++; else { sum += $1; ok++ } }
    END { if (n == 0) exit 1
          l = 100 * lost / n; a = ok ? sum / ok : 9999
          exit !(l <= loss && a <= rtt) }' "$STATE/$1.window"
}
summary() {
  awk '{ n++; if ($1 == "lost") lost++; else { sum += $1; ok++ } }
       END { printf "rtt %.1f ms, loss %d%%", ok ? sum / ok : 0, n ? 100 * lost / n : 0 }' "$STATE/$1.window"
}
while :; do
  grep '^path ' "$CONF" | while read -r _ ifc addr; do
    r=$(ping -n -c1 -W1 -I "$ifc" "$addr" 2>/dev/null | sed -n 's/.*time=\([0-9.]*\) ms.*/\1/p')
    { [ -f "$STATE/$ifc.window" ] && tail -n $((WINDOW - 1)) "$STATE/$ifc.window"; echo "${r:-lost}"; } \
      > "$STATE/$ifc.tmp" && mv "$STATE/$ifc.tmp" "$STATE/$ifc.window"
  done
  {
    date '+%H:%M:%S'
    grep '^path ' "$CONF" | while read -r _ ifc addr; do echo "path $ifc: $(summary "$ifc")"; done
    grep '^class ' "$CONF" | while read -r _ name table pref fb rtt loss; do
      if meets "$pref" "$rtt" "$loss"; then use=$pref
      elif meets "$fb" "$rtt" "$loss"; then use=$fb
      else use=$pref; fi
      ip route replace default dev "$use" table "$table"
      echo "class $name (table $table, SLA $rtt ms / $loss%): via $use"
    done
  } > "$STATE/status.tmp" && mv "$STATE/status.tmp" "$STATE/status"
  sleep 1
done
SCRIPT
chmod 755 /usr/local/bin/sla-steer

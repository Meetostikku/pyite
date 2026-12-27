#!/bin/sh
# Task 2: dead peer detection (DPD) that notices a silent path in seconds, and a tunnel interface that follows it.
# 1. The hook strongSwan runs when a tunnel's child SA comes up or goes down: the XFRM interface of the same
#    name goes up or down with it, so BGP on onprem1 drops that tunnel's session at once.
cat > /etc/swanctl/tunnel-updown.sh <<'SH'
#!/bin/sh
case "$PLUTO_VERB" in
  up-client) ip link set "$PLUTO_CONNECTION" up ;;
  down-client) ip link set "$PLUTO_CONNECTION" down ;;
esac
SH
chmod 755 /etc/swanctl/tunnel-updown.sh
# 2. charon's own settings: IKE retransmissions 1 s apart, 2 of them, so a DPD check fails after 3 s; and charon
#    stays root, as the hook changes interfaces (this image's charon otherwise drops to its own user)
before=$(cat /etc/strongswan.d/pyite.conf /etc/swanctl/conf.d/cloud.conf 2>/dev/null)
printf 'charon {\n  install_routes = no\n  user = root\n  retransmit_timeout = 1\n  retransmit_base = 1\n  retransmit_tries = 2\n}\n' \
  > /etc/strongswan.d/pyite.conf
# 3. Each tunnel: a check after 2 s without a packet from the cloud, restart for ever (keyingtries = 0), the hook
f=/etc/swanctl/conf.d/cloud.conf
sed -i 's/dpd_delay = 10s/dpd_delay = 2s/' $f
grep -q 'keyingtries' $f || sed -i 's/^    dpd_delay = 2s$/    dpd_delay = 2s\n    keyingtries = 0/' $f
grep -q 'updown' $f || sed -i 's|^        dpd_action = restart$|        dpd_action = restart\n        updown = /etc/swanctl/tunnel-updown.sh|' $f
# 4. Restart charon so that it runs with all of it (only if something changed): both tunnels come up again
#    (start_action = start). An IKE SA keeps the settings it was made with, so a reload alone isn't enough.
pid=$(cat /var/run/charon.pid 2>/dev/null)
if [ "$before" != "$(cat /etc/strongswan.d/pyite.conf /etc/swanctl/conf.d/cloud.conf)" ] && [ -n "$pid" ]; then
  kill "$pid" 2>/dev/null
  for i in $(seq 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
fi
swanctl --stats >/dev/null 2>&1 || (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
for i in $(seq 20); do swanctl --stats >/dev/null 2>&1 && break; sleep 0.5; done
swanctl --load-all >/dev/null
# 5. Wait for both tunnels and their BGP sessions; a session left waiting for its retry timer is started again
for n in 169.254.10.1 169.254.10.5; do
  for i in $(seq 30); do
    vtysh -c "show bgp neighbors $n json" | grep -q '"bgpState":"Established"' && break
    [ "$i" = 10 ] && vtysh -c "clear ip bgp $n" >/dev/null
    sleep 1
  done
done

#!/bin/sh
# sw1: the corporate LAN switch (a Linux bridge). The WIDS wired-side check runs here.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link add br0 type bridge 2>/dev/null || true
for i in eth1 eth2 eth3; do ip link set $i master br0 2>/dev/null || true; ip link set $i up; done
ip link set br0 up
mkdir -p /opt/wids /root/wids
# --- our wired-side check: flag MAC addresses learned on the LAN that are not on the known list ---
cat > /opt/wids/lan-check.sh <<'LAN'
#!/bin/sh
KNOWN=/root/wids/lan-known.txt
echo "== sw1 MAC table (learned) =="
bridge fdb show | grep -vE 'permanent|master br0 self|00:00:00:00:00:00' | grep -E 'dev eth'
[ -f "$KNOWN" ] || { echo "ALERT no-known-list: write /root/wids/lan-known.txt"; exit 0; }
bridge fdb show | awk '/dev eth[0-9]/ && $0 !~ /permanent/ {print $1, $3}' | while read mac port; do
  grep -qi "$mac" "$KNOWN" || echo "ALERT unknown-mac: $mac on $port is not a known device"
done
LAN
chmod +x /opt/wids/lan-check.sh

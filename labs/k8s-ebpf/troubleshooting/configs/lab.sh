#!/usr/bin/env bash
# lab: a bare pyite/kube node on the lab LAN (192.168.10.20), with an admin page on TCP 8082 and the
# site's port filters, set up at the end.
set -euo pipefail
ip link set eth1 mtu 1500 up
ip addr replace 192.168.10.20/24 dev eth1
mkdir -p /root/ebpf /srv/admin
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mountpoint -q /sys/kernel/tracing || mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null || true
mountpoint -q /sys/kernel/debug || mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
echo "lab admin" > /srv/admin/index.html
pgrep -f "http.server 8082" >/dev/null || setsid nohup python3 -m http.server 8082 --directory /srv/admin >/var/log/admin.log 2>&1 </dev/null &

# port-filter: the site's wrapper around the filters' maps.
cat >/usr/local/bin/port-filter <<'P'
#!/bin/sh
# port-filter <tc|xdp> <list|add|del> [tcp|udp PORT]: the drop list of lab's tc or XDP port filter.
# A key is {protocol, pad, port in network byte order, high byte first}: TCP is 6, UDP is 17.
m=/sys/fs/bpf/$1/maps/drop_ports
case "$3" in tcp) p=6 ;; udp) p=17 ;; *) p= ;; esac
k="$p 0 $(( ${4:-0} >> 8 )) $(( ${4:-0} & 255 ))"
case "$2" in
  list) bpftool map dump pinned "$m" ;;
  add) bpftool map update pinned "$m" key $k value 1 2>/dev/null; echo "added $3 $4" ;;
  del) bpftool map delete pinned "$m" key $k && echo "deleted $3 $4" ;;
  *) echo "usage: port-filter <tc|xdp> <list|add|del> [tcp|udp PORT]" >&2; exit 2 ;;
esac
P
chmod 755 /usr/local/bin/port-filter

if [ ! -e /var/lib/pyite-tickets.done ]; then
  for d in tc xdp; do
    mkdir -p /sys/fs/bpf/$d
    bpftool prog loadall /opt/pyite/ebpf/pyite_filter.o /sys/fs/bpf/$d pinmaps /sys/fs/bpf/$d/maps
  done
  port-filter tc add udp 9999 >/dev/null
  bpftool net attach tcx_egress pinned /sys/fs/bpf/tc/pyite_tc dev eth1
  for p in $(seq 7000 7015); do port-filter xdp add udp "$p" >/dev/null; done
  port-filter xdp add tcp 8082 >/dev/null
  ip link set dev eth1 xdp pinned /sys/fs/bpf/xdp/pyite_xdp
  touch /var/lib/pyite-tickets.done
fi

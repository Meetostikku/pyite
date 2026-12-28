#!/usr/bin/env bash
# Task 5: portmap's port mapping passed by cnitool as a runtime argument (CAP_ARGS -> runtimeConfig):
# lab's port 8081 to port 80 in namespace pink, where a small web server answers "pink".
set -euo pipefail
cat >/etc/cni/net.d/30-portnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "portnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab2",
      "isGateway": true,
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.90.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
    },
    {"type": "portmap", "capabilities": {"portMappings": true}}
  ]
}
JSON
[ -e /var/run/netns/pink ] || ip netns add pink
# A second run leaves pink as it is: bridge refuses an eth0 that already exists.
ip netns exec pink ip link show eth0 >/dev/null 2>&1 || \
  CAP_ARGS='{"portMappings": [{"hostPort": 8081, "containerPort": 80, "protocol": "tcp"}]}' \
  CNI_PATH=/opt/cni/bin cnitool add portnet /var/run/netns/pink >/root/pink-add.json
mkdir -p /srv/pink && echo pink >/srv/pink/index.html
if ! pgrep -f "http.server 80 --bind 0.0.0.0 --directory /srv/pink" >/dev/null; then
  ip netns exec pink setsid nohup python3 -m http.server 80 --bind 0.0.0.0 --directory /srv/pink \
    >/var/log/pink-www.log 2>&1 </dev/null &
fi
# give the server a moment to bind before the check fetches the page
for _ in 1 2 3 4 5 6 7 8 9 10; do
  ip netns exec pink ss -tln | grep -q ':80 ' && break
  sleep 0.5
done

#!/usr/bin/env bash
# Task 4: dual-stack. The network dualnet (bridge cni-lab1, host-local with an IPv4 and an IPv6 range set)
# and cnitool ADD into namespace yellow.
set -euo pipefail
cat >/etc/cni/net.d/20-dualnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "dualnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab1",
      "isGateway": true,
      "ipam": {
        "type": "host-local",
        "ranges": [[{"subnet": "10.89.0.0/24"}], [{"subnet": "fd00:88::/64"}]],
        "routes": [{"dst": "0.0.0.0/0"}, {"dst": "::/0"}]
      }
    }
  ]
}
JSON
[ -e /var/run/netns/yellow ] || ip netns add yellow
# A second run leaves yellow as it is: bridge refuses an eth0 that already exists.
ip netns exec yellow ip link show eth0 >/dev/null 2>&1 || \
  CNI_PATH=/opt/cni/bin cnitool add dualnet /var/run/netns/yellow >/root/yellow-add.json

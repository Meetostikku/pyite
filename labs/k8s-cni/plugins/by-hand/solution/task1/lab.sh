#!/usr/bin/env bash
# Task 1: the network labnet (the reference bridge plugin with host-local addresses) and cnitool ADD into
# a new network namespace, blue.
set -euo pipefail
cat >/etc/cni/net.d/10-labnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "labnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab0",
      "isGateway": true,
      "ipMasq": true,
      "ipam": {
        "type": "host-local",
        "ranges": [[{"subnet": "10.88.0.0/24"}]],
        "routes": [{"dst": "0.0.0.0/0"}]
      }
    }
  ]
}
JSON
[ -e /var/run/netns/blue ] || ip netns add blue
# A second run leaves blue as it is: bridge refuses an eth0 that already exists.
ip netns exec blue ip link show eth0 >/dev/null 2>&1 || \
  CNI_PATH=/opt/cni/bin cnitool add labnet /var/run/netns/blue >/root/blue-add.json

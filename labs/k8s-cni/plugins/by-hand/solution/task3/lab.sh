#!/usr/bin/env bash
# Task 3: no cnitool: run the bridge plugin yourself, with the CNI_* variables set and one network
# configuration (not a list) on its standard input, into namespace red.
set -euo pipefail
[ -e /var/run/netns/red ] || ip netns add red
# A second run leaves red as it is: bridge refuses an eth0 that already exists.
ip netns exec red ip link show eth0 >/dev/null 2>&1 && exit 0
CNI_COMMAND=ADD CNI_CONTAINERID=red CNI_NETNS=/var/run/netns/red CNI_IFNAME=eth0 CNI_PATH=/opt/cni/bin \
  /opt/cni/bin/bridge >/root/red-add.json <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "labnet",
  "type": "bridge",
  "bridge": "cni-lab0",
  "isGateway": true,
  "ipMasq": true,
  "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.88.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
}
JSON

#!/usr/bin/env bash
# Task 6: CNI 1.1's STATUS and GC on a network of its own, gcnet (cniVersion 1.1.0, bridge cni-lab3).
# cnitool gc passes no valid attachments, so it removes grey's attachment; labnet, dualnet and portnet are
# other networks and keep theirs. Safe to run twice: GC leaves grey empty, so ADD works again.
set -euo pipefail
cat >/etc/cni/net.d/40-gcnet.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "gcnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni-lab3",
      "isGateway": true,
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "10.91.0.0/24"}]], "routes": [{"dst": "0.0.0.0/0"}]}
    }
  ]
}
JSON
[ -e /var/run/netns/grey ] || ip netns add grey
export CNI_PATH=/opt/cni/bin
cnitool status gcnet /var/run/netns/grey; echo "STATUS exit $?" >/root/gcnet-status.txt
ip netns exec grey ip link show eth0 >/dev/null 2>&1 || cnitool add gcnet /var/run/netns/grey >/root/grey-add.json
cnitool gc gcnet /var/run/netns/grey; echo "GC exit $?" >/root/gcnet-gc.txt

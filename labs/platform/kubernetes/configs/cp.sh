#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.255.0.0/24 via 192.168.1.1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Start k3s unless it is already running. It logs to /var/log/k3s.log.
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  setsid nohup k3s server --node-ip 192.168.1.10 --flannel-iface eth1 --token pyite-lab-join \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg allocate-node-cidrs=false \
    >/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod subnets by node name (#470). A default cluster's controller manager gives each node the next free
# /24 as it registers, so w1 and w2 could swap, and a race in that allocator sometimes skipped 10.42.2.0/24
# (w2 got 10.42.3.0/24). Its allocator is off above; this loop gives each node its own /24 instead, once,
# as soon as the node has registered. flannel on each node waits for spec.podCIDR before it starts.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in cp:0 w1:1 w2:2; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null &
fi

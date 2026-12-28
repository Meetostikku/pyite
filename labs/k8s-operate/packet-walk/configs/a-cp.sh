#!/usr/bin/env bash
# a-cp: cluster A's Kubernetes server (k3s with its defaults: flannel VXLAN, kube-proxy in iptables mode, kube-router's
# policy controller), rack 1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on leaf1.
# It also sets up what the lab starts from: MetalLB peering each node with its leaf (AS 64512), Traefik as the
# Gateway API implementation behind the LoadBalancer address 198.51.100.10, and the shop application.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.255.0.0/24 via 192.168.1.1
ip route replace 198.51.100.0/24 via 192.168.1.1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Start k3s unless it is already running. It logs to /var/log/k3s.log. gateway-api-crd is a Helm job whose image
# isn't in pyite/kube (#1480); this script installs the pinned Gateway API CRDs from /opt/pyite instead.
# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later, so the cluster comes back
# instead of staying down. Each exit goes to /var/log/pyite-keep.log ("k3s exited rc=N, restart #M"); after 5
# exits within 5 minutes it gives up, so a broken configuration still fails loudly, and touching
# /run/pyite-keep.stop makes it leave k3s down. Its command line still holds "k3s server" / "k3s agent", so the
# pgrep and pkill lines in this lab's scripts see it. It is written to a temporary file and moved into place,
# so running this script again never rewrites the copy a running pyite-keep reads.
mkdir -p /usr/local/bin
cat >/usr/local/bin/pyite-keep.new <<'KEEP'
#!/bin/sh
log=/var/log/pyite-keep.log; n=0; since=$(date +%s)
while :; do
  "$@"; rc=$?
  [ -e /run/pyite-keep.stop ] && { echo "$(date '+%F %T') $1 exited rc=$rc; /run/pyite-keep.stop is there, left down" >>$log; exit $rc; }
  now=$(date +%s); [ $((now - since)) -gt 300 ] && { n=0; since=$now; }
  n=$((n + 1)); echo "$(date '+%F %T') $1 exited rc=$rc, restart #$n" >>$log
  [ $n -gt 5 ] && { echo "$(date '+%F %T') $1 exited 6 times within 5 minutes: giving up" >>$log; exit $rc; }
  sleep 3
done
KEEP
chmod 755 /usr/local/bin/pyite-keep.new && mv -f /usr/local/bin/pyite-keep.new /usr/local/bin/pyite-keep
# GOMEMLIMIT is Go's soft memory limit (go.dev/doc/gc-guide): k3s collects garbage harder before it grows past
# it, so a lab on a full machine is less likely to be the one the kernel's out-of-memory killer picks (#1618).
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --flannel-iface eth1 --token pyite-lab-join-a \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg allocate-node-cidrs=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod subnets by node name (#470), as in platform-kubernetes: a-cp 10.42.0.0/24, a-w 10.42.1.0/24.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in a-cp:0 a-w:1; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null &
fi

# What the lab starts from, written once: MetalLB's peers, pool and advertisement; Traefik pinned to a-w with the
# address 198.51.100.10; the Gateway and its route; the shop (one pod on a-cp: a small page, a 1 MiB file, /healthz).
if [ ! -f /root/pyite-a.yaml ]; then
  sed -e 's/kubernetes.io\/hostname: w1/kubernetes.io\/hostname: a-w/' -e 's/198\.51\.100\.11/198.51.100.10/g' \
    /opt/pyite/traefik.yaml >/root/pyite-traefik.yaml
  cat >/root/pyite-a.yaml <<'Y'
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata: {name: leaf1, namespace: metallb-system}
spec:
  myASN: 64512
  peerASN: 65101
  peerAddress: 192.168.1.1
  nodeSelectors: [{matchLabels: {topology.kubernetes.io/zone: rack1}}]
---
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata: {name: leaf2, namespace: metallb-system}
spec:
  myASN: 64512
  peerASN: 65102
  peerAddress: 192.168.2.1
  nodeSelectors: [{matchLabels: {topology.kubernetes.io/zone: rack2}}]
---
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: public, namespace: metallb-system}
spec: {addresses: [198.51.100.10-198.51.100.19]}
---
apiVersion: metallb.io/v1beta1
kind: BGPAdvertisement
metadata: {name: public, namespace: metallb-system}
spec: {ipAddressPools: [public]}
Y
  cat >/root/pyite-store.yaml <<'Y'
apiVersion: v1
kind: Namespace
metadata: {name: store}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: shop, namespace: store}
spec:
  replicas: 1
  selector: {matchLabels: {app: shop}}
  template:
    metadata: {labels: {app: shop}}
    spec:
      nodeSelector: {topology.kubernetes.io/zone: rack1}
      containers:
        - name: shop
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www/img && echo \"shop $CLUSTER\" >/www/index.html && echo ok >/www/healthz && dd if=/dev/zero of=/www/img/big bs=1024 count=1024 2>/dev/null && exec httpd -f -p 80 -h /www"]
          env: [{name: CLUSTER, value: A}]
---
apiVersion: v1
kind: Service
metadata: {name: shop, namespace: store}
spec:
  selector: {app: shop}
  ports: [{name: http, port: 80, targetPort: 80}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata: {name: traefik}
spec: {controllerName: traefik.io/gateway-controller}
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: gw, namespace: store}
spec:
  gatewayClassName: traefik
  listeners: [{name: http, protocol: HTTP, port: 80}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: store}
spec:
  parentRefs: [{name: gw}]
  hostnames: [store.example]
  rules: [{backendRefs: [{name: shop, port: 80}]}]
Y
fi

# In the background, once both nodes have registered: MetalLB, then its objects (its webhook must answer first),
# the Gateway API v1.2.1 CRDs, Traefik and the store. Its log: /var/log/pyite-setup.log.
if ! pgrep -f pyite-setup >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  setsid nohup bash -c ': pyite-setup
    set -x
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 2; done
    kubectl wait --for=condition=Ready node --all --timeout=300s
    kubectl apply -f /opt/pyite/metallb-native.yaml
    kubectl -n metallb-system rollout status deployment/controller --timeout=300s
    for _ in $(seq 1 60); do kubectl apply -f /root/pyite-a.yaml && break; sleep 3; done
    kubectl apply --server-side -f /opt/pyite/gateway-api.yaml
    kubectl apply -f /root/pyite-traefik.yaml
    for _ in $(seq 1 30); do kubectl apply -f /root/pyite-store.yaml && break; sleep 3; done
    kubectl wait --for=condition=Available deploy --all -A --timeout=300s && touch /var/lib/rancher/k3s/pyite-setup.done' \
    >/var/log/pyite-setup.log 2>&1 </dev/null &
fi

# Return only once the API server answers, both nodes have registered and the default service account exists
# (#1558): the lab counts as started when this script ends. Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

#!/usr/bin/env bash
# b-cp: cluster B's Kubernetes server, rack 1, cluster traffic on eth1 (192.168.1.20), gateway 192.168.1.1 on leaf1.
# Cluster B runs Cilium 1.20.6 instead of k3s's flannel, policy controller and kube-proxy: kube-proxy replacement,
# native routing (no tunnel), its BGP control plane announcing each node's pod range and the Gateway's address to
# the node's leaf (AS 64513), and Cilium's Gateway API. It also sets up the pricing service that cluster A's shop
# asks for its prices, behind the Gateway's address 198.51.100.20.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.20/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.255.0.0/24 via 192.168.1.1
ip route replace 198.51.100.0/24 via 192.168.1.1
# Native routing: Cilium's BGP control plane announces this node's pod range but installs no routes it learns, so
# pod traffic to the other rack's pods goes to the leaf, which learned their range over BGP.
ip route replace 10.44.0.0/16 via 192.168.1.1

# cgroup v2: move this node's processes into a child cgroup and hand the controllers down to the kubelet.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Cilium mounts host paths with bidirectional propagation and keeps its eBPF maps in the BPF file system, so this
# node container's mounts must be shared and /sys/fs/bpf mounted and shared too (images/kube/cilium-values.yaml).
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Cilium's images: containerd pulls them from it
# and, with --disable-default-registry-endpoint, never from the internet.
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# Start k3s unless it is already running. It logs to /var/log/k3s.log. Its own pod and Service ranges (10.44/16,
# 10.45/16), so no address means two things across the two clusters.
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.20 --token pyite-lab-join-b \
    --cluster-cidr 10.44.0.0/16 --service-cidr 10.45.0.0/16 --cluster-dns 10.45.0.10 \
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= --kube-controller-manager-arg allocate-node-cidrs=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod ranges by node name, so they are the same on every run: b-cp 10.44.0.0/24, b-w 10.44.1.0/24 (Cilium's IPAM
# mode "kubernetes" uses each node's spec.podCIDR).
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in b-cp:0 b-w:1; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.44.${n#*:}.0/24\",\"podCIDRs\":[\"10.44.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null & # leak-ok
fi

# What the lab starts from: Cilium's BGP peering (each node with its own leaf), what it announces
# (each node's pod range, the Gateway's address), the address pool, and the pricing service with its Gateway.
# Written only while the set-up below still has to run, which deletes these files when it ends (#1950).
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  cat >/root/pyite-b.yaml <<'Y'
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack1}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack1}}
  bgpInstances:
    - name: as64513
      localASN: 64513
      peers: [{name: leaf1, peerASN: 65101, peerAddress: 192.168.1.1, peerConfigRef: {name: leaf}}]
---
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack2}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack2}}
  bgpInstances:
    - name: as64513
      localASN: 64513
      peers: [{name: leaf2, peerASN: 65102, peerAddress: 192.168.2.1, peerConfigRef: {name: leaf}}]
---
apiVersion: cilium.io/v2
kind: CiliumBGPPeerConfig
metadata: {name: leaf}
spec:
  families:
    - afi: ipv4
      safi: unicast
      advertisements: {matchLabels: {advertise: fabric}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata: {name: fabric, labels: {advertise: fabric}}
spec:
  advertisements:
    - advertisementType: PodCIDR
    - advertisementType: Service
      service: {addresses: [LoadBalancerIP]}
      selector: {matchLabels: {pyite.io/edge: gateway}}
---
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata: {name: gateways}
spec:
  blocks: [{start: 198.51.100.20, stop: 198.51.100.29}]
  serviceSelector: {matchLabels: {pyite.io/edge: gateway}}
Y
  cat >/root/pyite-store.yaml <<'Y'
apiVersion: v1
kind: Namespace
metadata: {name: pricing}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: pricing, namespace: pricing}
spec:
  replicas: 1
  selector: {matchLabels: {app: pricing}}
  template:
    metadata: {labels: {app: pricing}}
    spec:
      nodeSelector: {topology.kubernetes.io/zone: rack1}
      containers:
        - name: pricing
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www/price && echo 12 >/www/price/1 && echo ok >/www/healthz && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: pricing, namespace: pricing}
spec:
  selector: {app: pricing}
  ports: [{name: http, port: 80, targetPort: 80}]
---
# The pricing team's monitor: checks pricing's /healthz from inside the namespace, from the other rack.
apiVersion: apps/v1
kind: Deployment
metadata: {name: probe, namespace: pricing}
spec:
  replicas: 1
  selector: {matchLabels: {app: probe}}
  template:
    metadata: {labels: {app: probe}}
    spec:
      nodeSelector: {topology.kubernetes.io/zone: rack2}
      containers:
        - name: probe
          image: busybox:1.36.1
          command: ["sh", "-c", "while :; do wget -q -T 3 -O /tmp/last http://pricing/healthz && echo ok >/tmp/status || echo failed >/tmp/status; sleep 10; done"]
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: gw, namespace: pricing}
spec:
  gatewayClassName: cilium
  addresses: [{type: IPAddress, value: 198.51.100.20}]
  infrastructure:
    labels: {pyite.io/edge: gateway}
  listeners: [{name: http, protocol: HTTP, port: 80}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: pricing, namespace: pricing}
spec:
  parentRefs: [{name: gw}]
  hostnames: [pricing.example]
  rules: [{backendRefs: [{name: pricing, port: 80}]}]
---
# The pricing team's ingress policy for its pods.
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: pricing-ingress, namespace: pricing}
spec:
  endpointSelector: {matchLabels: {app: pricing}}
  ingress:
    - fromEndpoints:
        - matchLabels: {k8s:io.kubernetes.pod.namespace: pricing}
      toPorts: [{ports: [{port: "80", protocol: TCP}]}]
Y
fi

# In the background, once both nodes have registered: the Gateway API v1.6.3 CRDs first (Cilium's operator looks for
# them when it starts), Cilium from the chart in this image, then the BGP objects, the pricing service, and the Hubble CLI's
# server (Hubble Relay's ClusterIP). Its log, /var/log/pyite-setup.log, gets one line: "tickets: applied <UTC
# time>" or "tickets: setup failed at <step>".
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  # The job's body goes to a file that deletes itself when it starts, so the process list shows only its path
  # (#1952).
  install -d -m 700 /run/pyite
  (umask 077; cat >/run/pyite/job.sh) <<'JOB'
rm -f "$0"
log=/var/log/pyite-setup.log; : >"$log"; step=starting
fin() { rm -f /root/pyite-b.yaml /root/pyite-store.yaml
  if [ -f /var/lib/rancher/k3s/pyite-setup.done ]; then echo "tickets: applied $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  else echo "tickets: setup failed at $step"; fi >"$log"; }
trap fin EXIT
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
step="waiting for nodes"
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 2; done
step="installing the Gateway API"
kubectl apply --server-side -f /opt/pyite/gateway-api/standard-install.yaml || exit 1
step="installing Cilium"
helm upgrade --install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system \
  -f /opt/pyite/cilium-values.yaml -f /opt/pyite/cilium/native.yaml \
  --set k8sServiceHost=192.168.1.20 --set ipv4NativeRoutingCIDR=10.44.0.0/16 --set autoDirectNodeRoutes=false \
  --set gatewayAPI.enabled=true --set bgpControlPlane.enabled=true || exit 1
kubectl -n kube-system rollout status ds/cilium --timeout=480s
kubectl -n kube-system rollout status deploy/cilium-operator --timeout=300s
step="waiting for nodes to be Ready"
kubectl wait --for=condition=Ready node --all --timeout=300s
step="configuring BGP"
for _ in $(seq 1 60); do kubectl apply -f /root/pyite-b.yaml && break; sleep 3; done
step="setting up the applications"
for _ in $(seq 1 60); do kubectl get gatewayclass cilium >/dev/null 2>&1 && break; sleep 3; done
kubectl get gatewayclass cilium >/dev/null 2>&1 || printf "%s\n" "apiVersion: gateway.networking.k8s.io/v1" \
  "kind: GatewayClass" "metadata: {name: cilium}" "spec: {controllerName: io.cilium/gateway-controller}" | kubectl apply -f -
step="applying tickets"
for _ in $(seq 1 30); do kubectl apply -f /root/pyite-store.yaml && break; sleep 3; done
step="configuring Hubble"
hubble config set server "$(kubectl -n kube-system get svc hubble-relay -o jsonpath={.spec.clusterIP}):80"
step="waiting for the applications"
kubectl wait --for=condition=Available deploy --all -A --timeout=300s && touch /var/lib/rancher/k3s/pyite-setup.done
JOB
  setsid nohup bash /run/pyite/job.sh >/dev/null 2>&1 </dev/null &
fi
if [ -f /var/lib/rancher/k3s/pyite-setup.done ]; then rm -f /root/pyite-b.yaml /root/pyite-store.yaml; fi

# Return only once the API server answers, both nodes have registered and the default service account exists (#1558).
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

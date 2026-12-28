#!/usr/bin/env bash
# east: the only node of cluster east (k3s server, Cilium 1.20.6 with kube-proxy replacement and VXLAN tunnels, cluster
# name east, cluster ID 1), cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on the router fabric.
# Pods 10.42.0.0/16, Services 10.43.0.0/16, so no address means two things across the two clusters (ClusterMesh needs pod ranges
# that don't overlap). Cilium is installed with the lab's certificate authority (CA) as its own, the same in both
# clusters, so each cluster trusts the other's ClusterMesh certificates. It also sets up the shop namespace: the
# echo Service with one echo pod (echo-east), a client pod and another team's pod.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1

# cgroup v2: move this node's processes into a child cgroup and hand the controllers down to the kubelet.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi
# Cilium mounts host paths with bidirectional propagation and keeps its eBPF maps in the BPF file system.
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
# Cilium's images (quay.io) and the echo server (registry.k8s.io) come from the lab registry node reg.
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
  registry.k8s.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later, and gives up after 5 exits
# within 5 minutes (each exit goes to /var/log/pyite-keep.log). Written to a temporary file and moved into place.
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
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --token pyite-lab-east \
    --cluster-cidr 10.42.0.0/16 --service-cidr 10.43.0.0/16 --cluster-dns 10.43.0.10 \
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# What the lab starts from, written once: the shop's echo Service and pods. The Service exists in both clusters
# with the same name and namespace; only its annotation (Task 3) makes it global.
if [ ! -f /root/pyite-shop.yaml ]; then
  cat >/root/pyite-shop.yaml <<'Y'
apiVersion: v1
kind: Namespace
metadata: {name: shop}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: echo-east, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: echo}}
  template:
    metadata: {labels: {app: echo}}
    spec:
      containers:
        - name: echo
          image: registry.k8s.io/gateway-api/echo-basic:v1.5.1
          env:
            - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
            - {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
---
apiVersion: v1
kind: Service
metadata: {name: echo, namespace: shop}
spec:
  selector: {app: echo}
  ports: [{name: http, port: 80, targetPort: 3000}]
---
# the shop's client, and a pod of another team in the same namespace
apiVersion: apps/v1
kind: Deployment
metadata: {name: client, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: client}}
  template:
    metadata: {labels: {app: client}}
    spec:
      containers: [{name: client, image: busybox:1.36.1, command: ["sleep", "infinity"]}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: other, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: other}}
  template:
    metadata: {labels: {app: other}}
    spec:
      containers: [{name: other, image: busybox:1.36.1, command: ["sleep", "infinity"]}]
Y
fi

# In the background, once the node has registered: Cilium from the chart in the image, with this cluster's name and
# ID and the shared CA, then the shop. Its log: /var/log/pyite-setup.log.
if ! pgrep -f pyite-setup >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  setsid nohup bash -c ': pyite-setup
    set -x
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    for _ in $(seq 1 240); do kubectl get node east >/dev/null 2>&1 && break; sleep 2; done
    helm upgrade --install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system \
      -f /opt/pyite/cilium-values.yaml --set k8sServiceHost=192.168.1.10 \
      --set cluster.name=east --set cluster.id=1 --set ipv4NativeRoutingCIDR=10.40.0.0/13 \
      --set hubble.ui.enabled=false --set clustermesh.apiserver.image.useDigest=false \
      --set tls.ca.cert=$(base64 -w0 /opt/pyite/lab-ca/ca.crt) --set tls.ca.key=$(base64 -w0 /opt/pyite/lab-ca/ca.key) || exit 1
    kubectl -n kube-system rollout status ds/cilium --timeout=480s
    kubectl -n kube-system rollout status deploy/cilium-operator --timeout=300s
    kubectl wait --for=condition=Ready node --all --timeout=300s
    for _ in $(seq 1 30); do kubectl apply -f /root/pyite-shop.yaml && break; sleep 3; done
    hubble config set server "$(kubectl -n kube-system get svc hubble-relay -o jsonpath={.spec.clusterIP}):80"
    kubectl wait --for=condition=Available deploy --all -A --timeout=300s && touch /var/lib/rancher/k3s/pyite-setup.done' \
    >/var/log/pyite-setup.log 2>&1 </dev/null &
fi

# Return only once the API server answers, the node has registered and the default service account exists (#1558).
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && kubectl get node east >/dev/null 2>&1 &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

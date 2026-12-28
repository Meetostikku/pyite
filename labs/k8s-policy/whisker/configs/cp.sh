#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s), cluster traffic on eth1 (192.168.1.10). k3s starts with no network plugin;
# the Tigera operator and Calico's resource definitions are installed at start, and the operator waits for the
# Installation the learner writes in Task 1. The shop's pods are applied too: they stay Pending until Calico runs.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# calico-node mounts /sys/fs with bidirectional propagation, so this node container's mounts must be shared first.
mount --make-rshared /
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds the operator's and Calico's images: containerd
# pulls quay.io's from it, and with --disable-default-registry-endpoint never from quay.io itself.
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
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
# flannel and k3s's policy controller are off: Calico is the network plugin and the policy engine. The pod range is
# k3s's default, 10.42.0.0/16; the Installation's IP pool uses the same range.
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-default-registry-endpoint \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Return only once the API server answers, both nodes have registered and the default service account exists
# (#1558). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

# whisker-flows: list the flows Goldmane holds, through Whisker's backend, one line each (the checks and the Tests
# tab use it; Part 3 builds the same command by hand). The Whisker Service is reachable only through a port-forward
# (the operator's own policy admits nothing else to the pod), on loopback port 18443. The operator's CA signs
# Whisker's certificate: tigera-ca.crt below.
cat >/usr/local/bin/whisker-flows <<'FLOWS'
#!/bin/sh
# whisker-flows [jq filter]: one line per flow: action src_ns/src_name -> dst_ns/dst_name proto/port reporter
# enforced=tier/name:action,... pending=tier/name:action,...
ca=/root/tigera-ca.crt
kubectl get secret -n tigera-operator tigera-ca-private -o jsonpath='{.data.tls\.crt}' 2>/dev/null | base64 -d >$ca.new && mv $ca.new $ca
if ! curl -s -o /dev/null --max-time 3 --cacert $ca --resolve whisker.calico-system.svc:18443:127.0.0.1 https://whisker.calico-system.svc:18443/; then
  pkill -f "port-forward -n calico-system svc/whisker 18443" 2>/dev/null || true
  setsid nohup kubectl port-forward -n calico-system svc/whisker 18443:8443 >/var/log/whisker-forward.log 2>&1 </dev/null &
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    curl -s -o /dev/null --max-time 3 --cacert $ca --resolve whisker.calico-system.svc:18443:127.0.0.1 https://whisker.calico-system.svc:18443/ && break
    sleep 1
  done
fi
curl -s --max-time 10 --cacert $ca --resolve whisker.calico-system.svc:18443:127.0.0.1 \
  https://whisker.calico-system.svc:18443/whisker-backend/flows |
  jq -r '.items[]? | '"${1:-.}"' | "\(.action) \(.source_namespace)/\(.source_name) -> \(.dest_namespace)/\(.dest_name) \(.protocol)/\(.dest_port) \(.reporter) enforced=\([.policies.enforced[]? | "\(.tier)/\(.name):\(.action)"] | join(",")) pending=\([.policies.pending[]? | "\(.tier)/\(.name):\(.action)"] | join(","))"' |
  sort -u
FLOWS
chmod 755 /usr/local/bin/whisker-flows

# The operator's CA certificate for the lab's Whisker web page (lab.yaml web:, tls ca): written as soon as the
# operator has made its CA, which it does when it reconciles the Installation (Task 1).
cat >/usr/local/bin/pyite-tigera-ca <<'CA'
#!/bin/sh
until kubectl get secret -n tigera-operator tigera-ca-private -o jsonpath='{.data.tls\.crt}' 2>/dev/null | base64 -d >/root/tigera-ca.crt.new &&
      [ -s /root/tigera-ca.crt.new ]; do sleep 5; done
mv /root/tigera-ca.crt.new /root/tigera-ca.crt
CA
chmod 755 /usr/local/bin/pyite-tigera-ca
pgrep -f pyite-tigera-ca >/dev/null || setsid nohup /usr/local/bin/pyite-tigera-ca >/dev/null 2>&1 </dev/null &

# Calico's resource definitions and the Tigera operator, the first two steps of docs.tigera.io's k3s install for
# Kubernetes 1.36 or later. The operator starts and waits: there is no Installation yet.
if ! kubectl get crd installations.operator.tigera.io >/dev/null 2>&1; then
  kubectl create -f /opt/pyite/calico-operator/v3_projectcalico_org.yaml >/dev/null
fi
if ! kubectl get deployment -n tigera-operator tigera-operator >/dev/null 2>&1; then
  kubectl create -f /opt/pyite/calico-operator/tigera-operator.yaml >/dev/null
fi

# The shop's pods: web and probe on w1, api on cp. Every pod is busybox 1.36.1 (imported at k3s start, no pull).
kubectl apply -f - >/dev/null <<'WORKLOADS'
apiVersion: v1
kind: Namespace
metadata: {name: shop}
---
apiVersion: v1
kind: Namespace
metadata: {name: dev}
---
apiVersion: v1
kind: Pod
metadata: {name: web, namespace: shop, labels: {app: web}}
spec:
  nodeName: w1
  containers: [{name: c, image: busybox:1.36.1, command: [sleep, infinity]}]
---
apiVersion: v1
kind: Pod
metadata: {name: api, namespace: shop, labels: {app: api}}
spec:
  nodeName: cp
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /www/api && echo items >/www/api/items && exec httpd -f -p 8080 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: api, namespace: shop}
spec:
  selector: {app: api}
  ports: [{port: 8080}]
---
apiVersion: v1
kind: Pod
metadata: {name: probe, namespace: dev, labels: {app: probe}}
spec:
  nodeName: w1
  containers: [{name: c, image: busybox:1.36.1, command: [sleep, infinity]}]
WORKLOADS

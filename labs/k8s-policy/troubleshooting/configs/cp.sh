#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
# Calico v3.33.1 is installed at start, then the shop's workloads and the policies it runs this week.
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

# flannel and k3s's policy controller are off: Calico is the network plugin and the policy engine. calico-node
# mounts /sys/fs with bidirectional propagation, so this node container's mounts must be shared first.
mount --make-rshared /
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Calico's images: containerd pulls quay.io's
# from it, and with --disable-default-registry-endpoint never from quay.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# Start k3s unless it is already running. It logs to /var/log/k3s.log. gateway-api-crd's Helm job needs an
# image that isn't here (#1480).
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-default-registry-endpoint \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi


# Return only once the API server answers and all three nodes have registered (#1558): on a busy or slow
# machine k3s takes minutes to start, and the lab counts as started when this script ends (containerlab runs
# each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break
  sleep 2
done

# Calico, as calico-fabric-install does it: the pool is the cluster's 10.42.0.0/16 and calico-node finds its address
# on eth1 (eth0 is containerlab's management network). IP-in-IP and the full mesh are left as the manifest has them.
# netpol-matrix, the who-reaches-whom helper the checks and the Tests tab use.
cat >/usr/local/bin/netpol-matrix <<'MATRIX'
#!/bin/sh
# netpol-matrix: read "src dst label" lines, try each connection once from pod src (namespace/pod), and print
# "label=ok", "label=no" or "label=err:<first line>", one line each, in order. dst is http://... (wget, 2 s),
# tcp://host:port (nc, 2 s; ok when the server sends anything) or dns:name (nslookup).
# "no" means the client itself ran and failed the way a refused flow fails (timed out, refused, no address,
# an HTTP error such as Envoy's 403). Anything else, such as a missing pod or an exec error, is "err:", so a
# check that expects "=no" never passes on a broken test.
try() {
  ns=${1%/*}; pod=${1#*/}
  case $2 in
    http://*) out=$(kubectl exec -n "$ns" "$pod" -- wget -qO- -T2 "$2" 2>&1); rc=$? ;;
    tcp://*)  hp=${2#tcp://}; out=$(kubectl exec -n "$ns" "$pod" -- sh -c "nc -w 2 ${hp%:*} ${hp#*:} </dev/null" 2>&1); rc=$? ;;
    dns:*)    out=$(kubectl exec -n "$ns" "$pod" -- nslookup "${2#dns:}" 2>&1); rc=$? ;;
    *) echo "$3=err:unknown target $2"; return ;;
  esac
  first=$(printf '%s\n' "$out" | grep -v 'command terminated with exit code' | head -n1)
  if [ $rc -eq 0 ]; then
    case $2 in tcp://*) [ -n "$out" ] && r=ok || r=no ;; *) r=ok ;; esac
  elif ! printf '%s\n' "$out" | grep -q 'command terminated with exit code'; then
    r="err:$first"
  elif printf '%s\n' "$out" | grep -qiE 'timed out|refused|bad address|server returned error|can.t find|no servers could be reached'; then
    r=no
  elif case $2 in tcp://*) [ -z "$first" ] && printf '%s\n' "$out" | grep -q 'command terminated with exit code 1$' ;; *) false ;; esac; then
    r=no   # busybox nc -w gives up on a dropped connect silently, with exit 1
  else
    r="err:$first"
  fi
  echo "$3=$r"
}
while read -r src dst label; do
  [ -n "$src" ] && try "$src" "$dst" "$label"
done
MATRIX
chmod +x /usr/local/bin/netpol-matrix
if ! kubectl -n kube-system get daemonset calico-node >/dev/null 2>&1; then
  sed -e 's|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|' \
      -e 's|#   value: "192.168.0.0/16"|  value: "10.42.0.0/16"|' /opt/pyite/calico.yaml |
    awk '/^            - name: IP$/ { print "            - name: IP_AUTODETECTION_METHOD"
                                        print "              value: interface=eth1" } { print }' >/root/calico.yaml
  kubectl apply --server-side -f /root/calico.yaml >/dev/null
fi
kubectl -n kube-system rollout status daemonset/calico-node --timeout=480s >/dev/null || true
kubectl wait --for=condition=Ready node --all --timeout=300s >/dev/null || true
# The shop's workloads (namespaces shop, pay, dev, ops), then wait for them.
kubectl apply -f - >/dev/null <<'WORKLOADS'
# The shop's workloads for the netpol labs (cp.sh applies this at start). Every pod is busybox 1.36.1, pinned to a
# node so its traffic, rules and counters are always on the same node. Servers are BusyBox httpd.
apiVersion: v1
kind: Namespace
metadata: {name: shop, labels: {zone: apps}}
---
apiVersion: v1
kind: Namespace
metadata: {name: pay, labels: {zone: apps}}
---
apiVersion: v1
kind: Namespace
metadata: {name: dev, labels: {zone: apps}}
---
apiVersion: v1
kind: Namespace
metadata: {name: ops, labels: {zone: apps}}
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
  nodeName: w2
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /www/api /m && echo items >/www/api/items && echo ok >/www/healthz && echo metrics >/m/index.html && httpd -p 9090 -h /m && exec httpd -f -p 8080 -h /www"]
---
apiVersion: v1
kind: Pod
metadata: {name: reports, namespace: shop, labels: {app: reports}}
spec:
  nodeName: w2
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /www && echo reports >/www/index.html && exec httpd -f -p 8080 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: reports, namespace: shop}
spec:
  selector: {app: reports}
  ports: [{port: 8080}]
---
apiVersion: v1
kind: Service
metadata: {name: api, namespace: shop}
spec:
  selector: {app: api}
  ports: [{name: http, port: 8080}, {name: metrics, port: 9090}]
---
apiVersion: v1
kind: Pod
metadata: {name: monitor, namespace: shop, labels: {app: monitor}}
spec:
  nodeName: w1
  containers: [{name: c, image: busybox:1.36.1, command: [sleep, infinity]}]
---
apiVersion: v1
kind: Pod
metadata: {name: ledger, namespace: pay, labels: {app: ledger}}
spec:
  nodeName: w2
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /www/api && echo ledger >/www/index.html && echo entries >/www/api/entries && exec httpd -f -p 8080 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: ledger, namespace: pay}
spec:
  selector: {app: ledger}
  ports: [{port: 8080}]
---
apiVersion: v1
kind: Pod
metadata: {name: probe, namespace: dev, labels: {app: probe}}
spec:
  nodeName: w1
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /www && echo probe >/www/index.html && exec httpd -f -p 8080 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: probe, namespace: dev}
spec:
  selector: {app: probe}
  ports: [{port: 8080}]
---
apiVersion: v1
kind: Pod
metadata: {name: monitor, namespace: ops, labels: {app: monitor}}
spec:
  nodeName: cp
  containers: [{name: c, image: busybox:1.36.1, command: [sleep, infinity]}]
---
apiVersion: v1
kind: Pod
metadata: {name: backup, namespace: ops, labels: {app: backup}}
spec:
  nodeName: cp
  containers: [{name: c, image: busybox:1.36.1, command: [sleep, infinity]}]
WORKLOADS
for n in shop pay dev ops; do kubectl wait --for=condition=Ready pod --all -n $n --timeout=240s >/dev/null || true; done
# The policies the shop runs this week (the netpol-calico series' end state and this week's changes).
kubectl apply -f - >/dev/null <<'POLICIES'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: default-deny, namespace: shop}
spec: {podSelector: {}, policyTypes: [Ingress, Egress]}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: default-deny, namespace: pay}
spec: {podSelector: {}, policyTypes: [Ingress, Egress]}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-dns, namespace: shop}
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {k8s-app: kube-dns}}
      ports: [{protocol: UDP, port: 53}, {protocol: TCP, port: 53}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-dns, namespace: pay}
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {name: kube-system}}
          podSelector: {matchLabels: {k8s-app: kube-dns}}
      ports: [{protocol: UDP, port: 53}, {protocol: TCP, port: 53}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-from-web, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from: [{podSelector: {matchLabels: {app: web}}}]
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: web-to-api, namespace: shop}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Egress]
  egress:
    - to: [{podSelector: {matchLabels: {app: api}}}]
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: ledger-from-api, namespace: pay}
spec:
  podSelector: {matchLabels: {app: ledger}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
          podSelector: {matchLabels: {app: api}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-to-ledger, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: pay}}
          podSelector: {matchLabels: {app: ledger}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: metrics-from-ops, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
          podSelector: {matchLabels: {app: monitor}}
      ports: [{protocol: TCP, port: 9090}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: ledger-to-api, namespace: pay}
spec:
  podSelector: {matchLabels: {app: ledger}}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
          podSelector: {matchLabels: {app: api}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-from-ledger, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: pay}}
          podSelector: {matchLabels: {app: ledger}}
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: reports-from-web, namespace: shop}
spec:
  podSelector: {matchLabels: {app: report}}
  policyTypes: [Ingress]
  ingress:
    - from: [{podSelector: {matchLabels: {app: web}}}]
      ports: [{protocol: TCP, port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: web-to-reports, namespace: shop}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Egress]
  egress:
    - to: [{podSelector: {matchLabels: {app: reports}}}]
      ports: [{protocol: TCP, port: 8080}]
POLICIES
calicoctl apply -f - >/dev/null <<'TIERS'
apiVersion: projectcalico.org/v3
kind: Tier
metadata: {name: security}
spec: {order: 300, defaultAction: Pass}
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: security.dev-to-shop}
spec:
  tier: security
  order: 10
  selector: projectcalico.org/namespace == 'shop'
  types: [Ingress]
  ingress:
    - action: Log
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: security.metrics-guard}
spec:
  tier: security
  order: 5
  selector: projectcalico.org/namespace == 'shop' && app == 'api'
  types: [Ingress]
  ingress:
    - action: Pass
      protocol: TCP
      source: {namespaceSelector: projectcalico.org/name == 'obs'}
      destination: {ports: [9090]}
    - action: Deny
      protocol: TCP
      destination: {ports: [9090]}
TIERS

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

# k3s reads its settings from /etc/rancher/k3s/config.yaml (one key per command-line flag), then every file in
# config.yaml.d in name order. kube-proxy runs in nftables mode on every node.
mkdir -p /etc/rancher/k3s/config.yaml.d
cat >/etc/rancher/k3s/config.yaml <<'Y'
node-ip: 192.168.1.10
flannel-iface: eth1
token: pyite-lab-join
node-label: [topology.kubernetes.io/zone=rack1]
# gateway-api-crd (new in k3s 1.37) is a Helm job whose image isn't in pyite/kube (#1480)
disable: [traefik, metrics-server, local-storage, servicelb, gateway-api-crd]
write-kubeconfig-mode: "644"
kube-proxy-arg: [conntrack-max-per-core=0, proxy-mode=nftables]
kubelet-arg: [eviction-hard=]
kube-controller-manager-arg: [allocate-node-cidrs=false]
Y

# Start k3s unless it is already running. It logs to /var/log/k3s.log.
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod subnets by node name (#470). A default cluster's controller manager gives each node the next free
# /24 as it registers, so w1 and w2 could swap, and a race in that allocator sometimes skipped 10.42.2.0/24.
# Its allocator is off above; this loop gives each node its own /24 instead, once, as soon as the node has
# registered. flannel on each node waits for spec.podCIDR before it starts.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in cp:0 w1:1 w2:2; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null & # leak-ok
fi

# Return only once the API server answers, all three nodes have registered and the default service account
# exists (#1558): on a busy machine k3s takes minutes to start, and the lab counts as started when this script
# ends (containerlab runs each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

# The shop's applications, as the tickets find them. Applied once the API answers; safe to run again.
web() {   # name, port: a BusyBox web server that answers with its pod name and node
  printf '%s' "mkdir -p /www && echo \"\$(hostname) on \$NODE\" > /www/index.html && exec httpd -f -p 0.0.0.0:$2 -h /www"
}
kubectl apply -f - >/dev/null 2>&1 <<YAML || true
apiVersion: v1
kind: Pod
metadata: {name: cli}
spec:
  nodeName: w1
  terminationGracePeriodSeconds: 0
  containers: [{name: cli, image: "busybox:1.36.1", command: [sleep, infinity]}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: shop}
spec:
  replicas: 2
  selector: {matchLabels: {app: shop, tier: web}}
  template:
    metadata: {labels: {app: shop, tier: web}}
    spec:
      containers:
        - name: shop
          image: "busybox:1.36.1"
          env: [{name: NODE, valueFrom: {fieldRef: {fieldPath: spec.nodeName}}}]
          command: [sh, -c, '$(web shop 80)']
          ports: [{name: http, containerPort: 80}]
---
apiVersion: v1
kind: Service
metadata: {name: shop}
spec:
  selector: {app: shop, tier: frontend}
  ports: [{name: http, port: 80, targetPort: http}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: api}
spec:
  replicas: 2
  selector: {matchLabels: {app: api}}
  template:
    metadata: {labels: {app: api}}
    spec:
      containers:
        - name: api
          image: "busybox:1.36.1"
          env: [{name: NODE, valueFrom: {fieldRef: {fieldPath: spec.nodeName}}}]
          command: [sh, -c, '$(web api 8080)']
          ports: [{name: http, containerPort: 8080}]
---
apiVersion: v1
kind: Service
metadata: {name: api}
spec:
  selector: {app: api}
  ports: [{name: http, port: 80, targetPort: http-api}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: reports}
spec:
  replicas: 2
  selector: {matchLabels: {app: reports}}
  template:
    metadata: {labels: {app: reports}}
    spec:
      containers:
        - name: reports
          image: "busybox:1.36.1"
          env: [{name: NODE, valueFrom: {fieldRef: {fieldPath: spec.nodeName}}}]
          command: [sh, -c, '$(web reports 80)']
          ports: [{name: http, containerPort: 80}]
---
apiVersion: v1
kind: Service
metadata: {name: reports}
spec:
  type: NodePort
  selector: {app: reports}
  ports: [{name: http, port: 80, targetPort: http, nodePort: 30090}]
YAML

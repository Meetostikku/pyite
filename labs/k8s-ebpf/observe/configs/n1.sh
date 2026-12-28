#!/usr/bin/env bash
# n1: a one-node k3s cluster networked by Cilium 1.20.6 (kube-proxy replacement, tcx), so its kernel holds real
# eBPF programs and maps to read. eth1 192.168.10.10 is the lab LAN (sw1) to lab and to reg, the registry node
# that holds Cilium's images. Also here: a web page on TCP 8081, an iperf3 server, and a table of nftables
# drops that the pwru, bpftrace and XDP labs trace and compare.
set -euo pipefail
ip link set eth1 mtu 1500 up   # the LAN runs at 1500 (sw1.sh), so native XDP can attach on eth1
ip addr replace 192.168.10.10/24 dev eth1
# The bpftrace scripts of ebpf-observe-bpftrace, in /root/bt (a node's start file is its only bind)
mkdir -p /root/bt
cat >/root/bt/drops.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// drops.bt: count every packet the kernel frees as dropped, by the reason it recorded, for 10 seconds.
// The skb:kfree_skb tracepoint fires when a packet is dropped; its "reason" field is the drop reason
// (include/net/dropreason-core.h).
tracepoint:skb:kfree_skb
{
	@drops[args->reason] = count();
}

interval:s:10
{
	exit();
}
PYITE_BT
cat >/root/bt/retrans.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// retrans.bt: count TCP retransmissions this host sends, by destination address and port, for 10 seconds.
// The tcp:tcp_retransmit_skb tracepoint fires each time TCP sends a segment again.
tracepoint:tcp:tcp_retransmit_skb
{
	@retrans[ntop(args->daddr), args->dport] = count();
}

interval:s:10
{
	exit();
}
PYITE_BT
cat >/root/bt/sendmsg_lat.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// sendmsg_lat.bt: how long each call to the kernel function tcp_sendmsg takes, in microseconds, as a
// power-of-two histogram, for 10 seconds. The kprobe notes the time an iperf3 thread enters the function,
// keyed by the thread's task (curtask); the kretprobe, when it returns, adds the difference to the histogram.
// The filter keeps other programs on the same kernel out of the histogram.
kprobe:tcp_sendmsg
/comm == "iperf3"/
{
	@start[(uint64)curtask] = nsecs;
}

kretprobe:tcp_sendmsg
/@start[(uint64)curtask]/
{
	@usecs = hist((uint64)(nsecs - @start[(uint64)curtask]) / 1000);
	delete(@start, (uint64)curtask);
}

interval:s:10
{
	clear(@start);
	exit();
}
PYITE_BT
mkdir -p /root/ebpf /srv/www

# cgroup v2 allows controllers only on cgroups with no processes of their own: move this node's processes
# into a child cgroup "init" and hand the controllers down to the kubelet, as the rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Cilium mounts with bidirectional propagation, so this node container's mounts must be shared (#1558 rule),
# and it pins its maps in the BPF file system: this node's own bpffs instance, shared for the agent's pod.
# tracefs and debugfs are for pwru and bpftrace.
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
mountpoint -q /sys/kernel/tracing || mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null || true
mountpoint -q /sys/kernel/debug || mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true

# Cilium's images come from reg (pyite/kube-images, 192.168.10.5); with --disable-default-registry-endpoint
# containerd never asks quay.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.10.5:5000"]
Y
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
if ! pgrep -f "k3s server" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.10.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --cluster-cidr 10.42.0.0/16 --service-cidr 10.43.0.0/16 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= >>/var/log/k3s.log 2>&1 </dev/null &
fi
# Wait for the API, the node and the default service account (#1558). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 1 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

# Cilium from the chart in the image (no internet): the base values plus this lab's API address. tcx is the
# chart's default on kernels that have it; set here so the lab doesn't depend on it. One node: no Hubble.
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
if ! helm status cilium -n kube-system >/dev/null 2>&1; then
  helm install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
    --set k8sServiceHost=192.168.10.10 --set bpf.enableTCX=true \
    --set hubble.relay.enabled=false --set hubble.ui.enabled=false >/var/log/cilium-install.log 2>&1
fi
kubectl -n kube-system rollout status ds/cilium --timeout=300s >/dev/null 2>&1 || true

# The workload every lab reads: Service web (ClusterIP, port 80 → 8080) in front of two BusyBox web servers,
# and a client pod.
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Namespace
metadata: {name: web}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: web, namespace: web}
spec:
  replicas: 2
  selector: {matchLabels: {app: web}}
  template:
    metadata: {labels: {app: web}}
    spec:
      containers:
        - name: web
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 8080 -h /www"]
          ports: [{containerPort: 8080}]
---
apiVersion: v1
kind: Service
metadata: {name: web, namespace: web}
spec:
  selector: {app: web}
  ports: [{port: 80, targetPort: 8080}]
---
apiVersion: v1
kind: Pod
metadata: {name: client, namespace: web}
spec:
  containers:
    - {name: client, image: busybox:1.36.1, command: ["sleep", "infinity"]}
Y
kubectl -n web wait --for=condition=Ready pod --all --timeout=180s >/dev/null 2>&1 || true

# The host's own services: a web page on TCP 8081 and an iperf3 server (TCP 5201).
echo "n1" > /srv/www/index.html
pgrep -f "http.server 8081" >/dev/null || setsid nohup python3 -m http.server 8081 --directory /srv/www >/var/log/www.log 2>&1 </dev/null &
pgrep -x iperf3 >/dev/null || iperf3 -s -D >/dev/null 2>&1

# The drops the labs trace, each rule with its own counter and comment, in this lab's own table.
if ! nft list table inet lab >/dev/null 2>&1; then
  nft -f - <<'N'
table inet lab {
  chain input {
    type filter hook input priority 0; policy accept;
    ip saddr 192.168.10.20 tcp dport 8081 counter drop comment "web-8081"
    udp dport 9997 counter drop comment "udp-9997"
    udp dport 9998 counter drop comment "udp-9998"
    udp dport 9999 counter accept comment "udp-9999-seen"
  }
}
N
fi
# Strict reverse-path filtering on the lab LAN: a packet whose source n1 would route out of another
# interface is dropped on arrival.
sysctl -qw net.ipv4.conf.eth1.rp_filter=1

#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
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

# No network plugin and no kube-proxy: flannel, k3s's policy controller and kube-proxy are off, Cilium is what
# you install, and it does the Services itself. Cilium's pods mount host paths with bidirectional propagation,
# so this node container's mounts must be shared first, and its eBPF programs and maps live in the BPF file
# system, which must be mounted (and shared) before the agent starts.
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Cilium's images and an iperf3 image: containerd
# pulls quay.io's and docker.io's from it, and with --disable-default-registry-endpoint never from quay.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
  docker.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# The lab's Kubernetes objects, in /root/k8s for the tasks to read and apply (written fresh at every start).
mkdir -p /root/k8s
cat >/root/k8s/bgp.yaml <<'PYITE_EOF'
# cilium-fabric-routing, Task 3: Cilium's BGP control plane. Every node is in AS 64512 and peers with its own
# rack's leaf; the advertisement announces each node's pod range (its PodCIDR).
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata:
  name: rack1
spec:
  nodeSelector:
    matchLabels: {topology.kubernetes.io/zone: rack1}
  bgpInstances:
  - name: as64512
    localASN: 64512
    peers:
    - {name: leaf1, peerASN: 65101, peerAddress: 192.168.1.1, peerConfigRef: {name: fabric}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata:
  name: rack2
spec:
  nodeSelector:
    matchLabels: {topology.kubernetes.io/zone: rack2}
  bgpInstances:
  - name: as64512
    localASN: 64512
    peers:
    - {name: leaf2, peerASN: 65102, peerAddress: 192.168.2.1, peerConfigRef: {name: fabric}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPPeerConfig
metadata:
  name: fabric
spec:
  families:
  - afi: ipv4
    safi: unicast
    advertisements:
      matchLabels: {advertise: bgp}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata:
  name: pod-cidrs
  labels: {advertise: bgp}
spec:
  advertisements:
  - advertisementType: PodCIDR
PYITE_EOF
cat >/root/k8s/billing.yaml <<'PYITE_EOF'
# cilium-fabric-egress, Task 1: namespace billing and its pod pay on w1. pay calls the partner's ledger service on
# client (192.168.20.100, TCP port 8080), whose firewall accepts one source address only.
apiVersion: v1
kind: Namespace
metadata:
  name: billing
---
apiVersion: v1
kind: Pod
metadata:
  name: pay
  namespace: billing
  labels: {app: pay}
spec:
  nodeName: w1
  containers:
  - {name: pay, image: busybox:1.36.1, command: [sleep, "1d"]}
PYITE_EOF
cat >/root/k8s/egress-values.yaml <<'PYITE_EOF'
# cilium-fabric-egress, Task 2: Cilium's egress gateway. It needs kube-proxy replacement and eBPF masquerading,
# both on in /opt/pyite/cilium-values.yaml. After the upgrade, restart the operator as well as the agents.
egressGateway:
  enabled: true
PYITE_EOF
cat >/root/k8s/egress-policy.yaml <<'PYITE_EOF'
# cilium-fabric-egress, Task 4: traffic from every pod in namespace billing to the partner (192.168.20.100) leaves
# the cluster through w2, with the source address 192.168.2.50. That address must already be on a device of w2:
# Cilium uses it, it doesn't add it. The policy is cluster-wide, so it has no namespace.
apiVersion: cilium.io/v2
kind: CiliumEgressGatewayPolicy
metadata:
  name: billing-to-partner
spec:
  selectors:
  - podSelector:
      matchLabels:
        io.kubernetes.pod.namespace: billing
  destinationCIDRs:
  - 192.168.20.100/32
  egressGateway:
    nodeSelector:
      matchLabels:
        kubernetes.io/hostname: w2
    egressIP: 192.168.2.50
PYITE_EOF
cat >/root/k8s/hubble-metrics.yaml <<'PYITE_EOF'
# cilium-fabric-hubble, Task 5: Hubble's metrics, served by every agent on port 9965 (the chart's
# hubble.metrics.port) in the Prometheus text format. drop counts dropped packets by reason and protocol, here
# also by the source's and destination's namespace; flow counts every flow, tcp the TCP flags, dns the lookups.
hubble:
  metrics:
    enabled:
    - drop:sourceContext=namespace;destinationContext=namespace
    - flow
    - tcp
    - dns
PYITE_EOF
cat >/root/k8s/dp-legacy.yaml <<'PYITE_EOF'
# cilium-fabric-datapath-options, Task 2: legacy host routing. Packets between a pod and the node's devices go
# through the node's own IP stack (routing, netfilter) instead of being redirected by eBPF. netkit refuses this
# setting, so the netkit upgrade in Task 3 leaves this file out again.
bpf:
  hostLegacyRouting: true
PYITE_EOF
cat >/root/k8s/dp-bigtcp.yaml <<'PYITE_EOF'
# cilium-fabric-datapath-options, Task 7: IPv4 BIG TCP. The agent raises the devices' GSO and GRO limits for
# IPv4 above 64 KB; pods must be recreated to get the new limits on their own devices.
enableIPv4BIGTCP: true
PYITE_EOF
cat >/root/k8s/dp-xdp.yaml <<'PYITE_EOF'
# cilium-fabric-datapath-options, Task 8: NodePort and LoadBalancer handling in XDP, in the driver of the node's
# direct routing device (eth1 here, a veth), before the kernel's own receive path.
loadBalancer:
  acceleration: native
PYITE_EOF
cat >/root/k8s/perf-limited.yaml <<'PYITE_EOF'
# cilium-fabric-datapath-options, Task 4: the same client pod with an egress limit of 50 Mbit/s. Cilium's
# bandwidth manager enforces the kubernetes.io/egress-bandwidth annotation on the pod's traffic as it leaves.
apiVersion: v1
kind: Pod
metadata:
  name: perf-client
  labels: {app: perf-client}
  annotations:
    kubernetes.io/egress-bandwidth: "50M"
spec:
  nodeName: w1
  containers:
  - {name: iperf3, image: networkstatic/iperf3:3.22.1, command: [sleep, "1d"]}
PYITE_EOF
cat >/root/k8s/perf.yaml <<'PYITE_EOF'
# cilium-fabric-datapath-options: an iperf3 server pod on w2 and a client pod on w1 (the iperf3 image is in reg,
# pulled as docker.io/networkstatic/iperf3:3.22.1 through the node's mirror). The client just waits: each run is
# a kubectl exec. Delete and apply again to get pods with the datapath's current device type.
apiVersion: v1
kind: Pod
metadata:
  name: perf-server
  labels: {app: perf-server}
spec:
  nodeName: w2
  containers:
  - {name: iperf3, image: networkstatic/iperf3:3.22.1, args: ["-s"]}
---
apiVersion: v1
kind: Pod
metadata:
  name: perf-client
  labels: {app: perf-client}
spec:
  nodeName: w1
  containers:
  - {name: iperf3, image: networkstatic/iperf3:3.22.1, command: [sleep, "1d"]}
PYITE_EOF
cat >/root/k8s/pods.yaml <<'PYITE_EOF'
# cilium-fabric-install, Task 3: pod a on w1 (role=client) and pod b on w2 (role=server), each pinned to its node
# with nodeName. BusyBox is imported on every node with k3s, so nothing is pulled.
apiVersion: v1
kind: Pod
metadata:
  name: a
  labels: {role: client}
spec:
  nodeName: w1
  containers:
  - {name: a, image: busybox:1.36.1, command: [sleep, "1d"]}
---
apiVersion: v1
kind: Pod
metadata:
  name: b
  labels: {role: server}
spec:
  nodeName: w2
  containers:
  - {name: b, image: busybox:1.36.1, command: [sleep, "1d"]}
PYITE_EOF
cat >/root/k8s/scanner.yaml <<'PYITE_EOF'
# cilium-fabric-hubble, Task 1: traffic to watch. In namespace lab, pod scanner on w1 asks web for / on port 80
# and tries port 8080 every 5 seconds. The CiliumNetworkPolicy web-80-only lets pods reach web's pods on
# TCP port 80 only, so the 8080 attempts are dropped (policy itself is the k8s-policy module's subject).
apiVersion: v1
kind: Namespace
metadata:
  name: lab
---
apiVersion: v1
kind: Pod
metadata:
  name: scanner
  namespace: lab
  labels: {app: scanner}
spec:
  nodeName: w1
  containers:
  - name: scanner
    image: busybox:1.36.1
    command: [sh, -c, "while :; do wget -qO- -T 2 http://web.default/ >/dev/null 2>&1; wget -qO- -T 2 http://web.default:8080/ >/dev/null 2>&1; sleep 5; done"]
---
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: web-80-only
  namespace: default
spec:
  endpointSelector:
    matchLabels: {app: web}
  ingress:
  - fromEntities: [cluster]
    toPorts:
    - ports: [{port: "80", protocol: TCP}]
PYITE_EOF
cat >/root/k8s/web-lb.yaml <<'PYITE_EOF'
# cilium-fabric-routing, Task 5: a LoadBalancer address for web from Cilium's load-balancer IP address management
# (LB IPAM), announced into the fabric by the BGP control plane.
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata:
  name: lab
spec:
  blocks:
  - cidr: 198.51.100.0/24
---
apiVersion: v1
kind: Service
metadata:
  name: web-lb
  labels: {bgp: blue}
  annotations:
    lbipam.cilium.io/ips: 198.51.100.10
spec:
  type: LoadBalancer
  selector: {app: web}
  ports:
  - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata:
  name: lb-ips
  labels: {advertise: bgp}
spec:
  advertisements:
  - advertisementType: Service
    service:
      addresses: [LoadBalancerIP]
    selector:
      matchLabels: {bgp: blue}
PYITE_EOF
cat >/root/k8s/web.yaml <<'PYITE_EOF'
# cilium-fabric-service-lb, Task 1: the web Deployment and its Services, as in platform-kubernetes-services.
# Both web pods run in rack 2 (w2), so every request from rack 1 crosses the fabric. Each pod serves its own
# name at / and a 1 MiB file at /big.
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 2
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      nodeSelector: {topology.kubernetes.io/zone: rack2}
      containers:
      - name: web
        image: busybox:1.36.1
        command: [sh, -c, "mkdir -p /www && hostname > /www/index.html && head -c 1048576 /dev/zero > /www/big && exec httpd -f -p 80 -h /www"]
        ports: [{containerPort: 80}]
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports:
  - {name: http, port: 80, targetPort: 80, protocol: TCP}
  - {name: alt, port: 8080, targetPort: 8080, protocol: TCP}   # nothing listens on 8080: the hubble step's planted drops
---
apiVersion: v1
kind: Service
metadata:
  name: web-np
spec:
  type: NodePort
  selector: {app: web}
  ports:
  - {port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
PYITE_EOF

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
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Hubble Relay and Hubble UI are ClusterIP Services: keep a port-forward to each on cp's loopback, so `hubble`
# on cp reaches Relay at its default address (localhost:4245) and the lab's Hubble UI web page (cp:12000)
# opens through PYITE's page proxy. Each loop waits for its Service and starts again if it stops.
pf() {   # pf <service> <local port>:<service port>
  setsid nohup sh -c "while :; do kubectl -n kube-system port-forward --address 127.0.0.1 svc/$1 $2 >/dev/null 2>&1; sleep 3; done" \
    >/dev/null 2>&1 </dev/null &
}
pgrep -f "port-forward --address 127.0.0.1 svc/hubble-relay" >/dev/null || pf hubble-relay 4245:80
pgrep -f "port-forward --address 127.0.0.1 svc/hubble-ui" >/dev/null || pf hubble-ui 12000:80

# Return only once the API server answers, all three nodes have registered and the default service account
# exists (#1558): on a busy machine k3s takes minutes to start, and the lab counts as started when this script
# ends (containerlab runs each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
# The nodes stay NotReady until Cilium is installed: don't wait for Ready.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

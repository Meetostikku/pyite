#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
# It also sets up what every lab in this series starts from: the Gateway API's resource definitions, Cilium with
# its Gateway API support and BGP control plane on, and the teams' echo applications.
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

# Cilium mounts host paths with bidirectional propagation and keeps its eBPF maps in the BPF file system, so
# this node container's mounts must be shared and /sys/fs/bpf mounted and shared too (images/kube/cilium-values.yaml).
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Cilium's images (quay.io) and the Gateway API's
# echo server (registry.k8s.io): containerd pulls them from it, and with --disable-default-registry-endpoint never
# from the internet.
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
  registry.k8s.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# Start k3s unless it is already running. It logs to /var/log/k3s.log. No flannel, no policy controller and no
# kube-proxy (Cilium's Gateway API support needs its kube-proxy replacement); gateway-api-crd's Helm job needs an
# image that isn't here (#1480), and the lab installs the Gateway API version Cilium needs itself.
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

# The teams' applications: one echo server image for all of them (the Gateway API's conformance server), which
# answers every request with JSON naming the path, host, headers, namespace and pod.
ECHO=registry.k8s.io/gateway-api/echo-basic:v1.5.1
app() {  # app <namespace> <name> <replicas> <service port> <target port> [extra env lines] [appProtocol]
  cat <<Y
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: $2, namespace: $1}
spec:
  replicas: $3
  selector: {matchLabels: {app: $2}}
  template:
    metadata: {labels: {app: $2}}
    spec:
      containers:
        - name: echo
          image: $ECHO
          env:
            - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
            - {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
            - {name: SERVICE_NAME, value: $2}
${6:-}
---
apiVersion: v1
kind: Service
metadata: {name: $2, namespace: $1}
spec:
  selector: {app: $2}
  ports: [{name: port, port: $4, targetPort: $5${7:+, appProtocol: $7}}]
Y
}
if [ ! -f /root/gw-edge-apps.yaml ]; then
  {
    for ns in infra shop blog payments vault grpc; do printf -- '---\napiVersion: v1\nkind: Namespace\nmetadata: {name: %s}\n' $ns; done
    app infra hello 1 80 3000
    app shop web 2 80 3000
    app shop web-canary 1 80 3000
    app shop web-shadow 1 80 3000
    app shop api 1 80 3000
    app shop api-v2 1 80 3000
    app blog blog 1 80 3000
    app payments checkout 1 80 3000
    # vault serves HTTPS itself, with its own certificate (Secret vault-cert, made below): the Gateway passes its
    # TLS through untouched.
    app vault vault 1 8443 8443 "            - {name: TLS_SERVER_CERT, value: /certs/tls.crt}
            - {name: TLS_SERVER_PRIVKEY, value: /certs/tls.key}
          volumeMounts: [{name: certs, mountPath: /certs, readOnly: true}]
      volumes: [{name: certs, secret: {secretName: vault-cert}}]"
    # The gRPC echo servers: gRPC in plain text (HTTP/2 without TLS, "h2c") on port 3000.
    app grpc grpc-v1 1 50051 3000 "            - {name: GRPC_ECHO_SERVER, value: \"1\"}" kubernetes.io/h2c
    app grpc grpc-v2 1 50051 3000 "            - {name: GRPC_ECHO_SERVER, value: \"1\"}" kubernetes.io/h2c
  } >/root/gw-edge-apps.yaml
fi

# Once in the background, after the nodes register: the Gateway API v1.6.3 resource definitions first (Cilium's
# operator looks for them when it starts and runs without Gateway API support if they are missing), then Cilium
# from the chart in this image with Gateway API, BGP and L2 announcements on (gw-edge-lb-address Part 4), then the
# applications. Its log: /var/log/pyite-setup.log.
if ! pgrep -f pyite-setup >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  setsid nohup bash -c ': pyite-setup
    set -x
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break; sleep 2; done
    kubectl apply --server-side -f /opt/pyite/gateway-api/standard-install.yaml || exit 1
    helm upgrade --install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
      --set gatewayAPI.enabled=true --set bgpControlPlane.enabled=true --set l2announcements.enabled=true || exit 1
    kubectl -n kube-system rollout status ds/cilium --timeout=480s
    kubectl -n kube-system rollout status deploy/cilium-operator --timeout=300s
    kubectl wait --for=condition=Ready node --all --timeout=300s
    for _ in $(seq 1 60); do kubectl get gatewayclass cilium >/dev/null 2>&1 && break; sleep 3; done
    kubectl get gatewayclass cilium >/dev/null 2>&1 || printf "%s\n" "apiVersion: gateway.networking.k8s.io/v1" \
      "kind: GatewayClass" "metadata: {name: cilium}" "spec: {controllerName: io.cilium/gateway-controller}" | kubectl apply -f -
    kubectl apply -f /root/gw-edge-apps.yaml
    [ -f /root/certs/vault.example.crt ] || pyite-cert vault.example
    kubectl -n vault create secret tls vault-cert --cert=/root/certs/vault.example.crt \
      --key=/root/certs/vault.example.key --dry-run=client -o yaml | kubectl apply -f -
    kubectl wait --for=condition=Available deploy --all -A --timeout=300s && touch /var/lib/rancher/k3s/pyite-setup.done' \
    >/var/log/pyite-setup.log 2>&1 </dev/null &
fi

# Return only once the API server answers, all three nodes have registered and the default service account exists
# (#1558): on a busy or slow machine k3s takes minutes to start, and the lab counts as started when this script
# ends (containerlab runs each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done

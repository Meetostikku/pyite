#!/usr/bin/env bash
# Task 1 on n1: the NAD and Whereabouts CRDs, Whereabouts' DaemonSet with its plugin path set to k3s's
# /opt/k3s/bin, Multus's own service account and ClusterRole (as in Multus v4.3.2's multus-daemonset.yml) with a
# DaemonSet that writes its kubeconfig on every node, and Multus in front of flannel's list in k3s's CNI directory.
set -euo pipefail
kubectl apply -f /opt/pyite/multus-crd.yaml -f /opt/pyite/whereabouts/whereabouts.cni.cncf.io_ippools.yaml \
  -f /opt/pyite/whereabouts/whereabouts.cni.cncf.io_overlappingrangeipreservations.yaml >/dev/null
sed 's#path: /opt/cni/bin#path: /opt/k3s/bin#' /opt/pyite/whereabouts/daemonset-install.yaml | kubectl apply -f - >/dev/null
kubectl -n kube-system rollout status ds/whereabouts --timeout=240s >/dev/null
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: ServiceAccount
metadata: {name: multus, namespace: kube-system}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata: {name: multus}
rules:
  - {apiGroups: [k8s.cni.cncf.io], resources: ["*"], verbs: ["*"]}
  - {apiGroups: [""], resources: [pods, pods/status], verbs: [get, list, update, watch]}
  - {apiGroups: [resource.k8s.io], resources: [resourceclaims, resourceclaims/status, resourceslices], verbs: [get, list]}
  - {apiGroups: ["", events.k8s.io], resources: [events], verbs: [create, patch, update]}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata: {name: multus}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: multus}
subjects:
  - {kind: ServiceAccount, name: multus, namespace: kube-system}
---
apiVersion: apps/v1
kind: DaemonSet
metadata: {name: multus-kubeconfig, namespace: kube-system}
spec:
  selector: {matchLabels: {app: multus-kubeconfig}}
  template:
    metadata: {labels: {app: multus-kubeconfig}}
    spec:
      serviceAccountName: multus
      hostNetwork: true
      containers:
        - name: write
          image: busybox:1.36.1
          command:
            - sh
            - -c
            - |
              sa=/var/run/secrets/kubernetes.io/serviceaccount; out=/host/multus.d/multus.kubeconfig
              umask 077
              while true; do
                printf '%s\n' 'apiVersion: v1' 'kind: Config' 'clusters:' '- name: local' '  cluster:' \
                  "    server: https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT" \
                  "    certificate-authority-data: $(base64 -w0 $sa/ca.crt)" \
                  'users:' '- name: multus' '  user:' "    token: $(cat $sa/token)" \
                  'contexts:' '- name: multus' '  context: {cluster: local, user: multus}' \
                  'current-context: multus' > $out.new && mv $out.new $out
                sleep 300
              done
          volumeMounts: [{name: multusd, mountPath: /host/multus.d}]
      volumes:
        - {name: multusd, hostPath: {path: /etc/cni/net.d/multus.d, type: DirectoryOrCreate}}
YAML
kubectl -n kube-system rollout status ds/multus-kubeconfig --timeout=180s >/dev/null
d=/var/lib/rancher/k3s/agent/etc/cni/net.d
cp /opt/cni/bin/multus /opt/cni/bin/macvlan /opt/k3s/bin/
jq -n --slurpfile flannel $d/10-flannel.conflist '{cniVersion: "1.0.0", name: "multus-cni-network", type: "multus",
  kubeconfig: "/etc/cni/net.d/multus.d/multus.kubeconfig", cniDir: "/var/lib/cni/multus",
  binDir: "/opt/k3s/bin", delegates: $flannel}' > $d/00-multus.conf

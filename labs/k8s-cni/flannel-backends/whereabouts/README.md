# Whereabouts: one address range for a whole cluster

## Introduction

**What Whereabouts is.** A Container Network Interface (CNI) main plugin doesn't pick Internet Protocol (IP) addresses itself: it calls an IP address management (IPAM) plugin (`cni-primer`). The reference one, host-local (`cni-plugins-by-hand`), keeps its records on one node's disk, which is fine when every node has its own range and a trap when several nodes share one. Whereabouts' README calls it an IPAM CNI plugin "that assigns IP addresses cluster-wide" ([Whereabouts README](https://github.com/k8snetworkplumbingwg/whereabouts)).

**Where Whereabouts came from.** Whereabouts' README says the original inspiration came from users
who tried the Multus examples, which use host-local, and found them "Almost the right thing": some
assumed host-local would work across nodes and ended up with IP address collisions ([Whereabouts
README, Introduction](https://github.com/k8snetworkplumbingwg/whereabouts#introduction)).

**Where this lab fits.** This is the last of four labs in the `cni-flannel-backends` series of the CNI module. It keeps the cluster from `cni-flannel-backends-wireguard` and uses Multus and macvlan again, from `cni-plugins-multus`, this time on two nodes of one shared local area network (LAN). `cni-troubleshooting` ends the module.

## Before you start

- `cni-flannel-backends-wireguard`: the cluster runs flannel's wireguard-native backend, and the
  hop pods run on n1, n2 and n3.
- `cni-plugins-multus`: Multus, NetworkAttachmentDefinitions (NADs) and macvlan. This lab uses them
  again across several nodes.
- Kubernetes service accounts and roles: a program's identity in the cluster, and what it may do.

## Scenario

The rack team wants some pods directly on the rack Local Area Network (LAN), `192.168.10.0/24`, next
to the nodes, with Internet Protocol (IP) addresses from a block the network team set aside: `192.168.10.200` to
`192.168.10.209`. Those pods may run on n1 or on n2. In `cni-plugins-multus` a second network's
addresses came from host-local, which keeps its records on one node; with two nodes handing out the
same block, two pods can get the same address.

This lab needs a cluster of several k3s nodes on one
shared LAN, which is why it sits at the end of this series and not in `cni-plugins`: here, n1 and n2
share r1's bridge.

| Node | Role | Address | Pods |
|---|---|---|---|
| `r1` | router, running FRRouting (FRR), bridge `br0` for the rack LAN | `192.168.10.1/24` (br0), eth3 `192.168.20.1/24` | — |
| `n1` | k3s server; `kubectl` | eth1 `192.168.10.10/24` | `10.42.0.0/24`; rack pods from `.200`–`.209` |
| `n2` | k3s agent, rack LAN | eth1 `192.168.10.11/24` | `10.42.1.0/24`; rack pods from `.200`–`.209` |
| `n3` | k3s agent, across r1 | eth1 `192.168.20.13/24` | `10.42.2.0/24` |
| `reg` | lab registry: Whereabouts' image, mirrored for `ghcr.io` | `192.168.10.5/24` | — |

## Concepts for this lab

### Why host-local isn't enough across nodes

host-local, the IP address management (IPAM) plugin you used for the storage network, writes one
file per address it hands out, under `/var/lib/cni/networks/<network>/` on the node where it runs.
Before it gives an address, it checks that folder, and nothing else. On a second node, with the same
NAD and range, host-local finds an empty folder and starts again at the first address. For a pod
network that is fine, because flannel gives each node its own range. For one shared LAN it isn't.

**What Whereabouts changes.** This exact trap is where the Whereabouts project started (see the
Introduction). Whereabouts keeps host-local's role, an IPAM plugin that hands out addresses from a
range without a Dynamic Host Configuration Protocol (DHCP) server, and moves the record of who holds
what from one node's disk into a store every node shares.

### Whereabouts keeps the record in the cluster

**Whereabouts** is an IPAM plugin like host-local, run by the plugin that makes the interface (here
macvlan), with one difference: it keeps its records in the Kubernetes application programming interface (API), as custom resources, so
every node reads and writes the same ones.

- An **IPPool** (`ippools.whereabouts.cni.cncf.io`) per range: its `spec.range` and, under
  `spec.allocations`, one entry per address in use, with the pod that holds it.
- An **OverlappingRangeIPReservation** per address in use: one object named after the address, so
  that two NADs whose ranges overlap can't hand out the same address (the `enable_overlapping_ranges`
  setting, on by default).

Two nodes must not allocate at the same moment from the same pool. So a pod's `ADD` on any node
first takes a Kubernetes **Lease** named `whereabouts` in `kube-system`, by leader election: only
the plugin holding the lease allocates. It then takes the lowest free address in the range, records
it in both kinds of objects, releases the lease, and returns the address. `DEL` removes both entries
the same way.

The README says that Whereabouts "always assigns the lowest value address that's available", and
that it skips addresses ending in .0 for the sake of old equipment that treats them as invalid.

Its configuration fields:

| Field | Meaning |
|---|---|
| `type` | `whereabouts` |
| `range` | the subnet the addresses are in, in Classless Inter-Domain Routing (CIDR) notation; also gives the prefix length |
| `range_start`, `range_end` | the first and last address to hand out (optional) |
| `exclude` | a list of CIDRs never to hand out (optional) |

### How it's installed, and what that means on k3s

Whereabouts' release ships a DaemonSet, `whereabouts` in `kube-system`. Its pod on each node runs on
the host network, copies the `whereabouts` binary into the node's Container Network Interface (CNI) plugin directory, and writes a
kubeconfig for the plugin, with the DaemonSet's service account token, into
`/etc/cni/net.d/whereabouts.d/`, next to a small `whereabouts.conf` that says where that kubeconfig
is. The plugin reads `whereabouts.conf` there by default. The service account may only work on
Whereabouts' own resources and read pods, nodes and NADs.

Two things differ on these k3s nodes. containerd's plugin directory is `/opt/k3s/bin` (its
`bin_dirs` setting), not `/opt/cni/bin`, so the DaemonSet's plugin path must be changed before you
apply it. And its configuration directory is `/var/lib/rancher/k3s/agent/etc/cni/net.d`, where
flannel's `10-flannel.conflist` is: that is where `00-multus.conf` must go, while Whereabouts' own
files can stay in `/etc/cni/net.d/whereabouts.d`, where the plugin looks for them.

```text
32:  bin_dirs = ["/opt/k3s/bin"]
33:  conf_dir = "/var/lib/rancher/k3s/agent/etc/cni/net.d"
10-flannel.conflist
```

### Does the flannel backend matter?

Not for this network. macvlan makes the pod's `net1` a child of the node's `eth1`, with its own media access control
(MAC) address, straight on the rack LAN: packets between two pods' `net1` never enter flannel's device,
whether that is `flannel.1` or `flannel-wg`. The pods' `eth0`, the cluster network, still goes
through wireguard-native, as before. One consequence: traffic on `net1` is **not** encrypted.

## Part 1 — Multus and Whereabouts on the rack nodes

**Why.** A pod can only ask for a second network if the meta plugin in front of the cluster network
(Multus) reads its annotation, and the second network's IPAM can only be cluster-wide if its plugin
and its credentials are on every node that runs such pods.

**How.** On n1, install the custom resource definitions (CRDs), Whereabouts' two and the NAD's, and the Whereabouts DaemonSet,
with its plugin path changed for k3s. Give Multus its own service account, with the permissions
Multus's own release gives it, and a small DaemonSet that writes a kubeconfig for that account on
every node. Then, on n1 and n2, copy the Multus and macvlan binaries
into `/opt/k3s/bin` and write `00-multus.conf` in front of flannel's list.

```show
title: What the DaemonSets put on each node
text: Step through the Whereabouts and multus-kubeconfig pods' start on one node, and the files Multus and the plugin then use.
simplifies: The two DaemonSets' pods are drawn as one node; the reconciler (a separate Deployment that cleans up allocations of deleted pods) and the token renewals are left out.
stage:
  nodes:
    api: {at: [300, 30], kind: server, label: API server on n1}
    wh: {at: [100, 160], kind: host, label: DaemonSet pods}
    disk: {at: [300, 260], kind: host, label: "node's files"}
    ctrd: {at: [500, 160], kind: host, label: containerd + Multus}
  links:
    - {wh-api: token}
    - {wh-disk: hostPath}
    - {ctrd-disk: reads}
    - {ctrd-api: kubeconfig}
start:
  ports:
    wh:disk: {text: "/opt/k3s/bin, /etc/cni/net.d", tone: info}
simulate:
  - caption: "The DaemonSet's pod starts on the node's own network, with the node's /opt/k3s/bin and /etc/cni/net.d mounted inside it."
  - caption: "It copies the whereabouts binary into /opt/k3s/bin, where containerd (and Multus) look for plugins."
    ports: {wh:disk: {text: "whereabouts binary", tone: ok}}
  - caption: "It writes whereabouts.d/whereabouts.kubeconfig, with its service account's token and the API server's address, and whereabouts.conf, which points the plugin at that kubeconfig."
    ports: {wh:disk: {text: "kubeconfig + conf", tone: ok}}
  - caption: "The multus-kubeconfig pod, running as the multus account, writes multus.d/multus.kubeconfig from its own token: Multus's credentials, separate from Whereabouts'."
    ports: {wh:disk: {text: "+ multus.kubeconfig", tone: ok}}
  - caption: "On a pod's ADD, containerd runs Multus (00-multus.conf), which reads the pod and its NAD from the API with multus.kubeconfig, runs flannel's list for eth0, then macvlan with whereabouts for net1."
    send:
      - {path: [ctrd, api], label: "get pod, NAD", color: "#1c7ed6"}
```

**Predict.** The DaemonSet runs on every node. Which nodes will have `00-multus.conf` after this
task, and which pods will Multus therefore see?

**Task 1.** On n1, install the CRDs and Whereabouts:

```bash on:n1
kubectl apply -f /opt/pyite/multus-crd.yaml -f /opt/pyite/whereabouts/whereabouts.cni.cncf.io_ippools.yaml \
  -f /opt/pyite/whereabouts/whereabouts.cni.cncf.io_overlappingrangeipreservations.yaml
sed 's#path: /opt/cni/bin#path: /opt/k3s/bin#' /opt/pyite/whereabouts/daemonset-install.yaml | kubectl apply -f -
kubectl -n kube-system rollout status ds/whereabouts --timeout=180s
```

| Command | What it does |
|---|---|
| `kubectl apply -f … -f …` | creates the three CustomResourceDefinitions: NADs, IPPools, OverlappingRangeIPReservations |
| `sed 's#path: /opt/cni/bin#path: /opt/k3s/bin#'` | changes the DaemonSet's hostPath for plugins to k3s's directory, on its way to `kubectl apply -f -` |
| `rollout status ds/whereabouts` | waits until the DaemonSet's pod runs on every node |

Multus needs its own credentials: it reads the pod and its NADs, and writes the
`k8s.v1.cni.cncf.io/network-status` annotation, which means updating the pod's status. Whereabouts'
account may do none of that, and shouldn't. Multus's release
(`deployments/multus-daemonset.yml`) runs a DaemonSet with a service account `multus`, bound to a
ClusterRole `multus`; its container writes `/etc/cni/net.d/multus.d/multus.kubeconfig` on each node
from that account's token. This lab has no Multus image, so it applies the same account, role and
binding, and a few lines of shell in a BusyBox DaemonSet write the same kubeconfig. On n1:

```bash on:n1
kubectl apply -f - <<'YAML'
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
kubectl -n kube-system rollout status ds/multus-kubeconfig --timeout=120s
```

| Part | What it does |
|---|---|
| ServiceAccount `multus` | the identity Multus uses, in `kube-system` |
| ClusterRole `multus` | the rules of Multus's own release: everything on NADs (`k8s.cni.cncf.io`); get, list, update and watch pods and `pods/status`; read dynamic resource allocation claims (`resource.k8s.io`), which this lab doesn't use; create events |
| ClusterRoleBinding `multus` | gives that role to that account, cluster-wide |
| DaemonSet `multus-kubeconfig` | one pod per node, as `multus`, on the node's own network (`hostNetwork`), with the node's `/etc/cni/net.d/multus.d` mounted (`hostPath`, created if missing) |
| its `sh -c` loop | every 5 minutes writes a kubeconfig from the token and certificate authority (CA) the kubelet mounts into the pod, under `/var/run/secrets/kubernetes.io/serviceaccount`, and the API server's address from `KUBERNETES_SERVICE_HOST` and `_PORT`; `umask 077` keeps it root-only, and `mv` replaces it in one step |

It rewrites the file because the kubelet replaces the mounted token before it expires; a kubeconfig
copied once would stop working.

Then on n1, and the same on n2:

```bash on:n1
d=/var/lib/rancher/k3s/agent/etc/cni/net.d
cp /opt/cni/bin/multus /opt/cni/bin/macvlan /opt/k3s/bin/
jq -n --slurpfile flannel $d/10-flannel.conflist '{cniVersion: "1.0.0", name: "multus-cni-network", type: "multus",
  kubeconfig: "/etc/cni/net.d/multus.d/multus.kubeconfig", cniDir: "/var/lib/cni/multus",
  binDir: "/opt/k3s/bin", delegates: $flannel}' > $d/00-multus.conf
ls $d
```

```bash on:n2
d=/var/lib/rancher/k3s/agent/etc/cni/net.d
cp /opt/cni/bin/multus /opt/cni/bin/macvlan /opt/k3s/bin/
jq -n --slurpfile flannel $d/10-flannel.conflist '{cniVersion: "1.0.0", name: "multus-cni-network", type: "multus",
  kubeconfig: "/etc/cni/net.d/multus.d/multus.kubeconfig", cniDir: "/var/lib/cni/multus",
  binDir: "/opt/k3s/bin", delegates: $flannel}' > $d/00-multus.conf
ls $d
```

`jq -n` builds a document from nothing; `--slurpfile flannel <file>` reads flannel's list into the
variable `$flannel` as an array of one, which is exactly what `delegates` wants. So Multus runs
flannel's own list for `eth0`, reaches the API server with its own account's kubeconfig, and looks for
plugins in `/opt/k3s/bin`.

**Observe.** The two DaemonSets' pods, what they wrote on n1, and what each account may do with a
pod's status (`kubectl auth can-i … --as=` asks the API server's authorizer on behalf of another
identity; it answers `yes` or `no`):

```bash on:n1
kubectl -n kube-system get pods -l 'app in (whereabouts, multus-kubeconfig)' -o wide
ls /opt/k3s/bin | grep -E '^(whereabouts|multus|macvlan|flannel)$'
ls -l /etc/cni/net.d/whereabouts.d /etc/cni/net.d/multus.d
cat /etc/cni/net.d/whereabouts.d/whereabouts.conf
for sa in multus whereabouts; do echo "$sa: $(kubectl auth can-i update pods/status --as=system:serviceaccount:kube-system:$sa)"; done
```

```text
NAME                      READY   STATUS    RESTARTS   AGE     IP              NODE   NOMINATED NODE   READINESS GATES
multus-kubeconfig-5xxbr   1/1     Running   0          3m15s   192.168.20.13   n3     <none>           <none>
multus-kubeconfig-7d299   1/1     Running   0          3m15s   192.168.10.11   n2     <none>           <none>
multus-kubeconfig-qkdd8   1/1     Running   0          3m15s   192.168.10.10   n1     <none>           <none>
whereabouts-6r8mh         1/1     Running   0          3m21s   192.168.20.13   n3     <none>           <none>
whereabouts-spp4l         1/1     Running   0          3m21s   192.168.10.10   n1     <none>           <none>
whereabouts-wkpt7         1/1     Running   0          3m21s   192.168.10.11   n2     <none>           <none>
flannel
macvlan
multus
whereabouts
/etc/cni/net.d/multus.d:
total 4
-rw-------    1 root     root          2199 Dec 26 06:10 multus.kubeconfig

/etc/cni/net.d/whereabouts.d:
total 12
-rw-------    1 root     root             2 Dec 26 06:10 nodename
-rw-------    1 root     root           229 Dec 26 06:10 whereabouts.conf
-rw-------    1 root     root          2324 Dec 26 06:10 whereabouts.kubeconfig
{
  "datastore": "kubernetes",
  "configuration_path": "/etc/cni/net.d/whereabouts.d",
  "kubernetes": {
    "kubeconfig": "/etc/cni/net.d/whereabouts.d/whereabouts.kubeconfig"
  },
  "reconciler_cron_expression": "30 4 * * *"
}
multus: yes
whereabouts: no
```

### What happened

Every node now has the `whereabouts` binary in containerd's plugin directory and a kubeconfig the
plugin uses to reach the API server; `whereabouts.conf` names that kubeconfig by its path on the
node. Next to it, in `multus.d`, is Multus's own kubeconfig, for the `multus` account: that account
may update a pod's status, Whereabouts' may not, so each plugin can do only its own job.

Only n1 and n2 have `00-multus.conf`, so only pods made there can ask for a second network:
n3 is not on the rack LAN, so it shouldn't. Pods that already ran keep the network they were given;
new pods on n1 and n2 now go through Multus first, and still get `eth0` from flannel.

```quiz
question: "Why does Whereabouts need a kubeconfig on every node, when host-local needs none?"
choices:
  - text: "Its records are custom resources in the Kubernetes API, and the plugin runs on the node where the pod is"
    correct: true
    why: "Each ADD reads and writes the shared IPPool, so the plugin on every node needs credentials for the API server."
  - text: "It reads the pod's annotation to pick a range"
    why: "The range comes from the NAD's configuration, which Multus hands to macvlan and on to whereabouts."
  - text: "The kubeconfig holds the address range"
    why: "A kubeconfig only says how to reach and authenticate to the API server."
```

## Part 2 — One range, two nodes

**Why.** The point is a pod on n1 and a pod on n2 drawing from one block without stepping on each
other. You'll see the problem first, with host-local, and then the same thing with Whereabouts.

**How.** Make two NADs on the rack LAN, both macvlan on `eth1`: `rack-local` with host-local
(`.220`–`.229`) and `rack` with Whereabouts (`.200`–`.209`). Put one pod of each on n1 and on n2
(`nodeName` places a pod on a node without the scheduler), compare the addresses, and read the
records Whereabouts keeps.

```show
title: Two nodes, one range
text: Step through two ADDs, one on n1 and one on n2, first with host-local, then with Whereabouts.
simplifies: The API calls are shown as one exchange each, taking and releasing the whereabouts Lease included; the OverlappingRangeIPReservation is created in the same step as the IPPool entry.
stage:
  nodes:
    a: {at: [80, 60], kind: host, label: pod on n1}
    n1: {at: [80, 200], kind: host, label: n1}
    api: {at: [300, 130], kind: server, label: API server}
    n2: {at: [520, 200], kind: host, label: n2}
    b: {at: [520, 60], kind: host, label: pod on n2}
  links:
    - {a-n1: net1}
    - {b-n2: net1}
    - {n1-api: "API"}
    - {n2-api: "API"}
start:
  ports:
    n1:a: {text: "host-local: n1's folder", tone: info}
    n2:b: {text: "host-local: n2's folder", tone: info}
simulate:
  - caption: "host-local on n1 finds its folder for rack-local empty and gives .220. host-local on n2 finds its own folder empty too, and also gives .220: two pods with one address on one LAN."
    ports: {n1:a: {text: ".220", tone: warn}, n2:b: {text: ".220", tone: warn}}
  - caption: "With Whereabouts, n1's ADD asks the API: the IPPool for 192.168.10.0/24 has no allocations, so it takes .200, records it, and creates the reservation for .200."
    ports: {n1:a: {text: ".200", tone: ok}}
    send:
      - {path: [n1, api], label: "allocate .200", color: "#1c7ed6"}
  - caption: "n2's ADD reads the same IPPool, sees .200 taken, and takes .201."
    ports: {n2:b: {text: ".201", tone: ok}}
    send:
      - {path: [n2, api], label: "allocate .201", color: "#1c7ed6"}
```

**Predict.** With host-local, which address will the `rack-local` pod on n2 get?

**Task 2.** Create NADs `rack-local` and `rack`, pods `local-a` (n1) and `local-b` (n2) on
`rack-local`, and pods `rack-a` (n1) and `rack-b` (n2) on `rack`. On n1:

```bash on:n1
kubectl apply -f - <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: rack-local}
spec:
  config: |
    {"cniVersion": "1.0.0", "name": "rack-local", "type": "macvlan", "master": "eth1", "mode": "bridge",
     "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.10.0/24", "rangeStart": "192.168.10.220",
              "rangeEnd": "192.168.10.229"}]]}}
---
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: rack}
spec:
  config: |
    {"cniVersion": "1.0.0", "name": "rack", "type": "macvlan", "master": "eth1", "mode": "bridge",
     "ipam": {"type": "whereabouts", "range": "192.168.10.0/24", "range_start": "192.168.10.200",
              "range_end": "192.168.10.209"}}
YAML
for p in local-a:n1:rack-local local-b:n2:rack-local rack-a:n1:rack rack-b:n2:rack; do
  IFS=: read -r name node net <<<"$p"
  kubectl apply -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $name
  annotations: {k8s.v1.cni.cncf.io/networks: $net}
spec:
  nodeName: $node
  containers:
    - {name: c, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
done
kubectl wait --for=condition=Ready pod/local-a pod/local-b pod/rack-a pod/rack-b --timeout=120s
```

The loop makes four pods from one template: `IFS=: read -r name node net <<<"$p"` splits each
`name:node:network` entry at the colons. The here-document's delimiter is unquoted (`<<YAML`), so
the shell fills in `$name`, `$node` and `$net`.

**Observe.** Each pod's `net1` address:

```bash on:n1
for p in local-a local-b rack-a rack-b; do echo "$p $(kubectl exec $p -- ip -4 -o addr show net1 | awk '{print $4}')"; done
```

```text
local-a 192.168.10.220/24
local-b 192.168.10.220/24
rack-a 192.168.10.200/24
rack-b 192.168.10.201/24
```

The two host-local pods hold the same address. Delete them before it confuses anything else on the
LAN:

```bash on:n1
kubectl delete pod local-a local-b --wait=false
```

Now Whereabouts' records: the IPPool and the reservations.

```bash on:n1
kubectl get ippools.whereabouts.cni.cncf.io -A -o yaml
kubectl get overlappingrangeipreservations.whereabouts.cni.cncf.io -A
```

```text
apiVersion: v1
items:
- apiVersion: whereabouts.cni.cncf.io/v1alpha1
  kind: IPPool
  metadata:
    creationTimestamp: "2026-12-26T05:23:15Z"
    generation: 3
    name: 192.168.10.0-24
    namespace: kube-system
    resourceVersion: "1139"
    uid: 9dc0bf5d-f361-4443-b5d6-50e2505b7618
  spec:
    allocations:
      "200":
        id: 0e6489c9aee30cd9fa3d2ad2137fe141e6609bb864981187271d41b675037a66
        ifname: net1
        podref: default/rack-a
      "201":
        id: e66279973cd87657cee11ea24f86b4ae3cc12f082c5499351fb15ff19da5e7be
        ifname: net1
        podref: default/rack-b
    range: 192.168.10.0/24
kind: List
metadata:
  resourceVersion: ""
NAMESPACE     NAME             AGE
kube-system   192.168.10.200   5m52s
kube-system   192.168.10.201   5m51s
```

The plugin's log lines land in containerd's log on the node that ran the `ADD`. On n2, for
`rack-b`, the lease it took before allocating:

```bash on:n2
grep -i -E 'whereabouts|multus' /var/lib/rancher/k3s/agent/containerd/containerd.log | tail -3
```

```text
2026-12-26T05:23:15Z [debug] using lease with name: whereabouts
I1226 05:23:15.152924    4052 leaderelection.go:257] attempting to acquire leader lease kube-system/whereabouts...
I1226 05:23:16.763272    4052 leaderelection.go:271] successfully acquired lease kube-system/whereabouts
```

And the two Whereabouts pods reach each other across the rack LAN, `net1` to `net1`:

```text
PING 192.168.10.201 (192.168.10.201): 56 data bytes
64 bytes from 192.168.10.201: seq=0 ttl=64 time=36.495 ms
64 bytes from 192.168.10.201: seq=1 ttl=64 time=32.473 ms

--- 192.168.10.201 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 32.473/34.484/36.495 ms
```

### What happened

host-local on n2 had no way to know n1 had given `.220`: each node's folder is its own, so both
started at the range's first address. Whereabouts gave `.200` on one node and `.201` on the other,
because both nodes' plugins read and wrote one IPPool.

The IPPool, named `192.168.10.0-24` after its range and kept in `kube-system`,
lists under `spec.allocations` each address by its offset from the network address `192.168.10.0`
(`"200"` is `.200`), with the pod and interface that hold it, and each address in use also has its own
OverlappingRangeIPReservation, named after the address. The ping crossed r1's bridge from one macvlan
child to the other, never touching flannel.

```quiz
question: "Two nodes run ADD for the rack network at the same moment. Why can't both pods get the same address?"
choices:
  - text: "Each plugin first takes the Lease named whereabouts by leader election, so only one allocates at a time, and the next sees the IPPool with the first's address taken"
    correct: true
    why: "containerd's log on n2 shows the plugin acquiring the lease kube-system/whereabouts before it allocates."
  - text: "The DaemonSet hands out the addresses one at a time"
    why: "The DaemonSet only installs the plugin and its credentials; the plugin on each node allocates."
  - text: "macvlan refuses an address already on the LAN"
    why: "macvlan doesn't check the LAN for duplicates; host-local's duplicate shows that."
```

```quiz
question: "rack-a and rack-b ping each other over net1. Is that traffic encrypted by the cluster's wireguard-native backend?"
choices:
  - text: "Yes, flannel encrypts all pod traffic between nodes"
    why: "flannel only carries what is routed into its device, the pods' eth0 traffic."
  - text: "No: net1 is a macvlan child of eth1, so its packets go straight onto the rack LAN"
    correct: true
    why: "A secondary network made by macvlan bypasses the cluster network and its encryption."
```

<details class="deeper"><summary>Going deeper: the reconciler, node slices, and per-namespace pools</summary>

**Leaks.** If a pod disappears without a `DEL` (a node lost, for example), its allocation stays in the IPPool. Whereabouts' release has a reconciler, a separate Deployment (`reconciler-deployment.yaml`, in `/opt/pyite/whereabouts/`), which on a schedule (the `whereabouts-config` ConfigMap's cron expression, by default once a day at 4:30) compares the allocations with the pods that exist and removes the rest.

**Fast IPAM.** With `node_slice_size`, Whereabouts gives each node its own slice of the range (a NodeSlicePool object) and allocates within it, so most `ADD`s don't contend with other nodes; the node slice controller manages the slices.

**More than one range.** `ipRanges` takes a list of ranges, IPv4 and IPv6, each with its own `range` and `exclude`; `network_name` lets two NADs with the same range keep separate pools.

</details>

## Summary

- host-local checks only its own node's folder, so two nodes with the same range give out the same address. You saw two pods with one address on one LAN.
- Whereabouts does the same job, but its records are objects in the Kubernetes API that every node shares, so your two pods got different addresses from one range.
- A plugin takes a cluster-wide lease before it allocates, so only one node at a time picks an address.
- The records say which pod holds each address, and a second kind of object keeps overlapping ranges apart.
- The plugin runs on the pod's node, so every node that runs such pods needs its binary and credentials for the API server.
- Multus and Whereabouts each have an account of their own, with only the permissions each one's job needs.
- Traffic on a macvlan interface goes straight onto the LAN. It never enters flannel's device, so the cluster's encryption doesn't cover it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| host-local | The address plugin that keeps its records in files on one node | Why host-local isn't enough across nodes |
| Whereabouts | An address plugin that keeps its records in the Kubernetes API | Whereabouts keeps the record in the cluster |
| IPPool | The object that lists a range's addresses in use and the pod that holds each | Whereabouts keeps the record in the cluster |
| OverlappingRangeIPReservation | One object per address in use, so that overlapping ranges can't hand it out twice | Whereabouts keeps the record in the cluster |
| Lease (Kubernetes) | An object that only one holder has at a time; the holder may allocate | Whereabouts keeps the record in the cluster |
| Service account | The identity a program uses toward the API server | How it's installed, and what that means on k3s |
| Secondary network | A pod's extra interface outside the cluster network; here, macvlan on the rack LAN | Does the flannel backend matter? |

## Verify

```console
labctl check cni-flannel-backends-whereabouts
```

## Security lens

- macvlan pods are machines on the rack LAN with their own MAC addresses: the cluster's network
  policies and the WireGuard encryption between nodes don't cover their `net1`. List them with
  `kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.annotations.k8s\.v1\.cni\.cncf\.io/networks}{"\n"}{end}'`.
- Each plugin gets its own identity with only its own rules. A real installation runs Multus with
  its release's service account and ClusterRole `multus`, and Whereabouts with its own
  `whereabouts-cni` role, and this lab does the same: Whereabouts' account can't touch a pod's
  status, and Multus's can't touch IPPools. Check before you add rules to either, with
  `kubectl auth can-i update pods/status --as=system:serviceaccount:kube-system:whereabouts` (`no`).
- The kubeconfigs in `/etc/cni/net.d/whereabouts.d/` and `/etc/cni/net.d/multus.d/` are
  credentials: one can change every IPPool, the other every NAD and every pod's status. Both are
  root-only (`ls -l` shows mode `600`); keep them that way, and keep the nodes' `/etc/cni` out of
  reach of pods that don't need it.

## Further consideration

1. The network team also hands out `192.168.10.200`–`209` with the Dynamic Host Configuration Protocol (DHCP) to machines that aren't in the
   cluster. What breaks, and which of `exclude`, a smaller range or `cni-plugins-multus`'s dhcp IPAM
   would you choose instead?
2. A node is lost with two rack pods on it. When do their addresses come back, and what would you
   watch to know?

## Reference

- [Whereabouts README](https://github.com/k8snetworkplumbingwg/whereabouts), Introduction: an IPAM CNI plugin that assigns addresses cluster-wide; the inspiration from Multus examples with host-local and the collisions across nodes (Introduction); no DHCP server needed; the lowest available address; no addresses ending in .0; etcd or Kubernetes custom resources as the store (Concepts)
- [Whereabouts v0.9.4 README](https://github.com/k8snetworkplumbingwg/whereabouts/blob/v0.9.4/README.md): `type`, `range`, `range_start`, `range_end`, `exclude`, `ipRanges`, `node_slice_size`, `network_name`; installing with `daemonset-install.yaml` and the CRDs (Concepts, Going deeper)
- [Whereabouts extended configuration (v0.9.4)](https://github.com/k8snetworkplumbingwg/whereabouts/blob/v0.9.4/doc/extended-configuration.md): the flat file `/etc/cni/net.d/whereabouts.d/whereabouts.conf` the DaemonSet writes and where the plugin looks for it; the reconciler's cron schedule (Concepts, Going deeper)
- [Whereabouts `script/lib.sh` (v0.9.4)](https://github.com/k8snetworkplumbingwg/whereabouts/blob/v0.9.4/script/lib.sh) and [`install-cni.sh`](https://github.com/k8snetworkplumbingwg/whereabouts/blob/v0.9.4/script/install-cni.sh): the kubeconfig, `whereabouts.conf` and node name file it writes, and the binary it copies (Concepts, Part 1)
- [Whereabouts `doc/crds` (v0.9.4)](https://github.com/k8snetworkplumbingwg/whereabouts/tree/v0.9.4/doc/crds): the DaemonSet, its ClusterRole, and the IPPool and OverlappingRangeIPReservation CRDs (Concepts, Part 1, Part 2)
- [Whereabouts `pkg/storage/kubernetes/ipam.go` (v0.9.4)](https://github.com/k8snetworkplumbingwg/whereabouts/blob/v0.9.4/pkg/storage/kubernetes/ipam.go): the leader election on the Lease `whereabouts` around each allocation (Concepts, Part 2)
- [k3s: Multus and IPAM plugins](https://docs.k3s.io/networking/multus-ipams): k3s's CNI configuration directory and Multus with Whereabouts on k3s (Concepts)
- [Multus configuration reference](https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/docs/configuration.md): `kubeconfig`, `cniDir`, `binDir`, `delegates` (Part 1)
- [Multus `deployments/multus-daemonset.yml` (v4.3.2)](https://github.com/k8snetworkplumbingwg/multus-cni/blob/v4.3.2/deployments/multus-daemonset.yml): Multus's service account, ClusterRole and ClusterRoleBinding `multus`, applied as they are here, and the DaemonSet whose container writes `/etc/cni/net.d/multus.d/multus.kubeconfig` (Part 1, Security lens)
- [CNI macvlan plugin](https://www.cni.dev/plugins/current/main/macvlan/): `master`, `mode`, own MAC per child (Concepts, Part 2)
- [CNI host-local IPAM](https://www.cni.dev/plugins/current/ipam/host-local/): leases as files per network on the node (Concepts)
- [Kubernetes: Configure Service Accounts for Pods, ServiceAccount token volume projection](https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/#serviceaccount-token-volume-projection): the kubelet replaces the token it mounts once it is older than 80% of its lifetime, and the application must reload it (Part 1)
- [kubectl auth can-i](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_auth/kubectl_auth_can-i/): `--as` to ask on behalf of another identity (Part 1)
- [Kubernetes: Assign Pods to Nodes, nodeName](https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#nodename): a pod bound to a node without the scheduler (Part 2)

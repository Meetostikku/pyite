# Calico Whisker: every verdict in a flow log

## Introduction

**What flow logs and Whisker are.** `netpol-primer` tells how network policy grew three layers, and the `netpol-calico` series writes policy in all three on Calico. A policy that drops a connection says nothing to the person whose connection it was. This lab adds the record: Calico's **flow logs**, one summary per kind of connection with its verdict and the policy that decided it, and **Whisker**, the web console that shows them.

**What Whisker is for.** Its makers name two problems: finding out which policy permits or denies a
flow took deep, slow log analysis, and a clear view of a policy's impact was hard to get ([Tigera,
2025](https://www.tigera.io/blog/calico-whisker-your-new-ally-in-network-observability/)). Those are
the scenario's two questions, "why was I refused?" and "what will this break?".

**Where it came from.** Whisker came, as a tech preview with staged policies, in Calico Open
Source 3.30, in 2025 ([release notes](https://docs.tigera.io/calico/3.30/release-notes/)). The post
that introduced it was written by Tigera's Reza Ramezanpour ([Tigera,
2025](https://www.tigera.io/blog/calico-whisker-your-new-ally-in-network-observability/)).

**Where this lab fits.** This lab sits between the `netpol-calico` series and the `netpol-cilium` series, and builds a small cluster of its own, because flow logs need Calico installed by its operator. `netpol-cilium-l7` comes next, and reads Cilium's verdicts with Hubble.

## Before you start

- `netpol-calico-tiers`: a tier with Log and Deny, and refused packets counted in iptables. This lab
  reads the same kind of verdict as a flow log.
- `netpol-primer`: Calico's own policy, its actions and tiers.
- Kubernetes Deployments, DaemonSets, Services and Secrets, and what a certificate authority signs.

This lab explains again everything it uses. It builds its own small cluster: it doesn't start from the
`netpol-calico` series.

## Scenario

The security team wrote "dev never reaches shop" as a Calico Deny. It works, but when someone asks
"was my connection refused, and by which rule?", the only answers so far were packet counters on a
node and a guess at which node to look on. The team wants a record per connection: who talked to whom,
on which port, allowed or denied, and by which policy, without logging in to nodes.

Calico has that record. Felix, Calico's agent on each node, sees every connection its policy decides.
It can send a summary of each one, a **flow log**, to **Goldmane**, a service that collects them from
every node, and **Whisker**, a web console, shows them. They come only with Calico's operator install,
so this cluster starts with no network plugin, and you install Calico with the operator yourself.

| Node | Address (eth1) | Role here |
|---|---|---|
| leaf1 | 192.168.1.1 (`br0`) | the server local area network (LAN): a Linux bridge joining cp, w1 and reg |
| cp | 192.168.1.10 | k3s control plane and node; runs `shop/api`; `kubectl` and the lab's Whisker page |
| w1 | 192.168.1.11 | k3s node; runs `shop/web` and `dev/probe` |
| reg | 192.168.1.5 | the lab registry: the operator's and Calico's images, so nothing comes from the internet |

| Pod (namespace/name) | Node | Role here |
|---|---|---|
| `shop/web` | w1 | the shop's frontend; must keep reaching `api` |
| `shop/api` | cp | the server, BusyBox httpd on Transmission Control Protocol (TCP) port 8080, behind the Service `api.shop` |
| `dev/probe` | w1 | the dev team's pod; must never reach `shop` |

Pods get addresses from 10.42.0.0/16 and Services from 10.43.0.0/16 (k3s's defaults).

## Concepts for this lab

**Two ways to install Calico.** The other Calico labs apply one manifest, `calico.yaml`: a file of
Kubernetes objects (a DaemonSet for calico-node, a Deployment for kube-controllers, their
configuration) that you edit and apply.

The other way is the **Tigera operator**: a program in its own Deployment that reads one object you
write, the **Installation**, and creates and keeps every Calico component in line with it. You
describe what you want; the operator writes the DaemonSets, Deployments, certificates and policies,
and puts them back if someone changes them.

A manifest is a photograph of a good installation. An operator is the person who took it, still
there, comparing the cluster with the picture. The idea dates from 2016; the fold below says where it came from.

<details class="deeper"><summary>Going deeper: where operators come from</summary>

**Where operators come from.** The idea was published by CoreOS in November 2016. Brandon Philips
described engineers who run an application by writing software that holds their knowledge of it, and
called that software an Operator: a controller that extends Kubernetes to create, configure and
manage one particular application ([CoreOS,
2016](https://web.archive.org/web/20170129131616/https://coreos.com/blog/introducing-operators.html)).

</details>

**What that buys, and costs.** Calico's documentation lists simpler upgrades, detection of the
platform it runs on, and a clear line between your configuration and the product's own parts
([Calico: operator migration](https://docs.tigera.io/calico/latest/operations/operator-migration)).
The cost is direct control. You can change only what the Installation offers, and a quick fix made
by hand to a component it owns can be undone by the operator's **reconciliation**, its repeated
comparison of the cluster with what you asked for. That is confusing if you don't know the operator
is there.

**Why the operator here.** Calico's documentation for Whisker says it plainly: the cluster must be
installed "using the operator method or with Helm" (the Helm chart installs the operator), and
"Manifest installations are not supported." Goldmane and Whisker talk to each other and to Felix over
Transport Layer Security (TLS) with certificates the operator makes and renews, and the operator is
what deploys them. `calico.yaml` has none of them.

**What the operator changes.** The same Calico, organized differently:

| | Manifest install (`calico.yaml`) | Operator install |
|---|---|---|
| where Calico's pods run | `kube-system` | `calico-system` (the operator itself in `tigera-operator`) |
| how you configure it | edit the manifest's environment variables, apply again | edit the Installation (and the Goldmane and Whisker objects); the operator applies |
| who owns the objects | you | the operator: a change made by hand to a DaemonSet it owns is put back |
| status | `kubectl rollout status` per component | one object per component, `kubectl get tigerastatus` |
| extras it adds | none | Typha (always, on operator installs), which caches the datastore and fans its changes out to every Felix; a certificate authority (CA); policies that protect Calico's own pods |

The application programming interface (API) server's objects are the same either way: you write
`Tier` and `GlobalNetworkPolicy` (`projectcalico.org/v3`) with `kubectl`, as before.

**Why Typha.** Without it, every node's Felix keeps its own connection to the API server and
receives every update. The number of updates grows with the cluster, and so does the number of
listeners. Typha holds one connection on behalf of many Felix instances, drops what they don't need,
and passes the rest on ([Calico:
Typha](https://docs.tigera.io/calico/latest/reference/typha/overview)). With two nodes there is
little to save; it's here because operator installs always include it.

**A flow log entry.** Felix reports connections, not packets. One entry covers all the connections
between the same two endpoints, on the same protocol and port, with the same verdict, over a short
interval. Calico's documentation lists its fields; the ones this lab reads:

| Field | Means |
|---|---|
| `action` | what Calico did: allow or deny |
| `source_namespace`, `source_name` | the client pod |
| `dest_namespace`, `dest_name` | the server pod (for a Service, the pod behind it) |
| `protocol`, `dest_port` | for example tcp and 8080 |
| `reporter` | which side's Felix reported it: `Src` (the client's node, egress) or `Dst` (the server's node, ingress) |
| `policies` | the policies that decided it, each with its tier, name and action; `enforced` and `pending` |

**Why not one line per connection.** Because nobody could read it. The documentation's own example
is a cluster with 1,000 connections in a minute, which might shrink to 15 flow logs, one for each
kind of connection ([Calico: view flow
logs](https://docs.tigera.io/calico/latest/observability/view-flow-logs)). You gain a picture that
fits on a screen. You lose the single event: a flow log answers "did probe talk to api, and which
policy decided", not "what happened to the request at 10:42:07".

Both nodes report the same connection when it crosses nodes: w1 as `Src` for `web`, cp as `Dst` for
`api`. A Deny on `api`'s ingress is reported by cp.

**Enforced and pending.** `policies.enforced` is what decided the connection. `policies.pending` is
what *would* decide it if every **staged** policy were enforced. A staged policy
(`StagedKubernetesNetworkPolicy`, `StagedGlobalNetworkPolicy`, `StagedNetworkPolicy`) is written like
the real one but never drops a packet: Felix only evaluates it and reports the result as pending. You
see what a policy would block before it blocks anything.

**What staging buys, and what it can't.** The documentation's reason is to "minimize
misconfiguration and potential network disruption" by checking the flows before the policy counts
([Calico: staged
policies](https://docs.tigera.io/calico/latest/network-policy/staged-network-policies)). It fits
default deny especially well, because the thing you most need to know, which flows you forgot, is
what the pending verdicts show. The limit is time: staging reports on traffic that happens while you
watch. A job that runs once a month stays invisible until it runs.

## Part 1 — Calico from the operator

**Why.** Whisker and Goldmane are deployed by the operator, so the operator must install Calico. And
the cluster has no network plugin yet: its nodes are NotReady and the shop's pods wait.

```show
title: The operator turns one Installation into Calico
text: Step through what the operator does once the Installation and the Goldmane and Whisker objects exist.
simplifies: Certificates, Services and the operator's own policies are left out; the pods are the ones kubectl get pods -n calico-system lists after Task 1.
stage:
  nodes:
    you: {at: [40, 130], kind: host, label: "you (kubectl on cp)"}
    op: {at: [270, 130], kind: router, label: "tigera-operator"}
    cp: {at: [520, 40], kind: host, label: "cp"}
    w1: {at: [520, 220], kind: host, label: "w1"}
  links: [you-op, op-cp, op-w1]
tables:
  calico-system:
    columns: [component, state]
    rows: [["calico-node (cp, w1)", "-"], ["calico-typha", "-"], ["calico-kube-controllers", "-"], ["goldmane", "-"], ["whisker", "-"]]
simulate:
  - caption: At start the operator runs and waits. Nodes are NotReady; no pod network yet.
    ports: {op:you: {text: waiting, tone: warn}}
  - caption: You create the Installation, with the pool 10.42.0.0/16 and eth1 as each node's address. The operator writes calico-node and Typha.
    send: [{from: you, to: op, label: "Installation default"}, {from: op, to: cp, label: "calico-node", at: 0.5}, {from: op, to: w1, label: "calico-node", at: 0.5}]
    tables: {calico-system: {set: [["calico-node (cp, w1)", "starting"], ["calico-typha", "starting"], ["calico-kube-controllers", "starting"]]}}
  - caption: Goldmane and Whisker objects ask for the flow aggregator and the console. When every component reports Available, the nodes are Ready and the shop's pods start.
    send: [{from: you, to: op, label: "Goldmane, Whisker"}]
    tables: {calico-system: {set: [["calico-node (cp, w1)", "Available"], ["calico-typha", "Available"], ["calico-kube-controllers", "Available"], ["goldmane", "Available"], ["whisker", "Available"]]}}
    ports: {op:you: {text: Available, tone: ok}}
```

Look first: the operator runs, the nodes wait for a network plugin, and the shop's pods wait too.

```console on:cp
kubectl get pods -n tigera-operator
kubectl get nodes
kubectl get pods -A -o wide | grep -E 'shop|dev'
```

```
NAME                              READY   STATUS    RESTARTS   AGE
tigera-operator-954f77c56-tqwj7   1/1     Running   0          63s
NAME   STATUS     ROLES           AGE    VERSION
cp     NotReady   control-plane   108s   v1.37.4+k3s1
w1     NotReady   <none>          93s    v1.37.4+k3s1
dev               probe                             0/1     ContainerCreating   0          64s     <none>         w1       <none>           <none>
shop              api                               0/1     ContainerCreating   0          64s     <none>         cp       <none>           <none>
shop              web                               0/1     ContainerCreating   0          65s     <none>         w1       <none>           <none>
```

The nodes are NotReady because no network plugin is installed, and the pods stay in
ContainerCreating with no address (`<none>`): the kubelet can't set up a pod's network without one.

**Predict.** Calico's example Installation uses the pool 192.168.0.0/16. What would go wrong on this
cluster, whose pod range is 10.42.0.0/16, if you used it unchanged?

**Task 1.** Install Calico through the operator: an Installation with this cluster's pool and eth1 as
the address of each node, then Goldmane and Whisker. Wait until the operator reports all three
Available.

```bash on:cp
kubectl create -f - <<'Y'
apiVersion: operator.tigera.io/v1
kind: Installation
metadata: {name: default}
spec:
  registry: quay.io/
  calicoNetwork:
    ipPools:
      - name: default-ipv4-ippool
        cidr: 10.42.0.0/16
        blockSize: 26
        encapsulation: VXLANCrossSubnet
        natOutgoing: Enabled
        nodeSelector: all()
    nodeAddressAutodetectionV4:
      interface: eth1
---
apiVersion: operator.tigera.io/v1
kind: Goldmane
metadata: {name: default}
---
apiVersion: operator.tigera.io/v1
kind: Whisker
metadata: {name: default}
Y
```

| Piece | Does |
|---|---|
| `kind: Installation`, `name: default` | the one object the operator installs Calico from; it must be named `default` |
| `registry: quay.io/` | where the operator takes every image from; the nodes' containerd fetches quay.io's images from reg |
| `ipPools[0].cidr: 10.42.0.0/16` | the pod addresses Calico hands out, the cluster's own range |
| `blockSize: 26` | each node takes addresses in blocks of 64 (a /26) |
| `encapsulation: VXLANCrossSubnet` | wraps pod traffic in a Virtual Extensible LAN (VXLAN) header only between nodes on different subnets; cp and w1 share 192.168.1.0/24, so here pod packets go unwrapped |
| `natOutgoing: Enabled` | pod traffic to addresses outside the pools leaves with the node's address |
| `nodeSelector: all()` | the pool serves every node |
| `nodeAddressAutodetectionV4.interface: eth1` | each node's address is the one on eth1 (eth0 is containerlab's management network) |
| `kind: Goldmane`, `kind: Whisker` | turn on the flow aggregator and the console; their `spec` can stay empty |

Then wait for the operator (up to 10 minutes on a busy machine):

```bash on:cp
for t in calico goldmane whisker; do
  until kubectl wait --for=condition=Available tigerastatus/$t --timeout=600s 2>/dev/null; do sleep 5; done
done
kubectl get tigerastatus
```

`kubectl wait --for=condition=Available` blocks until the object's condition `Available` is `True`;
the loop retries while the operator hasn't made the object yet.

```
NAME       AVAILABLE   PROGRESSING   DEGRADED   SINCE   MESSAGE
calico     True        False         False      5m48s   All objects available
goldmane   True        False         False      6m18s   All objects available
ippools    True        False         False      7m43s   All objects available
tiers      True        False         False      7m48s   All objects available
whisker    True        False         False      6m18s   All objects available
```

What the operator made:

```console on:cp
kubectl get pods -n calico-system -o wide
kubectl get nodes
```

```
NAME                                       READY   STATUS    RESTARTS   AGE    IP             NODE   NOMINATED NODE   READINESS GATES
calico-kube-controllers-746fbfbc98-64ff2   1/1     Running   0          8m1s   10.42.190.69   w1     <none>           <none>
calico-node-4qc6x                          1/1     Running   0          8m2s   192.168.1.11   w1     <none>           <none>
calico-node-jfjcb                          1/1     Running   0          8m2s   192.168.1.10   cp     <none>           <none>
calico-typha-7c5659f9fc-xnrq8              1/1     Running   0          8m2s   192.168.1.10   cp     <none>           <none>
csi-node-driver-jhjn7                      2/2     Running   0          8m2s   10.42.242.64   cp     <none>           <none>
csi-node-driver-x96fc                      2/2     Running   0          8m2s   10.42.190.64   w1     <none>           <none>
goldmane-586f9ff64-shnqb                   1/1     Running   0          8m5s   10.42.190.68   w1     <none>           <none>
whisker-5ff4488898-n4pvc                   2/2     Running   0          7m4s   10.42.190.67   w1     <none>           <none>
NAME   STATUS   ROLES           AGE   VERSION
cp     Ready    control-plane   11m   v1.37.4+k3s1
w1     Ready    <none>          11m   v1.37.4+k3s1
```

Besides `calico`, `goldmane` and `whisker`, the operator reports `ippools` and `tiers`: the pool it
wrote from the Installation, and Calico's built-in tiers. The pool as a Calico object:

```console on:cp
kubectl get ippools.projectcalico.org -o custom-columns=NAME:.metadata.name,CIDR:.spec.cidr,VXLAN:.spec.vxlanMode
```

```
NAME                  CIDR           VXLAN
default-ipv4-ippool   10.42.0.0/16   CrossSubnet
```

**What it costs.** Each node's container holds k3s and every pod on that node. Its memory use now:

```console on:cp
echo "$(( $(cat /sys/fs/cgroup/memory.current) / 1048576 )) MiB"
```

```
1526 MiB
```

`/sys/fs/cgroup/memory.current` is the memory the node container's control group (cgroup) uses now,
in bytes; dividing by 1,048,576 gives mebibytes (MiB).

In one run, after Task 1, cp used 1,526 MiB and w1 927 MiB. Before Task 1 (k3s, the operator and the
waiting pods) they used 1,569 and 861 MiB: k3s's own start takes more than Calico adds on cp. Of
Calico's containers, `crictl stats` on cp showed calico-node at about 219 megabytes (MB), the operator at 75 MB
and Typha at 33 MB; Goldmane and Whisker ran on w1.

### What happened

You wrote three short objects; the operator wrote the rest: calico-node on both nodes, Typha, the
kube-controllers, Goldmane, Whisker, the certificates between them, and the pool. Once calico-node
ran on a node, that node's network plugin was in place and the node turned Ready, so the shop's pods
got addresses from 10.42.0.0/16.

The objects belong to the operator now: to change Calico, you change the Installation. The example's
192.168.0.0/16 would have been wrong twice here: it holds the nodes' own LAN, 192.168.1.0/24, and it
isn't the range k3s gives the nodes (10.42.0.0/16).

```quiz
question: "You edit the calico-node DaemonSet in calico-system by hand to add an environment variable. What happens?"
choices:
  - text: "The operator puts the DaemonSet back as the Installation describes it"
    correct: true
    why: "The operator owns the objects it creates and reconciles them; configuration goes in the Installation."
  - text: "The change stays until the next Calico upgrade"
    why: "The operator doesn't wait for an upgrade: it reconciles whenever its objects differ from what it would write."
  - text: "Nothing: calico-node reads its settings only from the Installation"
    why: "calico-node reads its environment; it's the operator that rewrites the DaemonSet."
```

```quiz
question: "Why can't this lab add Whisker to the other Calico labs' manifest install?"
choices:
  - text: "Calico's documentation supports Whisker only on operator (or Helm) installs, which deploy it and make its certificates"
    correct: true
    why: "\"Manifest installations are not supported\"; the operator deploys Goldmane and Whisker and their TLS certificates."
  - text: "The manifest install has no Felix"
    why: "Felix runs in calico-node either way; it's Goldmane and Whisker the manifest doesn't deploy."
  - text: "Whisker needs a cluster with more than two nodes"
    why: "Nothing in Whisker depends on the node count; this cluster has two."
```

## Part 2 — A Deny, and its flow log

**Why.** A Deny drops packets silently: the client only sees a timeout. A flow log turns each refused
connection into a line that names the source, the destination and the policy.

```show
title: One refused connection, one flow log line
text: Step through probe's request to api, and what cp's Felix tells Goldmane.
simplifies: One connection; w1's Src report and the retried SYN are left out. The table's lines are the ones whisker-flows prints, from one run.
stage:
  nodes:
    probe: {at: [40, 40], kind: host, label: "dev/probe (w1)"}
    web: {at: [40, 220], kind: host, label: "shop/web (w1)"}
    felix: {at: [280, 130], kind: router, label: "Felix on cp (security)"}
    api: {at: [520, 40], kind: host, label: "shop/api (cp)"}
    gold: {at: [520, 220], kind: router, label: "goldmane"}
  links: [probe-felix, web-felix, felix-api, felix-gold]
tables:
  flows in Goldmane:
    columns: [action, source -> dest, policy]
    rows: [["-", "-", "-"]]
simulate:
  - caption: probe's SYN to api on TCP 8080 meets security.dev-to-shop on cp. Deny drops it.
    send: [{from: probe, to: felix, label: "SYN :8080", drop: "Deny"}]
    ports: {felix:probe: {text: denied, tone: bad}}
  - caption: Felix reports the connection to Goldmane. A few seconds later it is a flow - deny, from dev/probe to shop/api, policy in tier security.
    send: [{from: felix, to: gold, label: "flow report"}]
    tables: {flows in Goldmane: {set: [["deny", "dev/probe -> shop/api 8080", "security: Deny"]]}}
  - caption: web's SYN passes tier security (defaultAction Pass), and the namespace's profile kns.shop allows it. Its flow is an allow.
    send: [{from: web, to: felix, label: "SYN :8080"}, {from: felix, to: api, label: "allowed", at: 0.5}, {from: felix, to: gold, label: "flow report", at: 0.7}]
    tables: {flows in Goldmane: {set: [["allow", "shop/web -> shop/api 8080", "Pass, then kns.shop: Allow"]]}}
    ports: {felix:web: {text: allowed, tone: ok}}
```

**Task 2.** Give the security team a tier that runs before every team's policy, with one policy in it:
Deny from the namespace `dev` into `shop`. Then make one request from each pod.

```bash on:cp
kubectl apply -f - <<'Y'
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
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
Y
kubectl exec -n dev probe -- wget -qO- -T2 http://api.shop:8080/api/items
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items
```

| Piece | Does |
|---|---|
| `Tier` `order: 300` | runs before the `default` tier (order 1,000,000), where Kubernetes NetworkPolicies sit |
| `defaultAction: Pass` | what nobody in the tier decided goes on to the next tier, instead of the tier's default Deny |
| `metadata.name: security.dev-to-shop` | the tier's name and a dot in front, as Calico names policies in a tier |
| `selector: projectcalico.org/namespace == 'shop'` | the policy applies to every pod in `shop` |
| `types: [Ingress]` | it checks packets coming in |
| `action: Deny`, `source.namespaceSelector` | drops what comes from pods in `dev` |
| `wget -qO- -T2` | fetch the page quietly (`-q`), print it (`-O-`), give up after 2 seconds (`-T2`) |

```
wget: download timed out
command terminated with exit code 1
items
```

**In the browser.** [Open Whisker](web:whisker:8443). It lists the most recent flows. Find the flow
from `probe` (namespace `dev`) to `api` (namespace `shop`) with the action Deny, and its policy:
`security.dev-to-shop` in the tier `security`. The flow from `web` to `api` is an allow. The operator
sets Felix to send its flows every 15 seconds (`FELIX_FLOWLOGSFLUSHINTERVAL` in the calico-node
DaemonSet), so a new flow shows up some seconds after the connection; if one is missing, wait and
look again.

**The same flows from the API.** Whisker's page reads them from its backend, which asks Goldmane. The
backend answers at `/whisker-backend/flows` on the Whisker Service, port 8443. The operator's own
policy admits nothing to the Whisker pod over the network, so reach it with a port-forward: `kubectl`
carries the connection through the API server to the pod.

```bash on:cp
kubectl port-forward -n calico-system svc/whisker 18443:8443 >/dev/null 2>&1 &
kubectl get secret -n tigera-operator tigera-ca-private -o jsonpath='{.data.tls\.crt}' | base64 -d >/root/tigera-ca.crt
sleep 2
curl -s --cacert /root/tigera-ca.crt --resolve whisker.calico-system.svc:18443:127.0.0.1 \
  https://whisker.calico-system.svc:18443/whisker-backend/flows |
  jq '.items[] | select(.source_name == "probe" and .reporter == "Dst")'
```

| Piece | Does |
|---|---|
| `kubectl port-forward -n calico-system svc/whisker 18443:8443 &` | listens on cp's 127.0.0.1:18443 and forwards to the Service's port 8443, in the background (`&`) |
| `kubectl get secret … tigera-ca-private … \| base64 -d` | the operator's CA certificate, which signed Whisker's; Secrets hold their data base64-encoded |
| `curl -s --cacert /root/tigera-ca.crt` | quiet; trust that CA only, so the certificate is checked |
| `--resolve whisker.calico-system.svc:18443:127.0.0.1` | send the request to the port-forward while keeping the name the certificate carries |
| `jq '.items[] \| select(…)'` | the reply is JavaScript Object Notation (JSON) with the flows in `items`; keep cp's report of probe's flows |

```
{
  "start_time": "2026-12-26T00:38:45Z",
  "end_time": "2026-12-26T00:44:30Z",
  "action": "Deny",
  "source_name": "probe",
  "source_namespace": "dev",
  "source_labels": "app=probe",
  "dest_name": "api",
  "dest_namespace": "shop",
  "dest_labels": "app=api",
  "protocol": "tcp",
  "dest_port": 8080,
  "reporter": "Dst",
  "policies": {
    "enforced": [
      {
        "kind": "GlobalNetworkPolicy",
        "name": "security.dev-to-shop",
        "namespace": "",
        "tier": "security",
        "action": "Deny",
        "policy_index": 0,
        "rule_index": 0,
        "trigger": null
      }
    ],
    "pending": [
      {
        "kind": "GlobalNetworkPolicy",
        "name": "security.dev-to-shop",
        "namespace": "",
        "tier": "security",
        "action": "Deny",
        "policy_index": 0,
        "rule_index": 0,
        "trigger": null
      }
    ]
  },
  "packets_in": 8,
  "packets_out": 0,
  "bytes_in": 480,
  "bytes_out": 0
}
…
```

The lab's `whisker-flows` command on cp runs the same request and prints one line per flow (the
**Tests** entry *Flows in Goldmane* runs it):

```console on:cp
whisker-flows
```

```
…
Allow dev/probe -> kube-system/coredns-b665f9f77-* udp/53 Dst enforced=calico-system/calico-system.cluster-dns:Pass,/kns.kube-system:Allow pending=calico-system/calico-system.cluster-dns:Pass,/kns.kube-system:Allow
Allow dev/probe -> kube-system/coredns-b665f9f77-* udp/53 Src enforced=/kns.dev:Allow pending=/kns.dev:Allow
Allow dev/probe -> shop/api tcp/8080 Dst enforced=/kns.shop:Allow pending=/kns.shop:Allow
Allow dev/probe -> shop/api tcp/8080 Src enforced=/kns.dev:Allow pending=/kns.dev:Allow
Allow shop/web -> shop/api tcp/8080 Dst enforced=/kns.shop:Allow pending=/kns.shop:Allow
Allow shop/web -> shop/api tcp/8080 Dst enforced=security/:Pass,/kns.shop:Allow pending=security/:Pass,/kns.shop:Allow
Allow shop/web -> shop/api tcp/8080 Src enforced=/kns.shop:Allow pending=/kns.shop:Allow
Deny dev/probe -> shop/api tcp/8080 Dst enforced=security/security.dev-to-shop:Deny pending=security/security.dev-to-shop:Deny
```

Each line is action, source, destination, protocol/port, reporter, then the policies as
`tier/name:action`. The lines left out (`…`) are Calico's own pods and the cluster's Domain Name System (DNS) lookups,
which Goldmane records like any other flow. Reading the rest:

| Line | Means |
|---|---|
| `Deny dev/probe -> shop/api … Dst enforced=security/security.dev-to-shop:Deny` | cp refused probe's connection with the tier's policy |
| `Allow dev/probe -> shop/api … Dst enforced=/kns.shop:Allow` | from before Task 2, when no policy selected `api`: `kns.shop` is the profile Calico gives each namespace, which allows what no policy decided |
| `Allow shop/web -> shop/api … Dst enforced=security/:Pass,/kns.shop:Allow` | web's connection after Task 2: the end of tier `security` passed it on (a Pass with no policy name is the tier's `defaultAction`), then the profile allowed it |
| `… Src enforced=/kns.dev:Allow` | w1's view of probe's side: its egress had no policy, so the source allowed it |

### What happened

The Deny ran on cp, where `api` lives, so cp's Felix saw the refused connection and reported it with
`reporter` `Dst`. w1 reports `probe`'s side as `Src`, and there it is an allow: nothing limits
`probe`'s egress. Goldmane merged the reports from both nodes, and Whisker shows them. The flow names the policy: you don't need to know which node enforced
it, or read iptables there, to answer "who refused this, and why".

```quiz
question: "A flow from dev/probe to shop/api shows action deny with reporter Dst. Which node's Felix reported that line?"
choices:
  - text: "cp, where api runs: Dst is the destination's side, which checks ingress"
    correct: true
    why: "The ingress policy on api is enforced on api's node, and that node reports as Dst."
  - text: "w1, where probe runs"
    why: "w1 reports the same connection as Src, the client's side."
  - text: "The node Goldmane runs on"
    why: "Goldmane collects reports; the reporter is the Felix that saw the connection."
```

```quiz
question: "Why does curl need --resolve and the operator's CA here, instead of curl -k https://127.0.0.1:18443?"
choices:
  - text: "So the certificate is checked: against the CA that signed it, and for the name it carries"
    correct: true
    why: "-k would skip the check; --resolve keeps the Service name while the port-forward carries the connection."
  - text: "Because the port-forward works only with Service names"
    why: "The port-forward listens on 127.0.0.1:18443; any name that leads there works, the certificate is what needs the name."
  - text: "Because Whisker refuses requests without a client certificate"
    why: "The request carries no client certificate; --cacert only tells curl which CA to trust."
```

## Part 3 — Stage a policy before you enforce it

**Why.** The shop team wants a default deny on `shop`'s ingress, the usual first step to zero trust.
But a default deny with nothing allowing `web` would cut the shop's own frontend off. A staged policy
answers "what would this block?" on live traffic, without blocking it.

```show
title: A staged default deny, judged on live flows
text: Step through web's request to api before and after the staged policy.
simplifies: One connection; probe's flows and the Src reports are left out.
stage:
  nodes:
    web: {at: [40, 130], kind: host, label: "shop/web (w1)"}
    felix: {at: [280, 130], kind: router, label: "Felix on cp"}
    api: {at: [520, 40], kind: host, label: "shop/api (cp)"}
    gold: {at: [520, 220], kind: router, label: "goldmane"}
  links: [web-felix, felix-api, felix-gold]
tables:
  web -> api in Goldmane:
    columns: [field, value]
    rows: [["action", "allow"], ["enforced", "security Pass, kns.shop Allow"], ["pending", "security Pass, kns.shop Allow"]]
simulate:
  - caption: Before the staged policy, web's connection is allowed, and pending says the same.
    send: [{from: web, to: felix, label: "SYN :8080"}, {from: felix, to: api, label: "allowed", at: 0.5}]
  - caption: With the staged default deny in shop, the connection is still allowed. Felix evaluates the staged policy as well and reports what it would do.
    send: [{from: web, to: felix, label: "SYN :8080"}, {from: felix, to: api, label: "allowed", at: 0.5}, {from: felix, to: gold, label: "flow report", at: 0.7}]
    tables: {web -> api in Goldmane: {set: [["pending", "default tier: Deny"]]}}
    ports: {felix:web: {text: "allowed, pending deny", tone: warn}}
```

**Predict.** After you stage the default deny, will `web`'s request to `api` still print `items`?

**Task 3.** Stage a default deny for `shop`'s ingress, then make a request from `web` again.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: StagedKubernetesNetworkPolicy
metadata: {name: default-deny-ingress, namespace: shop}
spec:
  podSelector: {}
  policyTypes: [Ingress]
Y
kubectl get stagedkubernetesnetworkpolicies.projectcalico.org -n shop
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items
```

| Piece | Does |
|---|---|
| `kind: StagedKubernetesNetworkPolicy` | a Kubernetes NetworkPolicy, written as Calico's staged copy: evaluated, never enforced |
| `podSelector: {}` | every pod in `shop` |
| `policyTypes: [Ingress]` with no `ingress` rules | the usual default deny: nothing may come in |

```
NAME                   AGE
default-deny-ingress   66s
items
```

`web` still gets `items`. In Whisker, find the newest flow from `web` to `api`: its enforced
policies still allow it, and its pending policies end in a Deny in the `default` tier, where the
staged Kubernetes policy sits. The lab's command shows both lists (the enforced, then the pending):

```console on:cp
whisker-flows | grep 'shop/web -> shop/api'
```

```
Allow shop/web -> shop/api tcp/8080 Dst enforced=/kns.shop:Allow pending=/kns.shop:Allow
Allow shop/web -> shop/api tcp/8080 Dst enforced=security/:Pass,/kns.shop:Allow pending=security/:Pass,/kns.shop:Allow
Allow shop/web -> shop/api tcp/8080 Dst enforced=security/:Pass,/kns.shop:Allow pending=security/:Pass,default/:Deny
Allow shop/web -> shop/api tcp/8080 Src enforced=/kns.shop:Allow pending=/kns.shop:Allow
```

The first two lines are from before this task (before and after Task 2). The third is the request
you just made: the same enforced list, but its pending list ends in `default/:Deny`. In this run the
report gave the staged policy's tier and action but no name. The `Src` line is w1's side, where no
staged policy selects `web`.

### What happened

Felix evaluated the staged policy next to the real ones and reported its result as `pending`, while
the packets were treated by the enforced policies only. The pending Deny on `web`'s flow says this
default deny, enforced as it is, would cut the frontend off from `api`. The team now knows to write
the allow for `web` first, then enforce both: Calico's documentation says to "create an identical
policy and apply it" once the staged results look right.

```quiz
question: "A staged policy shows pending Deny on a flow whose action is allow. What happened to that connection?"
choices:
  - text: "It was allowed; the staged policy would have denied it if it were enforced"
    correct: true
    why: "Staged policies are evaluated and reported as pending; they never drop packets."
  - text: "It was denied, and the action column is out of date"
    why: "The action is what the enforced policies did; the client got its reply."
  - text: "It was allowed this time and will be denied from the next connection on"
    why: "A staged policy never starts enforcing by itself; you apply a real policy for that."
```

## Summary

- You wrote three short objects and the operator built Calico from them. It also keeps it that way: a change made by hand to something it owns is put back.
- Whisker and Goldmane come only with an operator or Helm install, because the operator deploys them and makes their certificates.
- A flow log entry names the source, the destination, the port, the verdict and the policy that decided. You no longer have to know which node enforced it.
- Each side of a connection reports for itself: the client's node checks egress, the server's node checks ingress. The same connection can be an allow on one side and a deny on the other.
- One entry covers many connections of the same kind over a short interval, so it answers who talked to whom, not what happened to one request.
- A staged policy is evaluated and reported as pending, and never drops a packet. Your staged default deny showed that the shop's own frontend would have been cut off.
- Staging shows only the traffic that happens while you watch.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Operator | A program in the cluster that creates an application's components from an object you write, and keeps them in line with it | Concepts for this lab |
| Installation | The object the Tigera operator installs Calico from | Concepts for this lab |
| Reconciliation | The operator's repeated comparison of the cluster with what you asked for, and its repair of any difference | Concepts for this lab |
| Typha | A service that caches the datastore and passes changes on to every Felix | Concepts for this lab |
| Goldmane | The service that collects flow logs from every node | Scenario |
| Whisker | The web console that shows Goldmane's flows | Scenario |
| Flow log | Felix's summary of the connections between two endpoints, with the verdict and the policies behind it | Concepts for this lab |
| Reporter | The side whose Felix reported a flow, source or destination | Concepts for this lab |
| Staged policy | A policy that is evaluated and reported but never enforced | Concepts for this lab |
| Pending | The verdict a flow would get if every staged policy were enforced | Concepts for this lab |

## Verify

```console
labctl check netpol-calico-whisker
```

## Security lens

- Flow logs are an audit trail: who talked to whom, when, and which policy decided. Keep them where
  the people who answer "was I blocked, and why?" can read them, and away from those who shouldn't see
  the cluster's map.
- Whisker shows recent flows only, and its documentation marks it as tech preview: it is a live view,
  not a record you keep. Export flow logs to storage of your own if you need them later.
- The operator owns Calico's components and certificates. Who may edit the Installation, Goldmane and
  Whisker objects (role-based access control (RBAC)) decides who can change the cluster's network.
- Stage before you enforce: a default deny that cuts off a service is an outage you caused yourself. A
  pending Deny on a flow you need is the warning, before it happens.

## Further consideration

1. Felix reports connections, not packets. What would you miss with flow logs alone, and when would
   you still read the packet counters as in `netpol-calico-tiers`?
2. Every node sends its flows to one Goldmane. What happens to the record when that pod restarts, and
   how would you keep flows you need for an investigation a month later?
3. The operator puts back what you change by hand. How would you make a change to Calico's components
   that the Installation doesn't offer, and who in your team should be allowed to?
4. The staged default deny showed which flows it would block. How long would you leave a staged policy
   watching before enforcing it, and which flows (a nightly job, a monthly report) could it miss?

## Reference

- [Calico 3.33: view flow logs in Calico Whisker](https://docs.tigera.io/calico/3.33/observability/view-flow-logs): operator or Helm install required, "Manifest installations are not supported", Goldmane as the flow logs API, the `whisker` Service in `calico-system` on port 8443, the flow log fields, tech preview (Scenario, Concepts, Part 2, Security lens)
- [Calico 3.33: install on k3s](https://docs.tigera.io/calico/3.33/getting-started/kubernetes/k3s/multi-node-install): k3s with flannel and its network policy off, the operator's three files for Kubernetes 1.36 or later (Part 1)
- [Calico 3.33: Installation API reference](https://docs.tigera.io/calico/3.33/reference/installation/api): `Installation`, `registry`, `calicoNetwork.ipPools`, `nodeAddressAutodetectionV4`, `Goldmane`, `Whisker`, `TigeraStatus` (Part 1)
- [Calico 3.33: migrate to an operator-managed installation](https://docs.tigera.io/calico/3.33/operations/operator-migration): Calico's resources are no longer hand-editable, the operator reconciles changes back (Concepts, Part 1)
- [Calico 3.33: Typha overview](https://docs.tigera.io/calico/3.33/reference/typha/overview): Typha caches the datastore and fans events out; "Operator installations always install Typha" (Concepts)
- [Tigera operator v1.44.1: Whisker component](https://github.com/tigera/operator/blob/v1.44.1/pkg/render/whisker/component.go): the Whisker Service on 8443, its backend's TLS to Goldmane on 7443, the operator's policy on the Whisker pod (Concepts, Part 2)
- [Calico 3.33: staged network policies](https://docs.tigera.io/calico/3.33/network-policy/staged-network-policies): the staged kinds, `policies.pending` in Whisker, "create an identical policy and apply it" (Concepts, Part 3)
- [Calico: tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy): tiers in order, Pass, `defaultAction`, the tier prefix in policy names (Part 2)
- [Calico: GlobalNetworkPolicy resource](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy): `tier`, `order`, `selector`, `types`, Deny (Part 2)
- [Calico: IP pool resource](https://docs.tigera.io/calico/latest/reference/resources/ippool): `blockSize`, `vxlanMode` CrossSubnet, `natOutgoing` (Part 1)
- [Kubernetes: kubectl port-forward](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_port-forward/): forwarding a local port to a Service's pod (Part 2)
- [Kubernetes: kubectl wait](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_wait/): `--for=condition=` (Part 1)
- [Linux kernel: cgroup v2](https://docs.kernel.org/admin-guide/cgroup-v2.html): `memory.current` (Part 1)
- [curl(1)](https://curl.se/docs/manpage.html): `--cacert`, `--resolve` (Part 2)
- [Introducing Operators (CoreOS blog, Brandon Philips, 3 November 2016, archived)](https://web.archive.org/web/20170129131616/https://coreos.com/blog/introducing-operators.html): the origin and definition of the operator (Concepts fold)
- [Calico 3.30 release notes](https://docs.tigera.io/calico/3.30/release-notes/): Whisker, the flow logs API and staged network policies introduced (Introduction)
- [Calico Whisker, your new ally in network observability](https://www.tigera.io/blog/calico-whisker-your-new-ally-in-network-observability/) (Tigera blog, Reza Ramezanpour, 2 April 2025): the problems it was made for (Introduction)

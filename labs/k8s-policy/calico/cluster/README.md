# ClusterNetworkPolicy: rules the platform team owns

## Introduction

**What ClusterNetworkPolicy is.** `netpol-primer` tells how network policy grew three layers, each for a different owner. ClusterNetworkPolicy is the third: a cluster-wide resource from Kubernetes' own Network Policy API (application programming interface) project, for the rules a platform team writes for every namespace at once. Some of its rules run before every team's NetworkPolicy, others after.

**Why a new resource.** NetworkPolicy already existed, so the obvious step was a second version of
it with a deny. The proposal's authors considered that and turned it down: NetworkPolicy was made to
express a developer's intent inside a namespace, and an administrator's rules cover the whole
cluster ([KEP-2091,
"Alternatives"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).

They named three needs instead: guardrails no namespace can bypass, isolation between tenants, and
defaults that a team may override. The Admin tier holds the rules no namespace can bypass, and the
Baseline tier holds the defaults.

**Where it came from.** The first drafts were two resources, one for each
tier. The baseline one allowed a single object per cluster, because nobody had yet asked for more.
Once people did, two nearly identical resources added "more burden than value", and in October 2025
the project merged them into this one, with a field for the tier ([Network Policy API blog,
2025](https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/)).

**Where this lab fits.** This is the last lab of the `netpol-calico` series. `netpol-calico-tiers` gave the security team a tier in Calico's own resources; this lab does the platform team's version of that job with the Kubernetes resource, on the same Calico cluster, and ends with a port on a node itself. `netpol-calico-whisker` comes next, with the flow logs that show each verdict.

## Before you start

- `netpol-calico-tiers`: how Calico orders tiers, what Pass and a tier's default action do, and how to
  read a rule's packet counter on the node. This lab starts where that one ends, and also uses the
  default deny and the allows by namespace and pod selector from the lab before it.
- `netpol-primer`: ClusterNetworkPolicy, its Admin and Baseline tiers, and its status.

This lab explains again everything it uses.

## Scenario

The platform team runs the cluster for every team. It has two rules of its own. First, `pay` holds
payment data: `dev` must never reach it, and only `shop` and `ops` may be let in at all, by `pay`'s own
team. Second, a new namespace must start closed, not open, until its team writes its own policies.

The security tier from the last lab does something like this, but it is Calico's own resource.

ClusterNetworkPolicy is the Kubernetes project's cluster-wide resource for the same job, from the
Network Policy API (application programming interface) project, a subproject of Kubernetes' Special
Interest Group for networking (SIG Network), and Calico v3.33.1 enforces it.

| Pod (namespace/name) | Node | Role here |
|---|---|---|
| `pay/ledger` | w2 | the payment ledger, port 8080 |
| `dev/probe` | w1 | the dev team's test server, port 8080 |
| `ops/monitor`, `ops/backup` | cp | the operations team's clients |
| `shop/api` | w2 | the shop's backend; already allowed into `ledger` |

All four namespaces carry the label `zone=apps`, set when the cluster was built. Ports are
Transmission Control Protocol (TCP).

## Concepts for this lab

**Three layers.** A ClusterNetworkPolicy has a `tier`: `Admin` or `Baseline`. Every packet meets the
Admin policies first, then the namespaces' NetworkPolicies, then the Baseline policies.

| Layer | Written by | Can a namespace override it? |
|---|---|---|
| ClusterNetworkPolicy, tier `Admin` | the platform team | no |
| NetworkPolicy | each namespace's team | — |
| ClusterNetworkPolicy, tier `Baseline` | the platform team | yes: a NetworkPolicy that selects the pod decides first |

**Priority and actions.** Within a tier, policies run by `priority`, lowest number first (0 to 1000).
Rules within a policy run in order, and the first match decides:

| Action | Does |
|---|---|
| `Accept` | allows the connection; nothing later sees it |
| `Deny` | drops it; nothing later sees it |
| `Pass` | skips the rest of the Admin tier and hands the decision to the NetworkPolicies, then Baseline |

**No isolation here.** Selecting a pod with a NetworkPolicy closes it; selecting one with a
ClusterNetworkPolicy doesn't. The proposal says its rules "should be read as-is", with no implicit
effect on the pods they select ([KEP-2091,
"Actions"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).
So the platform team can forbid one thing without having to know everything else each team needs.
The other side of that is easy to forget: an Admin policy with one Deny leaves all other traffic
exactly as open as it was.

**Subject and peers.** `subject` picks the pods the policy protects: `namespaces` (by namespace label)
or `pods` (a namespace and a pod selector). `from` (ingress) and `to` (egress) list peers the same
way; `namespaces: {}` matches every namespace.

**The API version.** Calico v3.33.1 installs the resource as `policy.networking.k8s.io/v1alpha2`, from
the Network Policy API's v0.2.0 release. The project's v0.3.0 release made `v1beta1` the stored
version, with `v1alpha2` still served and the same fields.

**Where Calico puts it.** Felix, Calico's agent on each node, places Admin policies in its
`kube-admin` tier (order 1,000) and Baseline policies in `kube-baseline` (10,000,000). The tiers
from the last lab still apply: `security` (300) runs before all of them.

## Part 1 — An Admin Deny that a team can't open

**Why.** A namespace's team can always add an allow. The platform's rule has to run before them.

```show
title: Admin runs before pay's own policy
text: Step through probe's and monitor's requests to ledger as pay's policy and the Admin Deny are added.
simplifies: Ingress at ledger only; the security tier and replies are left out.
stage:
  nodes:
    probe: {at: [40, 40], kind: host, label: "dev/probe"}
    mon: {at: [40, 220], kind: host, label: "ops/monitor"}
    ledger: {at: [480, 130], kind: host, label: "pay/ledger"}
  links: [probe-ledger, mon-ledger]
tables:
  ledger's ingress:
    columns: [layer, policy, verdict]
    rows: [["NetworkPolicy", "ledger-from-api", "shop/api only"]]
simulate:
  - caption: pay's team adds ledger-from-teams, allowing ops and dev on 8080. Both now reach ledger.
    tables: {"ledger's ingress": {set: [["NetworkPolicy", "ledger-from-teams", "ops, dev"]]}}
    send: [{from: probe, to: ledger, label: "TCP 8080"}, {from: mon, to: ledger, label: "TCP 8080"}]
    ports: {ledger:probe: {text: allowed, tone: warn}, ledger:mon: {text: allowed, tone: ok}}
  - caption: The platform team adds admin-deny-dev-to-pay, tier Admin, priority 10. probe is dropped before pay's policies run.
    tables: {"ledger's ingress": {set: [["Admin (10)", "admin-deny-dev-to-pay", "Deny from dev"]]}}
    send: [{from: probe, to: ledger, label: "TCP 8080", drop: "Admin Deny"}, {from: mon, to: ledger, label: "TCP 8080"}]
    ports: {ledger:probe: {text: denied, tone: bad}}
```

**Task 1.** Play `pay`'s team: open `ledger` to `ops` and `dev`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: ledger-from-teams, namespace: pay}
spec:
  podSelector: {matchLabels: {app: ledger}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: dev}}
      ports: [{protocol: TCP, port: 8080}]
Y
```

Two list items, so either namespace matches. `ops` and `dev` have no egress policy, so their side is
open.

**Task 2.** Play the platform team: deny `dev` into `pay`, whatever `pay`'s policies say.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: admin-deny-dev-to-pay}
spec:
  tier: Admin
  priority: 10
  subject:
    namespaces: {matchLabels: {kubernetes.io/metadata.name: pay}}
  ingress:
    - name: no-dev
      action: Deny
      from: [{namespaces: {matchLabels: {kubernetes.io/metadata.name: dev}}}]
Y
kubectl exec -n dev probe -- wget -qO- -T2 http://ledger.pay:8080/
```

| Piece | Does |
|---|---|
| no `metadata.namespace` | the resource is cluster-wide |
| `tier: Admin`, `priority: 10` | runs before every NetworkPolicy; 10 before any Admin policy with a higher number |
| `subject.namespaces` | protects every pod in `pay` |
| `ingress[].name` | a name for the rule; Felix copies it into the node's rules |

`probe` times out.

```quiz
question: "pay's team deletes ledger-from-teams and writes a new policy allowing every namespace. Does dev/probe reach ledger now?"
choices:
  - text: "No: the Admin Deny runs before any NetworkPolicy, whatever it allows"
    correct: true
    why: "A namespace's policies sit below the Admin tier; only a Pass in Admin hands a decision to them."
  - text: "Yes: the newest policy wins"
    why: "Order of writing doesn't matter; the layer and the priority do."
  - text: "Yes: a NetworkPolicy in pay overrides cluster-wide rules for pay"
    why: "That is what Baseline policies allow, not Admin ones."
```

## Part 2 — Pass: closed, except where the team decides

**Why.** "Only `shop` and `ops`, and only what `pay` allows" needs two verdicts: a Deny for everyone
else, and for `shop` and `ops`, no verdict at all, so that `pay`'s own policies decide.

```show
title: Pass hands the decision to pay's team
text: Step through three clients at ledger with the lockdown policy at priority 20.
simplifies: Ingress at ledger only; the Admin Deny from dev at priority 10 is left out.
stage:
  nodes:
    api: {at: [40, 20], kind: host, label: "shop/api"}
    backup: {at: [40, 130], kind: host, label: "ops/backup"}
    other: {at: [40, 240], kind: host, label: "kube-system pod"}
    ledger: {at: [480, 130], kind: host, label: "pay/ledger"}
  links: [api-ledger, backup-ledger, other-ledger]
tables:
  admin-pay-lockdown:
    columns: [rule, from, action]
    rows: [["teams-decide", "shop, ops", "Pass"], ["nobody-else", "every namespace", "Deny"]]
simulate:
  - caption: shop/api matches teams-decide. Pass sends it to pay's NetworkPolicies, where ledger-from-api allows it.
    send: [{from: api, to: ledger, label: "Pass → allowed"}]
    ports: {ledger:api: {text: allowed, tone: ok}}
  - caption: ops/backup also matches teams-decide. pay's ledger-from-teams allows all of ops, so backup gets in too.
    send: [{from: backup, to: ledger, label: "Pass → allowed"}]
    ports: {ledger:backup: {text: allowed, tone: warn}}
  - caption: A pod in any other namespace matches nobody-else and is denied in the Admin tier.
    send: [{from: other, to: ledger, label: "Deny", drop: "Admin Deny"}]
    ports: {ledger:other: {text: denied, tone: bad}}
```

**Task 3.** Write `admin-pay-lockdown` at priority 20.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: admin-pay-lockdown}
spec:
  tier: Admin
  priority: 20
  subject:
    namespaces: {matchLabels: {kubernetes.io/metadata.name: pay}}
  ingress:
    - name: teams-decide
      action: Pass
      from:
        - namespaces:
            matchExpressions: [{key: kubernetes.io/metadata.name, operator: In, values: [shop, ops]}]
    - name: nobody-else
      action: Deny
      from: [{namespaces: {}}]
Y
kubectl get clusternetworkpolicy
```

`matchExpressions` with `operator: In` matches a label against a list of values, here two namespaces.

```
clusternetworkpolicy.policy.networking.k8s.io/admin-pay-lockdown created
NAME                    TIER    PRIORITY   AGE
admin-deny-dev-to-pay   Admin   10         3m14s
admin-pay-lockdown      Admin   20         1s
```

(`baseline-apps-closed`, from Task 4, appears in the same list later.) `dev` is still denied at
priority 10, before the Pass at 20 is reached. `ops/backup` gets in: Pass handed it to `pay`'s team,
and their policy allows all of `ops`. Felix wrote each rule with its name and policy:

```console on:w2
iptables-save -c | grep 'KubernetesClusterNetworkPolicy admin-pay-lockdown'
```

```
[0:0] -A cali-pi-_61_6KBLzf3E6M3TxdxH -m comment --comment "cali:CX5f__qGHGM66D1K" -m comment --comment "name=teams-decide" -m comment --comment "KubernetesClusterNetworkPolicy admin-pay-lockdown ingress" -m set --match-set cali40s:0W882BeSpoKD9IJlkd6WNER src -j MARK --set-xmark 0x20000/0x20000
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
```

`[0:0]`: in this run no packet had matched the rule yet, right after it was written. The
`# Warning` line is iptables's own message about legacy tables on the node, not one of Calico's
rules. The `0x20000` mark is the same one the security tier's Pass set in the last lab: Pass is a mark that
lets the packet leave the tier.

**What the layers cost.** The proposal names a risk of its own. It used to be enough to read the
NetworkPolicies in the two pods' namespaces to know why a connection worked or not, and with a layer
above them it isn't any more ([KEP-2091, "Risks and
Mitigation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).

A developer who can list only their own namespace may stare at a correct policy that has no effect.
The rule names help: they reach the node's rules, as you see here, and they give the platform team
something to quote when a developer asks.

```quiz
question: "The platform team swaps the two policies' priorities: admin-pay-lockdown at 10, admin-deny-dev-to-pay at 20. What happens to dev/probe's requests to ledger?"
choices:
  - text: "Still denied: dev matches nobody-else in admin-pay-lockdown, a Deny"
    correct: true
    why: "dev isn't in the Pass list, so the first policy denies it; the order only changes which Deny decides."
  - text: "Allowed: Pass now runs first"
    why: "Pass matches only shop and ops; dev falls through to the Deny rule in the same policy."
  - text: "Allowed: pay's ledger-from-teams allows dev"
    why: "pay's policies only see what the Admin tier passes on."
```

## Part 3 — A Baseline that a team's policy overrides

**Why.** A default deny written into each namespace by hand gets forgotten in the next one. A
Baseline policy closes every app namespace at once, and a team opens what it needs with an ordinary
NetworkPolicy.

```show
title: Baseline only decides what nobody else did
text: Step through monitor's and backup's requests to dev's test server as the baseline and dev's own policy are added.
simplifies: Ingress at probe only; dev has no NetworkPolicy before Task 5.
stage:
  nodes:
    mon: {at: [40, 40], kind: host, label: "ops/monitor"}
    backup: {at: [40, 220], kind: host, label: "ops/backup"}
    probe: {at: [480, 130], kind: host, label: "dev/probe"}
  links: [mon-probe, backup-probe]
tables:
  probe's ingress:
    columns: [layer, policy]
    rows: [["NetworkPolicy", "(none)"], ["Baseline", "(none)"]]
simulate:
  - caption: No policy selects probe. Both clients reach it.
    send: [{from: mon, to: probe, label: "TCP 8080"}, {from: backup, to: probe, label: "TCP 8080"}]
  - caption: baseline-apps-closed denies every namespace into the zone=apps namespaces. No NetworkPolicy selects probe, so the baseline decides.
    tables: {"probe's ingress": {set: [["Baseline", "baseline-apps-closed: Deny"]]}}
    send: [{from: mon, to: probe, label: "TCP 8080", drop: "Baseline"}, {from: backup, to: probe, label: "TCP 8080", drop: "Baseline"}]
    ports: {probe:mon: {text: denied, tone: bad}, probe:backup: {text: denied, tone: bad}}
  - caption: dev's team writes probe-from-monitor. It allows monitor before the baseline is reached; backup is still denied.
    tables: {"probe's ingress": {set: [["NetworkPolicy", "probe-from-monitor"]]}}
    send: [{from: mon, to: probe, label: "TCP 8080"}, {from: backup, to: probe, label: "TCP 8080", drop: "not allowed"}]
    ports: {probe:mon: {text: allowed, tone: ok}}
```

Until now the usual answer was to stamp a policy into every namespace, by hand or with a controller.
That fails in two ways: the namespace's owner can edit or delete the copy, and a namespace has to
exist before a policy can be put in it ([Network Policy API blog,
2024](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/)).
The Baseline policy sits outside the namespaces and finds them by label, so it also covers one that
is created next month, provided it gets the label.

**Task 4.** Close every app namespace by default.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: baseline-apps-closed}
spec:
  tier: Baseline
  priority: 10
  subject:
    namespaces: {matchLabels: {zone: apps}}
  ingress:
    - name: closed-unless-allowed
      action: Deny
      from: [{namespaces: {}}]
Y
kubectl exec -n ops backup -- wget -qO- -T2 http://probe.dev:8080/
```

`backup` times out. `shop` and `pay` are unchanged: their own `default-deny` policies select every
pod, so their NetworkPolicies decide and the baseline is never reached for them.

**Predict.** dev's team now adds a policy allowing `ops/monitor` only. Will `backup`, which the
baseline denies anyway, be refused by dev's policy or by the baseline?

**Task 5.** Play dev's team: open `probe` to `ops/monitor`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: probe-from-monitor, namespace: dev}
spec:
  podSelector: {matchLabels: {app: probe}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
          podSelector: {matchLabels: {app: monitor}}
      ports: [{protocol: TCP, port: 8080}]
Y
```

```console on:w2
iptables-save -c | grep -E 'Start of tier|End of tier' | grep -o 'comment "[^"]*tier[^"]*"' | sort -u
```

```
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
comment "End of tier default. Drop if no policies passed packet"
comment "Start of tier default"
comment "Start of tier kube-admin"
comment "Start of tier kube-baseline"
comment "Start of tier security"
```

The ClusterNetworkPolicy tiers sit in Calico's chains like any other tier. Only the default tier
has an end-of-tier drop line in this list; `security` lost its own when its default became `Pass`
in the last lab.

### What happened

`probe` is now selected by a NetworkPolicy, so the default tier decides for it: `monitor` is allowed,
and `backup` is dropped at the end of the default tier. The baseline still guards every app namespace
whose team has written nothing.

```quiz
question: "A new namespace, reports, is created with the label zone=apps and no policies. What may connect to its pods?"
choices:
  - text: "Nothing from any namespace, until reports' team writes a NetworkPolicy"
    correct: true
    why: "baseline-apps-closed selects every namespace labeled zone=apps, and with no NetworkPolicy the baseline decides."
  - text: "Everything, until reports' team writes a default deny"
    why: "That is the plain Kubernetes behavior; the baseline changes it for zone=apps namespaces."
  - text: "Only shop and ops, as in pay"
    why: "admin-pay-lockdown's subject is pay only."
```

## Part 4 — A port on the node itself

**Why.** Every policy so far protects pods. The nodes have ports of their own, and so does any pod
with `hostNetwork: true`, which shares its node's network namespace and address.

The operations team runs `node-stats`, a node metrics exporter, as a `hostNetwork` pod on w1 on TCP
9100. Its numbers describe the node, and only cp, where the operations team's collector runs, should
read them.

The Kubernetes documentation says NetworkPolicy behavior for `hostNetwork` pods "is undefined", and
in its most common form the plugin treats their traffic as the node's. Calico protects the node
itself with a **HostEndpoint**.

**How.** A `HostEndpoint` (`projectcalico.org/v3`) puts one interface of one node under Calico policy:

| Field | Means |
|---|---|
| `spec.node` | the node, by its Kubernetes name |
| `spec.interfaceName` | the interface; `"*"` would mean all of the node's interfaces |
| `spec.expectedIPs` | the node's addresses on it, so that selectors and `nets` rules can match the endpoint |
| `metadata.labels` | labels a `GlobalNetworkPolicy` selects the endpoint by, like a pod's |

Once a host endpoint exists, traffic to and from that interface is denied unless a policy allows it,
except for **failsafe** ports that keep the node reachable whatever policy says (by default inbound
TCP 22, the Border Gateway Protocol's (BGP) 179, 2379, 2380, 5473, 6443, 6666 and 6667, and User
Datagram Protocol (UDP) 68).

So the policy has to allow everything the node needs as well as say what is closed: its last rules
allow the rest in both directions. Traffic the node only forwards to its pods is not checked against
a host endpoint's policy unless the policy sets `applyOnForward: true`, so the pods' own policies
are unchanged.

**Why some ports stay open.** The failsafe list is there "to avoid completely cutting off a host via
incorrect or malformed policy" ([Calico: failsafe
rules](https://docs.tigera.io/calico/latest/reference/host-endpoints/failsafe)). A bad policy on a
pod breaks one application. A bad policy on a node can break the Secure Shell session you'd use to
fix it, or cut the node off from the API server that would deliver the correction.

The price is that these ports answer whatever your policy says, so they belong in any review of what
the node exposes.

```show
title: A host endpoint for w1's eth1
text: Step through connections to TCP 9100 on w1 before and after the host endpoint and its policy.
simplifies: w2 and the fabric are left out; client stands for anything outside the cluster. The addresses are the lab's.
stage:
  nodes:
    client: {at: [40, 40], kind: host, label: "client 192.168.20.100"}
    cp: {at: [40, 240], kind: server, label: "cp 192.168.1.10"}
    w1: {at: [440, 140], kind: server, label: "w1 eth1 192.168.1.11"}
  links: [client-w1, cp-w1]
tables:
  w1 TCP 9100:
    columns: [from, result]
    rows: [["client", "node-stats answers"]]
simulate:
  - caption: node-stats listens on w1's own address. No NetworkPolicy applies to it, so client, outside the cluster, reads the node's numbers.
    send: [{from: client, to: w1, label: "TCP 9100"}]
    ports: {w1:client: {text: "open to all", tone: warn}}
  - caption: "node-stats-from-cp selects the host endpoint w1-eth1: Allow TCP 9100 from 192.168.1.10, Deny TCP 9100 from anyone else, then Allow the rest."
    send: [{from: cp, to: w1, label: "TCP 9100"}]
    tables: {w1 TCP 9100: {set: [["cp", "node-stats answers"]]}}
  - caption: client's SYN meets the Deny on w1's eth1 and gets no answer. Everything else w1 receives, from BGP to the kubelet, is allowed by the last rule.
    send: [{from: client, to: w1, label: "TCP 9100", drop: "Deny"}]
    tables: {w1 TCP 9100: {set: [["client", "dropped, times out"]]}}
```

**Task 6.** Play the operations team: run `node-stats` on w1, on the node's network.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: v1
kind: Pod
metadata: {name: node-stats, namespace: ops, labels: {app: node-stats}}
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /s && echo node-stats >/s/index.html && exec httpd -f -p 9100 -h /s"]
Y
kubectl wait --for=condition=Ready pod/node-stats -n ops --timeout=60s
kubectl get pod node-stats -n ops -o wide
```

```
NAME         READY   STATUS    RESTARTS   AGE     IP             NODE   NOMINATED NODE   READINESS GATES
node-stats   1/1     Running   0          3m41s   192.168.1.11   w1     <none>           <none>
```

The pod's address is w1's, 192.168.1.11: it has no address of its own. Read it from `client` and from
cp:

```console on:client
curl -s -m 3 http://192.168.1.11:9100/; echo rc=$?
```

```console on:cp
curl -s -m 3 http://192.168.1.11:9100/; echo rc=$?
```

From one run, `client` and cp (w2 got the same):

```
node-stats
rc=0
node-stats
rc=0
```

Both get `node-stats`. A default deny in `ops` wouldn't change that. In one run, a NetworkPolicy
selecting every pod in `ops` for ingress, applied and removed again, left `client`'s read working:

```console on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: deny-all, namespace: ops}
spec: {podSelector: {}, policyTypes: [Ingress]}
Y
```

```console on:client
curl -s -m 3 http://192.168.1.11:9100/; echo rc=$?
```

```console on:cp
kubectl delete networkpolicy deny-all -n ops
```

```
networkpolicy.networking.k8s.io/deny-all created
node-stats
rc=0
networkpolicy.networking.k8s.io "deny-all" deleted from ops namespace
```

**Predict.** Once w1's eth1 has a host endpoint, what happens to every other connection to w1 that no
policy names: the kubelet that `kubectl exec` uses, BGP from the leaf, the other nodes' tunnels?

**Task 7.** Play the platform team: give w1's eth1 a host endpoint, and let only cp read TCP 9100.

```bash on:cp
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: HostEndpoint
metadata: {name: w1-eth1, labels: {host-role: worker}}
spec:
  node: w1
  interfaceName: eth1
  expectedIPs: [192.168.1.11]
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: node-stats-from-cp}
spec:
  order: 100
  selector: host-role == 'worker'
  types: [Ingress, Egress]
  ingress:
    - action: Allow
      protocol: TCP
      source: {nets: [192.168.1.10/32]}
      destination: {ports: [9100]}
    - action: Deny
      protocol: TCP
      destination: {ports: [9100]}
    - action: Allow
  egress:
    - action: Allow
Y
```

| Piece | Does |
|---|---|
| `calicoctl apply` | Calico's own resources go through `calicoctl` (or the API server's `projectcalico.org/v3`), not plain `kubectl` |
| `selector: host-role == 'worker'` | the policy applies to host endpoints with that label, not to pods |
| `source: {nets: [...]}` | the sender by address: cp's own traffic leaves from 192.168.1.10 |
| the last `Allow` in each direction | everything else to and from w1, so the host endpoint closes TCP 9100 and nothing more |

Read again from both:

```console on:client
curl -s -m 3 http://192.168.1.11:9100/; echo rc=$?
```

```console on:cp
curl -s -m 3 http://192.168.1.11:9100/; echo rc=$?
```

Then list the host endpoint:

```console on:cp
calicoctl get hostendpoint -o wide
```

From one run, `client`, then cp, then the host endpoint list:

```
rc=28
node-stats
rc=0
NAME      NODE   INTERFACE   IPS            PROFILES   
w1-eth1   w1     eth1        192.168.1.11              
```

w2 got `rc=28` too.

`curl -m 3` gives up after 3 seconds; `rc=28` is curl's exit code for a timeout, and `rc=7` would
have been a refused connection. The Deny drops the packet, so `client` hears nothing.

Felix writes the host endpoint's rules on w1 in chains of their own, `cali-fh-eth1` ("from host
endpoint", what w1 receives on eth1) and `cali-th-eth1` ("to host endpoint", what it sends). Part of
`cali-fh-eth1` from the same run (`iptables-save -c | grep cali-fh-eth1` on w1):

```
[725:242432] -A cali-fh-eth1 -m comment --comment "cali:jNYobpTjX0d0WCdz" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
[0:0] -A cali-fh-eth1 -m comment --comment "cali:JO_XFOMo9ldBvDtV" -m conntrack --ctstate INVALID -j DROP
[16:960] -A cali-fh-eth1 -m comment --comment "cali:p78z614aqv9cIaC5" -j cali-failsafe-in
[16:960] -A cali-fh-eth1 -m comment --comment "cali:Sy7ZCwEVYRKJwuoO" -j MARK --set-xmark 0x0/0x30000
[16:960] -A cali-fh-eth1 -m comment --comment "cali:xeRK3vhqM7kTyLOO" -m comment --comment "Start of tier default" -j MARK --set-xmark 0x0/0x20000
…
```

Packets of connections already established are accepted first, so the host endpoint never cuts a
running connection. New ones go to `cali-failsafe-in` (the failsafe ports), then through the tiers,
as for a pod, with `node-stats-from-cp`'s rules in the default tier.

### What happened

w1's eth1 is now a Calico endpoint, and Felix checks traffic that w1 itself receives on it against
`node-stats-from-cp`. cp is allowed, everyone else is dropped on TCP 9100, and the last Allow keeps
the rest of w1's traffic, and the pods on it, working: the who-reaches-whom matrix is the same as
before. The ClusterNetworkPolicies and the security tier don't select the host endpoint, because
their selectors name namespaces and pods.

One path is still open by design. Calico always allows connections from a node to the pods on it,
for two stated reasons: the health checks Kubernetes runs come from there, and processes on a node
are often privileged enough to override the policy anyway ([Calico: protect
hosts](https://docs.tigera.io/calico/latest/network-policy/hosts/protect-hosts)). So a host endpoint
protects the node from its neighbors. It doesn't protect w1's pods from a program that already runs
on w1's own network, such as a pod like this one.

```quiz
question: "The platform team creates w1-eth1 but forgets node-stats-from-cp. What still reaches w1 on eth1?"
choices:
  - text: "Only the failsafe ports, such as TCP 22 and BGP on TCP 179; everything else to w1 itself is denied"
    correct: true
    why: "A host endpoint with no policy is denied by default; the failsafe ports are kept open so the node stays reachable."
  - text: "Everything, because no policy selects the host endpoint"
    why: "That is how pods behave; a host endpoint starts closed, apart from the failsafe ports."
  - text: "Nothing at all, not even SSH"
    why: "Failsafe ports are allowed whatever the policy says, so an operator can't lock themselves out by accident."
```

```quiz
question: "A team in ops writes a default-deny NetworkPolicy for every pod in ops. Does it close node-stats on TCP 9100?"
choices:
  - text: "No: node-stats shares w1's network namespace, and Calico treats its traffic as the node's"
    correct: true
    why: "NetworkPolicy behavior for hostNetwork pods is undefined; on Calico the host endpoint is what protects the node's ports."
  - text: "Yes, because node-stats is a pod in ops"
    why: "It is a pod in the API, but on the wire it is w1's own address and port."
  - text: "Yes, but only for traffic from other pods"
    why: "Pods and outside clients alike reach w1's own address, which NetworkPolicy doesn't cover here."
```

## Summary

- ClusterNetworkPolicy puts the platform team's rules around the teams' own: Admin before every NetworkPolicy, Baseline after them.
- An Admin Deny is final. The team that owns the namespace can allow what it likes, and the connection is still dropped.
- Pass gives no verdict. It hands the chosen traffic to the namespace's own policies, which may allow more than you would.
- A Baseline Deny closes every namespace with the right label, including ones created later, until its team writes a NetworkPolicy.
- A ClusterNetworkPolicy doesn't isolate the pods it selects: each rule means only what it says.
- In Calico these policies are two more tiers. The security team's tier from the last lab still runs before both.
- NetworkPolicy didn't protect a port opened on the node itself. You closed it with a host endpoint and a policy that allows one sender, denies the others and allows everything else the node needs.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Admin tier | ClusterNetworkPolicies that run before every NetworkPolicy and can't be overridden by a namespace | Concepts for this lab |
| Baseline tier | ClusterNetworkPolicies that run last and decide only what no NetworkPolicy did | Concepts for this lab |
| Priority | The order of policies within a tier, lowest number first | Concepts for this lab |
| Subject | The pods a ClusterNetworkPolicy protects, chosen by namespace or by pod | Concepts for this lab |
| Pass | An action that leaves the Admin tier without deciding | Concepts for this lab |
| Host endpoint | A Calico object that puts one interface of a node under policy | Part 4 — A port on the node itself |
| Failsafe ports | Ports Calico keeps open on a host endpoint whatever policy says | Part 4 — A port on the node itself |

## Verify

```console
labctl check netpol-calico-cluster
```

## Security lens

- Admin policies are the strongest rules in the cluster and the easiest to get wrong. Limit who may
  write ClusterNetworkPolicy with RBAC (role-based access control), and review each change like a
  firewall change.
- Pass trusts the namespace's team: `ops/backup` reached `ledger` because `pay`'s policy allowed all
  of `ops`. Pass where you mean "the team decides", not "allowed".
- Notice it: `kubectl get clusternetworkpolicy` lists every cluster-wide rule with its tier and
  priority. Alert on new Admin policies, and on namespaces without `zone=apps` that the baseline
  doesn't cover.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. The security tier from the last lab and the Admin tier both run before the teams' policies. Which
   rules would you keep in Calico's own tier and which in ClusterNetworkPolicy, if the cluster might
   one day run a different network plugin?
2. A Baseline Deny for ingress leaves egress open. What would a Baseline egress policy for `zone=apps`
   need to allow so that pods still resolve names and reach their own Services?
3. w1-eth1 names one interface and one node. What would you need to protect every node's ports the
   same way, including nodes added next month, and what failsafe ports would you review first?

## Reference

- [Network Policy API: ClusterNetworkPolicy](https://network-policy-api.sigs.k8s.io/api-overview/): the Admin and Baseline tiers and their place around NetworkPolicy, priority, Accept, Deny and Pass, subject and peers (Concepts, Parts 1–3)
- [Network Policy API: releases](https://github.com/kubernetes-sigs/network-policy-api/releases): v0.2.0 with `v1alpha2`, v0.3.0 with `v1beta1` stored and `v1alpha2` served (Concepts)
- [Calico: Kubernetes cluster network policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy): the `kube-admin` and `kube-baseline` tiers and their orders (Concepts, Task 5)
- [Kubernetes: labels and selectors](https://kubernetes.io/docs/concepts/overview/working-with-objects/labels/#resources-that-support-set-based-requirements): `matchExpressions` with `In` (Task 3)
- [Kubernetes: network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/#networkpolicy-and-hostnetwork-pods): NetworkPolicy isolation and the union of allows; behavior for `hostNetwork` pods undefined (Concepts, Tasks 1, 5 and 6)
- [Calico: host endpoint resource](https://docs.tigera.io/calico/latest/reference/resources/hostendpoint): `node`, `interfaceName`, `expectedIPs`, labels, the default deny (Part 4)
- [Calico: failsafe rules](https://docs.tigera.io/calico/latest/reference/host-endpoints/failsafe): the ports kept open whatever the policy says (Part 4)
- [Calico: GlobalNetworkPolicy resource](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy): `selector`, `nets`, `applyOnForward` (Part 4)
- [curl(1)](https://curl.se/docs/manpage.html): `-m` and exit codes 7 and 28 (Part 4)
- [KEP-2091: AdminNetworkPolicy](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy): the administrators' three needs, rules read as-is without isolation, the risk of layers that are hard to read, and NetworkPolicy v2 turned down (Introduction, Concepts, Part 2)
- [Network Policy API blog: v1alpha2 ClusterNetworkPolicy](https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/) (October 2025): why two resources became one (Introduction)
- [Network Policy API blog: Getting started with the AdminNetworkPolicy API](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/) (January 2024): the trouble with one policy per namespace (Part 3)
- [Calico: protect hosts and VMs](https://docs.tigera.io/calico/latest/network-policy/hosts/protect-hosts): connections from a node to its own pods always allowed, and why (Part 4)

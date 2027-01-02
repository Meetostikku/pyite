# Network policy troubleshooting

## Introduction

**What this lab is.** `netpol-primer` tells how network policy grew three layers, each written by a different owner, and the `netpol-calico` series writes them on the shop's cluster. This lab turns that around. Teams report connections that don't behave as they expect, and you find out why and fix it, with the tools the module has already used.

**The problem it trains for.** A verdict under network policy is assembled from several places. Kubernetes NetworkPolicy needs both ends to allow a connection, the sender's egress and the receiver's ingress, and each pod's policies add up with no order ([Kubernetes: network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)). On Calico, tiers run before and after those. The evidence for one connection is spread across namespaces, tiers and nodes, and the job is to read each in turn instead of guessing.

**Where this lab fits.** This is the last lab of the network policy module. It runs on the cluster of the `netpol-calico` series, with the policies you wrote there, and uses the same method as `calico-troubleshooting`: start from the side that reported the ticket, read each layer's own evidence, fix the cause where it lives.

## Before you start

- `netpol-primer`: the three layers of policy, NetworkPolicy, Calico's own tiers, and ClusterNetworkPolicy.
- The `netpol-calico` series, `netpol-calico-zero-trust` and `netpol-calico-tiers` especially. You write
  the shop's policies and a security tier there, and read Felix's rules on a node. This lab runs the
  cluster you built there, with the policies you wrote, and doesn't teach those steps again.
- `calico-troubleshooting` is a good warm-up for the method: start from the side that reported the
  ticket, read each layer's own evidence, fix the cause where it lives.

## Scenario

You look after network policy on the shop's three-node k3s cluster. Calico v3.33.1 is its network
and policy engine. The namespaces `shop` and `pay` start from a default deny for both directions,
each flow on the security team's spec is opened by a NetworkPolicy, and the security team's Calico
tier `security` (order 300, default action `Pass`) runs before every team's policy. Ports are
Transmission Control Protocol (TCP) or User Datagram Protocol (UDP). This week three tickets came
in:

1. **Ticket 1, team shop:** "We deployed the new reports page on Tuesday, pod `reports` in `shop`, with
   the policies for it. The frontend, `web`, still can't open `http://reports.shop:8080/`. It just
   times out."
2. **Ticket 2, team pay:** "`ledger` has to call the shop's `api` now. We wrote the policies on both
   sides. If we use `api`'s pod address, it works, but `http://api.shop:8080/api/items` fails."
3. **Ticket 3, team ops:** "Our `monitor` stopped getting `api`'s metrics on port 9090 this week. The
   shop team says their policy `metrics-from-ops` allows us, and it hasn't changed."

Every fault is a real misconfiguration of the kind a team makes when it writes a policy; no image,
program or pod definition is broken, and the cluster's network itself works.

| Pod (namespace/name) | Labels | Node | Serves |
|---|---|---|---|
| `shop/web` | `app=web` | w1 | a client |
| `shop/api` | `app=api` | w2 | TCP 8080 `/api/items`, TCP 9090 metrics (Service `api.shop`) |
| `shop/reports` | `app=reports` | w2 | TCP 8080 (Service `reports.shop`) |
| `shop/monitor` | `app=monitor` | w1 | a client |
| `pay/ledger` | `app=ledger` | w2 | TCP 8080 (Service `ledger.pay`) |
| `dev/probe` | `app=probe` | w1 | TCP 8080; must reach nothing in `shop` or `pay` |
| `ops/monitor`, `ops/backup` | `app=monitor`, `app=backup` | cp | clients |

Names come from the Domain Name System (DNS), served by CoreDNS in `kube-system` (pods labeled
`k8s-app=kube-dns`). The nodes are cp (192.168.1.10), w1 (192.168.1.11) and w2 (192.168.2.12), in two racks of a small FRR
leaf-spine fabric that this lab doesn't change.

> **What's real here.** k3s 1.37, containerd, Calico v3.33.1 (calico-node with Felix) and CoreDNS are
> the real programs, and every command works as it would on real machines. Every node is a container
> in PYITE's virtual machine, so the kernel doesn't write Calico's Log lines; the rules' packet
> counters (`iptables-save -c` on the node) still count every match.

## Concepts for this lab

### Where a connection can be refused

A connection from pod A to pod B passes, in order:

| Where | Decided by | Read it with |
|---|---|---|
| A's own node, A's egress | the tiers in order, then the NetworkPolicies that select A for Egress | `kubectl get networkpolicy -n <A's namespace>`, `calicoctl get globalnetworkpolicy -o wide` |
| B's node, B's ingress | the tiers in order, then the NetworkPolicies that select B for Ingress | the same, for B's namespace |
| before either, by name | a flow of its own: A's egress to CoreDNS on UDP and TCP 53 | `nslookup` from A |

A pod that a policy selects for a direction is isolated in it, and only allows let traffic through. A
Calico tier with a policy for the endpoint can decide first: Allow and Deny are final, Pass hands it
on, and nothing decided falls to the tier's default action.

### Every way a policy can miss its flow

Kubernetes accepts any NetworkPolicy whose fields are valid, and Calico accepts any
valid tier and policy. Neither checks that a policy does what its author meant, so a mistake shows up
only as traffic that is refused or let through. When a flow that "should" work doesn't, any of these
can be the reason, at either end:

| Part of a policy | What can be off | Read it with |
|---|---|---|
| which pods it applies to (`podSelector`, Calico `selector`) | the labels it names, against the pods' real labels | `kubectl get pods -n <ns> --show-labels`, `kubectl get pods -n <ns> -l <key>=<value>` |
| which directions (`policyTypes`) | Ingress where Egress was meant, or the other way round | `kubectl get networkpolicy <name> -n <ns> -o yaml` |
| the peer (`from`, `to`) | a `podSelector`, a `namespaceSelector` or both in one item (both must match), or two items (either may), against real labels | `kubectl get namespaces --show-labels`, the pods' labels |
| the port and protocol | the number, TCP or UDP, a named port the pod doesn't declare | the policy's `ports`, the pod's `containerPort` |
| an `ipBlock` | an address range that the packet's address after translation isn't in | the pod and Service addresses (`kubectl get pods,svc -o wide`) |
| the other end | the second allow a namespace with a default deny needs, at the receiver or the sender | the policies of both namespaces |
| a flow before the flow | the name lookup to CoreDNS, a health check, a metrics scrape | `nslookup` from the sender |
| a layer before the team's | a tier with a lower order, a policy earlier in the same tier, its Deny or its default action | `calicoctl get tier -o wide`, `calicoctl get globalnetworkpolicy -o wide` |

**Why nothing reports it.** A NetworkPolicy has no status field in which an engine could say what
became of it. One was proposed, so that users could at least learn that their plugin
couldn't handle a rule, and the proposal was withdrawn in January 2023
([KEP-2943](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2943-networkpolicy-status)).
Even that status would only have covered rules the engine can't read. Whether a valid policy says
what its author meant is a question only a person or a test can answer, so the evidence has to come
from the traffic.

Labels are how all of these find their pods and namespaces: a selector matches labels exactly, key and
value. Kubernetes sets the label `kubernetes.io/metadata.name` on every namespace, to the namespace's
name, so a policy always has one label it can count on. In Calico's own selectors the namespace's name
is `projectcalico.org/name` and a pod's namespace is `projectcalico.org/namespace`.

**Give each change a moment.** Policies reach the nodes eventually, not at once, and a new pod can
spend its first moments isolated before the allows for it are in place ([Kubernetes: network
policies, "Pod
lifecycle"](https://kubernetes.io/docs/concepts/services-networking/network-policies/#pod-lifecycle)).
So repeat a test after a few seconds before you decide that a change did or didn't work, and test
with a new connection each time: whether a change affects an open connection is up to the engine.

### Reading the tiers in order

`calicoctl get tier -o wide` lists the tiers by order. For each tier, `calicoctl get
globalnetworkpolicy -o wide` shows which policies are in it and what they select. For one pod, walk
them from the lowest order: does a policy here select the pod, and does any rule match the packet?
The first Allow or Deny ends the walk. On the receiving node, `iptables-save -c` shows each tier's
rules with comments naming the policy and counters in front.

## How to work a ticket

```mermaid
flowchart TD
  A[Reproduce from the side that reported it] --> B{By address too, or only by name?}
  B -- only by name --> C[DNS is a flow: does the sender's egress allow CoreDNS?]
  B -- both fail --> D[List the policies that should allow it, at both ends]
  C --> E[Read every field of each policy against the real cluster]
  D --> E
  E --> F{Does a tier before the default tier select the receiver?}
  F -- yes --> G[Walk that tier's rules in order: which one matches first?]
  F -- no --> H[Fix the selector or rule that doesn't match]
  G --> H
  H --> I[Test again from the reporting side, then the other tickets]
```

1. Reproduce the ticket from the side that reported it. Note what fails: a timeout, a name that
   doesn't resolve.
2. Write down the flow: sender, receiver, port, and whether a name is involved.
3. Find every policy that should allow it, at both ends, and read each one field by field against the
   real pods and namespaces (the table in Concepts lists the fields).
4. Walk the tiers in order for the receiving pod. A rule there can decide before any team's policy.
5. Fix the cause where it lives, one change at a time, and test from the reporting side. Then check
   that the other flows on the spec still work, and that `dev/probe` still reaches nothing.

The **Tests** panel has **Who reaches whom**, **Policies in the cluster** and **The shop's pods and
their labels**.

## Part 1 — Ticket 1: the reports page doesn't open

**Why.** A new service needs two allows, one at each end, because each end is checked on its own.

```show
title: Two ends, two policies
text: Step through the two checks a new flow has to pass, and what to read for each.
simplifies: The method for any new flow; this ticket's policies and pods are for you to read.
stage:
  nodes:
    web: {at: [40, 120], kind: host, label: "sender"}
    rep: {at: [460, 120], kind: host, label: "receiver"}
  links: [web-rep]
tables:
  to read:
    columns: [end, question]
    rows: [["sender", "does an egress policy select it and allow the receiver?"]]
simulate:
  - caption: At the sender's node, its egress policies are checked. A policy that selects the sender must allow the receiver's pods and port.
    send: [{from: web, to: rep, label: "TCP 8080"}]
    ports: {web:rep: {text: "egress?", tone: info}}
  - caption: At the receiver's node, its ingress policies are checked. If a default deny isolates it, some policy must select it and allow the sender.
    tables: {to read: {set: [["receiver", "does an ingress policy select it and allow the sender?"]]}}
    ports: {rep:web: {text: "ingress?", tone: info}}
  - caption: "For each policy, read every field: whom it applies to, its directions, its peers, its ports. Kubernetes accepts a policy that matches nothing you meant."
    tables: {to read: {set: [["each policy", "kubectl describe and -o yaml, against the real pods"]]}}
```

Start from `web`:

```console on:cp
kubectl exec -n shop web -- wget -qO- -T2 http://reports.shop:8080/
kubectl get networkpolicy -n shop
kubectl describe networkpolicy -n shop
kubectl get pods -n shop --show-labels
```

| Command | Shows |
|---|---|
| `wget -qO- -T2` | the page, or the error after 2 seconds; `-q` quiet, `-O-` print to the screen |
| `kubectl describe networkpolicy` | each policy's pod selector, and its peers and ports as the API (application programming interface) stored them |
| `--show-labels` | every pod's labels, to compare with the selectors |

**Task 1.** Make `http://reports.shop:8080/` open from `web`. Fix the cause where it was caused, and
keep `default-deny` in `shop`: only `web` may reach `reports`. Then check that `web` still reaches `api`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

`reports-from-web` was written with the pod selector `app=report`, but the pod is labeled
`app=reports`. Kubernetes stored the policy without a complaint: a selector that matches no pod is
valid, so the policy applied to nothing. `reports` was isolated by `default-deny` and no allow selected
it, so `web`'s packets were dropped at w2 even though `web-to-reports` let them leave w1. That is why
it timed out rather than being refused: a dropped packet gets no answer. Selecting `app=reports` lets
the allow apply, and `ops/backup`, whose own egress is open, still can't reach `reports`, because the
allow names only `web`.

</details>

## Part 2 — Ticket 2: by address, but not by name

**Why.** One request can need more than one connection. List every connection it needs before you
read any policy.

```show
title: A request by name is two flows
text: Step through a request by name from a pod in a namespace with a default deny.
simplifies: The Service's address translation is left out; the sender and CoreDNS are drawn as two hosts.
stage:
  nodes:
    pod: {at: [40, 120], kind: host, label: "sender"}
    dns: {at: [300, 0], kind: host, label: "CoreDNS (kube-system)"}
    dst: {at: [460, 200], kind: host, label: "receiver"}
  links: [pod-dns, pod-dst]
simulate:
  - caption: First the name. The sender asks CoreDNS on UDP 53. Its egress policies must allow CoreDNS's pods in kube-system.
    send: [{from: pod, to: dns, label: "UDP 53 name?"}]
    ports: {pod:dns: {text: "flow 1", tone: info}}
  - caption: Then the connection, to the address CoreDNS returned. By address, only this flow is needed.
    send: [{from: pod, to: dst, label: "TCP 8080"}]
    ports: {pod:dst: {text: "flow 2", tone: info}}
  - caption: "Each flow is checked on its own, at both ends. List every flow a request needs, then read the policies for each, field by field."
```

Compare the two from `ledger`:

```console on:cp
kubectl exec -n pay ledger -- wget -qO- -T2 http://$(kubectl get pod -n shop api -o jsonpath='{.status.podIP}'):8080/api/items
kubectl exec -n pay ledger -- nslookup api.shop.svc.cluster.local
kubectl get networkpolicy -n pay -o yaml
```

From one run, the `nslookup` printed this (yours should look the same until the ticket is fixed):

```
command terminated with exit code 1
;; connection timed out; no servers could be reached
```

| Piece | Does |
|---|---|
| `$(kubectl get pod … -o jsonpath='{.status.podIP}')` | prints `api`'s pod address, put into the address wget opens by the shell |
| `nslookup api.shop.svc.cluster.local` | asks the pod's DNS server, CoreDNS, for the Service's full name |
| `-o yaml` | every policy in full, to read each selector exactly |

**Task 2.** Make `http://api.shop:8080/api/items` open from `ledger`. Fix the cause where it was
caused, and keep `pay`'s egress closed to everything but its allowed flows.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

`pay`'s `allow-dns` picked the namespace with `namespaceSelector: {name: kube-system}`. No namespace
carries a label `name`; the label Kubernetes sets is `kubernetes.io/metadata.name`. So the policy
allowed DNS to no pod, and every lookup from `pay` was dropped at the sender's own node. By address
there was no lookup, so `ledger-to-api` and `api-from-ledger` alone decided, and they were right.
Every lookup from `pay` was broken, not only this one; nobody had needed one before. The label
`kubernetes.io/metadata.name` exists on every namespace from the moment it is created, which is why
it is the safe way to name a namespace in a policy.

</details>

## Part 3 — Ticket 3: the shop's policy allows it

**Why.** A ticket often names one policy. Before you judge it, find everything that decides the
packet, in the order it is asked.

```show
title: Walk the tiers in order
text: Step through one packet from the lowest-order tier to the team's NetworkPolicies.
simplifies: The method for any packet; which tiers and rules your cluster holds is for you to read.
stage:
  nodes:
    src: {at: [40, 120], kind: host, label: "sender"}
    t1: {at: [220, 120], kind: router, label: "tier security (300)"}
    t2: {at: [400, 120], kind: router, label: "tier default"}
    dst: {at: [580, 120], kind: host, label: "receiver"}
  links: [src-t1, t1-t2, t2-dst]
tables:
  walk:
    columns: [tier, first matching rule]
    rows: [["security", "?"], ["default", "?"]]
simulate:
  - caption: The packet meets the lowest-order tier first. Its policies run in their own order, and in each, the first rule that matches decides.
    send: [{from: src, to: t1, label: "TCP 9090"}]
  - caption: If a rule there passes it, or nothing in the tier matches and its default is Pass, the packet moves to the default tier.
    send: [{from: t1, to: t2, label: "Pass"}]
  - caption: Only then do the teams' NetworkPolicies decide. A Deny in an earlier tier ends the walk before them.
    send: [{from: t2, to: dst, label: "Allow?"}]
    tables: {walk: {set: [["default", "the team's NetworkPolicy"]]}}
```

Read the tiers and their policies:

```console on:cp
kubectl exec -n ops monitor -- wget -qO- -T2 http://api.shop:9090/
calicoctl get tier -o wide
calicoctl get globalnetworkpolicy -o wide
```

Then read each policy in the first tier with `calicoctl get globalnetworkpolicy <name> -o yaml`, and
the counters of its rules on the receiving node:

```console on:w2
iptables-save -c | grep -- '--comment "GlobalNetworkPolicy '
```

`iptables-save -c` prints `[packets:bytes]` in front of each rule; a rule whose counter rises each
time you retry is the one matching your packet.

**Task 3.** Make `api`'s metrics open from `ops/monitor` and from no other pod. Fix the cause where it
was caused, and change nothing in the shop team's `metrics-from-ops`.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The security tier (order 300) runs before the `default` tier, where Kubernetes NetworkPolicies live.
Its `security.metrics-guard` selects `api` and has two rules for TCP 9090: Pass for one namespace,
then Deny for everyone else. The Pass named `obs`, a namespace that doesn't exist here, so the
monitor's packets fell through to the Deny, and the walk ended there; the shop team's
`metrics-from-ops` never saw them. Passing `ops` hands those packets on to the default tier, where
`metrics-from-ops` allows `ops/monitor` only. `ops/backup` is passed too, and the shop's own policy
refuses it, which is how the two teams' rules are meant to work together. On w2 the Deny rule's
counter stops rising once it is fixed.

</details>

## Implementation notes

- k3s is v1.37.4 with `--flannel-backend=none` and `--disable-network-policy`, so Calico alone
  enforces policy. Calico v3.33.1 is installed from its manifest at start, then cp's start script
  (`/pyite-init.sh`) creates the pods and the policies. `kubectl get pods -A` shows when they are up.
- `calicoctl` on cp is a PYITE wrapper that runs the `calicoctl` from Calico's own image with the
  cluster admin's kubeconfig; run `calicoctl get`, `apply` and `patch` on cp.
- `netpol-matrix` on cp reads lines `namespace/pod address label`, tries each once, and prints
  `label=ok`, `label=no` (the client ran and was refused or timed out) or `label=err:…` (the test itself
  failed, such as a missing pod). The Tests panel's **Who reaches whom** uses it.

## Summary

- A connection is checked twice: on the sender's node against its egress, and on the receiver's node against its ingress.
- Start from the side that reported the problem, note exactly what fails, and write the flow down before you read any policy.
- Read each policy field by field against the live cluster, one change and one test at a time.
- A NetworkPolicy has no status that says what became of it, so the evidence has to come from the traffic.
- Enforcement is eventual. Repeat a test after a few seconds, with a new connection each time.
- Fix the cause where it lives. Then check what must work, and what must still be refused.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Isolated | Selected by a policy for a direction, so that only allows let traffic through | Where a connection can be refused |
| Flow | One sender, one receiver and one port; the unit a policy decides | How to work a ticket |
| Tier | An ordered group of Calico policies, read from the lowest order up | Reading the tiers in order |
| Rule counter | The number of packets a rule on the node has matched | Reading the tiers in order |
| Eventual enforcement | Policies reaching the nodes after a delay, not at once | Every way a policy can miss its flow |
| Selector | The part of a policy that picks pods or namespaces by label, matched exactly on key and value | Every way a policy can miss its flow |
| Name lookup | A flow of its own, from the sender to CoreDNS on UDP and TCP 53, that comes before a connection by name | Where a connection can be refused |
| Who-reaches-whom matrix | A list of connections tried one by one, each ok or not | Implementation notes |

## Verify

```console
labctl check netpol-troubleshooting
```

## Security lens

- Policy mistakes fail silently: Kubernetes and Calico accept any valid policy, whatever it does. A
  review step that reads each new policy against the live cluster, and a who-reaches-whom matrix after
  every change (both directions: what must work, and what must still be refused), catch them before
  users do.
- Policies, labels and tiers together decide who reaches whom, so a change to any of them is a
  security change. Limit who may change each with RBAC (role-based access control), and review them
  the same way.
- Publish who owns each layer of policy and who to ask about it, so that a team with a refused
  connection knows where to go.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. A ticket names one connection. Before you close it, how would you find every other flow your fix
   touches?
2. Which checks on a policy could a tool run from the files alone, without a cluster, and which need the
   cluster's live state?
3. Several teams own policy on this cluster. What would you give each of them so that they can work out a
   verdict themselves, without reading the cluster's whole policy set?

## Reference

- [Kubernetes: network policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): isolation per direction, both ends allowing, policies adding up, peers and selectors, DNS egress (Introduction, Concepts, Parts 1 and 2)
- [Kubernetes: labels and selectors](https://kubernetes.io/docs/concepts/overview/working-with-objects/labels/): equality-based selectors and `kubectl get -l` (Concepts)
- [Kubernetes: well-known labels](https://kubernetes.io/docs/reference/labels-annotations-taints/#kubernetes-io-metadata-name): `kubernetes.io/metadata.name` on every namespace (Concepts)
- [Kubernetes: debugging DNS resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): `nslookup` from a pod, CoreDNS's `k8s-app=kube-dns` label (Concepts, Part 2)
- [Calico: tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy): tiers in order, Pass, the default action at the end of a tier, the default tier holding Kubernetes policies (Concepts, Part 3)
- [Calico: GlobalNetworkPolicy resource](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy): rules, `protocol`, `destination.ports`, actions (Part 3)
- [iptables-save(8)](https://man7.org/linux/man-pages/man8/iptables-save.8.html): `-c` prints packet and byte counters (Part 3)
- [KEP-2943: NetworkPolicy status](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2943-networkpolicy-status): the proposed status field, withdrawn on 12 January 2023 (Concepts)
- [Kubernetes: network policies, pod lifecycle](https://kubernetes.io/docs/concepts/services-networking/network-policies/#pod-lifecycle): policies applied eventually, isolation before allows, and open connections left to the implementation (Concepts)

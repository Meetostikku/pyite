# Network policy in three layers

## Introduction

**What network policy is.** Network policy is the set of rules that decides which connections a Kubernetes pod may receive and open. Without it, nothing decides: the cluster is one flat network. The Kubernetes documentation describes it as control of traffic "at the IP address or port level" (IP: Internet Protocol), and it adds a condition that shapes this whole module: the cluster "must use a network plugin that supports NetworkPolicy enforcement". The Kubernetes object only states intent; a plugin turns it into rules on every node.

Picture an office building where every door is unlocked. That is convenient on day one: anyone reaches anyone. It stops being convenient the day a burglar gets into one office, because from there every other office is a few steps away. Locks fix that, but now somebody has to decide who holds which key, and there is more than one somebody: each team wants to lock its own rooms, and building security wants a few rules that no team can undo, such as "nobody opens the server room from the lobby".

A Kubernetes cluster starts as that building. Its network model says every pod can reach every other pod, in any namespace, with no address translation. Network policy is the locks. This lesson takes the locks apart in three layers, each written by a different owner:

1. **NetworkPolicy**, the Kubernetes standard: each application team writes its own, inside its own namespace. It can only allow.
2. **The network plugin's own policy**: Cilium's and Calico's resources, which can do what the standard can't: read Hypertext Transfer Protocol (HTTP) requests, follow Domain Name System (DNS) names, deny explicitly, and order rules in tiers.
3. **ClusterNetworkPolicy**, the newer Kubernetes standard for the platform team: cluster-wide rules that run before or after every team's own.

**Where it came from.** In April 2016 Chris Marino of Pani Networks wrote up the work of Kubernetes' networking special interest group (SIG Network). The problem was the open network itself: it didn't suit applications that need precise control, such as a multi-tier one where each tier should hear only from its neighbor. Virtual machines already had an answer, the cloud's security groups; pods had none.

The group collected use cases, agreed on a deliberately minimal specification, and planned the beta for Kubernetes 1.3 ([SIG Network, 2016](https://kubernetes.io/blog/2016/04/kubernetes-network-policy-apis/)). That first version covered ingress only. Rules for egress and for address ranges arrived, in beta, with Kubernetes 1.8 ([1.8 changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.8.md)).

**The plugins went further.** What the minimal standard left out, the network plugins added in their own resources. Rules by DNS name first shipped in Cilium 1.2, in August 2018 ([Cilium 1.2 release](https://github.com/cilium/cilium/releases/tag/v1.2.0)). Explicit deny arrived in Cilium 1.9, released in November 2020 ([Cilium 1.9 release](https://github.com/cilium/cilium/releases/tag/v1.9.0)). Calico Open Source gained tiers in version 3.29 ([release notes](https://docs.tigera.io/calico/3.29/release-notes/)).

**Where ClusterNetworkPolicy came from.** Kubernetes' Network Policy API subproject first drafted two cluster-scoped resources, AdminNetworkPolicy (ANP) and BaselineAdminNetworkPolicy (BANP). In October 2025 it merged them into one, **ClusterNetworkPolicy**, in `policy.networking.k8s.io/v1alpha2`: "AdminNetworkPolicy becomes a ClusterNetworkPolicy with tier=Admin" and the baseline one `tier: Baseline` ([Network Policy API blog, 2025](https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/)). The project lists ANP and BANP as no longer developed; Calico 3.32 removed them. The fold in the cluster-wide section tells why there were two resources and now one.

**Where it's used today.** The managed Kubernetes services of the large clouds enforce it in their own data planes. Google Kubernetes Engine (GKE) Dataplane V2 "is implemented using Cilium", and GKE's legacy data plane "is implemented using Calico" ([GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2)). In Amazon Elastic Kubernetes Service (EKS), the Amazon Virtual Private Cloud (VPC) Container Network Interface (CNI) plugin enforces NetworkPolicy, and from version 1.21.0 also the Admin tier of ClusterNetworkPolicy ([Amazon EKS: network policies](https://docs.aws.amazon.com/eks/latest/userguide/cni-network-policy.html)).

**Where this lesson fits.** This is the primer of the network policy module, in the Kubernetes area. It starts where `platform-kubernetes-network-policy` ends and builds on `cilium-primer`. The labs then take one layer each: the `netpol-calico` series (`netpol-calico-zero-trust`, `netpol-calico-tiers`, `netpol-calico-cluster`), `netpol-calico-whisker` for flow logs, the `netpol-cilium` series (`netpol-cilium-l7`, `netpol-cilium-dns-egress`), and `netpol-troubleshooting` at the end.

## Before you start

- `platform-kubernetes-network-policy` (required): your first NetworkPolicy, a database that only the frontend may reach, and an egress policy that forgot the Domain Name System (DNS). This lesson starts where that lab ends.
- `cilium-primer` (required): Cilium's agent, its endpoints and identities. This lesson only adds what Cilium does with policy.
- `calico-primer` (recommended): Felix, which writes Calico's rules on each node. Calico's policy is the second engine in the labs.
- `security-segmentation-microsegmentation` (recommended): microsegmentation with host firewalls and isolated switch ports, the same idea outside Kubernetes.

- Pods, Services, namespaces and labels, and what a TCP (Transmission Control Protocol) connection to a port is. The lesson uses all of them without explaining them again.

## The problem: one flat network, many teams

The diagram below is the same three layers, as one new connection meets them.

```mermaid
flowchart LR
  C["a new connection<br/>to a pod"] --> A["ClusterNetworkPolicy<br/>Admin tier"]
  A -->|"no match, or Pass"| N["NetworkPolicy and the<br/>plugin's own policy"]
  N -->|"pod not selected"| B["ClusterNetworkPolicy<br/>Baseline tier"]
  A -->|"Accept or Deny"| D["decided"]
  N -->|"allowed or isolated"| D
  B -->|"Accept, Deny or no match"| D
  N -.->|"Cilium, HTTP rule on the port"| L["Envoy reads the request"]
```

Each box is written by a different owner, and a connection stops at the first box that decides. Envoy, in the last box, is the proxy Cilium uses to read requests. The rest of the lesson opens each box.

```show
title: A flat cluster, then the owners' locks
text: Step through dev/probe, a pod an attacker controls in this story, trying shop/api and pay/ledger as each owner adds a lock.
simplifies: Four pods of the netpol labs' namespaces, ingress only; replies, DNS and the nodes are left out, and each policy is named by what it does.
stage:
  nodes:
    web: {at: [40, 40], kind: host, label: "shop/web"}
    probe: {at: [40, 260], kind: host, label: "dev/probe"}
    api: {at: [460, 40], kind: host, label: "shop/api"}
    ledger: {at: [460, 260], kind: host, label: "pay/ledger"}
  links: [web-api, probe-api, probe-ledger]
tables:
  locks in place:
    columns: [lock, owner]
    rows: [["(none)", "nobody"]]
simulate:
  - caption: No policy selects any pod, so the network is flat. probe reaches shop/api and pay/ledger like any other pod would.
    send: [{from: probe, to: api, label: "TCP 8080"}, {from: probe, to: ledger, label: "TCP 8080"}]
    ports: {api:probe: {text: open, tone: warn}, ledger:probe: {text: open, tone: warn}}
  - caption: The shop team's NetworkPolicy isolates api and allows only web. web still gets in; probe's connection to api is dropped.
    send: [{from: web, to: api, label: "TCP 8080"}, {from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:web: {text: allowed, tone: ok}, api:probe: {text: denied, tone: bad}}
    tables: {locks in place: {set: [["NetworkPolicy in shop", "shop team"]], del: ["(none)"]}}
  - caption: The pay team opens ledger to dev for a test and forgets to remove it. A team can always open its own door; nothing in its own layer stops it.
    send: [{from: probe, to: ledger, label: "TCP 8080"}]
    ports: {ledger:probe: {text: "team allow", tone: warn}}
    tables: {locks in place: {set: [["NetworkPolicy in pay", "pay team"]]}}
  - caption: The platform team adds a ClusterNetworkPolicy Admin rule, Deny from dev into pay. It runs before every team's policy, so probe is dropped whatever pay's policy says.
    send: [{from: probe, to: ledger, label: "TCP 8080", drop: "Admin Deny"}]
    ports: {ledger:probe: {text: "Admin Deny", tone: bad}}
    tables: {locks in place: {set: [["ClusterNetworkPolicy, Admin", "platform team"]]}}
  - caption: In the end each owner holds the lock it can maintain. The teams decide their own flows, and the platform team holds the guarantee no team can undo.
```

```quiz
question: "In the card's third step, the pay team has opened ledger to dev. Who can close it again without depending on the pay team, and how?"
choices:
  - text: "The platform team, with a ClusterNetworkPolicy in the Admin tier that denies dev into pay"
    correct: true
    why: "The Admin tier runs before every NetworkPolicy, and its Deny ends evaluation, so pay's allow is never asked."
  - text: "The shop team, with a NetworkPolicy in shop that denies dev"
    why: "A NetworkPolicy selects pods in its own namespace only, and it has no deny; shop's policy can't touch ledger."
  - text: "The dev team, with an egress default deny in dev"
    why: "It would block probe, but only for as long as dev's owners keep it; it is a team's lock, not a guarantee."
```

## Concepts for this lesson

- **Policy engine**: the part of the network plugin that turns policy objects into rules in each node's data path. Creating a NetworkPolicy "without a controller that implements it will have no effect", in the words of the Kubernetes documentation.
- **Selector**: a label query, such as `app: api`, that picks pods or namespaces. Policy names pods by label, never by address, because a pod's address changes every time it is replaced.
- **Isolated**: a pod that at least one policy selects for a direction (ingress, the connections it receives, or egress, the connections it opens). An isolated pod accepts only what some policy allows in that direction.
- **Default deny**: a policy that selects pods and allows nothing, so everything not allowed elsewhere is dropped.
- **Layer 7**: the application's own protocol, such as an HTTP request with its method and path, as against layer 3 and 4: addresses and ports.
- **Fully qualified domain name (FQDN)**: a complete DNS name, such as `repo.example`.
- **Custom resource definition (CRD)**: a new kind of Kubernetes object that a project adds to the cluster, as Cilium and Calico do for their policies.
- **Tier**: a group of policies evaluated together, in a fixed place in a fixed order of groups.

## NetworkPolicy: namespaced, allow-only, additive

**The plain idea.** A guest list at a party: the doorman lets in whoever is on any list, and nobody else. Two hosts can each hand him a list; he doesn't compare them, he lets in anyone on either. There is no "banned" list. And until somebody hands him a first list, the door is open.

**The rules.** A NetworkPolicy lives in one namespace and selects pods there with `podSelector`. Its `policyTypes` say which directions it isolates. From the Kubernetes documentation:

| Rule | What it means for you |
|---|---|
| A pod is non-isolated until a policy selects it for a direction | a namespace with no policy is wide open |
| "Network policies do not conflict; they are additive" | what is allowed is the union of every policy that selects the pod; order never matters |
| no deny rule exists | the model is "deny by default, with only the ability to add allow rules" |
| both ends must agree | "both the egress policy on the source pod and the ingress policy on the destination pod need to allow the connection" |
| traffic to and from the pod's own node is always allowed | a policy can't shut out the node the pod runs on |

So a zero-trust namespace starts with a default deny, one policy that selects every pod (`podSelector: {}`) for both directions and allows nothing, and then adds one small allow policy per flow. Because policies only add, a team can't lock itself out with a typo in the second policy; it can only fail to open something.

**Why closed is the safe default.** The rule is much older than Kubernetes. In 1975 Jerome Saltzer and Michael Schroeder listed it among their design principles as fail-safe defaults: "Base access decisions on permission rather than exclusion". They credited E. Glaser with suggesting it in 1965.

Their argument is about mistakes. When a mechanism that grants access has an error, it tends to refuse someone, who notices and complains. When a mechanism that excludes has one, it lets someone in, and that "may go unnoticed in normal use" ([Saltzer and Schroeder, 1975, §I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)). That is why this lesson keeps telling you to test the connections that must fail: nobody will report those for you.

**Where the shape comes from.** NetworkPolicy was designed by Kubernetes' networking special interest group (SIG Network), to give pods what a cloud's security groups already gave virtual machines. The group kept the specification deliberately minimal ([SIG Network, 2016](https://kubernetes.io/blog/2016/04/kubernetes-network-policy-apis/)). The next paragraphs explain three of its choices; the Introduction has the history.

**Why the rules hang on labels, in an object of their own.** The group turned down two other homes for them. A policy field inside each pod lost to "the loose coupling that labels provide, similar to Services".

Attaching policy to a Service was refused because it would have mixed load balancing and discovery with access control in one object ([design proposal, "NetworkPolicy Go Definition"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md)). The effect is that a team can tighten a policy without touching a running pod, and can change a Service without changing who may connect.

**Why there is no deny.** The Kubernetes documentation states the limit without a reason, and the original design proposal gives none either. The explanation comes from later documents, written by the people who designed the cluster-wide layer. Their enhancement proposal (2021) says NetworkPolicy focuses on a developer's intent for their own application, and has no deny "because the application deployer can simply refrain from allowing the things they want to deny" ([KEP-2091, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).

A 2024 post by the same project gives a similar account of the missing priorities: one application was expected to have policies from one author, so nobody needed to outrank anybody ([Network Policy API blog, 2024](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/)).

The assumption holds inside one team's namespace. It breaks when a second owner, such as a security team, wants a say, and that is the gap the other two layers fill.

**Why selecting a pod is what closes it.** Isolation is a property of each pod that a policy selects. What that buys is that default deny is an ordinary policy, written and reviewed like any other. What it costs is a side effect that is easy to miss: the first policy that allows something to a pod also shuts out, in that direction, everything it doesn't mention.

<details class="deeper"><summary>Going deeper: when isolation belonged to the namespace</summary>

The beta of NetworkPolicy worked differently: an annotation on the namespace switched the whole namespace to default deny, and without it a NetworkPolicy had no effect at all. Version 1, in Kubernetes 1.7, removed the annotation and made isolation a property of each pod that a policy selects ([1.7 changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.7.md)). The changelog doesn't say why.

</details>

**What it can't say.** The documentation lists what the API doesn't do. The gaps that matter here: no explicit deny, no logging of blocked or allowed connections, no "default policies which are applied to all namespaces", nothing by Service name or DNS name, nothing about layer 7 or Transport Layer Security (TLS). Each gap is filled by one of the next two layers.

```show
title: Two allow policies add up; a third pod is left out
text: Step through pod api in namespace shop as policies select it one after another.
simplifies: One namespace, three pods and three policies of the netpol-calico-zero-trust lab; the egress side of web and probe is left open, and replies are left out.
stage:
  nodes:
    web: {at: [40, 40], kind: host, label: "web (app=web)"}
    probe: {at: [40, 240], kind: host, label: "probe (app=probe)"}
    api: {at: [420, 140], kind: host, label: "api (app=api)"}
  links: [web-api, probe-api]
tables:
  policies selecting api:
    columns: [policy, allows in]
    rows: [["(none)", "everything"]]
simulate:
  - caption: No policy selects api, so it is not isolated. Both web and probe reach it.
    send: [{from: web, to: api, label: "TCP 8080"}, {from: probe, to: api, label: "TCP 8080"}]
    ports: {api:web: {text: open, tone: muted}, api:probe: {text: open, tone: muted}}
  - caption: default-deny selects every pod in shop for ingress and allows nothing. api is isolated now, and both connections fail.
    send: [{from: web, to: api, label: "TCP 8080", drop: "no allow"}, {from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:web: {text: denied, tone: bad}, api:probe: {text: denied, tone: bad}}
    tables: {policies selecting api: {set: [["default-deny", "nothing"]], del: ["(none)"]}}
  - caption: api-from-web allows TCP 8080 from app=web. The union of the two policies now allows web, and still nothing else.
    send: [{from: web, to: api, label: "TCP 8080"}, {from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:web: {text: allowed, tone: ok}}
    tables: {policies selecting api: {set: [["api-from-web", "web, TCP 8080"]]}}
  - caption: A third policy, written by someone else, allows TCP 9090 from probe. It adds; it can't take web's access away. probe reaches 9090, and still not 8080.
    send: [{from: probe, to: api, label: "TCP 9090"}, {from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:probe: {text: "9090 only", tone: warn}}
    tables: {policies selecting api: {set: [["api-metrics", "probe, TCP 9090"]]}}
```

<details class="deeper"><summary>Going deeper: how kube-router, k3s's built-in engine, enforces NetworkPolicy</summary>

k3s, the Kubernetes distribution the labs run, "includes an embedded network policy controller". The k3s documentation says it is kube-router's network policy controller library, with no other kube-router function. kube-router supports "the networking.k8s.io/NetworkPolicy API or network policy V1/GA semantics", and nothing beyond it: no deny, no order, no names. It builds the rules from three kernel tools:

| Tool | What it is | What kube-router uses it for |
|---|---|---|
| iptables | the kernel's packet filter: chains of rules, each with a match and a target such as `ACCEPT` or `DROP` | the rules themselves |
| ipset | named sets of addresses that one iptables rule can match all at once | the pods each selector matches |
| conntrack | the kernel's table of open connections | letting replies and later packets of a connection through |

kube-router's "How it works" page describes the ingress side in four pieces:

1. **Hooks.** Rules in the filter table's `FORWARD` and `OUTPUT` chains catch traffic to each pod on the node, whether it was switched on the node's bridge, routed in from another node, or proxied from a Service to a pod on the same node, and send it to a firewall chain for that one pod.
2. **The pod's chain.** It accepts packets of established connections, so return traffic passes, then jumps to the chain of every policy that applies to the pod, and ends with a default rule that blocks.
3. **The policy chains.** Each rule matches a source ipset, the addresses of the pods the rule's ingress selectors match, and a destination ipset, the pods the policy's `podSelector` selects.
4. **Updates.** kube-router watches the API server for changes to namespaces, policies and pods, and rewrites the rules and sets to match.

The sets are the point of the design: a selector such as `app=web` may match many pods, and one rule with a set matches them all. A new `web` pod changes the set's contents, not the rules. The README says ipsets with iptables keep the rules' performance impact on the cluster low. The early accept of established packets in step 2 is also one reason to test policy changes with new connections, never only an open one.

When another plugin enforces policy, k3s's controller is turned off with `--disable-network-policy` (see the comparison section below). The k3s documentation warns that turning it off doesn't remove the rules it already wrote; it gives `iptables-save | grep -v KUBE-ROUTER | iptables-restore`, run on every node, to remove them.

</details>

```quiz
question: "Namespace shop has a default-deny policy and api-from-web. A colleague adds a policy that selects api with `policyTypes: [Ingress]` and an empty `ingress:` list. What changes for web's connections to api?"
choices:
  - text: "Nothing: the new policy allows nothing, and the union with api-from-web still allows web"
    correct: true
    why: "Policies only add. An empty allow list adds nothing to the union, so web's allow from api-from-web stands."
  - text: "web is blocked, because the newest policy wins"
    why: "NetworkPolicy has no order; the documentation says the result doesn't depend on order of evaluation."
  - text: "web is blocked, because an empty ingress list is a deny"
    why: "An empty list only isolates the pod, which default-deny had already done; it can't remove an allow."
```

```quiz
question: "A namespace has no NetworkPolicy at all, and a new pod in it listens on TCP 22. What is the smallest change that closes it to everyone but one pod?"
choices:
  - text: "One policy that selects the new pod for ingress and allows only that one pod, by label"
    correct: true
    why: "Selecting the pod isolates it for ingress, and the allow is the whole union, so only the one pod gets in."
  - text: "One policy that denies every pod except the one"
    why: "NetworkPolicy has no deny rule; closing a pod means selecting it and allowing only what should pass."
  - text: "An egress default deny in the other namespaces"
    why: "That would have to be written in every namespace by every team, and pods in this namespace would still reach it."
```

```quiz
question: "web's egress policy allows TCP 8080 to api, but api's namespace has a default deny and no allow for web. Does the connection work?"
choices:
  - text: "No: api's ingress doesn't allow it, and both ends must allow a connection"
    correct: true
    why: "The sender's egress and the receiver's ingress are checked separately; web's allow only opens web's side."
  - text: "Yes: the egress allow names api, so it covers the whole connection"
    why: "A policy only speaks for the pods it selects; web's policy can't open api's ingress."
  - text: "Yes, because the replies are allowed"
    why: "Replies to an allowed connection pass, but this connection is never allowed at api's side, so there are no replies."
```

## Selectors read exactly: one peer or two, and addresses outside

**The plain idea.** "Members of the tennis club who are also over 18" is a much shorter list than "members of the tennis club, or anyone over 18". In a NetworkPolicy the difference is one dash in the YAML, and it decides who gets in.

**Peers.** Each `from` (ingress) or `to` (egress) entry is a list of **peers**, and a connection matches if it matches any peer. A peer is one of `podSelector`, `namespaceSelector`, both together, or `ipBlock`:

| Peer | Matches |
|---|---|
| `podSelector` alone | pods with those labels **in the policy's own namespace** |
| `namespaceSelector` alone | every pod in namespaces with those labels |
| `namespaceSelector` and `podSelector` in **one** list item | pods with those labels, in namespaces with those labels: both must hold |
| `ipBlock` with `cidr` and `except` | addresses in the range, minus the exceptions |

Namespaces carry the label `kubernetes.io/metadata.name`, which "the Kubernetes control plane sets" to the namespace's name, so a peer can name one namespace exactly.

The documentation's own example shows the trap: a single item with both selectors allows "Pods with the label `role=client` in namespaces with the label `user=alice`"; split into two items it allows those pods in the local namespace "*or*" any pod in any `user=alice` namespace. It advises `kubectl describe networkpolicy` to see how the API read yours.

**Why that label exists.** A selector can only match labels, and namespaces used to have none that were guaranteed. The system's own namespaces came without any, so a team that wanted to allow DNS to the cluster's DNS pods might need permission to label a namespace it didn't own.

Labels that people set were a weak lock besides: anyone who can edit a namespace can give it the label your policy trusts. So the API server now sets the name label itself and puts it back if someone removes it, on by default since Kubernetes 1.21 and stable in 1.22 ([KEP-2161](https://github.com/kubernetes/enhancements/tree/master/keps/sig-api-machinery/2161-apiserver-default-labels)). Prefer it whenever your rule means one particular namespace.

**Why "both must hold" is so easy to get wrong.** It was added later. At first a peer could hold exactly one selector; since Kubernetes 1.11 one peer may carry both ([1.11 changelog](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.11.md)). The separate items kept their old meaning, "or", so the two forms now sit one dash apart.

<details class="deeper"><summary>Going deeper: the open question in the first proposal</summary>

The original proposal allowed exactly one selector per peer, and ended with an open question: was selecting whole namespaces "too coarse", and was the combination of namespaces and pods needed ([design proposal, "Potential Future Work"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md))? Kubernetes 1.11 answered it by letting one peer carry both selectors.

</details>

**ipBlock.** Address ranges, written in CIDR (Classless Inter-Domain Routing) notation such as 10.0.0.0/8, are for the world outside the cluster. The documentation says they "should be cluster-external IPs, since Pod IPs are ephemeral and unpredictable", and warns that when a Service or a load balancer rewrites addresses, it is "not defined" whether that happens before or after policy.

In `netpol-calico-zero-trust` you let the `api` pods reach a database outside the cluster, `client` on the users' LAN, by its address. `except` cuts ranges out of `cidr`: the documentation's example allows `172.17.0.0/16` except `172.17.1.0/24`, which leaves 172.17.0.0–172.17.0.255 and 172.17.2.0–172.17.255.255.

A port range is `port` plus `endPort`, stable since Kubernetes 1.25.

**Why port ranges came late.** At first a policy had to list every port. A team that wanted to reach another cluster's node ports faced hundreds of entries, one per port, and "every port except two" meant listing all the rest. The range field was proposed in 2020 for those cases ([KEP-2079](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2079-network-policy-port-range)).

The same proposal warns that each network plugin has to learn the new field before it does anything, which is a good reason to test a range at both ends and just outside it.

```show
title: One dash between AND and OR
text: Step through the same two selectors written as one peer, then as two, with three pods trying to connect to api.
simplifies: Ingress only, one port; the namespaces and labels are the netpol-calico-zero-trust lab's.
stage:
  nodes:
    a: {at: [40, 30], kind: host, label: "ops/monitor"}
    b: {at: [40, 140], kind: host, label: "ops/backup"}
    c: {at: [40, 250], kind: host, label: "shop/monitor"}
    api: {at: [460, 140], kind: host, label: "shop/api"}
  links: [a-api, b-api, c-api]
tables:
  api's ingress peer:
    columns: [item, selector]
    rows: [["- (one item)", "namespace ops AND app=monitor"]]
simulate:
  - caption: One list item holding both selectors. Only a pod labeled app=monitor in namespace ops matches.
    send: [{from: a, to: api, label: "match"}, {from: b, to: api, label: "no match", drop: "not app=monitor"}, {from: c, to: api, label: "no match", drop: "not in ops"}]
    ports: {api:a: {text: allowed, tone: ok}, api:b: {text: denied, tone: bad}, api:c: {text: denied, tone: bad}}
  - caption: The same selectors as two list items. A pod now matches if it is in namespace ops, OR labeled app=monitor in api's own namespace, shop.
    tables: {"api's ingress peer": {set: [["- (one item)", "namespace ops"], ["- (second item)", "app=monitor in shop"]]}}
    send: [{from: a, to: api, label: "match"}, {from: b, to: api, label: "match: in ops"}, {from: c, to: api, label: "match: app=monitor"}]
    ports: {api:a: {text: allowed, tone: ok}, api:b: {text: allowed, tone: warn}, api:c: {text: allowed, tone: warn}}
  - caption: One dash opened api to two more pods. kubectl describe networkpolicy prints how the API read the peers.
```

```quiz
question: "An egress policy on the `api` pods allows `to: [{ipBlock: {cidr: 10.42.0.0/16}}]`, the whole pod range, instead of a selector. Why is that a poor way to allow api to reach the cache pods?"
choices:
  - text: "Pod addresses change when pods are replaced, so the range either allows every pod in it or breaks; and a plugin may not match pod addresses with ipBlock at all"
    correct: true
    why: "The documentation says ipBlock should name cluster-external addresses; Cilium, for one, doesn't match pod addresses with ipBlock by default."
  - text: "ipBlock only works for ingress"
    why: "ipBlock is valid in both from and to; the problem is what the range stands for, not the direction."
  - text: "A /16 is too large for a policy"
    why: "There is no such size limit in NetworkPolicy; the range is just the wrong kind of name for pods."
```

```quiz
question: "pay's ingress policy has one peer: `{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}, podSelector: {matchLabels: {app: api}}}`. Which pods may connect to ledger?"
choices:
  - text: "Only pods labeled app=api in namespace shop"
    correct: true
    why: "Both selectors sit in one list item, so a pod must match both: the namespace and the pod label."
  - text: "Every pod in shop, and pods labeled app=api in pay"
    why: "That is what two list items would allow, one with each selector; one item means AND."
  - text: "Pods labeled app=api in any namespace"
    why: "The namespaceSelector narrows the item to namespace shop; it isn't ignored when a podSelector is present."
```

```quiz
question: "web's egress policy allows TCP 5432 to `ipBlock: {cidr: 192.168.20.0/24, except: [192.168.20.100/32]}`. Can web reach orders-db at 192.168.20.100?"
choices:
  - text: "No: except removes that address from the range, and nothing else allows it"
    correct: true
    why: "The peer matches the range minus its exceptions, so 192.168.20.100 is not in it."
  - text: "Yes: the cidr includes the address, and allows win"
    why: "except is part of the same peer; it defines what the peer matches, it isn't a separate deny."
  - text: "Yes: except only applies to ingress"
    why: "ipBlock, with its except list, means the same in a from list and a to list."
```

## Cilium's own policy: identities, layer 7 and explicit deny

**The plain idea.** A doorman who only checks names lets in a delivery driver who then walks anywhere. A doorman who also asks "what are you here to do?" can say: deliveries yes, to the mail room only. Layer 7 policy asks that second question of every request.

**Identities.** Cilium enforces policy by **identity**, a number it derives from a pod's labels, "rather than" from its address; pods with the same labels share one. `cilium-primer` shows the identities and endpoints on a node.

**Why look inside the request at all.** Cilium's authors start from how applications changed. Services that talk over HTTP put many different messages on the same port, so the port number "can no longer be used to differentiate between application traffic for security purposes" ([Cilium: Introduction](https://docs.cilium.io/en/v1.20/overview/intro/)). A port rule that lets the frontend read a price list also lets it delete the price list.

Reading the request closes that gap, and the price is a proxy in the path: the kernel can judge a packet by its addresses, but somebody has to put the packets back together to see a method and a path.

**Cilium's resources.** Cilium 1.20 enforces Kubernetes NetworkPolicy, and adds two CRDs with the same rule language:

| Resource | Scope | Adds to NetworkPolicy |
|---|---|---|
| `CiliumNetworkPolicy` | one namespace | layer 7 rules, DNS names, entities (`world`, `host`, `kube-apiserver`, `cluster`), CIDR sets, explicit deny |
| `CiliumClusterwideNetworkPolicy` | the cluster | the same, plus `nodeSelector` for the node itself |

Rules select pods with `endpointSelector` and allow with `ingress` and `egress`; like NetworkPolicy, allows are a union. Two additions break that model on purpose:

- **Deny.** `ingressDeny` and `egressDeny` "override allow rules", across Cilium's policies and Kubernetes NetworkPolicies. Deny rules work at layers 3 and 4 only: the documentation says you can't deny a URL or an FQDN.
- **Layer 7.** An allow with `toPorts[].rules.http` lists requests by `method`, `path` (each a regular expression), `host` and `headers`. Cilium sends that port's traffic through a node-local **Envoy** proxy, which answers a request that matches no rule with HTTP `403` instead of dropping packets. In `netpol-cilium-l7` you allow `GET` on paths under `/api/`, and a `POST` gets 403 from Envoy, not from `api`.

`policyEnforcementMode` (`default`, `always`, `never`) decides whether pods no policy selects are open. A rule can set `enableDefaultDeny: false`, so it adds an allow (or DNS visibility) without isolating the pod.

**Why the proxy is Envoy.** Envoy is a proxy that began at Lyft. Cilium first had an HTTP proxy of its own and replaced it with Envoy, after extending Envoy to read connection details from Cilium's kernel maps and to forward each connection to its original destination ([Cilium 1.0.0-rc4](https://github.com/cilium/cilium.io/blob/main/src/posts/16-02-2018-cilium-rc4/index.md)). That is how the proxy can stay invisible: neither pod is configured to use it.

<details class="deeper"><summary>Going deeper: where Envoy came from</summary>

Envoy was built at Lyft, by a team led by Matt Klein, while the company moved away from a single large application, and it joined the Cloud Native Computing Foundation (CNCF) in September 2017 ([CNCF, 2017](https://www.cncf.io/blog/2017/09/13/cncf-hosts-envoy/)). Cilium replaced its own HTTP proxy with it in February 2018, shortly before version 1.0 ([Cilium 1.0.0-rc4](https://github.com/cilium/cilium.io/blob/main/src/posts/16-02-2018-cilium-rc4/index.md)).

</details>

**Why a 403 and not silence.** A dropped packet tells the client nothing, so it waits until it gives up. By the time Envoy judges a request, it holds a working connection and can answer on it.

The answer it picks says what happened: in HTTP, 403 means the server "understood the request but refuses to fulfill it" ([RFC 9110 §15.5.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.4)). For you it's a diagnostic gift. A timeout points at a layer 3 or 4 rule, and an instant 403 points at a layer 7 rule or at the application itself.

**What an explicit deny buys, and costs.** It buys a rule that holds whatever anyone else allows. It costs the simplicity of the union: with allows only, you can read policies in any order and add them up, but now one deny elsewhere can cancel the allow in front of you.

```show
title: A GET and a POST meet the same layer 7 rule
text: Step through two requests from web to api with a CiliumNetworkPolicy that allows GET under /api/ only.
simplifies: The node's proxy is drawn as one hop between the pods; the redirect into it, the TCP handshake and the reply bodies are left out. The policy is the netpol-cilium-l7 lab's.
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "shop/web"}
    envoy: {at: [380, 140], kind: server, label: "Envoy on the node"}
    api: {at: [720, 140], kind: host, label: "shop/api :8080"}
  links: [web-envoy, envoy-api]
tables:
  api's rule:
    columns: [method, path]
    rows: [[GET, "/api/.*"]]
simulate:
  - caption: Port 8080 of api has an HTTP rule, so Cilium sends web's connection to the node's Envoy instead of straight to api.
    send: [{from: web, to: envoy, label: "TCP 8080"}]
  - caption: web asks GET /api/items. Envoy matches the method and the path's regular expression, and forwards the request to api.
    send:
      - path: [web, envoy, api]
        label: "GET /api/items"
        pdu: {proto: HTTP request, method: GET, path: /api/items}
    ports: {envoy:api: {text: forwarded, tone: ok}}
  - caption: api answers 200, and Envoy passes the answer back.
    send: [{path: [api, envoy, web], label: "200 OK"}]
  - caption: web sends POST /api/items on the same port. No rule allows POST, so Envoy never forwards it.
    send:
      - from: web
        to: envoy
        label: "POST /api/items"
        pdu: {proto: HTTP request, method: POST, path: /api/items}
    ports: {envoy:api: {text: not forwarded, tone: bad}}
  - caption: Envoy itself answers 403. The TCP connection worked; only the request was refused. api never saw it.
    send: [{from: envoy, to: web, label: "403 Forbidden"}]
    ports: {web:envoy: {text: "403 from proxy", tone: warn}}
```

<details class="deeper"><summary>Going deeper: how Cilium carries a pod's identity between nodes and checks it</summary>

Cilium is built on eBPF (extended Berkeley Packet Filter), small programs the Linux kernel runs on each packet, and eBPF maps, tables those programs read. Two maps do the work of policy:

| Map | Scope | Holds |
|---|---|---|
| IP cache | one per node | every endpoint address in the cluster, local and remote, with its security identity |
| Policy | one per endpoint | the allowed combinations of identity, port and protocol for that one pod |

The agent compiles every policy that selects a pod into that pod's policy map. When a connection arrives, the program on the pod's path looks up the sender's identity with the port and protocol in the map: an entry means allowed.

Nothing in the lookup is an address, which is why a new `web` replica with a new address needs no change to `api`'s map; the documentation says a new pod with known labels "only requires to resolve this identity". Only the IP cache learns the new address.

The receiving node still has to know the sender's identity. In tunnel mode, where Cilium wraps pod traffic between nodes in VXLAN (Virtual Extensible LAN, the default) or Geneve (Generic Network Virtualization Encapsulation), the routing documentation says it uses the encapsulation header "to transfer metadata such as the source security identity", an optimization "to avoid one identity lookup on the remote node". Without a tunnel, the receiving node finds the identity from the source address in its IP cache instead.

You can read both maps on a node, from the Cilium agent's container (as in `netpol-cilium-l7`):

| Command | Shows |
|---|---|
| `cilium-dbg endpoint list` | the node's endpoints, each with its identity, labels and whether policy is enforced in each direction |
| `cilium-dbg bpf ipcache list` | "endpoint IPs (local and remote) and their corresponding security identities" |
| `cilium-dbg bpf policy get --all` | the contents of every endpoint's policy map; `-n` prints identity numbers instead of resolving them |

</details>

```quiz
question: "A team adds an egressDeny for TCP 8080 to api on web, while api-from-web still allows it. What happens to web's GET /api/items?"
choices:
  - text: "It fails: deny rules override allow rules, whichever policy each is in"
    correct: true
    why: "Cilium evaluates deny before allow across CiliumNetworkPolicy, the cluster-wide kind and NetworkPolicy."
  - text: "It works, because the allow is more specific (it names the method and path)"
    why: "Specificity doesn't matter; a layer 3/4 deny that matches wins over any allow."
  - text: "It gets 403 from Envoy"
    why: "403 is the layer 7 answer to an allowed connection with a request no rule matches; a deny drops the connection itself."
```

```quiz
question: "On Cilium, the api pod is replaced, and the new one, with the same labels, gets a new address. Does the CiliumNetworkPolicy that lets web reach api need a change?"
choices:
  - text: "No: the rule names api by its labels, and the new pod gets the same identity"
    correct: true
    why: "Cilium enforces by identity derived from labels, so the policy still applies; only the address-to-identity map learns the new address."
  - text: "Yes: the policy has to be applied again so Cilium learns the new address"
    why: "Policies never name pod addresses; Cilium maps the new address to the existing identity by itself."
  - text: "Yes, if the new pod runs on another node"
    why: "Identities are cluster-wide; the receiving node learns the sender's identity from the tunnel header or its address-to-identity map."
```

## Allowing by name: Cilium's DNS proxy and toFQDNs

**The plain idea.** You tell a new assistant "you may phone the supplier", not "you may phone 555-0100", because the supplier changes numbers. The assistant looks the number up when needed, and you trust the phone book.

**Names and patterns.** An egress rule `toFQDNs` with `matchName: repo.example` names one destination by DNS name. `matchPattern` takes wildcards. `*` matches any characters within one label of the name, never the dot, so `*.cilium.io` matches `sub.cilium.io` but neither `cilium.io` nor `sub.sub.cilium.io`. Cilium 1.20 also has the prefix `**.` for any depth of subdomains: `**.cilium.io` matches `app.cilium.io` and `test.app.cilium.io`, but not `cilium.io` itself. A `*` alone matches every name.

**How Cilium does it.** Cilium can't see a name on a packet, so it has to see the lookup: a second egress rule to the cluster's DNS pods with `rules.dns` sends the pod's DNS queries through the Cilium agent's **DNS proxy**.

The proxy forwards each allowed query, reads the answer, and for its TTL (time to live) allows the addresses in it "in a similar manner to IPs in CIDR based policies". A query the DNS rule doesn't allow gets a `REFUSED` answer.

Cilium "strongly" recommends intercepting only the cluster's own DNS service, because the model trusts the answers.

**Why learn from the pod's own answers.** Cilium ties name rules to the DNS requests and responses that pods really exchange. The announcement of that design, for Cilium 1.4 in February 2019, gives two reasons. A compromised application can reach less, and Cilium no longer has to know every address behind a name, which for a large cloud service can be "hundreds or thousands" ([Cilium 1.4 announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/2019-02-12-cilium-14/index.md)).

The cost is that the lookup has become part of the lock: an address the proxy never saw in an answer, even the right one, is refused. (In 1.20 an answer to any pod the same agent manages counts, not only an answer to this pod.)

**Why only allow, never deny, by name.** Kubernetes' own project for cluster-wide policy reached the same limit when it designed a name selector, and it explains why. The plugin can never be sure it knows every address behind a name.

If the rule is an allow, a missing address means that good traffic is dropped, which is annoying but safe. If the rule is a deny, a missing address means that forbidden traffic gets through ([NPEP-133, "Goals"](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-133-fqdn-egress-selector.md)). It's the fail-safe default again, applied to incomplete information.

| Piece | Job |
|---|---|
| egress to kube-dns, port 53, `rules.dns: [{matchPattern: "*"}]` | let the pod resolve, and route its queries through the proxy |
| egress `toFQDNs: [{matchName: repo.example}]` on port 80 | allow the addresses the proxy learned for that name |
| everything else | dropped, since the pod is isolated for egress |

**When the TTL runs out.** The documentation says "DNS TTLs are respected" and that "live connections are not expired until they terminate". So an open connection to a learned address keeps working after the answer's TTL. A new connection is allowed only to an address the proxy still holds for the name, from an answer it saw.

Each name also has a cap on the addresses kept per pod: above it the oldest expire, but "only if unused by a connection". Two agent options bend the timing: `--tofqdns-min-ttl`, "the minimum time, in seconds, to use DNS data for toFQDNs policies", and `--tofqdns-idle-connection-grace-period`, how long "idle but previously active connections with expired DNS lookups are still considered alive" (default 0s).

The TTL itself belongs to DNS, not to Cilium: it is the time a record "may be cached before it should be discarded" ([RFC 1035 §4.1.3](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.3)). The owner of the name sets it, so the owner also decides how fast an address can move.

Honoring it keeps the firewall's idea of the name as fresh as the pod's. The trouble starts when the two disagree, for example when an application keeps an address in memory long after the record expired, and that is the case the two options exist to soften.

In the labs there is no internet, so `repo.example` and a second name live on the lab's DNS node `ns1`, and CoreDNS, the cluster's own DNS server, forwards the zone `example` to it. In `netpol-cilium-dns-egress` you watch the proxy learn the address and see the second name's traffic dropped. Neither Kubernetes NetworkPolicy nor Calico Open Source has this: Calico's rule reference has no domain field, and Tigera documents DNS policy for its commercial editions.

```show
title: The DNS proxy learns repo.example
text: Step through pod web resolving repo.example and connecting to it, with only toFQDNs repo.example allowed out.
simplifies: CoreDNS forwarding to ns1 is drawn as one DNS hop, the reply's TTL is left out, and the addresses are the netpol-cilium-dns-egress lab's (client on the users' LAN).
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "shop/web"}
    proxy: {at: [330, 40], kind: server, label: "agent's DNS proxy"}
    dns: {at: [620, 40], kind: server, label: "CoreDNS, then ns1"}
    repo: {at: [620, 240], kind: server, label: "repo.example"}
  links: [web-proxy, proxy-dns, web-repo]
tables:
  allowed for web (egress):
    columns: [destination, why]
    rows: [["kube-dns, UDP 53", "DNS rule"]]
simulate:
  - caption: web asks for repo.example. Its egress to the DNS pods has a DNS rule, so the query goes through the agent's proxy.
    send: [{from: web, to: proxy, label: "A? repo.example"}]
  - caption: The DNS rule allows the name, so the proxy forwards the query, and the answer comes back with repo.example's address.
    send: [{from: proxy, to: dns, label: "A? repo.example"}, {from: dns, to: proxy, label: "A 192.168.20.100"}]
  - caption: The proxy hands the answer to web, and allows 192.168.20.100 on port 80 for web, for as long as the answer's TTL.
    send: [{from: proxy, to: web, label: "A 192.168.20.100"}]
    tables: {allowed for web (egress): {set: [["192.168.20.100, TCP 80", "learned for repo.example"]]}}
  - caption: web connects to 192.168.20.100 on port 80, and the connection is allowed.
    send: [{from: web, to: repo, label: "TCP 80"}]
    ports: {web:repo: {text: allowed, tone: ok}}
  - caption: web connects to that address on port 443 instead. The learned address is allowed only on the rule's port 80, so the packet is dropped.
    send: [{from: web, to: repo, label: "TCP 443", drop: "not in policy"}]
    ports: {web:repo: {text: "443 dropped", tone: bad}}
```

```quiz
question: "A CiliumNetworkPolicy allows `toFQDNs: repo.example` on port 80, but has no egress rule to the DNS pods. What happens when web runs `wget http://repo.example/`?"
choices:
  - text: "The lookup itself is dropped, so wget never gets an address; and even with an answer, the proxy never saw it, so nothing would be learned"
    correct: true
    why: "toFQDNs depends on a separate DNS rule; without it, egress to port 53 isn't allowed and the proxy learns no addresses."
  - text: "It works: Cilium resolves repo.example itself when the policy is created"
    why: "Cilium learns addresses only from the DNS answers that pass through its proxy."
  - text: "It works for the TTL of the first answer, then fails"
    why: "There is no first answer: the pod is isolated for egress, and nothing allows its DNS query."
```

```quiz
question: "On Cilium, web has a `toFQDNs` rule for repo.example. Its downloads work for a while, then new connections fail, though the name still resolves. What do you look at first?"
choices:
  - text: "Whether web's lookups still go through the DNS proxy: an address web cached past the TTL, or got from another resolver, isn't in an answer the proxy holds"
    correct: true
    why: "New connections are allowed only to addresses from answers the proxy saw and still holds; an application that reuses an old address, or asks a resolver the proxy doesn't intercept, sends to an address the policy doesn't allow."
  - text: "Whether Cilium cut web's open connections when the TTL ran out"
    why: "Cilium 1.20 doesn't expire live connections; they keep working until they end. The failures are new connections."
  - text: "Whether toFQDNs works only for the first answer's TTL"
    why: "Each answer the proxy sees allows its addresses again for that answer's TTL; a pod that keeps resolving through the proxy keeps working."
```

## Calico's own policy: order, explicit deny and tiers

**The plain idea.** A company's rulebook isn't one list. Head office writes a chapter that comes first, the security team a chapter after it, each department its own chapter last. Within a chapter the rules are numbered, the first rule that decides wins, and a chapter can say "this isn't ours, ask the next chapter".

**Calico's resources.** Calico 3.33 enforces Kubernetes NetworkPolicy and adds `NetworkPolicy` (namespaced) and `GlobalNetworkPolicy` (cluster-wide) in its own group, `projectcalico.org/v3`. Unlike Kubernetes NetworkPolicy, they are ordered and can deny:

- **order**: "Calico applies the policy with the lowest value first."
- **Rule actions**: `Allow` and `Deny` decide at once; `Log` writes a log line and goes on to the next rule; `Pass` skips "the remaining policies in its tier" and goes to the next tier.
- **Tiers**: a `Tier` has an `order` of its own; "Tiers are sorted by their orders, starting from the lowest order (the highest priority)". A tier ends with an implicit deny for every endpoint that one of its policies selects, unless the tier's `defaultAction` is `Pass`. A tier with no policy for a pod is skipped.

Three tiers are built in, with fixed orders:

| Tier | Order | Holds |
|---|---|---|
| `kube-admin` | 1,000 | ClusterNetworkPolicies with `tier: Admin` (default action `Pass`) |
| `default` | 1,000,000 | Kubernetes NetworkPolicies, and Calico policies with no tier |
| `kube-baseline` | 10,000,000 | ClusterNetworkPolicies with `tier: Baseline` (default action `Pass`) |

A security team's own tier, with `order: 300`, say, runs before all three. In `netpol-calico-tiers` you build one: a `GlobalNetworkPolicy` that logs and denies the `dev` namespace's pods to the `shop` namespace.

Felix turns a Log rule into the kernel's `LOG` target, with the prefix `calico-packet:` by default. In the labs the nodes are containers, and the kernel's documentation says only the first network namespace may log packets this way unless `nf_log_all_netns` is set, so no log lines appear there; you read the rule's packet counter on the node instead, which counts every match.

`calico-primer` covers Felix, which writes those rules. Calico Open Source, the edition the labs use, has layer 7 rules only as `http` matches on ingress through Istio's Envoy, which the labs don't install; and no DNS names, as above.

**Why tiers.** An order number alone would put every team's policies in one long numbered list, where anyone who may write a policy may also pick a low number. Tiers split the list by owner.

Calico's documentation describes them as a way to "enforce higher precedence policies that cannot be circumvented by other teams" ([Calico: tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy)), and names two uses: letting privileged users set policy above everyone else's, and "translating hierarchies of physical firewalls directly into Calico policy" ([Calico: Tier](https://docs.tigera.io/calico/latest/reference/resources/tier)). The permission to write in a tier is granted per tier, with Kubernetes' own access control.

**Why a tier ends in a deny.** Calico calls the implicit deny "a safeguard that helps mitigate against unsecured policy" ([Calico: tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy)): if you select a pod and forget a case, the case is closed, not open.

The cost lands on the next team. A tier written only to block one thing also blocks everything it doesn't mention, unless it passes the rest on. When an unrelated flow dies right after a new tier appears, look for the missing Pass first.

```show
title: Three tiers decide one connection
text: Step through a connection from a dev pod to shop/api as it meets a security tier, the default tier and the baseline tier.
simplifies: One connection, one policy per tier; the policy names are the netpol-calico-tiers lab's, the tier orders are Calico 3.33's.
scene:
  type: lanes
  from: "netpol-calico-tiers run, Dec 24 2026: calicoctl get tier, the security.dev-to-shop rules"
  lanes: [{sec: "security (300)"}, {def: "default"}, {base: "kube-baseline"}]
  slots: [{match: "policy that matches"}, {act: action}, {next: then}]
simulate:
  - caption: dev/probe opens a connection to shop/api. The lowest-ordered tier with a policy for api goes first, the security team's tier.
    pins: {now: match}
    mark: {sec.match: {text: "security.dev-to-shop", tone: info}}
  - caption: Its first rule matches the source's namespace dev and says Log, so the packet is logged and counted, and evaluation goes on to the next rule.
    pins: {now: act}
    mark: {sec.act: {text: "Log", tone: warn}}
  - caption: The next rule says Deny. Deny decides at once, so the default and baseline tiers are never asked.
    mark: {sec.act: {text: "Log, then Deny", tone: bad}, sec.next: {text: "dropped", tone: bad}, def.match: {text: "never reached", tone: muted}, base.match: {text: "never reached", tone: muted}}
  - caption: Now web in shop opens the same connection. The security policy's Log and Deny rules match only dev, so its last rule, Pass, matches, and evaluation moves to the next tier.
    pins: {now: next}
    mark: {sec.match: {text: "security.dev-to-shop", tone: info}, sec.act: {text: "Pass", tone: info}, sec.next: {text: "next tier", tone: info}, def.match: null, base.match: null}
  - caption: In the default tier, the team's NetworkPolicy api-from-web allows it. Allow decides; the baseline tier isn't asked.
    mark: {def.match: {text: "api-from-web", tone: ok}, def.act: {text: Allow, tone: ok}, def.next: {text: delivered, tone: ok}}
```

<details class="deeper"><summary>Going deeper: the iptables chains Felix writes for tiers</summary>

Calico has several data planes: iptables, nftables and eBPF. On the iptables one, which the labs use, Felix writes chains whose names start with `cali-`. The names below are from Felix's source (`felix/rules/rule_defs.go`, v3.33.1); `netpol-calico-tiers` shows them in `iptables-save` on w2.

| Chain | Holds |
|---|---|
| `cali-tw-<interface>` | "to workload": every packet going to one pod, by the pod's interface on the node (such as `cali50d8cbfc60a`); the pod's ingress tiers |
| `cali-fw-<interface>` | "from workload": every packet the pod sends; its egress tiers |
| `cali-pi-<id>` | one policy's ingress rules (`pi`: policy inbound) |
| `cali-po-<id>` | one policy's egress rules (`po`: policy outbound) |

Dispatch chains (`cali-to-wl-dispatch`, `cali-from-wl-dispatch`) pick the workload chain by interface name. The verdicts travel in the packet's **mark**, a 32-bit value the kernel keeps with a packet while it is on the node. Felix reserves bits of it for results, among them Accept, Pass and Drop.

A `cali-tw-` chain, as `felix/rules/endpoints.go` builds it:

1. Clear the Accept and Pass bits.
2. For each tier with a policy for this pod, in order: a rule commented "Start of tier <name>" clears the Pass bit. Then, for each policy in order, jump to its `cali-pi-` chain if the Pass bit is still clear, and "Return if policy accepted" if the Accept bit is set.
3. At the end of the tier, if no policy set the Pass bit, drop: "End of tier security. Drop if no policies passed packet". With the tier's `defaultAction: Pass`, Felix writes no drop there, and the next tier is asked.
4. After the last tier, jump to the pod's profiles, which Calico generates for each namespace and service account.

Inside a policy chain, each rule action becomes a mark and a return. Allow sets the Accept bit and returns. Pass sets the Pass bit and returns, so the tier's remaining policies are skipped. Deny sets the Drop bit, and the next rule drops the packet. Log is a `LOG` rule with no mark, so evaluation goes on.

In `netpol-calico-tiers` you read exactly this on w2: `MARK --set-xmark 0x40000/0x40000` then `DROP` on `--mark 0x40000/0x40000` for the Deny, `MARK --set-xmark 0x20000/0x20000` for the Pass, and the end-of-tier drop on `--mark 0x0/0x20000`, packets without the Pass bit. Felix selects these bits from its `iptablesMarkMask` (default `0xffff0000`), so another cluster may show other values.

</details>

```quiz
question: "A security tier has `order: 300` and one policy that selects shop/api with a single rule: Allow from namespace ops. The tier's defaultAction is left out. What happens to a connection from shop/web to api, which the default tier's api-from-web allows?"
choices:
  - text: "It is dropped by the security tier's implicit deny, because a policy there selects api and no rule matched"
    correct: true
    why: "A tier ends with a deny for the endpoints its policies select; without a Pass rule or defaultAction Pass, the default tier is never asked."
  - text: "It is allowed, because Kubernetes NetworkPolicies always run"
    why: "In Calico they run in the default tier, which comes after the security tier; a tier that decides stops evaluation."
  - text: "It is allowed, because the security tier only lists allows"
    why: "Listing only allows doesn't make a tier transparent; its end-of-tier deny applies to what it selects."
```

```quiz
question: "In one tier, policy A (`order: 100`) has a rule Deny from namespace dev, and policy B (`order: 200`) has a rule Allow from namespace dev. Both select shop/api. What happens to dev/probe's connection to api?"
choices:
  - text: "It is dropped: Calico applies the lowest order first, and Deny decides at once"
    correct: true
    why: "Policy A runs before B; its Deny ends evaluation, so B's Allow is never reached."
  - text: "It is allowed, because allows are a union, as in Kubernetes NetworkPolicy"
    why: "Calico's own policies are ordered; the first Allow or Deny that matches decides."
  - text: "It is allowed, because the higher order wins"
    why: "Lower order means higher priority in Calico: order 100 is asked before order 200."
```

## Cluster-wide policy: ClusterNetworkPolicy

**The plain idea.** Building security's rules come in two kinds: "never, whatever the tenant says", such as no access to the server room, and "unless the tenant says otherwise", such as doors locked at night. The first kind runs before the tenants' own rules, the second after.

**What it is.** ClusterNetworkPolicy comes from the Network Policy API project, a subproject of Kubernetes' SIG Network. It is one cluster-scoped object with a tier, Admin or Baseline. It replaced two earlier resources, AdminNetworkPolicy (ANP) and BaselineAdminNetworkPolicy (BANP), which older guides still show; the fold below translates between them.

**Why not simply extend NetworkPolicy.** A second version of NetworkPolicy was considered and rejected. The existing object was introduced "solely to satisfy a developers intent", the proposal says, and it lives in one namespace, while an administrator's rules cover the cluster ([KEP-2091, "Alternatives"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).

Before the new API, an administrator had to copy a policy into every namespace, where its owner could edit or delete it, and had no way to cover a namespace that didn't exist yet ([Network Policy API blog, 2024](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/)). A cluster-wide object that selects namespaces by label solves both: a namespace created tomorrow with the right label is covered from the start.

**Status in December 2026.** Release v0.2.0 (April 2026) introduced the v1alpha2 resource. Release v0.3.0 (November 2026) graduated it to `v1beta1` with "identical" schemas, still serving v1alpha2. The pinned engines ship v1alpha2: Calico 3.33.1's manifest carries the v0.2.0 standard-channel CRD, and Cilium supports it "starting with v1.20", behind `--enable-k8s-cluster-network-policy`, with its CRD installed from the project.

**How it is evaluated.** The order is fixed: the Admin tier, then every NetworkPolicy (for Cilium, also its own policies; for Calico, the default tier), then the Baseline tier. Within a tier, `priority` 0–1000 runs lowest first. A rule's action is one of three:

| Action | Effect |
|---|---|
| `Accept` | allowed; no further ClusterNetworkPolicy or NetworkPolicy rules are processed |
| `Deny` | dropped; nothing after it is processed |
| `Pass` | skip the rest of this tier, go to the next |

`subject` picks pods by `namespaces` or by `pods` (namespace and pod selectors); ingress peers are namespaces or pods, and egress peers may also be `networks` (CIDRs, 25 at most). Domain names and nodes as egress peers are in the experimental channel only.

An Admin `Deny` is the guarantee: no namespace's NetworkPolicy can open it. A Baseline `Deny` from all namespaces is a default deny that teams can override with their own allows. Because Admin rules can't be overridden, Cilium's documentation asks for care when moving rules from its own cluster-wide policy into the Admin tier. In `netpol-calico-cluster` you write both kinds.

**Why these rules don't isolate.** Here the platform layer breaks with NetworkPolicy on purpose. Selecting a pod closes nothing; each rule means only what it says. The administrator can therefore write one Deny without having to list everything else every team needs. Pass is the matching courtesy in the other direction: it hands chosen traffic to the namespace's owner, past any lower rule in the tier ([KEP-2091, "Actions"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy)).

The proposal is also open about the cost. The policies in the two pods' namespaces used to be enough to explain a verdict; with a layer above them, a developer may see a correct policy that has no effect and have no permission to read the rule that beat it.

```show
title: Admin, NetworkPolicy, Baseline
text: Step through three connections into the pay namespace with an Admin Deny, an Admin Pass and a Baseline Deny in place.
simplifies: Three source pods, one destination; the policy names and namespaces are the netpol-calico-cluster lab's.
stage:
  nodes:
    dev: {at: [40, 30], kind: host, label: "dev/probe"}
    shop: {at: [40, 140], kind: host, label: "shop/api"}
    mon: {at: [40, 250], kind: host, label: "ops/monitor"}
    ledger: {at: [480, 140], kind: host, label: "pay/ledger"}
  links: [dev-ledger, shop-ledger, mon-ledger]
tables:
  rules into pay:
    columns: [tier, rule]
    rows: [["Admin, priority 10", "Deny from dev"], ["Admin, priority 20", "Pass from ops"], ["NetworkPolicy", "pay allows ops and dev"], [Baseline, "Deny from all namespaces"]]
simulate:
  - caption: dev/probe connects. The Admin tier goes first, and its priority-10 rule denies dev. pay's own NetworkPolicy allows dev, but it is never asked.
    send: [{from: dev, to: ledger, label: "TCP 8080", drop: "Admin Deny"}]
    ports: {ledger:dev: {text: "Admin Deny", tone: bad}}
  - caption: ops/monitor connects. The Admin priority-20 rule says Pass for ops, so evaluation skips to the NetworkPolicy tier, where pay's policy allows ops.
    send: [{from: mon, to: ledger, label: "TCP 8080"}]
    ports: {ledger:mon: {text: "Pass, then allowed", tone: ok}}
  - caption: shop/api connects. No Admin rule matches, and no NetworkPolicy selects pay for shop, so evaluation reaches the Baseline tier, which denies.
    send: [{from: shop, to: ledger, label: "TCP 8080", drop: "Baseline Deny"}]
    ports: {ledger:shop: {text: "Baseline Deny", tone: bad}}
  - caption: The pay team adds an allow for shop/api to its NetworkPolicy. That tier comes before Baseline, so shop/api gets in; dev/probe still can't.
    tables: {rules into pay: {set: [["NetworkPolicy", "pay allows ops, dev and shop"]]}}
    send: [{from: shop, to: ledger, label: "TCP 8080"}, {from: dev, to: ledger, label: "TCP 8080", drop: "Admin Deny"}]
    ports: {ledger:shop: {text: "team allow wins", tone: ok}}
```

<details class="deeper"><summary>Going deeper: from AdminNetworkPolicy to ClusterNetworkPolicy v1beta1</summary>

Guides and blog posts from before 2026 show the older API, so it helps to know what changed. The Network Policy API project's releases on GitHub record it:

| Release | Date | API | What changed |
|---|---|---|---|
| v0.1.x | 2023–2025 | `v1alpha1` | two resources: AdminNetworkPolicy (ANP) and BaselineAdminNetworkPolicy (BANP) |
| v0.2.0 | 21 April 2026 | `v1alpha2` | one resource, ClusterNetworkPolicy, with a `tier` field (Admin or Baseline) "to control policy precedence"; the `Allow` action renamed `Accept`; `ports` replaced by `protocols`; at most 25 rules and peers instead of 100 |
| v0.3.0 | 6 November 2026 | `v1beta1` | ClusterNetworkPolicy graduated; `v1beta1` is the storage version, served alongside `v1alpha2` |

**The merger.** NPEP-285, one of the project's numbered enhancement proposals, combined the two resources. An ANP becomes a ClusterNetworkPolicy with `tier: Admin`; the BANP becomes one with `tier: Baseline`. The order of evaluation (Admin, NetworkPolicy, Baseline) stayed the same.

**Why there were two resources, and now one.** The baseline resource was a single object per cluster, because at first nobody had a use case for more than one. Feedback brought the use cases, and keeping two almost identical resources "adds more burden than value" ([Network Policy API blog, 2025](https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/)).

The name changed as well. "Admin" named a person, and nothing stops a developer with the right permissions from writing one, so the project moved to a name for the scope: cluster ([NPEP-285](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-285-combine-crds.md)).

The authors looked at a shorter way, one number line with NetworkPolicy at zero, Admin rules below it and Baseline rules above. They dropped it because negative numbers are harder to explain, and because Pass would have become very hard to describe. Pass kept its name after a search for a better one: no candidate was explicit enough, and the group settled for people "being slightly confused and reading the docs" ([NPEP-285](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-285-combine-crds.md)).

**Ports to protocols.** NPEP-187 replaced `ports` with `protocols`, which "provides explicit per-protocol matching for TCP, UDP, and SCTP with clearer semantics" (SCTP: Stream Control Transmission Protocol). An ANP manifest from an older guide is rewritten in three places: the kind and `tier`, `Allow` to `Accept`, and its ports as `protocols`.

The reason was room to grow. A field called ports can only hold protocols that have ports, and the most requested addition, the Internet Control Message Protocol (ICMP) behind ping, has none. The proposal adds no new protocol itself; it changes the shape so that one can be added later ([NPEP-187](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-187-ports-and-protocols.md)).

**v1alpha2 to v1beta1.** The v0.3.0 notes say the two schemas "are identical, so no conversion webhook is required", and existing `v1alpha2` objects can be read and written through `v1beta1`. Deprecation of `v1alpha2` "is deferred to a future release". The engines the labs pin ship `v1alpha2` (above), so the labs' manifests use it.

</details>

```quiz
question: "The platform team wants every namespace closed by default, but each team must be able to open its own flows without asking. Which ClusterNetworkPolicy fits?"
choices:
  - text: "tier: Baseline, subject all namespaces, ingress Deny from all namespaces"
    correct: true
    why: "Baseline runs after NetworkPolicy, so a team's allow is processed first and wins; what no team allows falls through to the Deny."
  - text: "tier: Admin, the same Deny"
    why: "An Admin Deny runs before NetworkPolicy and ends evaluation, so no team could open anything."
  - text: "tier: Admin with Pass from all namespaces"
    why: "Pass only hands evaluation to NetworkPolicy; with nothing denying at the end, unselected pods stay open."
```

```quiz
question: "Why does ClusterNetworkPolicy have both an Admin and a Baseline tier, instead of one cluster-wide tier?"
choices:
  - text: "Cluster rules come in two kinds: guarantees no team may undo, which run before NetworkPolicy, and defaults teams may override, which run after it"
    correct: true
    why: "Admin decides before any team's policy; Baseline only decides what no team's policy did. Pass lets an Admin rule hand a decision to the teams on purpose."
  - text: "Admin is for ingress and Baseline for egress"
    why: "Both tiers have ingress and egress rules; the tier sets when a rule is evaluated, not its direction."
  - text: "Baseline rules are only logged, not enforced"
    why: "A Baseline Deny drops traffic like any other; it just comes last, after NetworkPolicy."
```

## hostNetwork pods and the nodes themselves

**The plain idea.** Locks on the office doors do nothing for the lobby. A pod with `hostNetwork: true` doesn't get its own network namespace: it uses the node's interfaces and address, so to the network it is the node. Protecting it means protecting the node, and NetworkPolicy was never built for that.

**What NetworkPolicy says.** The Kubernetes documentation says NetworkPolicy behavior for `hostNetwork` pods "is undefined", but limited to two possibilities. Either the plugin can tell such a pod's traffic apart and applies policy to it like any pod, or it can't, ignores `hostNetwork` pods when matching `podSelector` and `namespaceSelector`, and treats their traffic like any other traffic to or from the node's address.

The second, it says, "is the most common implementation". Because these pods have the node's address, "you can allow traffic from a `hostNetwork` Pod using an `ipBlock` rule". And as the NetworkPolicy section's table says, traffic between a pod and its own node is always allowed. Nodes need their own firewall, and each plugin has one.

**Calico: host endpoints.** A `HostEndpoint` puts an interface of a node under Calico policy: `interfaceName: eth1` names one interface, `interfaceName: "*"` all of them. It carries labels, so a `GlobalNetworkPolicy` selects it like a pod, and `expectedIPs` lists the node's addresses, without which "security rules that use labels will fail to match this endpoint".

The moment a host endpoint exists, Calico's default for it is deny, except **failsafe** ports that keep the node reachable whatever the policy says. By default those are inbound TCP 22 (Secure Shell, SSH), UDP 68 (Dynamic Host Configuration Protocol, DHCP), TCP 179 (Border Gateway Protocol, BGP), 2379, 2380, 5473, 6443, 6666 and 6667, set by Felix's `failsafeInboundHostPorts` and `failsafeOutboundHostPorts`.

**Two fields for nodes only.** `applyOnForward: true` applies a policy to traffic the node forwards, not only to traffic the node itself sends or receives; traffic forwarded through an all-interfaces host endpoint "is not denied by default".

`preDNAT: true` applies it before destination network address translation (DNAT). That matters for a NodePort Service: kube-proxy, which carries out Services on each node, rewrites a request to the node's port into a request to a pod, so a rule on who may use the node port has to run before that rewrite. Calico's guide does it with `preDNAT: true` and `applyOnForward: true`, ingress only. In `netpol-calico-cluster` a Part protects a node port with a HostEndpoint.

**Why the failsafe ports exist.** They are there for your own mistakes. A pod's bad policy cuts off one application; a node's bad policy can cut off the very connection you'd use to repair it. Calico keeps those ports open "to avoid completely cutting off a host via incorrect or malformed policy" ([Calico: failsafe rules](https://docs.tigera.io/calico/latest/reference/host-endpoints/failsafe)). The trade-off is worth writing down in a security review: those ports answer whatever your policy says, until you change the lists.

**Why a node always reaches its own pods.** Both the Kubernetes rule and Calico's allow it, and Calico gives two reasons. The health checks of the kubelet, Kubernetes' agent on each node, come from the node, and would fail otherwise. And processes on the node are often privileged enough to override the policy anyway, so blocking them would promise a protection that isn't there ([Calico: protect hosts](https://docs.tigera.io/calico/latest/network-policy/hosts/protect-hosts)).

The consequence is that a break-in on a node is a break-in next to every pod it runs, which is why the node deserves rules of its own.

**Cilium: the host firewall.** Cilium enforces policy on nodes when its host firewall is on (`hostFirewall.enabled=true` in Helm, `--enable-host-firewall` on the agent). Host policies are `CiliumClusterwideNetworkPolicy` objects with a `nodeSelector`, which "match on node labels", and they cover the host's network namespace, `hostNetwork` pods included. The documentation advises starting in audit mode and warns that "it is possible to create a policy that drops all access to nodes".

**Naming nodes from a pod's policy.** On Cilium, "by default, CIDR-based selectors do not match in-cluster entities (pods or nodes)", so an egress rule to a node's address in `toCIDR` doesn't match. Use the entities: `host` for the pod's own node, `remote-node` for every other node, `kube-apiserver` for the API server, which Cilium recommends over a rule to the `kubernetes` Service.

```show
title: A default deny that a hostNetwork pod walks past
text: Step through connections to a pod and to a port on w1 itself, first under NetworkPolicy, then with a Calico host endpoint.
simplifies: One worker; the addresses are the netpol labs', TCP 9100 stands for any port a hostNetwork pod listens on, and the host endpoint covers w1's eth1 only.
stage:
  nodes:
    client: {at: [40, 40], kind: host, label: "client 192.168.20.100"}
    cp: {at: [40, 260], kind: server, label: "cp 192.168.1.10"}
    w1: {at: [440, 150], kind: server, label: "w1 192.168.1.11"}
    web: {at: [840, 150], kind: host, label: "shop/web"}
  links: [client-w1, cp-w1, w1-web]
tables:
  what protects w1:
    columns: [object, effect]
    rows: [["default deny in shop", "selects every pod in shop"]]
simulate:
  - caption: shop has a default deny for ingress. client's connection to web, an ordinary pod, is dropped before web.
    send: [{path: [client, w1, web], label: "TCP 8080", drop: "no allow"}]
    ports: {web:w1: {text: denied, tone: bad}}
  - caption: A hostNetwork pod in shop listens on w1's own address, TCP 9100. In the most common implementation the plugin can't tell its traffic from the node's, so the default deny doesn't apply, and client connects.
    send: [{from: client, to: w1, label: "TCP 9100"}]
    ports: {w1:client: {text: "9100 open", tone: warn}}
  - caption: A Calico HostEndpoint for w1's eth1, with no policy yet. Traffic to the node is denied by default; SSH on TCP 22 still gets in, because it is a failsafe port.
    send: [{from: client, to: w1, label: "TCP 9100", drop: "host endpoint"}, {from: client, to: w1, label: "TCP 22"}]
    ports: {w1:client: {text: "22 failsafe only", tone: warn}}
    tables: {what protects w1: {set: [["HostEndpoint w1-eth1", "deny, except failsafe ports"]]}}
  - caption: A GlobalNetworkPolicy that selects the host endpoint's labels allows TCP 9100 from cp's address only. cp connects; client is still dropped.
    send: [{from: cp, to: w1, label: "TCP 9100"}, {from: client, to: w1, label: "TCP 9100", drop: "no allow"}]
    ports: {w1:cp: {text: allowed, tone: ok}, w1:client: {text: "9100 denied", tone: bad}}
    tables: {what protects w1: {set: [["GlobalNetworkPolicy", "TCP 9100 from cp only"]]}}
  - caption: The node is now protected by a rule written for nodes. On Cilium the same intent is a CiliumClusterwideNetworkPolicy with a nodeSelector, with the host firewall on.
```

```quiz
question: "A NetworkPolicy in namespace monitoring selects the node-exporter pods, which run with `hostNetwork: true`, and allows ingress only from namespace ops. The plugin uses the most common implementation. Who can reach the exporters?"
choices:
  - text: "Whoever the node itself accepts: the policy doesn't apply to hostNetwork pods, so it needs a host endpoint or the host firewall"
    correct: true
    why: "The plugin can't tell those pods' traffic from the node's, so it ignores them when matching selectors; their port is a port on the node."
  - text: "Only pods in ops"
    why: "That would need a plugin that tells hostNetwork pod traffic apart, which the documentation says is not the common case."
  - text: "Nobody, because the policy isolates them and the node is not in ops"
    why: "A policy can only isolate pods the plugin matches; and traffic from the pod's own node is always allowed anyway."
```

```quiz
question: "On Cilium, an egress CiliumNetworkPolicy for ops/monitor allows `toCIDR: 192.168.1.11/32` on TCP 9100, to scrape w1. The connections are dropped. Why?"
choices:
  - text: "By default CIDR rules don't match in-cluster entities such as nodes; name the node with the host or remote-node entity"
    correct: true
    why: "Cilium knows w1's address belongs to a node, and CIDR selectors skip nodes unless --policy-cidr-match-mode includes nodes."
  - text: "A /32 is too narrow for toCIDR"
    why: "A single address is a valid CIDR; the issue is what kind of endpoint the address belongs to."
  - text: "Egress rules can't name ports on nodes"
    why: "They can, with toEntities and toPorts; only the CIDR form doesn't match node addresses by default."
```

## Testing a policy: who reaches whom

**The plain idea.** A fire marshal doesn't approve a building from its floor plan. She walks the exits, and she pushes on the doors that must stay locked. A policy is the floor plan; the test is the walk, and it has to try both kinds of door.

**Write the matrix first.** Before you apply a policy, write down every sender, receiver and port it should affect, each with the answer you expect: `ok` or `no`. Put in both what must work (web to api on 8080) and what must stay refused (probe to api, web to ledger).

A test of only the allowed flows passes when the policy allows too much: deleting the default deny passes it too. Writing the expectation first also stops you reading a result and deciding afterwards that it was expected.

**Test with new connections.** The Kubernetes documentation says whether a policy change affects an existing connection is "implementation defined", and recommends not changing policies, pods or namespaces in ways that affect open connections. kube-router, for one, accepts packets of established connections before it looks at policy. So an open session or a connection pool can keep working after a change that should have cut it. Each test opens a fresh connection.

**Give a new policy a moment.** Enforcement is eventual. With a conformant plugin, the documentation says, a new pod is isolated before its containers start, but the allows may land after the isolation, so in the worst case a fresh pod "may have no network connectivity at all when it is first started" ([Kubernetes: Network Policies, "Pod lifecycle"](https://kubernetes.io/docs/concepts/services-networking/network-policies/#pod-lifecycle)).

The order is the safe one, closed first and opened second. For a test it means that a refusal in the first seconds of a pod's life proves nothing; ask again.

**Test names and addresses separately.** A request to `http://api.shop:8080/` is two flows: a DNS lookup to CoreDNS on UDP port 53, then the TCP connection to the address it returns. An egress default deny breaks the first one, and the error then looks like a bad name. One line that only resolves the name and another that connects tell you which flow broke.

**The labs' helper.** Every PYITE netpol lab installs `netpol-matrix` on cp, and the checks and the **Tests** tab use it. It reads lines of three fields and tries each connection once, in order. You run it in `netpol-calico-zero-trust`, for example:

```text
printf '%s\n' "shop/web http://api.shop:8080/api/items web>api" \
              "dev/probe http://api.shop:8080/api/items probe>api" | netpol-matrix
```

| Part | Means |
|---|---|
| `printf '%s\n' …` | print each quoted argument on its own line, one test per line |
| `shop/web` | the sender, as `namespace/pod`; the helper runs the attempt inside that pod with `kubectl exec` |
| `http://…` | the receiver: an HTTP request with wget, 2 seconds to answer; `tcp://host:port` uses nc, 2 seconds, and counts as ok only when the server sends something back; `dns:name` resolves the name with nslookup |
| `web>api` | the label printed with the result |

It prints `web>api=ok` or `web>api=no`, one line per test, or `web>api=err:` and the first error line when the test itself couldn't run (a missing pod, say), so a broken test never reads as a refusal. A `no` says the client ran and its attempt failed within its time or was refused; it doesn't say which layer refused it. That is what the engines' own views are for:

| Engine | Command | Shows |
|---|---|---|
| Calico | `calicoctl get globalnetworkpolicy -o wide` | the cluster-wide policies; `-o wide` is the table with "additional columns" |
| Calico | `iptables-save -c` on the receiver's node | the rules Felix wrote, with packet counters (`netpol-calico-tiers`) |
| Cilium | `cilium-dbg endpoint list` in the agent | each endpoint's identity and whether policy is enforced; `cilium-dbg policy get` still prints the policy, but the 1.20 command reference marks it deprecated |
| Cilium | `hubble observe --verdict DROPPED` | from Hubble, Cilium's flow observer: the flows the agent dropped, with the reason; `--pod` or `--to-pod` narrows it to one pod |

**You're in good company.** The Kubernetes project tests network plugins the same way. In 2020 a group in SIG Network found that plugins implemented policy in subtly different ways, and built tests that try every pair in a grid of nine pods, 81 connections, first with no policy and then after each change, and compare the result with an expected table ([Kubernetes blog, 2021](https://kubernetes.io/blog/2021/04/20/defining-networkpolicy-conformance-cni-providers/)).

The run without a policy is worth copying: it proves that a later refusal comes from the policy and not from a broken pod.

**Why nothing tells you a policy failed.** A NetworkPolicy has no status to read. A proposal would have added one, so that a plugin could report that it couldn't handle a rule, such as a port range it didn't know. It was withdrawn in January 2023 ([KEP-2943](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2943-networkpolicy-status)). So a stored policy means only that Kubernetes accepted its form, and the walk through the building is still the only proof.

**Before the cluster: Policy Assistant.** The Network Policy API project publishes `policy-assistant`, first released as `v0.0.1-policy-assistant` in November 2024. Its release notes call it "a static analysis tool which can simulate policy verdicts for traffic", reading policies and pods from files or from a cluster, so you can run your matrix against the YAML before applying it.

Its modes are `explain` (a table of all your policies), `probe` (a simulated who-reaches-whom grid) and `walkthrough` (which policy decided each flow, and why). That release supports NetworkPolicy and the older ANP and BANP, not ClusterNetworkPolicy or Calico's and Cilium's own resources.

It simulates the API's rules, not your engine, so it adds to the matrix on the real cluster; it doesn't replace it. The labs don't install it.

```show
title: A matrix that catches a policy that allows too much
text: Step through four matrix lines, written before the change, as the helper runs them one by one.
simplifies: The pods and names are the netpol labs'; the helper's kubectl exec into each sender, and the replies, are left out.
stage:
  nodes:
    web: {at: [40, 80], kind: host, label: "shop/web"}
    probe: {at: [40, 260], kind: host, label: "dev/probe"}
    dns: {at: [460, 0], kind: server, label: "CoreDNS"}
    api: {at: [460, 140], kind: host, label: "shop/api"}
    ledger: {at: [460, 280], kind: host, label: "pay/ledger"}
  links: [web-dns, web-api, probe-api, probe-ledger]
tables:
  matrix:
    columns: [line, expected, result]
    rows: [["web>dns", ok, "-"], ["web>api", ok, "-"], ["probe>api", "no", "-"], ["probe>ledger", "no", "-"]]
simulate:
  - caption: web resolves api.shop.svc.cluster.local. The lookup is a flow of its own, to CoreDNS, so it gets its own line, and it passes.
    send: [{from: web, to: dns, label: "A? api.shop"}]
    tables: {matrix: {set: [["web>dns", ok, ok]]}}
  - caption: web opens a new connection to api on 8080, and gets its answer. ok, as expected.
    send: [{from: web, to: api, label: "TCP 8080"}]
    ports: {api:web: {text: ok, tone: ok}}
    tables: {matrix: {set: [["web>api", ok, ok]]}}
  - caption: probe opens a new connection to api, and it is refused, as expected. A matrix with only the first two lines would pass with no policy at all.
    send: [{from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:probe: {text: "no", tone: ok}}
    tables: {matrix: {set: [["probe>api", "no", "no"]]}}
  - caption: probe reaches ledger, which must stay refused. The change allows too much, and only a line that expects no could show it.
    send: [{from: probe, to: ledger, label: "TCP 8080"}]
    ports: {ledger:probe: {text: "ok: wrong", tone: bad}}
    tables: {matrix: {set: [["probe>ledger", "no", "ok (fails)"]]}}
  - caption: The change isn't done until every line matches its expectation. Then the engine's own view says which layer let probe into ledger.
```

```quiz
question: "The ticket says only web may reach api. Your matrix has one line, `shop/web http://api.shop:8080/ web>api`, and it prints `web>api=ok`. Why isn't that enough?"
choices:
  - text: "A policy that allows everything, or no policy at all, also passes it; the matrix needs lines that must stay refused"
    correct: true
    why: "An allowed line proves something works, not that anything else is closed. Lines such as dev/probe to api =no test the other half."
  - text: "netpol-matrix only tests DNS"
    why: "It tests HTTP, TCP or DNS, by the destination's form; this line is an HTTP request."
  - text: "The line must also be run from api"
    why: "The ticket is about connections into api; running from api tests api's egress, a different question."
```

```quiz
question: "You remove the policy that allowed probe to reach api, and the session you opened from probe before the change keeps working. What do you conclude?"
choices:
  - text: "Nothing yet: whether a change affects an open connection is implementation defined, so test with a new connection"
    correct: true
    why: "The Kubernetes documentation leaves open connections to the engine; a new connection is the one the change must refuse."
  - text: "The change didn't take effect"
    why: "It may have: engines that accept packets of established connections keep an open session alive while refusing new ones."
  - text: "The engine ignores policy removals"
    why: "Removing an allow is enforced for new connections; the open session only shows how the engine treats existing ones."
```

## kube-router, Calico and Cilium side by side

**The plain idea.** One lock standard, three locksmiths. All three honor Kubernetes NetworkPolicy, so the same policy gives the same answer on each. They build the lock differently underneath, and two of them sell locks the standard doesn't describe.

| | kube-router (k3s's built-in engine) | Calico 3.33 | Cilium 1.20 |
|---|---|---|---|
| Enforces | Kubernetes NetworkPolicy only | NetworkPolicy, ClusterNetworkPolicy, and its own namespaced and global policies with `order`, `Deny`, `Log`, `Pass`, tiers and host endpoints | NetworkPolicy, ClusterNetworkPolicy (behind a flag), CiliumNetworkPolicy and CiliumClusterwideNetworkPolicy with identities, entities, explicit deny, HTTP and DNS rules, `toFQDNs` and the host firewall |
| Layer 7 | none | `http` matches on ingress, through Istio's Envoy | HTTP and DNS rules, through the node's Envoy and the agent's DNS proxy |
| Finds the sender by | address, in ipsets | address (on iptables, in IP sets) | identity, from the tunnel header or the IP cache |
| Data path | iptables, ipset and conntrack | iptables, nftables or eBPF | eBPF |
| In the labs | `platform-kubernetes-network-policy` | the `netpol-calico` series and `netpol-troubleshooting` | the `netpol-cilium` series |

**One engine per cluster.** k3s starts its kube-router controller by default. To install another plugin, k3s is started with `--flannel-backend=none`, which leaves out flannel, k3s's own network, so you can "install your CNI of choice" (Container Network Interface, CNI, the standard for network plugins). The k3s documentation adds: "Most CNI plugins come with their own network policy engine, so it is recommended to set `--disable-network-policy` as well to avoid conflicts".

The labs' `cp.sh` scripts do both, `--flannel-backend=none --disable-network-policy`, so Calico or Cilium is the only engine. "Additive" holds within one engine: two engines each write their own rules for the same pods, and a packet that either one drops is dropped.

**Why Kubernetes doesn't ship an engine.** The original proposal defines the object and leaves "the implementation of that policy at the network layer" to the networking solution ([design proposal, "Abstract"](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md)). It buys the freedom you see in the table: iptables, nftables and eBPF behind one API.

It costs certainty at the edges, since some plugins have implemented only part of the API and others more than all of it ([Kubernetes blog, 2021](https://kubernetes.io/blog/2021/04/20/defining-networkpolicy-conformance-cni-providers/)). A policy that uses only common fields moves between clusters. One that uses a new field needs checking on each engine.

```show
title: Three engines check the same connection
text: Step through web on w1 opening TCP 8080 to api on w2, under the same NetworkPolicy api-from-web, as each engine checks api's ingress.
simplifies: The ingress check on api's node only; egress, the tunnel or routes between the nodes, and the chains' exact names are left out.
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "shop/web"}
    w1: {at: [300, 140], kind: server, label: "w1"}
    w2: {at: [560, 140], kind: server, label: "w2"}
    api: {at: [820, 140], kind: host, label: "shop/api :8080"}
  links: [web-w1, w1-w2, w2-api]
tables:
  on w2, before api:
    columns: [engine, finds web by, then]
    rows: [["(all)", "-", "-"]]
simulate:
  - caption: web on w1 opens TCP 8080 to api on w2. Every engine checks api's ingress on w2, the node api runs on.
    send: [{path: [web, w1, w2], label: "TCP 8080"}]
  - caption: kube-router sends the packet to api's own firewall chain; a policy chain matches web's address in the ipset of pods that api-from-web's selector picks.
    tables: {"on w2, before api": {set: [[kube-router, "address in an ipset", "policy chain accepts"]], del: ["(all)"]}}
  - caption: Calico's cali-tw chain for api walks the tiers; api-from-web's policy chain matches web's address in an IP set and sets the Accept bit.
    tables: {"on w2, before api": {set: [[Calico, "address in an IP set", "Accept bit, return"]]}}
  - caption: Cilium, in tunnel mode, reads web's identity from the tunnel header and finds identity, TCP and port 8080 in api's policy map.
    tables: {"on w2, before api": {set: [[Cilium, "identity", "entry in policy map"]]}}
  - caption: All three deliver the connection, because the NetworkPolicy is the same. They differ in how they find who web is, by address or by identity, and in what they can say beyond the standard.
    send: [{from: w2, to: api, label: "TCP 8080"}]
    ports: {api:w2: {text: allowed, tone: ok}}
```

```quiz
question: "Your cluster runs k3s with only its built-in kube-router engine. Which requirement can't it meet on its own?"
choices:
  - text: "dev pods must never reach pay, whatever pay's team writes"
    correct: true
    why: "That needs a rule that overrides a team's allow: a ClusterNetworkPolicy Admin Deny, or a plugin's own deny. kube-router enforces NetworkPolicy only, and NetworkPolicy has no deny."
  - text: "only web may reach api on TCP 8080"
    why: "A default deny and one allow policy in shop say exactly that, and kube-router enforces both."
  - text: "every pod in shop is closed by default"
    why: "A NetworkPolicy with `podSelector: {}` and no allows does it, in any engine that enforces NetworkPolicy."
```

```quiz
question: "Calico was installed on k3s with `--flannel-backend=none`, but k3s's policy controller was left on. Why fix that, if NetworkPolicies are additive?"
choices:
  - text: "Additive holds within one engine; two engines each enforce the policies, so a packet must pass both, and the k3s documentation recommends `--disable-network-policy` to avoid conflicts"
    correct: true
    why: "Each engine writes its own rules for the same pods. Turning k3s's controller off later also leaves its old rules on each node until they are removed."
  - text: "There is nothing to fix: the two engines merge their rules"
    why: "They don't share rules; each writes its own into the node's data path."
  - text: "Calico's own policy stops working while kube-router runs"
    why: "Nothing says Calico stops; the problem is two independent sets of rules for the same traffic."
```

## Choosing the layer for a rule

**The plain idea.** Write each rule where its owner can maintain it and where nobody who shouldn't can undo it.

| The rule | Its owner | The layer |
|---|---|---|
| "web may call api on 8080" | the application team | NetworkPolicy in `shop` |
| "only GET under `/api/`", "may reach `repo.example`" | the application team | Cilium's own policy (no Calico Open Source equivalent) |
| "dev never reaches pay, and we see every attempt" | security | ClusterNetworkPolicy Admin `Deny`; or a Calico tier with `Log` and `Deny` |
| "closed unless a team opens it" | the platform team | ClusterNetworkPolicy Baseline `Deny` |

This is microsegmentation, the same idea as in `security-segmentation-microsegmentation`: policy by label instead of by address, enforced at every workload. Two cautions carry over from there. A policy object is not a rule until an engine enforces it, so test the matrix of who reaches whom, never only the YAML. And when a policy change meets an open connection, the documentation calls it "implementation defined" whether the connection is cut, so test with new connections, as the testing section above lays out.

```show
title: One request walks the layers
text: Step through a POST from shop/web to pay/ledger on a Cilium cluster with all three layers in place, until one layer decides.
simplifies: One request; the policies are the netpol labs', and each layer is drawn as one hop of a path that is really one node's data path.
stage:
  nodes:
    web: {at: [40, 140], kind: host, label: "shop/web"}
    adm: {at: [250, 40], kind: server, label: "Admin tier"}
    np: {at: [480, 40], kind: server, label: "NetworkPolicy tier"}
    l7: {at: [710, 40], kind: server, label: "Envoy, layer 7"}
    led: {at: [940, 140], kind: host, label: "pay/ledger"}
  links: [web-adm, adm-np, np-l7, l7-led]
simulate:
  - caption: The Admin tier has no rule for shop to pay, so it makes no decision.
    send: [{from: web, to: adm, label: "TCP 8080"}]
    ports: {adm:np: {text: no match, tone: muted}}
  - caption: pay's NetworkPolicy allows shop/web on 8080, so the connection is allowed, and the Baseline tier is never asked.
    send: [{from: adm, to: np, label: "TCP 8080"}]
    ports: {np:l7: {text: allowed, tone: ok}}
  - caption: Port 8080 has an HTTP rule that allows GET only, so Envoy reads the request, a POST.
    send: [{from: np, to: l7, label: "POST /api/entries"}]
  - caption: No rule allows POST, so Envoy answers 403, and the request never reaches pay/ledger. The last layer decided.
    send: [{from: l7, to: led, label: "POST /api/entries", drop: "HTTP rule: 403"}]
    ports: {l7:led: {text: "403", tone: bad}}
```

```quiz
question: "A ticket says: dev pods must never reach pay, whatever pay's team writes. On the Calico cluster, which is the smallest change that guarantees it?"
choices:
  - text: "A ClusterNetworkPolicy, tier Admin, with an ingress Deny into pay from namespace dev"
    correct: true
    why: "Calico puts it in kube-admin, order 1,000, before the default tier where pay's NetworkPolicies live, and Deny ends evaluation."
  - text: "A NetworkPolicy in pay with no allow from dev"
    why: "pay's team owns that namespace and can add an allow for dev at any time; policies only add."
  - text: "A Calico NetworkPolicy in pay with order 1"
    why: "It sits in the default tier, which pay's team can also write to; it isn't a guarantee they can't undo."
```

## Summary

- A pod is open until a policy selects it for a direction. From then on it accepts only what some policy allows, and all the policies that select it add up; their order never matters.
- A connection between two pods needs two agreements: the sender's egress and the receiver's ingress must both allow it.
- Two selectors in one peer mean both must hold. Two peers mean either is enough. One dash in the YAML makes the difference.
- Cilium identifies pods by their labels, not their addresses, and its Envoy proxy can judge single HTTP requests. A refused request gets a 403; a refused connection gets silence.
- Cilium's rules by name allow only the addresses its DNS proxy saw in answers, so the lookup itself has to be allowed and has to go through the proxy.
- Calico orders policies in tiers. An Allow or a Deny decides at once, Pass hands the packet to the next tier, and a tier ends in a deny for the pods its policies select unless its default action is Pass.
- ClusterNetworkPolicy gives the platform team two places: Admin, before every team's policy, for rules no team may undo, and Baseline, after them, for defaults a team may override.
- A stored policy proves nothing. Write down who should and shouldn't reach whom before the change, then try each line with a new connection.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Isolated | Selected by at least one policy for a direction, so only allowed connections pass in that direction | Concepts for this lesson |
| Default deny | A policy that selects pods and allows nothing | Concepts for this lesson |
| Peer | One entry in a rule's from or to list: pods, namespaces, both together, or an address range | Selectors read exactly: one peer or two, and addresses outside |
| Identity | The number Cilium derives from a pod's labels and enforces policy by | Cilium's own policy: identities, layer 7 and explicit deny |
| Envoy | The proxy on each node that reads HTTP requests for Cilium and answers a refused one with 403 | Cilium's own policy: identities, layer 7 and explicit deny |
| DNS proxy | The part of Cilium's agent that reads the answers to pods' lookups and learns the addresses behind a name | Allowing by name: Cilium's DNS proxy and toFQDNs |
| Tier | A group of policies evaluated together, in a fixed place in a fixed order of groups | Concepts for this lesson |
| Pass | An action that skips the rest of a tier and leaves the decision to the next one | Calico's own policy: order, explicit deny and tiers |
| Admin and Baseline | ClusterNetworkPolicy's two tiers, before and after the teams' NetworkPolicies | Cluster-wide policy: ClusterNetworkPolicy |
| Host endpoint | A Calico object that puts a node's interface under policy | hostNetwork pods and the nodes themselves |
| Failsafe ports | Ports Calico keeps open on a host endpoint, so that a bad policy can't cut the node off | hostNetwork pods and the nodes themselves |
| Matrix | The list of senders, receivers and ports with the expected answer for each, tried one by one | Testing a policy: who reaches whom |

## Check your understanding

```quiz
question: "On Calico, a policy in a security tier with `order: 300` allows one flow to shop/api, and every other flow to api stops working. Which change lets the other flows reach the teams' policies, without opening them in the security tier?"
choices:
  - text: "End the policy with a rule whose action is Pass, or set the tier's `defaultAction: Pass`"
    correct: true
    why: "The tier ends with an implicit deny for the pods its policies select; Pass hands the other flows to the next tier, where the default tier's NetworkPolicies decide."
  - text: "Give the policy a higher order, such as 2,000,000"
    why: "The order sorts policies within the tier; the tier's own end-of-tier deny still applies to what it selects."
  - text: "Add an Allow for everything at the end of the policy"
    why: "That opens every flow in the security tier itself, so the teams' policies are never asked and their limits stop mattering."
```

```quiz
question: "On a cluster whose network plugin has no policy engine, a team applies a default deny in shop. Their matrix still shows `probe>api=ok`. Why?"
choices:
  - text: "A NetworkPolicy without a controller that implements it has no effect"
    correct: true
    why: "The API server stores the object, but nothing turns it into rules on the nodes; the matrix shows the real state."
  - text: "Default deny only applies to new pods"
    why: "A policy applies to every pod its selector matches, old or new, once an engine enforces it."
  - text: "probe is in another namespace, which default deny doesn't cover"
    why: "Default deny in shop isolates shop's pods for ingress from every sender, in any namespace."
```

```quiz
question: "The platform team adds a ClusterNetworkPolicy Admin Deny from dev into pay. Which test shows it works?"
choices:
  - text: "A new connection from dev/probe to ledger prints no, while a line that must work, such as ops/monitor to ledger, prints ok"
    correct: true
    why: "The refused line tests the Deny; the allowed line proves ledger is up, so the no isn't just a dead server."
  - text: "`kubectl get clusternetworkpolicy` lists the policy"
    why: "That proves the object exists, not that an engine enforces it."
  - text: "An open session from probe to ledger drops"
    why: "Whether open connections are cut is implementation defined; a new connection is the reliable test."
```

## Where you'll see this

- The `k8s-policy` labs, on the leaf-spine cluster of `calico-fabric` (cp, w1, w2 in two racks, `client` on the users' LAN):
  - The `netpol-calico` series: `netpol-calico-zero-trust` (default deny per namespace, allows by namespace and pod selector, `ipBlock` egress to a database outside the cluster, a who-reaches-whom matrix), `netpol-calico-tiers` (a security tier with Log, Deny and Pass, and the rules' packet counters on the node), `netpol-calico-cluster` (ClusterNetworkPolicy: an Admin rule no namespace can override, a Pass to the team, a Baseline default teams can, and a HostEndpoint that protects a node port).
  - The `netpol-cilium` series: `netpol-cilium-l7` (GET under `/api/` and not POST, the 403 from Envoy, the verdict in Hubble) and `netpol-cilium-dns-egress` (`toFQDNs` to `repo.example` through the DNS proxy, with the DNS node `ns1`).
  - Every lab of the module: `netpol-matrix` on cp, the who-reaches-whom helper its checks and **Tests** use.
  - `netpol-troubleshooting`: three tickets on the Calico cluster, to diagnose with what this module taught.
- Earlier: `platform-kubernetes-network-policy` (a first NetworkPolicy, enforced by k3s's built-in kube-router controller, the first column of the side-by-side table), `security-segmentation-microsegmentation` (the same idea with host firewalls), `cilium-primer` and `calico-primer` (the engines).

## Reference

- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): isolation per direction, `except` in `ipBlock` (its 172.17.0.0/16 example), behavior for `hostNetwork` pods "undefined" with its two possibilities, "the most common implementation" and allowing them by `ipBlock` (hostNetwork section), "Network policies do not conflict; they are additive", both ends must allow, traffic from the pod's node always allowed, a policy without a controller has no effect, one peer with two selectors against two peers, `ipBlock` for "cluster-external IPs" and address rewriting "not defined", `endPort` stable since 1.25, `kubernetes.io/metadata.name`, existing connections "implementation defined" and the advice not to change policies in ways that affect them (testing section), and "What you can't do with network policies"; "at the IP address or port level" and the need for a network plugin that supports enforcement (Introduction).
- [Cilium 1.20: Network Policy](https://docs.cilium.io/en/v1.20/network/kubernetes/policy/): NetworkPolicy, CiliumNetworkPolicy, CiliumClusterwideNetworkPolicy and ClusterNetworkPolicy "starting with Cilium 1.20", `--enable-k8s-cluster-network-policy`, the CRD from network-policy-api, `--policy-cidr-match-mode` (ipBlock doesn't match pod or node addresses by default), the Admin, NetworkPolicy and Baseline tiers, the caution on migrating cluster-wide policies.
- [Cilium 1.20: Policy enforcement modes](https://docs.cilium.io/en/v1.20/security/policy/intro/): `default`, `always`, `never`; the allow-list model and union of rules; `endpointSelector`, `nodeSelector` only in the cluster-wide kind; `enableDefaultDeny`.
- [Cilium 1.20: Deny policies](https://docs.cilium.io/en/v1.20/security/policy/deny/): deny overrides allow across Cilium's policies and NetworkPolicy; no layer 7 and no `toFQDNs` in deny rules.
- [Cilium 1.20: Layer 7 policies](https://docs.cilium.io/en/v1.20/security/policy/layer7/): HTTP `method`, `path`, `host`, `headers` as regular expressions; Envoy on the node; 403 for HTTP and `REFUSED` for DNS; DNS `matchName` and `matchPattern`; `toFQDNs` needing a separate DNS rule; the recommendation to intercept only the cluster's DNS.
- [Cilium 1.20: Layer 3 policies](https://docs.cilium.io/en/v1.20/security/policy/layer3/): entities (`host`, `remote-node`, `kube-apiserver`, recommended over `toServices` for the API server), `toCIDRSet`, CIDR selectors not matching "in-cluster entities (pods or nodes)" by default and `--policy-cidr-match-mode` (hostNetwork section); DNS-based policy with the DNS proxy, "DNS TTLs are respected", "live connections are not expired until they terminate", addresses above the per-name cap removed "only if unused by a connection", `*` within one label and the `**.` prefix for any depth (DNS section); addresses allowed "in a similar manner to IPs in CIDR based policies".
- [Cilium 1.20: Identity-based security](https://docs.cilium.io/en/v1.20/security/network/identity/): identity derived from labels, not addresses.
- [Calico 3.33: Global network policy](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy) and [network policy](https://docs.tigera.io/calico/latest/reference/resources/networkpolicy): `tier`, `order` ("the lowest value first"), actions `Allow`, `Deny`, `Log`, `Pass`; `http` matches needing application layer policy, ingress only; no domain field in the rules.
- [Calico 3.33: Tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy): tier order, the built-in tiers `kube-admin` 1,000, `default` 1,000,000 and `kube-baseline` 10,000,000, the implicit deny at the end of a tier, `defaultAction: Pass`, a skipped tier, ClusterNetworkPolicy priority mapped to order.
- [Calico 3.33: Felix configuration](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): `logPrefix` (default `calico-packet`, specifiers `%t`, `%k`, `%n`, `%p`, 29 characters in iptables), `logActionRateLimit`.
- [Calico: Istio application layer policy](https://docs.tigera.io/calico/latest/network-policy/istio/app-layer-policy) and [Calico Cloud: DNS policy](https://docs.tigera.io/calico-cloud/network-policy/domain-based-policy): layer 7 in Calico Open Source through Istio; DNS policy in Tigera's commercial editions.
- [Calico v3.33.1 manifest `manifests/calico.yaml`](https://github.com/projectcalico/calico/blob/v3.33.1/manifests/calico.yaml): the `Tier` CRD with the fixed orders and `Pass` default actions of `kube-admin` and `kube-baseline`; the ClusterNetworkPolicy CRD `v1alpha2`, bundle v0.2.0, standard channel.
- [What's new in Calico v3.32 (Tigera blog, May 2026)](https://www.tigera.io/blog/whats-new-in-calico-v3-32/): ClusterNetworkPolicy support and the removal of AdminNetworkPolicy and BaselineAdminNetworkPolicy.
- [Network Policy API: overview](https://network-policy-api.sigs.k8s.io/api-overview/), [spec](https://network-policy-api.sigs.k8s.io/reference/spec/) and [implementations](https://network-policy-api.sigs.k8s.io/implementations/): tiers Admin, NetworkPolicy, Baseline; priority 0–1000; `Accept`, `Deny`, `Pass`; subject and peers; 25 rules and 25 networks; experimental `nodes`, `domainNames` and named ports; Cilium from 1.20, Calico 3.32.
- [Network Policy API blog: v1alpha2 ClusterNetworkPolicy replaces AdminNetworkPolicy and BaselineAdminNetworkPolicy (October 2025)](https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/): the merger, `tier: Admin` and `tier: Baseline`, why two resources became one (Introduction, cluster-wide fold).
- [Linux kernel: netfilter sysctl](https://docs.kernel.org/networking/netfilter-sysctl.html): `nf_log_all_netns`, packet logging from network namespaces other than the first.
- [Network Policy API releases](https://github.com/kubernetes-sigs/network-policy-api/releases): v0.2.0 (21 April 2026) introducing v1alpha2 with NPEP-285's `tier` field, `Allow` renamed `Accept`, NPEP-187's `protocols` replacing `ports` and at most 25 rules and peers; v0.3.0 (6 November 2026) graduating to v1beta1 as the storage version, with v1alpha2 still served, identical schemas, no conversion webhook and v1alpha2's deprecation deferred (Cluster-wide fold).

- [k3s: Networking services](https://docs.k3s.io/networking/networking-services): the embedded network policy controller, kube-router's netpol library, `--disable-network-policy`, rules left behind and `iptables-save | grep -v KUBE-ROUTER | iptables-restore` (NetworkPolicy fold, side-by-side section).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): `--flannel-backend=none` to "install your CNI of choice", and `--disable-network-policy` "to avoid conflicts" (side-by-side section).
- [kube-router: How it works](https://www.kube-router.io/docs/how-it-works/) and [kube-router README](https://github.com/cloudnativelabs/kube-router/blob/master/README.md): iptables, ipset and conntrack; the `FORWARD` and `OUTPUT` hooks, the per-pod chain accepting established traffic, the policy chains' source and destination ipsets, watching the API server; "network policy V1/GA semantics"; ipsets for low performance impact (NetworkPolicy fold, testing and side-by-side sections).
- [Cilium 1.20: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): encapsulation carrying "the source security identity", an optimization "to avoid one identity lookup on the remote node" (Cilium fold).
- [Cilium 1.20: eBPF maps](https://docs.cilium.io/en/v1.20/network/ebpf/maps/): the IP cache map per node and the policy map per endpoint of "identity + port + protocol pairs" (Cilium fold).
- [Cilium 1.20: Introduction](https://docs.cilium.io/en/v1.20/overview/intro/): Cilium built on eBPF (Cilium fold, side-by-side section).
- [Cilium 1.20: cilium-agent command reference](https://docs.cilium.io/en/v1.20/cmdref/cilium-agent/): `--tofqdns-min-ttl`, `--tofqdns-idle-connection-grace-period` (default 0s), `--tunnel-protocol` (`vxlan` or `geneve`, default `vxlan`), `--enable-host-firewall`, `--policy-cidr-match-mode` (DNS, Cilium fold, hostNetwork sections).
- [Cilium 1.20: cilium-dbg command reference](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_policy/), [bpf ipcache list](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_ipcache_list/), [bpf policy get](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_policy_get/) and [endpoint list](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_endpoint_list/): `policy get` marked deprecated, the ipcache and policy-map views, `--all` and `-n` (Cilium fold, testing section).
- [Cilium 1.20: Hubble CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe --pod … --verdict DROPPED` (testing section).
- [Cilium 1.20: Host firewall](https://docs.cilium.io/en/v1.20/security/host-firewall/): `hostFirewall.enabled`, host policies as CiliumClusterwideNetworkPolicy with `nodeSelector` matching node labels, covering host-networking pods, audit mode first, the lock-out warning (hostNetwork section).
- [Calico 3.33: Host endpoint](https://docs.tigera.io/calico/latest/reference/resources/hostendpoint): `interfaceName` named or `*`, `expectedIPs`, default deny once a host endpoint exists, failsafe exceptions, forwarded traffic not denied by default (hostNetwork section).
- [Calico 3.33: Failsafe rules](https://docs.tigera.io/calico/latest/reference/host-endpoints/failsafe) and [Felix configuration](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): the default failsafe ports, `failsafeInboundHostPorts` and `failsafeOutboundHostPorts`; `iptablesMarkMask` default `0xffff0000` (hostNetwork section, Calico fold).
- [Calico 3.33: Global network policy](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy) and [Apply policy to Kubernetes node ports](https://docs.tigera.io/calico/latest/network-policy/services/kubernetes-node-ports): `applyOnForward`, `preDNAT`, both only for host endpoints; node ports DNATed by kube-proxy, so their policy runs with `preDNAT: true` and `applyOnForward: true`, ingress only (hostNetwork section).
- [Calico 3.33: nftables data plane](https://docs.tigera.io/calico/latest/getting-started/kubernetes/nftables) and [eBPF data plane](https://docs.tigera.io/calico/latest/operations/ebpf/enabling-ebpf): Calico's data planes besides iptables (Calico fold, side-by-side section).
- [Calico 3.33: Profile](https://docs.tigera.io/calico/latest/reference/resources/profile): profiles generated for each namespace and service account (Calico fold).
- [calicoctl get](https://docs.tigera.io/calico/latest/reference/calicoctl/get): `-o wide`, "ps-style table output but with additional columns" (testing section).
- [Felix source, v3.33.1: `rules/rule_defs.go`](https://github.com/projectcalico/calico/blob/v3.33.1/felix/rules/rule_defs.go), [`rules/endpoints.go`](https://github.com/projectcalico/calico/blob/v3.33.1/felix/rules/endpoints.go) and [`rules/policy.go`](https://github.com/projectcalico/calico/blob/v3.33.1/felix/rules/policy.go): the `cali-pi-`, `cali-po-`, `cali-tw-`, `cali-fw-` prefixes and dispatch chains; the Accept, Pass and Drop mark bits; "Start of tier", "Return if policy accepted" and the end-of-tier drop skipped for `defaultAction: Pass`; each action's mark (Calico fold).
- [Network Policy API: Policy Assistant README](https://github.com/kubernetes-sigs/network-policy-api/blob/main/cmd/policy-assistant/README.md) and [release v0.0.1-policy-assistant](https://github.com/kubernetes-sigs/network-policy-api/releases/tag/v0.0.1-policy-assistant): a static analysis tool that "can simulate policy verdicts for traffic", from files or a cluster, modes `explain`, `probe` and `walkthrough`, NetworkPolicy v1 and ANP/BANP v1alpha1 (testing section).
- [Google Kubernetes Engine: GKE Dataplane V2](https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2): Dataplane V2 "implemented using Cilium", the legacy data plane "implemented using Calico" (Introduction).
- [Amazon EKS: Limit Pod traffic with Kubernetes network policies](https://docs.aws.amazon.com/eks/latest/userguide/cni-network-policy.html): the Amazon VPC CNI plugin enforcing network policies, version 1.21.0 or later for standard and admin network policies, the Admin tier of ClusterNetworkPolicy (Introduction).
- [Saltzer, J. H. and Schroeder, M. D., "The Protection of Information in Computer Systems"](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html), Proceedings of the IEEE 63(9), September 1975, §I.A.3 "Design principles": fail-safe defaults, E. Glaser's 1965 suggestion, and why a mistake in a permission scheme is the safer one (NetworkPolicy section).
- [Kubernetes blog: SIG-Networking, Kubernetes Network Policy APIs coming in 1.3](https://kubernetes.io/blog/2016/04/kubernetes-network-policy-apis/) (Chris Marino, Pani Networks, 18 April 2016): the open network as the problem, security groups as the model, use cases first, a minimal specification (Introduction, NetworkPolicy section).
- [Kubernetes design proposal: NetworkPolicy](https://github.com/kubernetes/design-proposals-archive/blob/main/network/network-policy.md) (kubernetes/design-proposals-archive): ingress only at first, implementation left to the networking solution, per-pod and per-Service policy turned down, one selector per peer and the open question about combining them (NetworkPolicy and side-by-side sections, selectors fold).
- Kubernetes changelogs: [1.7](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.7.md) (NetworkPolicy v1, the namespace annotation removed, isolation per pod), [1.8](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.8.md) (egress rules and CIDR matches, beta) and [1.11](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.11.md) (both selectors in one peer) (Introduction, NetworkPolicy fold, selectors section).
- [KEP-2091: AdminNetworkPolicy](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2091-admin-network-policy) (Kubernetes Enhancement Proposal, created February 2021): "Motivation" (why NetworkPolicy has no deny), "Actions" (Pass, Deny, Allow, no implicit isolation), "Risks and Mitigation", "Alternatives" (NetworkPolicy v2 rejected) (NetworkPolicy and cluster-wide sections).
- [Network Policy API blog: Getting started with the AdminNetworkPolicy API](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/) (January 2024): why NetworkPolicy has no priorities, and what administrators had to do without a cluster-wide API (NetworkPolicy and cluster-wide sections).
- [KEP-2161: Immutable label selectors for all namespaces](https://github.com/kubernetes/enhancements/tree/master/keps/sig-api-machinery/2161-apiserver-default-labels): why the API server labels every namespace with its name; beta in 1.21, stable in 1.22 (selectors section).
- [KEP-2079: Network policy port range](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2079-network-policy-port-range): the port lists the range replaced, and plugins needing to support the field (selectors section).
- [KEP-2943: NetworkPolicy status](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2943-networkpolicy-status): the status field it proposed, withdrawn on 12 January 2023 (testing section).
- [Kubernetes blog: Defining Network Policy conformance for CNI providers](https://kubernetes.io/blog/2021/04/20/defining-networkpolicy-conformance-cni-providers/) (20 April 2021): the subproject started in 2020, differences between plugins, the nine-pod connectivity grid (testing and side-by-side sections).
- [CNCF hosts Envoy](https://www.cncf.io/blog/2017/09/13/cncf-hosts-envoy/) (Cloud Native Computing Foundation, 13 September 2017): Envoy's origin at Lyft and Matt Klein's team (Cilium fold).
- [Cilium 1.0.0-rc4 announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/16-02-2018-cilium-rc4/index.md) (16 February 2018): Envoy replacing Cilium's own HTTP proxy, and the changes made to Envoy (Cilium section and fold).
- Cilium releases: [1.2.0](https://github.com/cilium/cilium/releases/tag/v1.2.0) (21 August 2018, first DNS-based egress rules) and [1.9.0](https://github.com/cilium/cilium/releases/tag/v1.9.0) (10 November 2020, deny policies) (Introduction).
- [Cilium 1.4 announcement](https://github.com/cilium/cilium.io/blob/main/src/posts/2019-02-12-cilium-14/index.md) (12 February 2019), "DNS Request/Response Aware Security & Visibility": rules following the answers pods receive, one name with hundreds or thousands of addresses (DNS section).
- [NPEP-133: FQDN selector for egress traffic](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-133-fqdn-egress-selector.md) (Network Policy API): why a name may be allowed but not denied (DNS section).
- [RFC 9110 §15.5.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.4) (HTTP Semantics): the meaning of 403 (Cilium section). [RFC 1035 §4.1.3](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.3) (Domain names): the TTL of a record (DNS section).
- [Calico 3.33: Tier resource](https://docs.tigera.io/calico/latest/reference/resources/tier): the two example uses of tiers (Calico section).
- [Calico 3.29 release notes](https://docs.tigera.io/calico/3.29/release-notes/): tiered policy added to Calico Open Source (Introduction).
- [NPEP-285: Combine ANP and BANP](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-285-combine-crds.md) and [NPEP-187: More protocols support](https://github.com/kubernetes-sigs/network-policy-api/blob/main/npeps/npep-187-ports-and-protocols.md) (Network Policy API): the number line that was turned down, the new name, keeping Pass, and room for protocols without ports (cluster-wide fold).
- [Calico 3.33: Protect hosts and VMs](https://docs.tigera.io/calico/latest/network-policy/hosts/protect-hosts): why connections from a node to its own pods are always allowed (hostNetwork section).

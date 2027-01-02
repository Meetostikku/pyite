# Calico tiers: order, Log, Deny and Pass

## Introduction

**What a tier is.** `netpol-primer` tells how network policy grew three layers: Kubernetes NetworkPolicy, the network plugin's own policy, and ClusterNetworkPolicy. This lab is about the second layer on Calico, and its central idea: the **tier**, an ordered group of policies that one owner writes.

**Why group policies at all.** An order number on each policy would be enough to sort them, but not
to protect them: the shop team could give its own policy a lower number than security's. A tier ties
the order to an owner. Calico's documentation says tiers "enforce higher precedence policies that
cannot be circumvented by other teams" ([Calico: tiered
policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy)). It also
gives an older model for them, "translating hierarchies of physical firewalls directly into Calico
policy" ([Calico: Tier](https://docs.tigera.io/calico/latest/reference/resources/tier)): the company
firewall first, then the department's.

The cost is that a union you could read in any order becomes a list you have to read from the top.
To explain one verdict, you now need the tiers, the order inside each, and the order of the rules.

**Where it came from.** Calico Open Source gained tiers in version 3.29, for the
situation in this lab: different teams writing policy, where the security team's must not be
overridden by another's ([release notes](https://docs.tigera.io/calico/3.29/release-notes/)).

**Where this lab fits.** This is the second lab of the `netpol-calico` series. It starts where `netpol-calico-zero-trust` ends, with `shop` and `pay` closed by NetworkPolicy, and gives the security team a tier of its own in front of them. `netpol-calico-cluster` then writes the platform team's rules with ClusterNetworkPolicy, the Kubernetes resource for the same job.

## Before you start

- `netpol-calico-zero-trust`: closing `shop` and `pay` with a default deny and opening the spec's flows
  with one allow at each end. This lab starts where that one ends.
- `netpol-primer`: Calico's own policy, its actions and tiers.
- What a packet filter does: rules read in order, each with a match and an action.

This lab explains again everything it uses.

## Scenario

The security team owns the rule "the dev namespace never reaches shop". In the last lab that rule was
only implied: nothing allowed it. Any team that can write a NetworkPolicy in `shop` can still allow
`dev` in, and the shop team is about to, "just for testing". The security team needs a rule that runs
before every team's policy, that it alone writes, and that leaves a trace when it refuses something.

Calico's own policy gives it that. You write a tier for the security team that runs first, put one
policy in it, and watch the refused packets being counted on the node.

| Pod (namespace/name) | Node | Role here |
|---|---|---|
| `shop/web` | w1 | the shop's frontend; must keep reaching `api` |
| `shop/api` | w2 | the policy's subject; port 8080 |
| `dev/probe` | w1 | the dev team's pod; must never reach `shop` |

Ports are Transmission Control Protocol (TCP). The calicoctl command (Calico's command-line tool) runs
on cp, and `kubectl` reaches the same objects through the Kubernetes application programming
interface (API).

## Concepts for this lab

**Tiers.** A tier is an ordered group of Calico policies. Every packet goes through the tiers in
order, lowest `order` first. Inside a tier, policies run in their own `order`, lowest first. Calico
3.33 has three built-in tiers: `kube-admin` (order 1,000), `default` (1,000,000), where Kubernetes
NetworkPolicies and untiered Calico policies sit, and `kube-baseline` (10,000,000).

**Actions.** Calico rules have an action, and the first rule that matches decides:

| Action | Does |
|---|---|
| `Allow` | accepts the packet; no later tier sees it |
| `Deny` | drops the packet; no later tier sees it |
| `Log` | writes a log line and goes on to the next rule |
| `Pass` | skips the rest of this tier and goes to the next tier with a policy for the endpoint |

**The end of a tier.** If a tier has policies that select the endpoint and none of them decides, the
tier's `defaultAction` applies. By default that is `Deny`. Set it to `Pass` to let packets that
nobody decided on carry on to the next tier.

**Why the default is to deny.** The documentation calls the deny at a tier's end "a safeguard that
helps mitigate against unsecured policy" ([Calico: tiered
policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy)). Picture a
tier meant to list everything a payment pod may do: a forgotten case should stay closed. This lab's
tier has another purpose, blocking one thing and leaving the rest to others, and for that purpose
the same default does harm. That is the case the setting is for, and why you choose it by what the tier
is for.

**Selectors in Calico's language.** Calico selectors are expressions: `projectcalico.org/namespace ==
'shop'` selects every pod in `shop`; `namespaceSelector: projectcalico.org/name == 'dev'` in a rule
matches pods in `dev`. A GlobalNetworkPolicy has no namespace, so it can select pods in any of them.

**Where Log writes, and why not here.** Felix, Calico's agent on each node, turns a `Log` rule into
the kernel's `LOG` target: the kernel writes the packet's headers to its log with the prefix
`calico-packet:`.

But in a lab like this one the nodes are containers, each in its own network namespace. The kernel's
documentation says only the first network namespace may log packets this way unless the
`nf_log_all_netns` setting is on, "to prevent containers from flooding host kernel log". So no Log
lines appear in this lab. The rule still matches, and the kernel still counts every packet it
matches. Those counters are what you read.

## Part 1 — A team's policy can open what security closed

**Why.** NetworkPolicies only add. Before writing the security rule, see the problem it solves.

```show
title: Allows add up, so any team can open its namespace
text: Step through probe's request to api before and after the shop team's test policy.
simplifies: The policies of the last lab are drawn as one row; replies are left out.
stage:
  nodes:
    web: {at: [40, 40], kind: host, label: "shop/web (w1)"}
    probe: {at: [40, 220], kind: host, label: "dev/probe (w1)"}
    api: {at: [440, 130], kind: host, label: "shop/api (w2)"}
  links: [web-api, probe-api]
tables:
  default tier, api's ingress:
    columns: [policy, allows]
    rows: [["default-deny + api-from-web + metrics-from-ops", "web, ops/monitor"]]
simulate:
  - caption: After the last lab only web reaches api on TCP 8080. Nothing allows dev.
    send: [{from: web, to: api, label: "TCP 8080"}, {from: probe, to: api, label: "TCP 8080", drop: "no allow"}]
    ports: {api:probe: {text: denied, tone: bad}}
  - caption: The shop team adds api-from-dev. The union now allows dev, and nothing in the default tier can take that back.
    tables: {"default tier, api's ingress": {set: [["api-from-dev", "dev, TCP 8080"]]}}
    send: [{from: probe, to: api, label: "TCP 8080"}]
    ports: {api:probe: {text: allowed, tone: warn}}
```

**Task 1.** Play the shop team: add their test policy, and see `probe` reach `api`.

```bash on:cp
kubectl apply -f - <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: api-from-dev
  namespace: shop
  annotations: {note: "temporary, for the dev team's tests"}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from: [{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: dev}}}]
      ports: [{protocol: TCP, port: 8080}]
Y
kubectl exec -n dev probe -- wget -qO- -T2 http://api.shop:8080/api/items
```

`dev` has no policy, so `probe`'s egress is open; `api-from-dev` was the only allow missing.
`probe` prints `items`.

```quiz
question: "The security team tries to stop dev with a second NetworkPolicy in shop, selecting api with an empty ingress list. Why does that fail?"
choices:
  - text: "A NetworkPolicy can't deny; api-from-dev's allow stays in the union"
    correct: true
    why: "Kubernetes policies only add allows. Isolation was already there; the empty list adds nothing."
  - text: "It works, because the newer policy wins"
    why: "NetworkPolicies have no order; the result doesn't depend on which was written last."
  - text: "It works only if it is in the dev namespace"
    why: "A policy in dev selects dev's pods; it could limit probe's egress, but dev's team would own it."
```

## Part 2 — A tier for the security team

**Why.** A tier with a lower order than `default` runs before every NetworkPolicy. Its Deny is final.

```show
title: probe's packet through three tiers
text: Step through probe's and web's packets at w2, where api's ingress is checked.
simplifies: One packet each; kube-admin and kube-baseline select nothing here and are left out. The counters are from one run.
stage:
  nodes:
    probe: {at: [40, 40], kind: host, label: "dev/probe"}
    web: {at: [40, 220], kind: host, label: "shop/web"}
    sec: {at: [280, 130], kind: router, label: "tier security (300)"}
    api: {at: [520, 130], kind: host, label: "shop/api"}
  links: [probe-sec, web-sec, sec-api]
tables:
  security.dev-to-shop:
    columns: [rule, action, packets]
    rows: [["1 from dev", "Log", "0"], ["2 from dev", "Deny", "0"], ["3 anything", "Pass", "0"]]
simulate:
  - caption: probe's SYN matches rule 1, Log, which counts it and goes on. Rule 2, Deny, drops it. The default tier, with api-from-dev, never sees it.
    send: [{from: probe, to: sec, label: "SYN :8080"}]
    tables: {security.dev-to-shop: {set: [["1 from dev", "Log", "1"], ["2 from dev", "Deny", "1"]]}}
    ports: {sec:probe: {text: denied, tone: bad}}
  - caption: The client sends its SYN again, and every copy is counted by rule 1 and dropped by rule 2. One try with wget's 2-second timeout showed 2 packets on both rules in the run.
    send: [{from: probe, to: sec, label: "SYN again", drop: "Deny"}]
    tables: {security.dev-to-shop: {set: [["1 from dev", "Log", "2"], ["2 from dev", "Deny", "2"]]}}
  - caption: web's SYN doesn't match rules 1 and 2. Rule 3, Pass, sends it to the default tier, where api-from-web allows it.
    send: [{from: web, to: sec, label: "SYN :8080"}, {from: sec, to: api, label: "to default tier", at: 0.5}]
    tables: {security.dev-to-shop: {set: [["3 anything", "Pass", "1"]]}}
    ports: {sec:web: {text: passed, tone: ok}}
```

**Predict.** If the policy had only rules 1 and 2, with no Pass, what would happen to `web`'s packets?

**Task 2.** Create the tier and its policy.

```bash on:cp
calicoctl apply -f - <<'Y'
apiVersion: projectcalico.org/v3
kind: Tier
metadata: {name: security}
spec: {order: 300}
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
    - action: Log
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
    - action: Pass
Y
```

| Piece | Does |
|---|---|
| `Tier` `order: 300` | runs before `kube-admin` (1,000) and `default` (1,000,000) |
| `metadata.name: security.dev-to-shop` | the tier's name and a dot in front, as Calico's own examples name policies in a tier |
| `tier`, `order: 10` | the policy's tier, and its place among the tier's policies |
| `selector` | the endpoints it applies to: every pod in `shop` |
| `types: [Ingress]` | it checks packets coming in only |
| `source.namespaceSelector` | matches packets from pods in `dev` |
| `- action: Pass` with no match | matches everything left |

```console on:cp
calicoctl get tier -o wide
```

```
NAME            ORDER   
security        300     
kube-admin      1000    
default         1e+06   
kube-baseline   1e+07   
```

Try `probe` again, and `web`:

```console on:cp
kubectl exec -n dev probe -- wget -qO- -T2 http://api.shop:8080/api/items
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items
```

```
wget: download timed out
command terminated with exit code 1
items
```

`probe` now times out; `web` still gets `items`.

Felix wrote the tier on w2, where `api` runs. Each rule carries a comment naming its policy, and
`iptables-save -c` prints `[packets:bytes]` in front of each rule:

```console on:w2
iptables-save -c | grep -- '--comment "GlobalNetworkPolicy security.dev-to-shop ingress"'
```

```
[2:120] -A cali-pi-_9-KfaTDXEgSk6RfqcLa -m comment --comment "cali:9SAc90YUPCsDm4nG" -m comment --comment "GlobalNetworkPolicy security.dev-to-shop ingress" -m set --match-set cali40s:Ax-eQSHdeU_IRTQ3d_BaiOS src -j LOG --log-prefix "calico-packet: " --log-level 5
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
```

| Piece | Means |
|---|---|
| `[2:120]` | 2 packets, 120 bytes matched this rule |
| `cali-pi-…` | the chain for one policy's ingress rules (`pi`: policy inbound) |
| `--match-set cali40s:…` | an Internet Protocol (IP) set Felix keeps with the addresses of `dev`'s pods |
| `-j LOG --log-prefix "calico-packet: "` | the Log rule: the kernel's `LOG` target with Felix's default prefix |
| `# Warning: …` | iptables's own message about legacy tables on the node, not one of Calico's rules |

The whole chain shows the Deny right after it, made of a mark and a drop:

```console on:w2
iptables-save -c | grep -- '-A cali-pi-_9-KfaTDXEgSk6RfqcLa'
```

```
[2:120] -A cali-pi-_9-KfaTDXEgSk6RfqcLa -m comment --comment "cali:9SAc90YUPCsDm4nG" -m comment --comment "GlobalNetworkPolicy security.dev-to-shop ingress" -m set --match-set cali40s:Ax-eQSHdeU_IRTQ3d_BaiOS src -j LOG --log-prefix "calico-packet: " --log-level 5
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
[2:120] -A cali-pi-_9-KfaTDXEgSk6RfqcLa -m comment --comment "cali:bIuDW8dW4JwhWVzN" -m set --match-set cali40s:Ax-eQSHdeU_IRTQ3d_BaiOS src -j MARK --set-xmark 0x40000/0x40000
[2:120] -A cali-pi-_9-KfaTDXEgSk6RfqcLa -m comment --comment "cali:1b3wP9m1xUvncGDP" -m mark --mark 0x40000/0x40000 -j DROP
[1:60] -A cali-pi-_9-KfaTDXEgSk6RfqcLa -m comment --comment "cali:u4l9r5ZJaSgeZRmn" -j MARK --set-xmark 0x20000/0x20000
```

Your counts may differ. Two packets were logged, marked and dropped: `probe`'s one try, its SYN
(synchronize) sent again once before wget gave up after 2 seconds, since TCP's first retry waits one
second (Request for Comments (RFC) 6298).

The last line, the Pass, set a mark for one packet, `web`'s SYN. The kernel log has no
`calico-packet:` lines, as the Concepts explain; the first counter is the proof the Log rule
matched.

### What happened

The Deny ran before the default tier. `api-from-dev` is still there, but no packet from `dev` reaches
it. The security team has a rule that the shop team can't override, without touching the shop team's
policies.

Kubernetes' own policy couldn't have done this. NetworkPolicy has no deny and no ranking of authors.
The Network Policy API project, which designed the cluster-wide layer, explains it years later: the
policy was meant for the one user who deploys an application, who can simply leave out what they
don't want ([Network Policy API blog,
2024](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/)).
With two owners and a disagreement, somebody has to come first, and the tier's order says who.

```quiz
question: "w2's counters show [2:120] on the Log rule and on the Deny. What does that tell you?"
choices:
  - text: "Two packets from dev's pods were matched by the Log rule, went on, and were dropped by the Deny"
    correct: true
    why: "Log continues to the next rule; the Deny's mark and drop lines count the same packets."
  - text: "Two log lines were written to the node's kernel log"
    why: "In this lab the nodes are containers, and the kernel doesn't log from their namespaces unless nf_log_all_netns is on."
  - text: "Two connections from dev succeeded"
    why: "The Deny's DROP line counted the same two packets; none reached api."
```

## Part 3 — The tier's default action

**Why.** The explicit Pass rule is easy to forget. Without it, the tier's own end would drop `web`.

```show
title: The end of a tier
text: Step through web's packet in the security tier with and without the Pass rule.
simplifies: The rule lines are from w2's chain for api; marks and counters are left out.
stage:
  nodes:
    web: {at: [40, 130], kind: host, label: "shop/web"}
    sec: {at: [280, 130], kind: router, label: "tier security"}
    api: {at: [520, 130], kind: host, label: "shop/api"}
  links: [web-sec, sec-api]
tables:
  tier security:
    columns: [setting, value]
    rows: [["rules", "Log, Deny, Pass"], ["defaultAction", "Deny"]]
simulate:
  - caption: With the Pass rule, web's packet leaves the tier on rule 3.
    send: [{from: web, to: sec, label: "SYN"}, {from: sec, to: api, label: "next tier", at: 0.5}]
  - caption: Without it, no rule decides, and the chain's last line in the tier runs - "End of tier security. Drop if no policies passed packet".
    tables: {tier security: {set: [["rules", "Log, Deny"]]}}
    send: [{from: web, to: sec, label: "SYN", drop: "end of tier"}]
    ports: {sec:web: {text: dropped, tone: bad}}
  - caption: With defaultAction Pass, the tier's end passes instead of dropping. The policy needs only its Log and Deny.
    tables: {tier security: {set: [["defaultAction", "Pass"]]}}
    send: [{from: web, to: sec, label: "SYN"}, {from: sec, to: api, label: "next tier", at: 0.5}]
    ports: {sec:web: {text: passed, tone: ok}}
```

**Task 3.** Read the tier's default, then set it to `Pass` and remove the policy's Pass rule.

```console on:cp
calicoctl get tier security -o yaml
```

```
apiVersion: projectcalico.org/v3
kind: Tier
metadata:
  creationTimestamp: "2026-12-25T03:38:25Z"
  name: security
  resourceVersion: "1299"
  uid: d5b3b06d-277c-494f-ade0-8ce97f3f315f
spec:
  defaultAction: Deny
  order: 300
status: {}
```

```bash on:cp
calicoctl apply -f - <<'Y'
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
    - action: Log
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
Y
```

`calicoctl apply` replaces each object with the one you send, so the policy now has two rules.

```console on:w2
iptables-save -c | grep 'End of tier security'
```

Before Task 3, the same command printed the tier's last line in one run:

```
[0:0] -A cali-tw-cali50d8cbfc60a -m comment --comment "cali:HO55UYMH3kb9zoTw" -m comment --comment "End of tier security. Drop if no policies passed packet" -m mark --mark 0x0/0x20000 -j DROP
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
```

After Task 3 it prints only iptables's warning, and the command exits 1, grep's code for "no line
matched":

```
# Warning: iptables-legacy tables present, use iptables-legacy-save to see them
```

With `defaultAction: Pass`, Felix writes no drop at the tier's end. `-m mark --mark 0x0/0x20000` in
the old line matched packets without the Pass mark `0x20000`, the mark rule 3 set for `web`'s SYN.

### What happened

The tier now passes anything it doesn't decide. A team adding the next security policy can't drop
the shop's own traffic by forgetting a rule.

```quiz
question: "A second policy in tier security selects pay's pods with one rule: Deny from dev. defaultAction is Deny. What happens to shop/api's calls to ledger?"
choices:
  - text: "They are dropped at the end of the tier, because the policy selects ledger and nothing in the tier allows or passes api"
    correct: true
    why: "Any policy in a tier that selects the endpoint brings in the tier's end; with Deny it drops what no rule decided."
  - text: "They reach the default tier, because the rule only names dev"
    why: "Only a Pass, an Allow, or defaultAction Pass lets a packet leave the tier."
  - text: "Nothing changes; tiers only apply to GlobalNetworkPolicy"
    why: "The tier's end applies to every endpoint its policies select, whatever the policy kind."
```

## Summary

- NetworkPolicies only add, so any team that can write one can open its own namespace, and nothing in the same layer can take that back.
- You gave the security team a tier with a lower order than the default tier. Its Deny decided before the shop team's allow was ever asked.
- Inside a tier, policies run by their own order and rules from the top. Allow and Deny decide, Log records and goes on, and Pass leaves the tier.
- A tier that selects a pod also decides what happens to the packets none of its rules matched. By default it drops them.
- For a tier that blocks one thing and leaves the rest to others, a default action of Pass is safer than a Pass rule somebody has to remember.
- Felix writes each rule on the receiving pod's node with a packet counter. The counters showed the Log rule matching, although no log line could appear in this lab.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Tier | An ordered group of Calico policies; lower order runs first | Concepts for this lab |
| GlobalNetworkPolicy | Calico's policy without a namespace, which can select pods in any of them | Concepts for this lab |
| Log | An action that writes a log line and goes on to the next rule | Concepts for this lab |
| Pass | An action that skips the rest of the tier and goes to the next one | Concepts for this lab |
| Default action | What a tier does with a packet that none of its policies decided | Concepts for this lab |
| Packet counter | The number of packets and bytes a rule has matched, printed in front of it | Part 2 — A tier for the security team |
| Mark | A value Felix sets on a packet to carry a rule's result to a later rule | Part 2 — A tier for the security team |

## Verify

```console
labctl check netpol-calico-tiers
```

## Security lens

- A tier is only as strong as who may write in it. Calico's tiered policy uses Kubernetes RBAC
  (role-based access control) on tiers: give the `security` tier to the security team only.
- Notice it: Log needs somewhere to go. On real nodes, the kernel log with `calico-packet:` carries
  each logged packet; in containers it doesn't, and counters like the ones here are what remain.
  Watch them rise as an alert. Counters say how many packets a rule matched, not which flows; the
  flow-log lab, `netpol-calico-whisker`, shows each flow with the tier and policy that decided it.
- Pass and `defaultAction: Pass` hand decisions down. A tier that should enforce something must Deny
  explicitly, not only Pass.
- The `security-segmentation-microsegmentation` lab shows the same idea outside Kubernetes: a host
  firewall that allows each service only from the clients that need it.

## Further consideration

1. The security team wants "dev never reaches pay either". Would you add a rule to
   `security.dev-to-shop`, widen its selector, or write a second policy, and how would each read in
   six months?
2. Felix's log prefix can include the tier and policy name. Where would you send those lines from
   real nodes, and how would you keep a noisy Log rule from filling them?
3. A counter on the Deny rises. Which pod sent those packets, and to what? Compare what you can answer
   from counters with what a flow log answers, as in the flow-log lab `netpol-calico-whisker`.

## Reference

- [Calico: tiered policy](https://docs.tigera.io/calico/latest/network-policy/policy-tiers/tiered-policy): tiers in order, the built-in tiers, Pass, the implicit deny at the end of a tier, `defaultAction`, the tier prefix in policy names, RBAC for tiers (Introduction, Concepts, Parts 2 and 3, Security lens)
- [Calico: Tier resource](https://docs.tigera.io/calico/latest/reference/resources/tier): `order`, `defaultAction` (Tasks 2 and 3)
- [Calico: GlobalNetworkPolicy resource](https://docs.tigera.io/calico/latest/reference/resources/globalnetworkpolicy): `tier`, `order`, `selector`, `types` and the rule actions Allow, Deny, Log and Pass (Concepts, Task 2)
- [Calico: rule and selector syntax](https://docs.tigera.io/calico/latest/reference/resources/networkpolicy#selectors): `projectcalico.org/namespace`, `namespaceSelector` with `projectcalico.org/name` (Concepts)
- [Calico: Felix configuration](https://docs.tigera.io/calico/latest/reference/resources/felixconfig): `logPrefix`, default `calico-packet` (Concepts, Further consideration)
- [Linux kernel: netfilter sysctl](https://docs.kernel.org/networking/netfilter-sysctl.html): `nf_log_all_netns`, logging from namespaces other than the first (Concepts, Part 2)
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): the initial retransmission timeout of one second (Part 2)
- [iptables-save(8)](https://man7.org/linux/man-pages/man8/iptables-save.8.html): `-c` prints packet and byte counters (Part 2)
- [Calico: Tier resource, example use cases](https://docs.tigera.io/calico/latest/reference/resources/tier): privileged users' policy first, and hierarchies of physical firewalls (Introduction)
- [Calico 3.29 release notes](https://docs.tigera.io/calico/3.29/release-notes/): tiered policy added, and why (Introduction)
- [Network Policy API blog: Getting started with the AdminNetworkPolicy API](https://network-policy-api.sigs.k8s.io/blog/2024/01/30/getting-started-with-the-adminnetworkpolicy-api/) (January 2024): why NetworkPolicy has no deny and no priorities (Part 2)

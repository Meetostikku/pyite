# Traffic policies: local, external and by rack

## Introduction

**Where this topic starts.** `svc-primer` tells the story of Services and kube-proxy, and its Part on policies tells how Kubernetes came to narrow down which endpoints a node uses, from the older `topologyKeys` field to today's fields. This lab puts three of those fields on one cluster.

**Why policies exist.** The proposal for `internalTrafficPolicy` (Kubernetes Enhancement Proposal 2086, KEP-2086)
starts from the plain fact that internal traffic to a Service "has always been randomly distributed to all
endpoints" ([KEP-2086, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2086-service-internal-traffic-policy#motivation)).

That default is often fine, and sometimes wrong: a per-node agent should be reached on its own node, a NodePort hides the user's address, and traffic between the racks crosses their shared spine. `internalTrafficPolicy`, `externalTrafficPolicy` and `trafficDistribution` each answer one of those needs.

**Where this lab fits.** This is the third lab of the `svc-fabric` series in the Service data planes module. It starts from `svc-fabric-nftables` solved, with every node in nftables mode, and uses the zones and conditions from `svc-fabric-endpointslices`. `svc-fabric-affinity-conntrack` comes next and uses `internalTrafficPolicy` again in its last Part.

## Before you start

- `svc-fabric-nftables` (required, this series): every node's kube-proxy in nftables mode, and how to read its table. This lab starts from it solved.
- `svc-fabric-endpointslices` (required, this series): EndpointSlices, their zones and conditions.
- `svc-primer` (required): the policies that filter which endpoints a node uses.

## Scenario

So far every node's kube-proxy has sent each new connection to any ready web pod in the cluster, in either rack.
Three teams want something else. The logging team runs one agent per node and wants each pod to talk to the agent
on its own node. The web team wants to see its users' real addresses, which a NodePort hides. And the network team
wants traffic between the racks kept down, because the spine is shared. Each gets a Service of its own, with one
policy, and you read what each policy does to the rules on the nodes.

The cluster is the one from the step before: cp `192.168.1.10` and w1 `192.168.1.11` in zone `rack1`, w2
`192.168.2.12` in zone `rack2`, every node in nftables mode. Deployment `web` has pods on all three nodes; on w2 one
of them is still out of rotation (its readiness probe fails), so w2 has one ready web pod. The users' machine
`client` (`192.168.20.100`) sits on leaf2's users' local area network (LAN), outside the cluster.

## Concepts for this lab

**Which endpoints a node may use.** A Service's EndpointSlices list every endpoint in the cluster. kube-proxy on
each node then filters them for its own node before it writes rules. Three fields on the Service steer that
filter, and each one answers a different question:

| Field | Applies to | Values | Question |
|---|---|---|---|
| `internalTrafficPolicy` | traffic from inside the cluster to the ClusterIP | `Cluster` (default), `Local` | may a pod use endpoints on other nodes? |
| `externalTrafficPolicy` | traffic from outside, to a NodePort or a load balancer address | `Cluster` (default), `Local` | may a node forward an outside user to another node? |
| `trafficDistribution` | traffic to the ClusterIP | not set (default), `PreferSameZone`, `PreferSameNode` | should a node prefer endpoints close by? |

**internalTrafficPolicy Local.** kube-proxy uses only the endpoints on its own node for the ClusterIP. If the node
has none, the connection fails; it doesn't fall back to other nodes. That fits a per-node agent, where talking to
another node's copy would be wrong. It became generally available (GA) in Kubernetes 1.26.

**externalTrafficPolicy Local.** With the default, `Cluster`, a node that receives a NodePort connection may
forward it to a pod on any node. To get the reply back through itself, it replaces the user's source address with
its own (it masquerades). The pod sees a node's address, never the user's.

With `Local`, a node uses only its own
pods, so it needn't masquerade, and the pod sees the user's real address. A node with no local pod drops the
traffic. For a Service of type LoadBalancer the control plane also gives it a `healthCheckNodePort`, so the load
balancer can skip nodes that have no local pod; a plain NodePort Service gets none, so whoever picks the node has
to know.

**The trade, in the documentation's words.** Cluster hides the client's source address and may cause a second hop to
another node, "but should have good overall load-spreading"; Local preserves the address and avoids the hop,
"but risks potentially imbalanced traffic spreading" ([Kubernetes: Create an External Load Balancer](https://kubernetes.io/docs/tasks/access-application-cluster/create-external-load-balancer/#preserving-the-client-source-ip)).
The imbalance follows from the design: each node shares its traffic among its own pods only, so a node with one pod
gives that pod everything the node receives.

**Rolling updates had a sharper edge.** A node's last pods could all be terminating before the load balancer's next
health check, and the traffic it still sent there was dropped; the fewer pods per node and the longer the check
interval, the likelier the loss ([KEP-1669, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1669-proxy-terminating-endpoints#motivation)).
Since 1.26 kube-proxy sends such traffic to the terminating pods that still serve, and fails the health check so
that new connections go elsewhere ([Kim, "Advancements in Kubernetes Traffic Engineering", 2022](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/)).

**trafficDistribution and zones.** Each node carries a zone label, `topology.kubernetes.io/zone`, here `rack1` or
`rack2`, and the EndpointSlice controller copies it into each endpoint's `zone`. When a Service has
`trafficDistribution: PreferSameZone`, the controller also writes a **hint** on each ready endpoint, `forZones`,
naming the zone that should use it. kube-proxy on a node in `rack2` then uses only the endpoints hinted for
`rack2`, if there are any; if none are, it uses them all.

The field and both values are GA on this cluster's 1.37, so they need no feature gate, a switch that turns a Kubernetes
feature on or off. The older value `PreferClose` means the same as `PreferSameZone`
and is deprecated.

Unlike `internalTrafficPolicy: Local`, it is a preference: when the zone runs out of ready
endpoints, traffic crosses the racks rather than failing. That is deliberate: the field promises only a preference that an
implementation may honor ([KEP-4444, "Non-Goals"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution#non-goals)).

**Why hints are all or nothing.** The hints come from the topology-aware hints proposal (KEP-2433), whose stated
reasons for keeping traffic in a zone are cost (keeping traffic in a zone can limit cross-zone networking costs) and
performance (traffic within a zone usually has lower latency and fewer bandwidth limits).

It also set a safety rule for kube-proxy: if any endpoint lacks a hint, ignore
all hints. Without that, endpoints could be overloaded while hints were being added to or removed from some slices
and hadn't reached the rest ([KEP-2433, "Motivation" and "Kube-Proxy"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2433-topology-aware-hints#kube-proxy)).

Today's kube-proxy applies the rule to ready endpoints only: it follows zone hints when every ready endpoint has one
and at least one is hinted for its own zone ([kube-proxy source, pkg/proxy/topology.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/topology.go)).
That is why, in Part 3, the not-ready pods without hints don't switch the preference off.

**The page that tells who asked.** Each web pod also serves `/cgi-bin/who`, which prints the pod, its node and the
client address the web server saw, for example `web-66986cf49-q7bkz on w2 from 192.168.20.100`.

## Part 1 — A Service for the local node only

**Why.** A per-node agent must be reached on the node the caller is on. Here web stands in for it.

**How.** You create Service `web-local` with the same selector as `web` and `internalTrafficPolicy: Local`, and
send twelve requests from `cli-w1` on w1.

```show
title: web-local from w1 and from w2
text: Step through what internalTrafficPolicy Local changes on each node.
simplifies: Only the client pods' nodes are drawn as sources; the slice for web-local lists the same endpoints as web's. Pod counts are from one run.
start:
  ports:
    cp:eth1: {text: "web: 2 ready", tone: info}
    w1:eth1: {text: "web: 2 ready", tone: info}
    w2:eth1: {text: "web: 1 ready", tone: info}
simulate:
  - caption: You create web-local with internalTrafficPolicy Local. Its slice lists every ready web pod in the cluster, as web's does.
    ports: {w1:eth1: {text: "local: 2", tone: ok}, w2:eth1: {text: "local: 1", tone: ok}}
  - caption: kube-proxy on w1 writes web-local's ClusterIP with only w1's two pods. Every request from cli-w1 stays on w1.
    send: [{path: [w1], label: "stays on w1", color: "#e8590c"}]
  - caption: On w2, kube-proxy writes only w2's one ready pod. If w2 had none, cli-w2's connections would fail rather than cross to rack 1.
    send: [{path: [w2], label: "stays on w2", color: "#1971c2"}]
```

**Task 1.** Create `web-local` and send cli-w1's requests to it.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-local
spec:
  selector: {app: web}
  internalTrafficPolicy: Local
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
for i in $(seq 1 12); do kubectl exec cli-w1 -- wget -qO- -T2 http://web-local/; done | sort | uniq -c
for i in $(seq 1 12); do kubectl exec cli-w2 -- wget -qO- -T2 http://web-local/; done | sort | uniq -c
```

From one run:

```text
      7 web-66986cf49-m8bpk on w1
      5 web-66986cf49-xbvtd on w1
```

```text
     12 web-66986cf49-q7bkz on w2
```

Now w1's rules for it:

```bash on:w1
nft list map ip kube-proxy service-ips | grep web-local
nft list table ip kube-proxy | sed -n '/chain service-.*web-local/,/^\t}/p;/chain local-.*web-local/,/^\t}/p'
```

`sed -n '/start/,/end/p'` prints from a line matching the first pattern to the next line matching the second:
here each chain whose name contains `web-local`, up to its closing brace.

```text
			     10.43.156.228 . tcp . 80 : goto local-MW3VTDQO-default/web-local/tcp/http,
	chain local-MW3VTDQO-default/web-local/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 2 map { 0 : 10.42.1.2 . 80, 1 : 10.42.1.5 . 80 }
	}
```

### What happened

All twelve requests from cli-w1 were answered by the two web pods on w1, and all twelve from cli-w2 by the one
ready pod on w2. web-local's slice is no different from web's; the difference is in each node's rules. On w1,
kube-proxy wrote web-local's ClusterIP with only w1's endpoints, in a chain for the node's local endpoints. The
same Service has a different set of backends on every node.

<details class="deeper"><summary>Going deeper: why Local has no fallback</summary>

An older field, topologyKeys, had offered node-local routing among other preferences, and was deprecated in 1.21;
internalTrafficPolicy took over its strict same-node use. A softer PreferLocal value was in the first proposal and
was dropped, so Local today means here or nowhere ([KEP-4444, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution#motivation)).

</details>

```quiz
question: "You drain w2 and its last web pod goes. What happens to cli-w2's requests to web-local?"
choices:
  - text: "They fail: with internalTrafficPolicy Local, w2 uses only w2's endpoints, and there are none"
    correct: true
    why: "Local doesn't fall back to other nodes; that is the difference from a preference such as trafficDistribution."
  - text: "They go to the pods in rack 1"
    why: "That is what web, with the default Cluster policy, would do."
  - text: "They go to the pod that is out of rotation on w2"
    why: "Only ready endpoints get new connections, whatever the policy."
```

## Part 2 — A NodePort that keeps the user's address

**Why.** The web team logs who visits. Through a NodePort with the default policy, every visit seems to come from a
node.

**How.** You create Service `web-np` of type NodePort on port 30080, with `externalTrafficPolicy: Local`, and call
it from `client` through w2.

```show
title: The client through w2's NodePort, Cluster against Local
text: Step through one request from the client to 192.168.2.12:30080 with each externalTrafficPolicy.
simplifies: The reply path is left out; the source address shown is the one the pod sees. Addresses are the lab's.
start:
  ports:
    client:eth1: {text: "192.168.20.100", tone: info}
simulate:
  - caption: With externalTrafficPolicy Cluster, w2 may pick a pod on any node. It masquerades, so the pod sees w2's own address, not the client's.
    send: [{path: [client, leaf2, w2, leaf2, spine1, leaf1, cp], label: "from w2's address", color: "#1971c2"}]
    ports: {cp:eth1: {text: "sees a node", tone: warn}}
  - caption: With Local, w2 uses only its own ready web pod and doesn't masquerade. The pod sees 192.168.20.100.
    send: [{path: [client, leaf2, w2], label: "from 192.168.20.100", color: "#e8590c"}]
    ports: {cp:eth1: null, w2:eth1: {text: "sees the client", tone: ok}}
  - caption: Through a node with no ready web pod, a Local NodePort drops the connection. Here every node has at least one, so every node answers, each from its own pods.
    ports: {w2:eth1: {text: "own pods only", tone: ok}}
```

**Task 2.** Create `web-np` and call it from the client.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-np
spec:
  type: NodePort
  selector: {app: web}
  externalTrafficPolicy: Local
  ports:
    - {name: http, port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
YAML
kubectl get svc web-np
```

`nodePort: 30080` asks for that port on every node; it must be in the cluster's NodePort range, 30000–32767 by
default.

```text
NAME     TYPE       CLUSTER-IP      EXTERNAL-IP   PORT(S)        AGE
web-np   NodePort   10.43.111.104   <none>        80:30080/TCP   3m15s
```

```bash on:client
for n in 192.168.1.10 192.168.1.11 192.168.2.12; do echo "== $n"; curl -s -m3 http://$n:30080/cgi-bin/who || echo "(no answer)"; done
```

`curl -s` is silent apart from the page, `-m3` gives up after 3 seconds.

```text
== 192.168.1.10
web-66986cf49-gmzzp on cp from 192.168.20.100
== 192.168.1.11
web-66986cf49-mwd86 on w1 from 192.168.20.100
== 192.168.2.12
web-66986cf49-hklj4 on w2 from 192.168.20.100
```

w2's rules for the NodePort:

```bash on:w2
nft list map ip kube-proxy service-nodeports
nft list table ip kube-proxy | sed -n '/chain external-.*web-np/,/^\t}/p'
```

```text
table ip kube-proxy {
	map service-nodeports {
		type inet_proto . inet_service : verdict
		comment "NodePort traffic"
		elements = { tcp . 30080 : goto external-4OLDCMEK-default/web-np/tcp/http }
	}
}
	chain external-4OLDCMEK-default/web-np/tcp/http {
		ip saddr 10.42.0.0/16 goto service-4OLDCMEK-default/web-np/tcp/http comment "short-circuit pod traffic"
		fib saddr type local meta mark set meta mark | 0x00004000 comment "masquerade local traffic"
		fib saddr type local goto service-4OLDCMEK-default/web-np/tcp/http comment "short-circuit local traffic"
		goto local-4OLDCMEK-default/web-np/tcp/http
	}
```

For comparison, switch web-np to `Cluster` for a moment, call it six times through w2, and switch it back:

```bash on:cp
kubectl patch svc web-np -p '{"spec":{"externalTrafficPolicy":"Cluster"}}'
```

```bash on:client
for i in 1 2 3 4 5 6; do curl -s -m3 http://192.168.2.12:30080/cgi-bin/who; done
```

```bash on:cp
kubectl patch svc web-np -p '{"spec":{"externalTrafficPolicy":"Local"}}'
```

```text
web-66986cf49-mwd86 on w1 from 10.42.2.0
web-66986cf49-mwd86 on w1 from 10.42.2.0
web-66986cf49-cfw9b on cp from 10.42.2.0
web-66986cf49-c9z4l on w1 from 10.42.2.0
web-66986cf49-hklj4 on w2 from 10.42.2.1
web-66986cf49-cfw9b on cp from 10.42.2.0
```

### What happened

With `Local`, each node answered from its own pods, and every pod saw the client's own address,
`192.168.20.100`. On w2, the `service-nodeports` map sends `tcp . 30080` to web-np's external chain, which goes
straight to the Service's local endpoints without marking the packet for masquerading.

With `Cluster`, read your six
answers: w2 sent them to pods on all three nodes, and the pods saw `10.42.2.0` or `10.42.2.1`, w2's own addresses on
the pod network (its `flannel.1` and `cni0` interfaces, after w2 masqueraded the packets), instead of the user's. That is the trade:
`Local` keeps the address and saves a hop, but the node a user reaches must have a ready pod, and the load is
spread by node, not by pod.

```quiz
question: "web-np is Local. A load balancer outside the cluster sends users to all three nodes in turn. w2 has one ready web pod, cp and w1 have two each. What do the pods get?"
choices:
  - text: "w2's one pod gets about a third of all users, as much as cp's two pods together"
    correct: true
    why: "Each node uses only its own pods, so the load is shared by node first. That is why Local suits Services spread evenly over the nodes."
  - text: "Every pod gets one fifth"
    why: "That needs a node to forward to other nodes, which Local forbids."
  - text: "w2 forwards its excess to cp and w1"
    why: "With Local, a node never forwards external traffic to another node."
```

## Part 3 — Keep traffic in the rack

**Why.** Requests from rack 2 to a pod in rack 1 cross the spine twice. If rack 2 has a ready pod, the network team
wants rack 2 to use it.

**How.** You create Service `web-near` with `trafficDistribution: PreferSameZone`. The nodes already carry their
zone labels; the controller turns them into hints, and kube-proxy on each node follows the hints for its zone.

```show
title: web-near's hints, from the slice to each node's rules
text: Step through trafficDistribution PreferSameZone, from the controller writing hints to the requests of each client pod.
simplifies: The draining and the not-ready web pods are left out; they get no hints. Pod counts are from one run.
tables:
  "web-near's ready endpoints":
    columns: [endpoint, node, zone, forZones]
    rows: [["10.42.0.3", cp, rack1, "-"], ["10.42.0.4", cp, rack1, "-"], ["10.42.1.4", w1, rack1, "-"], ["10.42.1.5", w1, rack1, "-"], ["10.42.2.4", w2, rack2, "-"]]
simulate:
  - caption: You create web-near with trafficDistribution PreferSameZone. The controller writes a hint on each ready endpoint, naming the endpoint's own zone.
    tables: {"web-near's ready endpoints": {set: [["10.42.0.3", cp, rack1, rack1], ["10.42.0.4", cp, rack1, rack1], ["10.42.1.4", w1, rack1, rack1], ["10.42.1.5", w1, rack1, rack1], ["10.42.2.4", w2, rack2, rack2]]}}
  - caption: kube-proxy on w2, in rack2, uses only the endpoint hinted for rack2. cli-w2's requests all stay in rack 2.
    send: [{path: [w2], label: "rack2 only", color: "#1971c2"}]
    ports: {w2:eth1: {text: "1 backend", tone: ok}}
  - caption: kube-proxy on w1, in rack1, uses the four endpoints hinted for rack1, on cp and w1. cli-w1's requests never cross the spine.
    send: [{path: [w1, leaf1, cp], label: "rack1 only", color: "#e8590c"}]
    ports: {w1:eth1: {text: "4 backends", tone: ok}}
```

**Task 3.** Create `web-near` and check where each client pod's requests land.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-near
spec:
  selector: {app: web}
  trafficDistribution: PreferSameZone
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get endpointslice -l kubernetes.io/service-name=web-near -o yaml | grep -E 'nodeName|zone|forZones|name: rack|ready'
for c in cli-w1 cli-w2; do echo "== $c"; for i in $(seq 1 12); do kubectl exec $c -- wget -qO- -T2 http://web-near/; done | sort | uniq -c; done
```

The `grep` keeps the lines of the slice that matter here: each endpoint's `ready`, its hints (`forZones` and the
`name:` under it), its node and its zone. From one run:

```text
      ready: false
    nodeName: w2
    zone: rack2
      ready: true
      forZones:
      - name: rack1
    nodeName: cp
    zone: rack1
      ready: true
      forZones:
      - name: rack1
    nodeName: w1
    zone: rack1
      ready: true
      forZones:
      - name: rack1
    nodeName: cp
    zone: rack1
      ready: true
      forZones:
      - name: rack2
    nodeName: w2
    zone: rack2
      ready: true
      forZones:
      - name: rack1
    nodeName: w1
    zone: rack1
      ready: false
    nodeName: w1
    zone: rack1
```

```text
== cli-w1
      3 web-66986cf49-m8bpk on w1
      2 web-66986cf49-pgb4c on cp
      4 web-66986cf49-vnvwf on cp
      3 web-66986cf49-xbvtd on w1
== cli-w2
     12 web-66986cf49-q7bkz on w2
```

And web-near's chain on each worker, with web's on w2 for comparison:

```bash on:w2
nft list table ip kube-proxy | sed -n '/chain service-.*web-near/,/^\t}/p;/chain service-.*default\/web\/tcp/,/^\t}/p'
```

```text
	chain service-SUSTUHLJ-default/web/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 5 map { 0 : 10.42.0.3 . 80, 1 : 10.42.0.4 . 80, 2 : 10.42.1.4 . 80, 3 : 10.42.1.5 . 80, 4 : 10.42.2.4 . 80 }
	}
	chain service-N2HGYSBY-default/web-near/tcp/http {
		meta l4proto tcp dnat to 10.42.2.4:80
	}
```

```bash on:w1
nft list table ip kube-proxy | sed -n '/chain service-.*web-near/,/^\t}/p'
```

```text
	chain service-N2HGYSBY-default/web-near/tcp/http {
		meta l4proto tcp dnat ip to numgen random mod 4 map { 0 : 10.42.0.3 . 80, 1 : 10.42.0.4 . 80, 2 : 10.42.1.4 . 80, 3 : 10.42.1.5 . 80 }
	}
```

### What happened

Every ready endpoint got a hint naming its own zone: the four in rack 1 `forZones: rack1`, the one in rack 2
`rack2`. The two that aren't ready (the sick pod on w2 and the draining one on w1) got none. On w2, web's chain
still picks among all five ready pods, while web-near's has one destination, `10.42.2.4`, the only rack 2 pod. On
w1, web-near's chain picks among the four rack 1 pods. So cli-w2's twelve requests all stayed on w2, and cli-w1's
went to cp and w1 only.

This is a preference, not a rule: if w2's last ready pod went, the controller would stop hinting for rack 2 and w2
would use rack 1's pods, where web-local would fail. And it ignores load: rack 2's single pod now carries all of
rack 2's traffic, which is fine for a light Service and wrong for one that needs every pod working.

<details class="deeper"><summary>Going deeper: why trafficDistribution is a preference, and its values release by release</summary>

trafficDistribution replaced an annotation-driven Auto mode that, by its own
proposal's account, gave users less control and less predictability; users reported hints that weren't applied or
didn't work as expected. So the field promises only a preference an implementation may honor ([KEP-4444, "Motivation" and "Non-Goals"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution#motivation)).
The svc-primer lesson tells the longer story, from topologyKeys to today.

**The field and its values, release by release.** The field became GA in 1.33; the values
`PreferSameZone` and `PreferSameNode` were added in 1.33 as alpha by KEP-3015, became beta in 1.34 and GA in 1.35.

</details>

```quiz
question: "Why does the not-ready web pod on w2 have no forZones hint?"
choices:
  - text: "The controller writes hints only on ready endpoints; kube-proxy would never use the others anyway"
    correct: true
    why: "Hints decide which node uses which ready endpoint; a not-ready endpoint gets no new connections from any node."
  - text: "Because w2 is in a different rack from cp"
    why: "The other pod on w2 has a hint for rack2; the zone isn't the reason."
  - text: "Because trafficDistribution only applies to rack1"
    why: "It applies to every zone the nodes are labeled with."
```

## Summary

- Every node filters a Service's endpoints for itself before it writes rules, so the same Service can have different backends on every node.
- With an internal traffic policy of Local, a pod reaches only the endpoints on its own node. With none there, the connection fails; it never falls back.
- With an external traffic policy of Local, a node serves outside users from its own pods and doesn't masquerade. You saw the pods report the client's real address, and a node's address under Cluster.
- The price of Local on a NodePort: a node with no ready pod drops the traffic, and the load is shared by node, not by pod.
- Traffic distribution by zone is a preference. The controller writes a hint on each ready endpoint, and a node uses the endpoints hinted for its own zone if there are any, or all of them if not.
- You read each policy in the nodes' rules: a chain for local endpoints, an external chain for the NodePort, and a chain on w2 with only the rack 2 pod.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Internal traffic policy | Whether a pod may use a Service's endpoints on other nodes | Part 1 — A Service for the local node only |
| External traffic policy | Whether a node may forward an outside user to a pod on another node | Part 2 — A NodePort that keeps the user's address |
| Masquerade | Replacing the user's source address with the node's own, so the reply comes back through it | Concepts for this lab |
| Health check node port | A port the control plane gives a LoadBalancer Service with the Local policy, so the load balancer can skip nodes with no local pod | Concepts for this lab |
| Traffic distribution | A Service field that asks nodes to prefer endpoints close by | Part 3 — Keep traffic in the rack |
| Zone | The value of a node's zone label, here its rack, copied into each endpoint | Concepts for this lab |
| Hint | A note on a ready endpoint that names the zone that should use it | Concepts for this lab |

## Verify

```console
labctl check svc-fabric-traffic-policy
```

## Security lens

- `externalTrafficPolicy: Local` hands the real client address to the pod. That is useful for logs and allow-lists,
  and it means the pod now holds personal data (users' addresses): treat its logs that way.
- A node with no local pod drops a Local NodePort's traffic. If users can pick the node, an empty node is a quiet
  outage; put the choice behind a load balancer that health-checks the nodes, or keep the policy `Cluster`.
- `internalTrafficPolicy: Local` keeps a pod's traffic to an agent on its own node, so one node's pods can't reach
  another node's agent through the Service. It is not a security boundary: the pods' addresses are still reachable
  directly unless a network policy says otherwise.

## Further consideration

1. Your Deployment has three replicas, all in rack 1, and web-near has `PreferSameZone`. Where do rack 2's requests
   go, and what would you change so rack 2 has its own?
2. Which of the three policies would you use for a cluster-wide cache that every pod calls hundreds of times a
   second, and what would you check before you turn it on?

## Reference

- [Kubernetes: Service Internal Traffic Policy](https://kubernetes.io/docs/concepts/services-networking/service-traffic-policy/): `internalTrafficPolicy: Local`, only node-local endpoints, no fallback, GA in 1.26 (Concepts, Part 1)
- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): traffic policies, `externalTrafficPolicy: Local` keeping the source address and dropping traffic on nodes with no local endpoint (Concepts, Part 2)
- [Kubernetes: Create an External Load Balancer, preserving the client source IP](https://kubernetes.io/docs/tasks/access-application-cluster/create-external-load-balancer/#preserving-the-client-source-ip): `Cluster` hiding the client's address and maybe adding a hop, `Local` keeping it, `healthCheckNodePort` for LoadBalancer Services with `Local` (Concepts, Part 2); Cluster's "good overall load-spreading" against Local's "potentially imbalanced traffic spreading" (Concepts)
- [Kubernetes: Service, traffic distribution](https://kubernetes.io/docs/concepts/services-networking/service/#traffic-distribution): `trafficDistribution`, `PreferSameZone`, `PreferSameNode`, `PreferClose` an older alias; the NodePort range 30000–32767 (Concepts, Parts 2–3)
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): each endpoint's `zone` (Concepts, Part 3)
- [Kubernetes API: EndpointSlice](https://kubernetes.io/docs/reference/kubernetes-api/service-resources/endpoint-slice-v1/): endpoint `hints` with `forZones` (Concepts, Part 3)
- [Kubernetes: Well-known labels, topology.kubernetes.io/zone](https://kubernetes.io/docs/reference/labels-annotations-taints/#topologykubernetesiozone): the zone label (Concepts)
- [Kubernetes v1.33 release blog](https://kubernetes.io/blog/2025/04/23/kubernetes-v1-33-release/): traffic distribution for Services stable (Part 3)
- [KEP-2086: Service Internal Traffic Policy, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2086-service-internal-traffic-policy#motivation): internal traffic "has always been randomly distributed to all endpoints" (Introduction)
- [KEP-4444: Traffic Distribution for Services](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/4444-service-traffic-distribution), "Motivation" and "Non-Goals": topologyKeys deprecated since 1.21, internalTrafficPolicy for its strict same-node use, PreferLocal dropped; Auto's lack of control and predictability; a preference without strict guarantees (Concepts, Parts 1 and 3)
- [KEP-1669: Proxy Terminating Endpoints, "Motivation"](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/1669-proxy-terminating-endpoints#motivation): traffic dropped during rolling updates between health checks (Concepts)
- Andrew Sy Kim (Google), [Kubernetes v1.26: Advancements in Kubernetes Traffic Engineering](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/), Kubernetes blog, December 30, 2022: kube-proxy routing to terminating pods and failing the health check since 1.26 (Concepts)
- [KEP-2433: Topology Aware Hints](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/2433-topology-aware-hints), "Motivation" (cost and performance) and "Kube-Proxy" (ignore all hints if any endpoint lacks one, and why) (Concepts)
- [kube-proxy source, pkg/proxy/topology.go](https://github.com/kubernetes/kubernetes/blob/master/pkg/proxy/topology.go): zone hints used when every ready endpoint has one and one is hinted for the node's zone (Concepts)
- [KEP-3015: PreferSameZone and PreferSameNode](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/3015-prefer-same-node): the new values: alpha in 1.33 behind the feature gate `PreferSameTrafficDistribution`, beta in 1.34, stable in 1.35 (its kep.yaml) (Part 3)

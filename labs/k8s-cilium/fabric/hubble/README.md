# Hubble: flows from one node and from the whole cluster

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-routing` put this cluster's pods on the fabric with their own addresses. This lab is about seeing what Cilium's datapath did with their packets.

**The problem.** When a connection fails in a cluster, a packet capture shows addresses and bytes, and pod addresses come and go. Cilium's programs already see every packet and know both ends' identities, so **Hubble** records what they did with each one as a *flow*: from which pod to which, and whether it was forwarded or dropped, and why.

**Where it came from.** Hubble was announced in November 2019, and its Relay, which merges the nodes' flows into the cluster's view, came with Cilium 1.8 in June 2020; `cilium-primer`, "Going deeper: from one node's flows to the cluster's", tells that story.

**Where this lab fits.** This is the fourth of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-routing` solved. Next, `cilium-fabric-encryption` encrypts the pod traffic between the nodes.

## Before you start

- `cilium-fabric-routing`: this step starts from it solved. Pods are natively routed over the Border Gateway Protocol (BGP) to the leaves; web runs on w2, pods a (w1) and b (w2) exist.
- `cilium-primer`, Part "Hubble", explains Hubble's server, Relay, command-line client and UI.

This lab explains again everything it uses.

## Scenario

The security team suspects that something in namespace `lab` probes the web pods on ports they
don't serve. Nobody wants to start a packet capture on every node. Cilium's datapath already sees
every packet, and Hubble records what it did with each one as a *flow*. In this lab you read a
node's own flows, then the whole cluster's through Hubble Relay, build a filter that finds only the
dropped probes, follow one web request across two nodes, and open the service map in Hubble UI.

| Piece | Runs | Reached at |
|---|---|---|
| Hubble server | inside each node's agent | gRPC Remote Procedure Call (gRPC) on port 4244 of every node; locally through the agent's socket |
| Hubble Relay | Deployment `hubble-relay` | Service port 80; on cp, a port-forward to `localhost:4245`, the `hubble` client's default |
| Hubble UI | Deployment `hubble-ui` | Service port 80; on cp, a port-forward to port 12000: the lab's **Hubble UI** page |

## Concepts for this lab

**A flow.** For each packet event, the datapath can emit a record: when, from which endpoint and
identity (the number that stands for a pod's set of labels) to which, at which *observation point*, with which *verdict* (`FORWARDED`, `DROPPED`, and
others) and, for a drop, why. The Hubble server in the agent keeps the latest flows in a ring buffer
in memory and serves them to clients. Old flows fall out as new ones come in.

**Why flows and not packets.** A capture gives you addresses and bytes, and leaves you to work out which pod an address belonged to at that moment. In a cluster that is a real problem: Cilium's introduction notes that an address may live for only a few seconds ([Cilium: introduction](https://docs.cilium.io/en/v1.20/overview/intro/)). Hubble's record is written where the decision is made, by a datapath that already knows both identities, so it can say who, where and why.

What you give up is the content: a flow is a summary, and for a packet's bytes you still need a capture.

**What the ring buffer means.** The Hubble server keeps recent flows only, 4095 per node by default ([Cilium v1.20.6 Helm chart](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml)). The values file doesn't say why; the effect is a fixed number of flows, so the busier the node, the shorter its memory. That is easy to forget during an incident. Evidence you will need tomorrow has to be written somewhere else, which is what the exporter in the Security lens is for.

**One node or all.** A node's Hubble server sees only what that node's datapath handled. A request
from w1 to w2 leaves flows on both: one where it left w1's pod, one where it arrived at w2's pod.
Hubble Relay connects to every node's server and merges their streams, so one query covers the
cluster. What Relay shows is only as complete as the nodes it can reach.

**Reading `hubble observe` output.** One line per flow:

| Part | Example meaning |
|---|---|
| time | when the datapath saw the packet |
| `source:port` | namespace/pod and port, or an address with its identity |
| `->`, `<-` or `<>` | the direction relative to the observation point; `<>` where it can't tell |
| `destination:port` | the same for the other side |
| observation point | `to-endpoint`, `to-stack`, `to-network`, `from-endpoint` and so on: where in the datapath |
| verdict | `FORWARDED`, `DROPPED` (with a reason such as `Policy denied`), and others |
| summary | the protocol and flags: for Transmission Control Protocol (TCP), `TCP Flags: SYN` is the first packet of a connection, Synchronize (SYN) |

**Filters.** `hubble observe` takes filters, combined: within one kind, any may match; across kinds,
all must.

| Flag | Keeps flows |
|---|---|
| `--from-pod ns/name`, `--to-pod ns/name`, `--pod` | from, to, or either way |
| `--from-namespace`, `--to-namespace`, `--namespace` | the same by namespace |
| `--from-label`, `--to-label` | by the endpoint's labels |
| `--port`, `--protocol` | by port or protocol (`tcp`, `udp`, `icmp`, `http`, `dns`…) |
| `--verdict` | `FORWARDED`, `DROPPED`, … |
| `--last N`, `--follow` | the last N flows, or keep streaming |
| `-o json` | one JavaScript Object Notation (JSON) object per flow, every field |

**The planted traffic.** `/root/k8s/scanner.yaml` creates a pod `scanner` in namespace `lab` on w1
that asks web for its page on port 80 and tries port 8080 every 5 seconds, and a
`CiliumNetworkPolicy` that lets web's pods take TCP port 80 only. Writing policy is the subject of
the `k8s-policy` module; here it only gives Hubble drops to find.

## Part 1 — A node's flows, then the cluster's

**Why.** First see what one node knows, then what Relay adds.

```show
title: One node's view, and Relay's
text: scanner on w1 talks to web's pods on w2.
simulate:
  - caption: "scanner's request leaves w1: w1's datapath records a flow as the packet goes out to the fabric, to-network."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "scanner → web :80", color: "#1c7ed6"}
    ports:
      w1:eth1: {text: "flow on w1", tone: info}
  - caption: "It arrives at the web pod on w2: w2's datapath records its own flow, to-endpoint."
    ports:
      w2:eth1: {text: "flow on w2", tone: info}
  - caption: "Relay on the cluster asks every node's Hubble server on port 4244 and merges the streams; hubble on cp reads Relay through localhost:4245."
    send:
      - {path: [w1, leaf1, cp], label: "flows :4244", color: "#e8590c"}
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "flows :4244", color: "#e8590c", at: 0.4}
    ports:
      cp:eth1: {text: "Relay → :4245", tone: ok}
```

**Predict.** Which node's own Hubble server will show the flow where scanner's packet reaches the
web pod?

**Task 1.** Start the planted traffic, then read flows on w1's own server and through Relay.

```bash on:cp
cat /root/k8s/scanner.yaml
kubectl apply -f /root/k8s/scanner.yaml
kubectl -n lab wait --for=condition=Ready pod/scanner --timeout=180s
timeout 30 hubble status
```

`hubble status` asks Relay how many nodes it reaches and how many flows they hold. `timeout 30`
ends a `hubble` command after 30 seconds if Relay doesn't answer.

```text
Healthcheck (via localhost:4245): Ok
Current/Max Flows: 4,904/12,285 (39.92%)
Flows/s: 18.28
Connected Nodes: 3/3
```

On w1, ask the node's own server, through its agent:

```bash on:cp
kubectl -n kube-system exec $(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name) \
  -c cilium-agent -- timeout 30 hubble observe --from-pod lab/scanner --last 10
```

`--field-selector spec.nodeName=w1` picks the agent pod on w1; `hubble` inside the agent's
container talks to that node's server only.

```text
Dec 25 07:19:46.070: lab/scanner:40837 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-network FORWARDED (UDP)
Dec 25 07:19:46.071: lab/scanner:41329 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-network FORWARDED (UDP)
Dec 25 07:19:46.072: lab/scanner:46968 (ID:2817) -> default/web-7749448cdd-vc5qz:80 (ID:40480) to-network FORWARDED (TCP Flags: SYN)
Dec 25 07:19:46.072: lab/scanner:46968 (ID:2817) -> default/web-7749448cdd-vc5qz:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK)
Dec 25 07:19:46.073: lab/scanner:46968 (ID:2817) -> default/web-7749448cdd-vc5qz:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK, PSH)
Dec 25 07:19:46.074: lab/scanner:46968 (ID:2817) -> default/web-7749448cdd-vc5qz:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK, FIN)
Dec 25 07:19:46.074: lab/scanner:46968 (ID:2817) -> default/web-7749448cdd-vc5qz:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK)
Dec 25 07:19:46.076: lab/scanner:35954 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-network FORWARDED (UDP)
Dec 25 07:19:46.077: lab/scanner:41207 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-network FORWARDED (UDP)
Dec 25 07:19:46.078: lab/scanner:39660 (ID:2817) -> default/web-7749448cdd-vc5qz:8080 (ID:40480) to-network FORWARDED (TCP Flags: SYN)
```

Then through Relay:

```bash on:cp
timeout 30 hubble observe --from-pod lab/scanner --last 20
timeout 30 hubble observe --from-pod lab/scanner --last 200 -o json | jq -r '.flow.node_name' | sort | uniq -c
```

`jq -r '.flow.node_name'` prints the node each flow came from; `sort | uniq -c` counts them.

```text
…
Dec 25 07:19:53.093: lab/scanner:55581 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-endpoint FORWARDED (UDP)
Dec 25 07:19:53.093: lab/scanner:55581 (ID:2817) -> kube-system/coredns-b665f9f77-c6pc5:53 (ID:51098) to-network FORWARDED (UDP)
Dec 25 07:19:53.094: lab/scanner:54910 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 07:19:53.094: lab/scanner:54910 (ID:2817) -> default/web-7749448cdd-brn5p:8080 (ID:40480) to-network FORWARDED (TCP Flags: SYN)
Dec 25 07:19:53.094: lab/scanner:54910 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) Policy denied DROPPED (TCP Flags: SYN)
Dec 25 07:19:54.099: lab/scanner:54910 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 07:19:54.099: lab/scanner:54910 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) Policy denied DROPPED (TCP Flags: SYN)
…
```

```text
    152 cp
    200 w1
    200 w2
```

### What happened

w1's own server shows only the flows where scanner's packets left w1. Through Relay you also see
w2's flows, where they arrived at the web pods, some `FORWARDED` and some `DROPPED`. The `node_name`
count shows all three nodes: w1, where scanner runs, w2, where the web pods are, and cp, where
CoreDNS answers scanner's lookups.

```quiz
question: "Why didn't w1's own Hubble server show the flows at the web pods?"
choices:
  - text: "Each node's server only knows what that node's datapath handled; the web pods are on w2"
    correct: true
    why: "Relay is what joins the nodes' views."
  - text: "w1's ring buffer was full"
    why: "Its flows were there; the arrival flows were never on w1."
  - text: "Hubble only records drops"
    why: "It records forwarded flows too."
```

## Part 2 — A filter for the dropped probes

**Why.** On a busy cluster, "the last 20 flows" is noise. A filter keeps exactly the evidence.

```show
title: From every flow to the ones that matter
text: Three filters, all of which must match.
simulate:
  - caption: "Every flow in the cluster: DNS lookups, health checks, scanner's requests."
    ports:
      cp:eth1: {text: "all flows", tone: info}
  - caption: "--from-namespace lab: only scanner's flows. --to-label app=web: only toward the web pods."
    ports:
      cp:eth1: {text: "scanner → web", tone: info}
  - caption: "--verdict DROPPED: only the attempts the policy dropped: port 8080."
    ports:
      w2:eth1: {text: "DROPPED :8080", tone: warn}
```

**Predict.** Will the dropped flows show on w1 or on w2?

**Task 2.** Build the filter, try it, and save the flags in `/root/filter.txt`, on one line.

```bash on:cp
timeout 30 hubble observe --from-namespace lab --to-label app=web --verdict DROPPED --last 20
echo '--from-namespace lab --to-label app=web --verdict DROPPED' >/root/filter.txt
```

```text
Dec 25 07:23:09.415: lab/scanner:53254 (ID:2817) <> default/web-7749448cdd-vc5qz:8080 (ID:40480) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 07:23:09.415: lab/scanner:53254 (ID:2817) <> default/web-7749448cdd-vc5qz:8080 (ID:40480) Policy denied DROPPED (TCP Flags: SYN)
Dec 25 07:23:10.451: lab/scanner:53254 (ID:2817) <> default/web-7749448cdd-vc5qz:8080 (ID:40480) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 07:23:10.451: lab/scanner:53254 (ID:2817) <> default/web-7749448cdd-vc5qz:8080 (ID:40480) Policy denied DROPPED (TCP Flags: SYN)
Dec 25 07:23:16.423: lab/scanner:58262 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Dec 25 07:23:16.423: lab/scanner:58262 (ID:2817) <> default/web-7749448cdd-brn5p:8080 (ID:40480) Policy denied DROPPED (TCP Flags: SYN)
…
```

### What happened

Every line is scanner's SYN to port 8080 of a web pod, dropped with the reason `Policy denied`,
observed where it arrived. The check reads `/root/filter.txt` and runs your filter.

```quiz
question: "You drop --to-label app=web from the filter. What else could appear?"
choices:
  - text: "Any other dropped flow from namespace lab, to any destination"
    correct: true
    why: "Each filter removed one kind of flow; without it, scanner's drops elsewhere would show."
  - text: "Forwarded flows to web"
    why: "--verdict DROPPED still removes them."
  - text: "Nothing changes"
    why: "Filters narrow the result; removing one widens it."
```

## Part 3 — One request across two nodes

**Why.** When a request fails, you want its whole path: where it left, where it arrived, and what
came back.

```show
title: "a's request to web, flow by flow"
text: One HTTP request from pod a on w1 to a web pod on w2.
simulate:
  - caption: "a connects to web's ClusterIP; socket load balancing on w1 already chose a web pod. w1 records the SYN as it leaves for the fabric: to-network."
    ports:
      w1:eth1: {text: "to-network", tone: info}
  - caption: "The packet crosses the fabric, natively routed. w2 records it at the web pod: to-endpoint, FORWARDED."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN → pod :80", color: "#1c7ed6"}
    ports:
      w2:eth1: {text: "to-endpoint", tone: ok}
  - caption: "The reply goes back the same way and leaves flows on both nodes too."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "SYN-ACK", color: "#2f9e44"}
```

**Predict.** Will the flows show the ClusterIP or the web pod's address as the destination?

**Task 3.** Send one request and read its flows.

```bash on:cp
kubectl exec a -- wget -qO- http://web
timeout 30 hubble observe --from-pod default/a --to-label app=web --last 20
timeout 30 hubble observe --pod default/a --last 20 -o json | jq -c '{node: .flow.node_name, src: .flow.IP.source, dst: .flow.IP.destination, point: .flow.trace_observation_point, type: .flow.Type, v: .flow.verdict}'
```

The `jq -c` expression prints one compact line per flow with the fields named.

```text
web-7749448cdd-brn5p
```

```text
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-network FORWARDED (TCP Flags: SYN)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) policy-verdict:L4-Only INGRESS ALLOWED (TCP Flags: SYN)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-endpoint FORWARDED (TCP Flags: SYN)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-endpoint FORWARDED (TCP Flags: ACK)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK, PSH)
Dec 25 07:23:49.200: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-endpoint FORWARDED (TCP Flags: ACK, PSH)
Dec 25 07:23:49.202: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-network FORWARDED (TCP Flags: ACK, FIN)
Dec 25 07:23:49.202: default/a:50974 (ID:25195) -> default/web-7749448cdd-brn5p:80 (ID:40480) to-endpoint FORWARDED (TCP Flags: ACK, FIN)
…
```

```text
{"node":"w1","src":"10.42.2.199","dst":"10.42.2.165","point":"TO_ENDPOINT","type":"L3_L4","v":"FORWARDED"}
{"node":"w1","src":"10.42.2.165","dst":"10.42.2.199","point":"TO_ENDPOINT","type":"L3_L4","v":"FORWARDED"}
{"node":"w2","src":"10.42.2.199","dst":"10.42.1.81","point":null,"type":"L3_L4","v":"FORWARDED"}
{"node":"w2","src":"10.42.2.199","dst":"10.42.1.81","point":"TO_ENDPOINT","type":"L3_L4","v":"FORWARDED"}
{"node":"w2","src":"10.42.1.81","dst":"10.42.2.199","point":"TO_NETWORK","type":"L3_L4","v":"FORWARDED"}
{"node":"w1","src":"10.42.2.199","dst":"10.42.1.81","point":"TO_NETWORK","type":"L3_L4","v":"FORWARDED"}
{"node":"w1","src":"10.42.1.81","dst":"10.42.2.199","point":"TO_ENDPOINT","type":"L3_L4","v":"FORWARDED"}
{"node":"w1","src":"10.42.2.199","dst":"10.42.1.81","point":"TO_NETWORK","type":"L3_L4","v":"FORWARDED"}
{"node":"w1","src":"10.42.2.199","dst":"10.42.1.81","point":"TO_NETWORK","type":"L3_L4","v":"FORWARDED"}
…
```

### What happened

The flows name the web pod as destination, never the ClusterIP: the socket was connected to the pod
before the first packet. Each packet left flows on w1 and on w2. Hubble also showed the Domain Name
System (DNS) lookup for `web` that came before, from a to CoreDNS.

The JSON lines (from another request, with a at `10.42.2.199` on w1 and the web pods on w2) name
where on the path each flow was seen: `trace_observation_point` is `TO_NETWORK` when the packet left
the node toward the fabric and `TO_ENDPOINT` when it was handed to a pod, so one request reads
w1 `TO_NETWORK`, then w2 `TO_ENDPOINT`, and the answer w2 `TO_NETWORK`, then w1 `TO_ENDPOINT`.

The
line with `point` null is the policy verdict on w2: a verdict isn't a point on the path. `Type`
is the kind of event, `L3_L4` for all of these (an `L7` flow would come from the proxy). The DNS
lookup to CoreDNS, `10.42.2.165`, stays on w1: both of its flows are `TO_ENDPOINT`.

```quiz
question: "A user says the request never reached the web pod. Which flows would prove it did?"
choices:
  - text: "A flow on w2 at the web pod's endpoint (to-endpoint) with verdict FORWARDED"
    correct: true
    why: "That is the datapath delivering the packet to the pod."
  - text: "A flow on w1 leaving pod a"
    why: "That shows it left, not that it arrived."
  - text: "Any flow with the ClusterIP"
    why: "There are none here; socket load balancing chose the pod already."
```

## Part 4 — The service map in Hubble UI

**Why.** A picture of who talks to whom is quicker to read than a list of flows.

```show
title: Hubble UI through PYITE
text: The UI on cp, through a port-forward and the lab's page proxy.
simulate:
  - caption: "Hubble UI runs as a pod; its Service answers on port 80. cp keeps a port-forward from its port 12000 to it."
    ports:
      cp:eth1: {text: "UI :12000", tone: info}
  - caption: "The UI asks Relay for flows and draws each identity as a box and each conversation as an arrow."
    send:
      - {path: [cp, leaf1, w1], label: "flows", color: "#e8590c"}
```

**Predict.** Which boxes will the namespace `lab` show?

**Task 4.** Open the **Hubble UI** page of this lab (cp, port 12000), choose namespace `lab`, then
`default`.

### What happened

In `lab`, scanner points at web, with the dropped flows marked. In `default`, a points at web, and
web's boxes show the ports they were reached on. The map comes from the same flows you filtered on
the command line.

```quiz
question: "Where does Hubble UI get its flows?"
choices:
  - text: "From Hubble Relay, which gathers them from every node's Hubble server"
    correct: true
    why: "The UI is a client of Relay, like the hubble command on cp."
  - text: "From packet captures on the nodes"
    why: "Hubble records the datapath's events; it doesn't capture packets."
  - text: "From the API server"
    why: "Flows never go through the API server."
```

## Part 5 — Hubble's metrics: counts without Relay

**Why.** Flows are evidence of single packets, and the ring buffer forgets them. To see that drops
are happening at all, how many and why, over days, a monitoring system wants *counters*. Hubble
can keep them in every agent and serve them over Hypertext Transfer Protocol (HTTP) in the Prometheus text format, so any
monitoring system, or `curl`, can read them. No Prometheus server is needed to look.

**Why counts need care.** A metric forgets the details of individual flows, and every label you add brings some of them back: a label with the pod's name makes a separate series for each pod. Hubble limits the damage by removing the series bound to a pod one minute after that pod is deleted ([Cilium: monitoring and metrics](https://docs.cilium.io/en/v1.20/observability/metrics/)). A good division of labor is to let the metric tell you that drops are rising, and the flows tell you whose they are.

**How.** Hubble's metrics are off until the release lists them in `hubble.metrics.enabled`. Each
name turns on one family; options after a colon add labels.

| In `/root/k8s/hubble-metrics.yaml` | Counts | Labels |
|---|---|---|
| `drop:sourceContext=namespace;destinationContext=namespace` | `hubble_drop_total`: dropped packets | `reason`, `protocol`, and here `source` and `destination` namespaces |
| `flow` | `hubble_flows_processed_total`: every flow | `protocol`, `type`, `subtype`, `verdict` |
| `tcp` | `hubble_tcp_flags_total`: TCP packets by flag | `flag`, `family` |
| `dns` | `hubble_dns_queries_total` and the answers | the query and answer types |

Each agent serves its own node's counters on port 9965 (the chart's `hubble.metrics.port`), on the
node's own addresses: the agent runs in the host network. A counter only grows, and starts from
zero when the agent restarts.

```show
title: Counters on every node
text: scanner's 8080 attempts are dropped at the web pods on w2, and w2's counter grows.
simulate:
  - caption: "scanner on w1 tries web on port 8080; w2's datapath drops the SYN at the web pod (Policy denied)."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "SYN :8080", color: "#e03131"}
    ports:
      w2:eth1: {text: "drop +1", tone: bad}
  - caption: "w2's agent adds one to hubble_drop_total with reason POLICY_DENIED, from namespace lab to default, and serves it on port 9965."
    ports:
      w2:eth1: {text: ":9965/metrics", tone: info}
```

**Predict.** On which node will `hubble_drop_total` for scanner's attempts grow: w1, where scanner
runs, or w2, where web runs?

**Task 5.** Upgrade the release with the metrics file, then read the drop counters on w2 and on w1.

```bash on:cp
cat /root/k8s/hubble-metrics.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml \
  -f /root/k8s/hubble-metrics.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
kubectl exec a -- wget -qO- http://web
```

The restart empties every agent's ring buffer too; the last line sends Part 3's request once more,
so its flows are there to read again. Wait half a minute for a few of scanner's rounds, then:

```bash on:w2
curl -s http://127.0.0.1:9965/metrics | grep -E '^hubble_drop_total'
curl -s http://127.0.0.1:9965/metrics | grep -E '^hubble_flows_processed_total' | head -5
```

```bash on:w1
curl -s http://127.0.0.1:9965/metrics | grep -E '^hubble_drop_total'
```

`curl -s` fetches the page silently; `grep -E '^hubble_drop_total'` keeps the counter's lines, one
per combination of labels.

For example, from one run:

```text
hubble_drop_total{destination="",protocol="ICMPv6",reason="UNSUPPORTED_L3_PROTOCOL",source=""} 2
hubble_drop_total{destination="default",protocol="ICMPv4",reason="POLICY_DENIED",source=""} 28
hubble_drop_total{destination="default",protocol="TCP",reason="POLICY_DENIED",source="lab"} 164
```

```text
hubble_flows_processed_total{protocol="ICMPv4",subtype="",type="Drop",verdict="DROPPED"} 14
hubble_flows_processed_total{protocol="ICMPv4",subtype="",type="PolicyVerdict",verdict="DROPPED"} 14
hubble_flows_processed_total{protocol="ICMPv4",subtype="to-endpoint",type="Trace",verdict="FORWARDED"} 6
hubble_flows_processed_total{protocol="ICMPv4",subtype="to-network",type="Trace",verdict="FORWARDED"} 13
hubble_flows_processed_total{protocol="ICMPv4",subtype="to-stack",type="Trace",verdict="FORWARDED"} 2
```

```text
hubble_drop_total{destination="",protocol="ICMPv6",reason="UNSUPPORTED_L3_PROTOCOL",source=""} 1
```

and on w2 again, 20 seconds later:

```text
hubble_drop_total{destination="",protocol="ICMPv6",reason="UNSUPPORTED_L3_PROTOCOL",source=""} 2
hubble_drop_total{destination="default",protocol="ICMPv4",reason="POLICY_DENIED",source=""} 28
hubble_drop_total{destination="default",protocol="TCP",reason="POLICY_DENIED",source="lab"} 220
```

### What happened

On w2, scanner's attempts are one line: `protocol="TCP"`, `reason="POLICY_DENIED"`, from
namespace `lab` to namespace `default`, and the number grows with every round (164, then 220 twenty
seconds later). On w1, where scanner runs, there is no such line: the policy is web's ingress
policy, so w2, where web runs, drops the packets and counts them. w1 only counts the IPv6 router
solicitations its datapath doesn't handle, `UNSUPPORTED_L3_PROTOCOL`, as w2 does.

w2 also counted 28 Internet Control Message Protocol (ICMP) echoes denied toward `default` with an
empty `source`: the namespace label is empty when the sender isn't a pod, and it stays at 28 because
nothing sends them any more. `hubble_flows_processed_total` counts every flow by `type` (`Drop`,
`PolicyVerdict`, `Trace`) and `subtype`, the observation point in lower case. The counters began
at zero when the upgrade restarted the agents, and so did the ring buffers: the flows of Part 3's
request are gone from them, which is why Task 5 sends a's request once more.

```quiz
question: "hubble_drop_total on w2 grew by 12 in a minute, and hubble observe --verdict DROPPED --last 5 shows only 5 flows. Which is the better evidence that scanner keeps probing?"
choices:
  - text: "The counter: it counts every drop since the agent started; the flows are only the latest in a ring buffer"
    correct: true
    why: "--last 5 asks for five flows; the counter is the running total."
  - text: "The flows, because counters can be wrong"
    why: "Both come from the same drop events; the counter just keeps a total instead of each event."
  - text: "Neither: drops aren't counted on the destination's node"
    why: "Policy for web's ingress is enforced on w2, where web runs, so w2 counts the drop."
```

## Summary

- A flow is the datapath's own record of one packet: when, from which pod to which, where on the path it was seen, and the verdict.
- Each node's Hubble server sees only what that node handled. Relay merges every node's flows, so one query covers the cluster.
- Flows sit in a ring buffer in memory, so old ones disappear. Evidence you need later must be written somewhere else.
- Filters of different kinds must all match, and filters of one kind are alternatives. You built one that kept only the dropped probes.
- One request leaves flows on both nodes. The flow that shows delivery is the one at the receiving pod.
- A drop by a pod's ingress policy is recorded and counted on the node where that pod runs, not on the sender's.
- Metrics count drops from the moment the agent starts and tell you that something is happening. Flows tell you whose packets they are.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow | A record of one packet event in the datapath | Concepts for this lab |
| Observation point | The place in the datapath where a flow was recorded | Concepts for this lab |
| Verdict | What the datapath did with the packet, such as forwarded or dropped | Concepts for this lab |
| Ring buffer | The fixed number of recent flows a node keeps in memory | Concepts for this lab |
| Hubble server | The part of each agent that records its node's flows and serves them | Concepts for this lab |
| Hubble Relay | The service that merges every node's flows into one stream | Concepts for this lab |
| Service map | Hubble UI's picture of who talks to whom, drawn from flows | Part 4 — The service map in Hubble UI |
| Counter | A number that only grows, and starts from zero when the agent restarts | Part 5 — Hubble's metrics: counts without Relay |
| Label (of a metric) | A property that splits a count into separate series, such as the drop reason | Part 5 — Hubble's metrics: counts without Relay |

## Verify

```console
labctl check cilium-fabric-hubble
```

## Security lens

- Flows show who talks to whom across the whole cluster. Notice it: anyone who can reach Relay can
  read them. Stop it: Relay's Service stays inside the cluster, Transport Layer Security (TLS)
  between Relay and the servers is on, and only operators may port-forward in `kube-system`.
- Dropped flows are evidence of probing. Notice it: `hubble observe --verdict DROPPED --follow`.
  Stop it: send flows to a log store with Hubble's exporter, so they outlive the ring buffer.

## Further consideration

1. The ring buffer holds a fixed number of flows per node. On a busy node, how long would the
   evidence for Part 2 survive?
2. How would you prove, with Hubble alone, that a pod's traffic left the node encrypted?

## Reference

- [Cilium 1.20: Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/): the server in the agent, Relay, the CLI and UI (Concepts)
- [Cilium 1.20: setting up Hubble](https://docs.cilium.io/en/v1.20/observability/hubble/setup/): Relay, port 4244 on every node, `hubble status`, `localhost:4245` (Scenario, Part 1)
- [Cilium 1.20: inspecting flows with the Hubble CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe` and its filters, the flow line, `-o json` (Concepts, Parts 1–3)
- [Cilium 1.20: Hubble UI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-ui/): the service map (Part 4)
- [Cilium 1.20: system requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/): ports 4244 and 4245 (Scenario)
- [Cilium v1.20.6 Helm chart, Hubble UI Service](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/templates/hubble-ui/service.yaml) and [Hubble Relay Service](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/templates/hubble-relay/service.yaml): port 80 (Scenario)
- [Cilium 1.20: layer 3 and 4 policy](https://docs.cilium.io/en/v1.20/security/policy/language/): `CiliumNetworkPolicy` with `toPorts` (Concepts)
- [Cilium 1.20: monitoring and metrics](https://docs.cilium.io/en/v1.20/observability/metrics/): Hubble metrics, `hubble.metrics.enabled`, the `drop`, `flow`, `tcp` and `dns` families and their labels, context options (Part 5)
- [Cilium 1.20: Helm reference](https://docs.cilium.io/en/v1.20/helm-reference/): `hubble.metrics.port` (9965), `hubble.metrics.enabled` (Part 5)
- [Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the text format (Part 5)
- [jq manual](https://jqlang.org/manual/): `-r`, `-c`, object construction (Parts 1, 3)
- [Cilium 1.20: introduction](https://docs.cilium.io/en/v1.20/overview/intro/), "Why Cilium & Hubble?": addresses that live only a few seconds (Concepts)
- [Cilium v1.20.6 Helm chart, values file](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml): the number of recent flows Hubble keeps, 4095 by default (Concepts)

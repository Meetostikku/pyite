# A triage method for cluster networks

## Introduction

**What it is.** Triage is deciding what to look at first. This lesson is a triage method for a Kubernetes cluster's network: a fixed order of six questions for the commonest ticket there is, "the app can't reach X", with the command that answers each one on three different network stacks.

**The problem it solves.** Picture a help desk at a large office building. A tenant calls: "I can't get through to accounting." The caller doesn't know whether the number is wrong, the line is cut, accounting moved floors, or the receptionist was told not to put calls through. A good help desk doesn't guess. It asks the same questions in the same order every time, starting with the cheapest one to answer: "Which number did you dial?"

A ticket that says "the app can't reach X" is that call. Between a pod and its destination stand at least six pieces that can each stop the request: the name lookup, the network policy, the Service and its list of backends, the node's routes, the tunnel or the fabric under it, and the kernel's memory of earlier connections. Each piece is made by a different component, and each CNI (Container Network Interface) plugin builds some of them its own way.

**Where it came from.** Chris Jones's chapter on troubleshooting in Google's book on site reliability engineering (SRE) describes the work as a loop: observe, form a theory that explains what you see, and test it, either by comparing the system's state with the theory or by changing something and watching the result ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)).

The same chapter lists the ways the loop goes wrong, and one of them is the reason for a fixed order: latching on to the cause of the last problem, as if what happened once must be happening again. The six questions are a ready-made list of theories, each with a test that takes one command, so last week's outage gets no head start.

**Where it's used today.** The Kubernetes documentation's own guide to debugging Services asks its questions in a fixed order too: does the Service exist, does a network policy affect the pods, does the Service work by name and by address, does it have EndpointSlices, do the pods work, and is kube-proxy working ([Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/)). This lesson extends that habit below the Service, to the routes, the tunnel and the kernel.

**Where this lesson fits.** This lesson gives one order for the six questions, the reason for the order, and, for each question, the command that answers it on the three stacks this area teaches: **flannel with kube-proxy** (k3s's defaults), **Calico** and **Cilium**. It ends with the whole method on one page. It is the first lesson of the packet walk and troubleshooting module, which follows the Gateway API module. `k8sops-packet-walk` then proves one working request hop by hop, `k8sops-incident` applies the method to an incident, and `k8sops-dns-debug` goes deep on the first question. The module ends beyond one cluster, with `k8sops-reading-beyond`, `k8sops-clustermesh`, `k8sops-reading-openshift` and `k8sops-ovn-kubernetes`.

## Before you start

- `platform-kubernetes-troubleshooting` (required): three tickets on one cluster, one per job of the network. This lesson turns that habit into one order of questions for any cluster.
- The `platform-kubernetes` series (required), especially `platform-kubernetes-services`, `platform-kubernetes-pod-network` and `platform-kubernetes-network-policy`: every check below for flannel with kube-proxy is taught there.
- `calico-primer` and the `calico-fabric` series (recommended): the Calico column of each table.
- The modules `k8s-services`, `k8s-ebpf`, `k8s-cilium` and `k8s-policy` (recommended): the kube-proxy modes, eBPF on a node, Cilium and policy in depth. This lesson names their tools; those modules teach them.

## The problem: "the app can't reach X"

The Introduction's six pieces, with who builds each one and how each can stop a request:

```show
title: Six pieces, six owners
text: Step through the six pieces a request from the app to X depends on, who builds each one, and how each can stop the request.
simplifies: The pieces are drawn as a chain in the order this lesson asks about them. On a real node the conntrack entry is made when the Service address is translated, before the route lookup; the reply is left out.
stage:
  nodes:
    app: {at: [40, 60], kind: host, label: "the app's pod"}
    name: {at: [300, 60], kind: server, label: "1 name lookup"}
    pol: {at: [560, 60], kind: server, label: "2 network policy"}
    svc: {at: [820, 60], kind: server, label: "3 Service, backends"}
    rt: {at: [820, 240], kind: router, label: "4 node routes"}
    tun: {at: [560, 240], kind: router, label: "5 tunnel or fabric"}
    ct: {at: [300, 240], kind: server, label: "6 conntrack"}
    x: {at: [40, 240], kind: host, label: X}
  links: [app-name, name-pol, pol-svc, svc-rt, rt-tun, tun-ct, ct-x]
simulate:
  - caption: "The name lookup is CoreDNS's work. A wrong or missing answer stops the request before a single packet goes to X."
    send: [{from: app, to: name, label: "which address is X?"}]
    ports: {name:app: {text: CoreDNS, tone: info}}
  - caption: "Network policy is enforced by the CNI plugin or a policy agent such as kube-router. A drop here is silent: the app just waits."
    send: [{from: name, to: pol, label: "request to X"}]
    ports: {pol:name: {text: "CNI or agent", tone: info}}
  - caption: "The Service's backends come from the EndpointSlice controller; the translation to one of them is the service proxy's, kube-proxy or Cilium."
    send: [{from: pol, to: svc, label: "request to X"}]
    ports: {svc:pol: {text: service proxy, tone: info}}
  - caption: "The routes to other nodes' pods are written by the CNI plugin, and, without a tunnel, must also be known to every router in the fabric."
    send: [{from: svc, to: rt, label: "to a pod address"}]
    ports: {rt:svc: {text: CNI plugin, tone: info}}
  - caption: "The tunnel is the CNI plugin's too, but it rides on links someone else runs: a blocked port or a too-small link stops it there."
    send: [{from: rt, to: tun, label: "wrapped for the far node"}]
    ports: {tun:rt: {text: "CNI + fabric", tone: info}}
  - caption: "Conntrack is the kernel's own memory of the connection. Here every piece holds and the request reaches X; when one doesn't, the next sections find which."
    send: [{from: tun, to: ct, label: "request to X"}, {from: ct, to: x, label: delivered}]
    ports: {ct:tun: {text: kernel, tone: info}, x:ct: {text: reached, tone: ok}}
```

```quiz
question: "A teammate says: \"The pods are Running and Ready, so the network can't be the problem.\" Why isn't that enough?"
choices:
  - text: "Ready says the pod passes its own checks; the name lookup, policy, Service backends, routes, tunnel and conntrack are each built elsewhere and can still stop the request"
    correct: true
    why: "Each of the six pieces is made by a different component, so a healthy pod rules out none of them."
  - text: "It is enough: a Ready pod is reachable from every other pod"
    why: "A policy drop or a missing route leaves both pods Ready while the request between them fails."
  - text: "Ready only matters for Deployments, not for networking"
    why: "Readiness does matter to networking: only ready pods are listed as a Service's backends. It just doesn't cover the other pieces."
```

```quiz
question: "Why ask the same questions in the same order on every ticket, instead of starting with whatever broke last time?"
choices:
  - text: "So the cheapest and likeliest causes are ruled out first, and no piece is skipped because of a hunch"
    correct: true
    why: "Each answered question narrows where the fault can be; a fixed order makes that narrowing complete and repeatable."
  - text: "Because the fault is almost always DNS"
    why: "DNS comes first because it is cheap to check and everything depends on it, not because it is always the cause."
  - text: "Because Kubernetes requires the checks in this order"
    why: "Kubernetes requires nothing of the kind; the order is a habit for triage, and the symptom shape may tell you to start elsewhere."
```

## Concepts for this lesson

- **Triage**: deciding what to look at first, from the evidence you have, so that the likeliest and cheapest causes are ruled out before the rare and expensive ones.
- **Symptom shape**: how a failure looks from the client: an error at once (something answered "no"), a hang until a timeout (packets vanish), or a failure only for large transfers.
- **CoreDNS**: the Domain Name System (DNS) server in the cluster. Every pod's `/etc/resolv.conf` points at its Service, `kube-dns`.
- **EndpointSlice**: the Kubernetes object that lists the ready pod addresses and ports behind a Service. The service proxy translates the Service's address into one of them.
- **Service proxy**: whatever rewrites a Service's virtual address (a **ClusterIP**) to a pod's address on the sending node: kube-proxy's iptables or nftables rules, or Cilium's extended Berkeley Packet Filter (eBPF) programs and maps.
- **Verdict**: what policy decided for one flow: forwarded (allowed) or dropped, ideally with the policy that decided it.
- **Encapsulation**: wrapping a pod's packet in an outer packet between two nodes (Virtual Extensible LAN (VXLAN), Generic Network Virtualization Encapsulation (Geneve) or IP-in-IP). It costs bytes, so the pod's **MTU** (Maximum Transmission Unit, the largest packet an interface sends) must be smaller than the node's.
- **Connection tracking (conntrack)**: the kernel's table of live connections and the address translation chosen for each. Later packets of a connection follow its entry, not the rules.

## The order: six questions from the name to the kernel's memory

**The plain idea.** A plumber with a dry tap checks the tap, then the valve under the sink, then the pipe in the wall, then the main. Each check is cheaper than the next, and each one that passes narrows where the fault can be. The order below works the same way: it starts nearest the application, where checks are one command in the pod, and moves outward to the fabric and into the kernel.

**The six questions.**

| # | Question | Why it comes here |
|---|---|---|
| 1 | **DNS**: does the name resolve, to the address you expect? | A client can't send a single packet to X until the name is an address, and a wrong or missing answer looks to the user exactly like "can't reach" |
| 2 | **Policy**: is any policy dropping this flow? | Policy drops are silent by design, so they look like a dead network. Every stack can tell you its verdict, which is quick to read |
| 3 | **Service and EndpointSlice**: does the Service have ready backends, and does the node translate to them? | An empty backend list is the most common reason a Service "doesn't answer" while its pods look healthy |
| 4 | **Node routing**: does the sending node have a route to the far pod's address, and does the fabric? | Once the destination is a pod address, delivery is routing, which is where flannel, Calico and Cilium differ most |
| 5 | **Encapsulation and MTU**: does the tunnel reach the other node, and do large packets fit? | Small packets (pings, handshakes) often pass when large ones don't, so this hides behind a "mostly works" |
| 6 | **Conntrack**: is an old entry steering the connection somewhere stale? | Rare, but it explains failures that the rules alone can't: the rules are right and the traffic still goes to the wrong place |

**Symptom shape shortcuts the order.** An error at once means something answered: a DNS server said "no such name" (NXDOMAIN), or a node or pod refused the connection with a reset (RST) or an Internet Control Message Protocol (ICMP) error. Start at questions 1 and 3.

A hang means packets vanish without an answer: a policy drop, a missing route, a blocked tunnel. Start at questions 2, 4 and 5. Small requests working while large ones hang points straight at question 5.

The order is a default, not a rule: the evidence you have decides where you start, and every answer must be evidence from the cluster, not a reading of the configuration.

**What the order costs, and when to leave it.** Working from one end of a stack to the other is complete, but in the worst case you check everything. The SRE chapter's alternative for a long stack is bisection: test in the middle, keep the half that fails, and repeat.

For a cluster the natural middle is a request from the client's pod straight to a backend pod's address. If that works, routing, the tunnel and policy between these two pods are fine, and what remains is the name and the Service; if it fails, the name and the Service can wait. One caution: the two paths are not quite the same packet, so a failure that needs the Service's own translation, or only large replies, can still hide from this one test.

**Ask what changed, too.** A working system tends to keep working until something acts on it, such as a new configuration or a different load, so a recent change is a good place to look; the SRE chapter calls this inertia. It gives you a better first theory, not a proof. A change that landed an hour before the ticket still has to explain the symptom, and the question that belongs to it still has to come back with evidence.

```mermaid
flowchart TD
  S["the app can't reach X"] --> Shape{"how does it fail?"}
  Shape -->|"error at once"| Q1["1 DNS: does the name resolve?"]
  Shape -->|"hangs"| Q2["2 policy: any drop verdict?"]
  Shape -->|"only large transfers"| Q5
  Q1 -->|"yes"| Q2
  Q2 -->|"no drop"| Q3["3 Service: EndpointSlice has ready backends?"]
  Q3 -->|"yes, and translated"| Q4["4 routing: route to the far pod, both ways?"]
  Q4 -->|"yes"| Q5["5 encap and MTU: tunnel crosses, large packets fit?"]
  Q5 -->|"yes"| Q6["6 conntrack: a stale entry?"]
```

```show
title: One request, six questions
text: Step through a request from the orders pod on w2 to http://shop/, whose pods run on w1, and the question you ask at each place it can stop.
simplifies: One request and one shop pod; the reply, the second shop pod and the leaves of the fabric are left out. Node names and pod ranges follow the platform-kubernetes plan.
stage:
  nodes:
    orders: {at: [40, 40], kind: host, label: "orders pod on w2"}
    dns: {at: [300, 40], kind: server, label: CoreDNS}
    w2: {at: [40, 240], kind: server, label: "w2 kernel"}
    fab: {at: [330, 240], kind: router, label: fabric}
    w1: {at: [620, 240], kind: server, label: "w1 kernel"}
    shop: {at: [620, 40], kind: host, label: "shop pod 10.42.1.x"}
  links: [orders-dns, orders-w2, w2-fab, fab-w1, w1-shop]
simulate:
  - caption: "Question 1, DNS: orders asks CoreDNS for the name shop. Without an address, nothing else happens."
    send: [{from: orders, to: dns, label: "A? shop"}, {from: dns, to: orders, label: "shop → ClusterIP"}]
    ports: {orders:dns: {text: "1 · DNS", tone: info}}
  - caption: "Question 2, policy: the request leaves the pod. A policy on the sending side, or later on the receiving side, may drop it here without a word."
    send: [{from: orders, to: w2, label: "SYN to ClusterIP:80"}]
    ports: {orders:w2: {text: "2 · policy", tone: info}}
  - caption: "Question 3, Service: the service proxy on w2 rewrites the ClusterIP to a shop pod's address from the EndpointSlice. An empty slice means there is nobody to rewrite to."
    ports: {w2:orders: {text: "3 · Service", tone: info}}
  - caption: "Question 4, routing: w2 looks up 10.42.1.x. It needs a route to w1's pod range, and the fabric needs one too if nothing wraps the packet."
    send: [{from: w2, to: fab, label: "to 10.42.1.x"}]
    ports: {w2:fab: {text: "4 · route", tone: info}}
  - caption: "Question 5, encapsulation and MTU: in an overlay the packet travels inside an outer header between the nodes. The tunnel must reach w1, and the packet plus the header must fit every link."
    send: [{from: fab, to: w1, label: "outer w2 → w1"}]
    ports: {fab:w1: {text: "5 · encap, MTU", tone: info}}
  - caption: "Question 6, conntrack: w2 remembered which pod this connection went to. If that memory is stale, later packets follow it, not the rules. Here everything holds, and the SYN reaches shop."
    send: [{from: w1, to: shop, label: "SYN delivered"}]
    ports: {w1:shop: {text: "6 · conntrack", tone: ok}}
```

```quiz
question: "A user says the shop page loads its text but every product image hangs. Pings from the client pod to the shop pods work. Which question do you ask first?"
choices:
  - text: "Question 5: encapsulation and MTU"
    correct: true
    why: "Small packets passing while large transfers hang is the shape of a packet that is too big for some link once the tunnel header is added."
  - text: "Question 1: DNS"
    why: "The page's text loaded, so the name resolved; DNS doesn't depend on the size of the reply's images."
  - text: "Question 3: the Service's EndpointSlice"
    why: "With no backends nothing would load at all, text included."
```

## Question 1: does the name resolve?

**The plain idea.** Before you blame the phone line, check that you dialed the right number. A pod reaches a Service by name, through CoreDNS, and a wrong answer (or none) is the cheapest fault to find.

**How a pod looks a name up.** The kubelet writes each pod's `/etc/resolv.conf`: a `nameserver` line with the `kube-dns` Service's address, a `search` list (`<namespace>.svc.cluster.local svc.cluster.local cluster.local` and the node's own domains) and `options ndots:5`. With `ndots:5`, a name with fewer than five dots is tried with each search domain first, so `shop` from namespace `shop` becomes `shop.shop.svc.cluster.local`. A pod in another namespace that asks for plain `shop` gets an answer only if its own namespace has a `shop` Service, and the wrong one if it does.

**Why short names cost extra queries.** The search list exists so that an application can ask for a neighbor by its short name and move between clusters whose domain differs. Tim Hockin, explaining the design in 2016, called it a tradeoff between automagic and performance ([kubernetes issue 33554](https://github.com/kubernetes/kubernetes/issues/33554#issuecomment-266251056)): lookups within a namespace are the vast majority, so they were made short, and the names that pay for it are the external ones, which walk the whole search list before they are asked for as written.

For triage, this means a CoreDNS log full of "no such name" answers is normal. Look for the last query of a lookup, not the first. The reasons for the number five are in this module's lab on cluster DNS.

**The checks, in order.** They are the same on every CNI, because CoreDNS is the same:

| Check | Command | A bad answer means |
|---|---|---|
| resolve from the pod | `kubectl exec -it <pod> -- nslookup <name>` | `can't resolve`: go on down this table |
| the pod's resolver | `kubectl exec <pod> -- cat /etc/resolv.conf` | a wrong `nameserver` or no `cluster.local` in `search`: the pod's DNS settings (`dnsPolicy`, `dnsConfig`) |
| CoreDNS is running | `kubectl get pods -n kube-system -l k8s-app=kube-dns` | no pods, or not Ready: the DNS add-on itself |
| its Service has backends | `kubectl get endpointslice -n kube-system -l kubernetes.io/service-name=kube-dns` | no addresses: the Service selects no ready CoreDNS pod (question 3, for DNS itself) |
| CoreDNS's own view | `kubectl logs -n kube-system -l k8s-app=kube-dns` | errors in its configuration, the Corefile, or in reaching upstream servers |

Arguments, once: `kubectl exec -it <pod> -- <command>` runs a command inside a running pod (`-i` keeps standard input open, `-t` gives it a terminal, `--` ends kubectl's own options). `-n kube-system` picks the namespace; `-l k8s-app=kube-dns` selects by label, and CoreDNS keeps the old label `k8s-app=kube-dns` for compatibility. When the pod's image has no `nslookup`, `kubectl debug -it <pod> --image=<image> --target=<container>` adds a temporary debug container to it, sharing the pod's network namespace; in PYITE the image must come from the lab's own registry, never the internet.

**What the CNI changes.** Nothing in the answer, but how you see the query travel. With flannel and kube-proxy, capture UDP port 53 on the pod's host-side interface. On Cilium, use Hubble, its flow viewer: `hubble observe --pod <namespace>/<pod>` lists the pod's flows, each with a verdict, so one command tells you whether the query left the pod and whether policy let it through.

**Seeing the query names.** By default those flows are Layer 3 and 4 events: a flow to UDP or TCP port 53 on CoreDNS, not the name asked for. Hubble shows the query names only when Cilium's DNS proxy sees the queries, which takes a CiliumNetworkPolicy for that pod with a Layer 7 DNS rule (`rules: dns:`).

Mind that such a rule also restricts: only the names it matches are allowed, so a rule with `matchPattern: "*"` is the one that inspects and allows every query. A query that leaves and gets no answer is often not DNS at all: it is question 2, a policy that allows the application's traffic and forgot DNS, which you met in `platform-kubernetes-network-policy`.

```show
title: A short name and the search list
text: Step through what the resolver in the orders pod, in namespace shop, does with the name shop.
simplifies: One query type (A) and one answer; the AAAA queries a resolver also sends, and caching, are left out.
stage:
  nodes:
    orders: {at: [60, 140], kind: host, label: "orders pod, ns shop"}
    dns: {at: [560, 140], kind: server, label: "CoreDNS (kube-dns)"}
  links: [orders-dns]
tables:
  "orders: /etc/resolv.conf":
    columns: [line, value]
    rows:
      - [nameserver, "kube-dns ClusterIP"]
      - [search, "shop.svc.cluster.local svc.cluster.local cluster.local"]
      - [options, "ndots:5"]
simulate:
  - caption: "The application asks for shop. The name has no dots, fewer than ndots:5, so the resolver tries the search domains first, starting with the pod's own namespace."
    send: [{from: orders, to: dns, label: "A? shop.shop.svc.cluster.local"}]
  - caption: "A Service named shop exists in namespace shop, so CoreDNS answers with its ClusterIP. The lookup is done; the other search domains are never tried."
    send: [{from: dns, to: orders, label: "ClusterIP of shop"}]
    ports: {orders:dns: {text: "resolved", tone: ok}}
  - caption: "The same pod asks for cart, a Service that lives in namespace store. Each search domain gets NXDOMAIN, because the short name is only looked for in the pod's own namespace first."
    send: [{from: orders, to: dns, label: "A? cart.shop.svc…"}, {from: dns, to: orders, label: NXDOMAIN, color: "#c92a2a"}]
    ports: {orders:dns: {text: "NXDOMAIN", tone: bad}}
  - caption: "Asking for cart.store, or the full name cart.store.svc.cluster.local, finds it. A fault at question 1 is often a name, not a network."
    send: [{from: orders, to: dns, label: "A? cart.store.svc…"}, {from: dns, to: orders, label: "ClusterIP of cart"}]
    ports: {orders:dns: {text: "resolved", tone: ok}}
```

```quiz
question: "From namespace pay, `nslookup api` returns NXDOMAIN, but `nslookup api.backend` works. What is wrong?"
choices:
  - text: "Nothing in the network: the Service is in namespace backend, and the short name is looked for in the pod's own namespace"
    correct: true
    why: "The search list starts with pay.svc.cluster.local, and a Service's name is only unique within its namespace."
  - text: "CoreDNS is down"
    why: "Then api.backend would fail too; CoreDNS answered both queries."
  - text: "A policy drops the DNS query"
    why: "A dropped query gets no answer and times out; NXDOMAIN is an answer from CoreDNS."
```

## Question 2: is a policy dropping the flow?

**The plain idea.** A building's security desk turns visitors away without telling the person they came to see. Network policy does the same: the dropped packet gets no answer, and the client waits. So you don't wait for an error; you ask the policy engine for its verdict.

**What to know before asking.** Kubernetes NetworkPolicy only allows. A pod that no policy selects accepts everything; once a policy selects a pod for ingress or egress, only what some policy allows in that direction gets through, and policies add up. A flow needs to be allowed twice when both ends are isolated: as egress on the client's side and as ingress on the server's. Calico and Cilium add their own policy kinds on top, which can also deny, and are cluster-wide or ordered; those are in `k8s-policy`.

**The commands, per stack.** On k3s, the policy agent that works beside flannel is kube-router.

| Stack | Which policies exist | The verdict for one flow |
|---|---|---|
| flannel + kube-router (k3s) | `kubectl get networkpolicy -A`, then `kubectl describe networkpolicy -n <ns> <name>` | on the node, kube-router's chains: `iptables-save \| grep KUBE-NWPLCY` for each policy's rules, and `tcpdump -nni nflog:100` for the drops kube-router logs to netfilter log group 100 |
| Calico | the same `kubectl` commands, plus Calico's own: `calicoctl get networkpolicy --all-namespaces -o wide` and `calicoctl get globalnetworkpolicy -o wide` | Calico Whisker's flow log shows each flow's action (allow or deny) and the policies that touched it; it needs an operator or Helm installation, not the manifest the `calico-fabric` labs use |
| Cilium | `kubectl get networkpolicy,ciliumnetworkpolicy -A` | `hubble observe --pod <ns>/<pod> --verdict DROPPED`, or on a node `cilium-dbg monitor --type drop`, which prints each drop and its reason, such as a policy denial |

Arguments: `-A` is every namespace. `-nni nflog:100` makes tcpdump print numbers instead of names (`-nn`) and read the kernel's netfilter log group 100 as if it were an interface (`-i`). `--verdict DROPPED` keeps only dropped flows. `cilium-dbg` runs inside the Cilium agent's pod on the node you ask about: `kubectl -n kube-system exec <cilium-pod> -- cilium-dbg monitor --type drop`.

**Read it on both sides.** A drop on the sending node is the client's egress policy; a drop on the receiving node is the server's ingress policy. Whisker names each flow's reporter, source or destination, and Hubble records the node that saw it. With kube-router, run the capture on each node in turn.

```show
title: Two sides, two verdicts
text: Step through a request from frontend on w2 to api on w1 when both pods are selected by policies.
simplifies: One flow and two policies, drawn as a verdict at each node; the reply and DNS are left out.
stage:
  nodes:
    fe: {at: [40, 60], kind: host, label: "frontend pod"}
    w2: {at: [40, 240], kind: server, label: "w2 · egress policy"}
    w1: {at: [560, 240], kind: server, label: "w1 · ingress policy"}
    api: {at: [560, 60], kind: host, label: "api pod"}
  links: [fe-w2, w2-w1, w1-api]
simulate:
  - caption: "frontend sends to api on TCP 8080. An egress policy selects frontend, and allows TCP 8080 to pods labeled app: api, so w2 forwards it."
    send: [{from: fe, to: w2, label: "SYN :8080"}, {from: w2, to: w1, label: "SYN :8080"}]
    ports: {w2:fe: {text: "egress: allow", tone: ok}}
  - caption: "An ingress policy selects api too, and it allows only pods labeled app: web. frontend has no such label, so w1 drops the packet. frontend hears nothing and waits."
    send: [{from: w1, to: api, label: "SYN :8080", drop: "ingress: no match"}]
    ports: {w1:api: {text: "ingress: drop", tone: bad}}
  - caption: "This is why you read the verdict where it happens: Hubble shows the drop reported on w1's side; with kube-router, the NFLOG capture on w1 shows it, and the one on w2 shows nothing."
    ports: {w1:w2: {text: "look here", tone: warn}}
```

```quiz
question: "On a flannel and kube-router cluster, `tcpdump -nni nflog:100` on the client's node shows nothing while the request hangs. What does that tell you?"
choices:
  - text: "No policy on the client's node dropped it; capture on the server's node next"
    correct: true
    why: "kube-router logs drops on the node that drops them, and ingress drops happen on the receiving node."
  - text: "Policy is not involved at all"
    why: "Only the sending side is cleared; the server's ingress policy is enforced on the other node."
  - text: "The capture is broken, because NFLOG only works on Calico"
    why: "kube-router's chains log to netfilter log group 100; it is Calico and Cilium that report verdicts their own way."
```

## Question 3: does the Service have backends, and is it translated?

**The plain idea.** A switchboard number that rings through to nobody: the company's main line exists, but no extension is behind it. A Service is a virtual address; the EndpointSlice is the list of extensions behind it, and the service proxy on the sending node does the transfer.

**Two halves.** First the Kubernetes objects, the same on every stack: does the Service exist, does it select the pods you think, are those pods ready, and does the port match? Then the node: did the service proxy turn that list into translation state?

| Check | Command | A bad answer means |
|---|---|---|
| the Service | `kubectl get svc -n <ns> <name> -o wide` | wrong selector or port shown in the output |
| its backends | `kubectl get endpointslices -n <ns> -l kubernetes.io/service-name=<name>` | `ENDPOINTS` is `<none>`: the Service's `spec.selector` matches no ready pod's labels; compare with `kubectl get pods --show-labels` |
| the pods themselves | from another pod, reach a pod address and port directly | no answer: the pod isn't listening on `targetPort`, not a Service fault |

`-l kubernetes.io/service-name=<name>` finds the slices by the label the EndpointSlice controller puts on every slice it makes for that Service.

**The node's translation, per stack.**

| Stack | Command | What a healthy answer shows |
|---|---|---|
| kube-proxy in iptables mode (flannel; Calico when kube-proxy runs) | `iptables-save \| grep <service-name>` on the sending node | one rule in `KUBE-SERVICES` per Service port, a `KUBE-SVC-<hash>` chain, and one `KUBE-SEP-<hash>` chain per backend |
| kube-proxy in nftables or IPVS mode | taught in `k8s-services` | the same Service and backends in a different kernel structure; IPVS is deprecated in Kubernetes |
| Cilium's kube-proxy replacement | `cilium-dbg service list`, then `cilium-dbg bpf lb list` | the Service's frontend address and port with each backend, first in the agent's view, then in the eBPF load-balancer map the data path really reads |

`iptables-save` prints every table's rules; `grep <service-name>` works because kube-proxy writes the Service's namespace and name into each rule's comment. On Cilium, comparing the two commands separates "the agent knows" from "the data path was programmed".

```show
title: A Service with nobody behind it
text: Step through a request to the shop Service after a change to its selector, and where the trail ends.
simplifies: One client and one Service; kube-proxy's chains are folded into one translation box on w2.
stage:
  nodes:
    orders: {at: [40, 140], kind: host, label: "orders pod"}
    w2: {at: [300, 140], kind: server, label: "w2 · service proxy"}
    shop1: {at: [560, 40], kind: host, label: "shop pod, app=shop-v2"}
    shop2: {at: [560, 240], kind: host, label: "shop pod, app=shop-v2"}
  links: [orders-w2, w2-shop1, w2-shop2]
tables:
  "EndpointSlice of shop":
    columns: [address, ready]
    rows:
      - [10.42.1.7, "true"]
      - [10.42.0.9, "true"]
simulate:
  - caption: "The Service selects app=shop. Someone relabels both pods app=shop-v2. They stay Running and Ready, but no longer match."
    tables: {"EndpointSlice of shop": {del: [10.42.1.7, 10.42.0.9]}}
  - caption: "The EndpointSlice controller removes them from the slice, and the service proxy on every node removes their translations."
    ports: {w2:orders: {text: "no backends", tone: warn}}
  - caption: "orders sends to the ClusterIP. There is nothing to translate to, so the request never reaches a pod, though both pods are healthy."
    send: [{from: orders, to: w2, label: "SYN to ClusterIP", drop: "no endpoints"}]
  - caption: "kubectl get endpointslices shows ENDPOINTS <none>. Compare the Service's selector with the pods' labels: that is the whole fault."
    ports: {w2:orders: {text: "ENDPOINTS <none>", tone: bad}}
```

```quiz
question: "On Cilium, `cilium-dbg service list` shows the Service with two backends, but `cilium-dbg bpf lb list` shows none for it. Where is the fault?"
choices:
  - text: "Between the agent and the data path: the agent knows the backends but the eBPF map wasn't programmed with them"
    correct: true
    why: "The first command is the agent's view, the second the map the packets are translated by; they should agree."
  - text: "In the Service's selector"
    why: "A selector that matched nothing would leave the agent with no backends either."
  - text: "In CoreDNS"
    why: "DNS gives the ClusterIP; translating it to a backend is the service proxy's job, here Cilium's eBPF map."
```

## Question 4: is there a route to the far pod?

**The plain idea.** The letter is addressed correctly; does the post office know which town that street is in? After translation the packet's destination is a pod address on another node, and every hop on the way needs a route to it, or a tunnel that hides it.

**What each stack writes.** flannel gives each node one /24 and writes, on every node, a route to each other node's /24 through its VXLAN device `flannel.1`, with a neighbor and a forwarding entry for the far node's tunnel end.

Calico gives each node /26 blocks, keeps a route per local pod and a blackhole for each own block, and learns the other nodes' blocks over the Border Gateway Protocol (BGP) with BIRD, its routing daemon; with no encapsulation, the fabric must learn them too.

Cilium in its default tunnel mode needs no pod routes in the fabric; in native routing mode, it needs them, from its BGP control plane or another router.

**Why the stacks differ here.** Each one answers the same problem: the fabric was built to carry traffic between nodes, and pod addresses are new to it. A tunnel leaves the fabric as it is. Its routers need to know only the nodes, whatever their topology, and a new node needs no change outside the cluster; the price is a header on every packet, and a fabric that can't see which pods are talking.

Native routing sends the pod's own packet, with nothing added, but asks every router on the way to know the pod ranges ([Cilium: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/)).

So the design decides where a fault can sit. With a tunnel, a missing pod route is a node's problem; without one, it may be on a router that the cluster's team doesn't run.

| Stack | On the node | In the fabric (FRR leaf or spine) |
|---|---|---|
| flannel | `ip route \| grep 10.42`, `ip neigh show dev flannel.1`, `bridge fdb show dev flannel.1` | nothing about pods: only the node addresses, `show ip route` |
| Calico | `ip route` (routes learned by BIRD say `proto bird`), `calicoctl node status` for the BGP sessions, `birdcl show route` inside `calico-node` | with native routing, `show ip bgp` on the leaf lists each block with the node as next hop |
| Cilium | `cilium-dbg bpf ipcache list` (each pod address, its identity and the node it lives on); in native mode, `cilium bgp peers` and `cilium bgp routes advertised ipv4 unicast` | as Calico, when Cilium peers with the leaf |

Arguments: `ip neigh show dev flannel.1` and `bridge fdb show dev flannel.1` show the far node's tunnel MAC address and where to send frames for it, which flannel writes from node annotations. `calicoctl node status` asks the local BIRD, so run it on the node in question. `cilium bgp peers` lists each session's state, which should be `established`, and its routes received and advertised.

**Prove it end to end.** A route on the sender is half the answer. Check the reverse direction too, because a reply needs a route back, and check every router on the path when the packet is not wrapped.

```show
title: A route on the node, none in the fabric
text: Step through a packet from a pod on w2 (rack 2) to a pod on cp (rack 1) when pods are routed natively and one block is not announced.
simplifies: One spine, one direction; the leaves' own BGP sessions are folded into what each router knows. The block is the kind Calico hands out, from the calico-fabric plan.
stage:
  nodes:
    w2: {at: [40, 140], kind: server, label: "w2 (rack 2)"}
    leaf2: {at: [260, 140], kind: router, label: leaf2}
    spine1: {at: [480, 140], kind: router, label: spine1}
    leaf1: {at: [700, 140], kind: router, label: leaf1}
    cp: {at: [920, 140], kind: server, label: "cp (rack 1)"}
  links: [w2-leaf2, leaf2-spine1, spine1-leaf1, leaf1-cp]
simulate:
  - caption: "w2 learned cp's block over BGP and sends the packet, unwrapped, to its gateway leaf2."
    send: [{from: w2, to: leaf2, label: "to 10.42.242.65"}]
    ports: {w2:leaf2: {text: "route via leaf2", tone: ok}}
  - caption: "leaf2 knows the block, from the spine, and forwards it."
    send: [{from: leaf2, to: spine1, label: "to 10.42.242.65"}]
  - caption: "spine1 has no route for cp's block, because leaf1 doesn't pass it on. It drops the packet, or sends it to a default route that leads nowhere useful."
    send: [{from: spine1, to: leaf1, label: "to 10.42.242.65", drop: "no route"}]
    ports: {spine1:leaf1: {text: "no route", tone: bad}}
  - caption: "w2's routing table looked fine. Only the fabric's own tables (show ip bgp on each router along the path) show where the route stops."
    ports: {leaf1:spine1: {text: "check here", tone: warn}}
```

```quiz
question: "On a flannel cluster, w2 has a route to w1's /24 through flannel.1, but `ip neigh show dev flannel.1` has no entry for it. What fails?"
choices:
  - text: "w2 doesn't know the tunnel MAC address for w1's side, so it can't build the inner frame"
    correct: true
    why: "flannel writes the neighbor and FDB entries for each node from its annotations; the route alone isn't enough."
  - text: "The fabric has no route to the pod range"
    why: "With flannel the fabric never sees pod addresses; it only needs routes between the nodes."
  - text: "The pod's DNS lookup"
    why: "DNS was done before any packet reached flannel.1."
```

## Question 5: does the tunnel reach, and do large packets fit?

**The plain idea.** A parcel that fits through the front door may not fit through the side gate. Encapsulation adds a header to every packet. If the pod's MTU leaves no room for it, or some link on the path is smaller than the nodes believe, large packets are dropped while small ones pass.

**What each stack adds.** A VXLAN header with its outer IPv4 and UDP headers adds 50 bytes; IP-in-IP adds a 20-byte outer header; Geneve adds its base header plus options. Each stack sets the pod's MTU from the node's interface minus that overhead.

| Stack | Tunnel and port | Overhead (IPv4 underlay) | Check |
|---|---|---|---|
| flannel (VXLAN backend) | `flannel.1`, UDP 8472 | 50 bytes | `ip -d link show flannel.1` for the MTU and VXLAN details |
| Calico | IP-in-IP (`tunl0`, IP protocol 4) or VXLAN (UDP 4789 by default) | 20 or 50 bytes | `ip link show` for `tunl0` and the `cali` interfaces |
| Cilium | VXLAN (UDP 8472) by default, or Geneve (UDP 6081) | 50 bytes for VXLAN | the pod's `eth0` MTU, `kubectl exec <pod> -- ip link` |

**Two proofs.** First, does the tunnel get through at all? Capture on a fabric link with the tunnel's filter, for example `tcpdump -nni eth1 udp port 8472`, and look for outer packets between the two node addresses. A firewall or a security group that blocks the port leaves pods on the same node working and pods on different nodes silent. 

Second, do large packets fit? From the pod, `ping -M do -s <size> <far-pod>` sends a packet with the Don't Fragment (DF) bit set (`-M do`) and `<size>` bytes of payload (`-s`); IPv4 and ICMP headers add 28. You did this in `platform-kubernetes-pod-network`: 9422 bytes fit a 9450-byte pod MTU and 9423 were refused before they left. On a real network the refusal can come from a router in the middle, as an ICMP "fragmentation needed" message, and if that message is filtered, large packets vanish with no error at all.

```show
title: The packet that is too big for the side gate
text: Step through two packets from a pod on w2 to a pod on w1 when the fabric's links are smaller than the nodes believe.
simplifies: One leaf stands for the fabric; the ICMP message is shown as lost, as when a filter drops it.
stage:
  nodes:
    pod: {at: [40, 40], kind: host, label: "pod on w2"}
    w2: {at: [40, 240], kind: server, label: "w2 · VXLAN"}
    leaf: {at: [330, 240], kind: router, label: "leaf, smaller MTU"}
    w1: {at: [620, 240], kind: server, label: w1}
  links: [pod-w2, w2-leaf, leaf-w1]
simulate:
  - caption: "A small request leaves the pod. w2 wraps it in VXLAN, 50 bytes larger, and it still fits every link."
    send: [{from: pod, to: w2, label: "small, DF"}, {from: w2, to: leaf, label: "outer + 50 B"}, {from: leaf, to: w1, label: "outer + 50 B"}]
    ports: {w2:leaf: {text: "fits", tone: ok}}
  - caption: "A full-size reply segment, sized to the pod's MTU, is wrapped too. The pod's MTU assumed the nodes' MTU, but the leaf's link is smaller."
    send: [{from: pod, to: w2, label: "full size, DF"}, {from: w2, to: leaf, label: "outer + 50 B", drop: "too big, DF set"}]
    ports: {w2:leaf: {text: "too big", tone: bad}}
  - caption: "The leaf should send back ICMP fragmentation needed. If a filter drops that message, the sender never learns, and retransmits the same size until it gives up: small requests work, large transfers hang."
    ports: {leaf:w1: {text: "ICMP lost", tone: warn}}
```

```quiz
question: "Pods on the same node reach each other; pods on different nodes don't, even with tiny pings. The cluster uses flannel's VXLAN. What do you capture?"
choices:
  - text: "UDP port 8472 on a fabric link between the two nodes, to see whether the outer packets cross"
    correct: true
    why: "Same-node traffic never uses the tunnel; if even small packets fail between nodes, the tunnel itself is blocked or misaddressed."
  - text: "TCP port 179 on the leaf"
    why: "BGP isn't used by flannel to move pod traffic; the fabric only carries the outer node-to-node packets."
  - text: "UDP port 53 on the pod"
    why: "Pings to a pod address need no DNS, and DNS wouldn't explain same-node traffic working."
```

## Going further on Question 5: adding up MTU across stacked layers

**The plain idea.** Put a letter in an envelope, that envelope in a padded mailer, and the mailer in a courier bag: each layer makes the bundle bigger, and the mail slot at the far end doesn't grow. When overlays stack, their headers add up, and the pod's MTU must leave room for all of them at once, on the smallest link of the whole path.

**When layers stack.** Cilium's WireGuard encryption is one common case: its documentation says that in tunnel routing mode, pod-to-pod traffic is encapsulated twice, first by the VXLAN or Geneve tunnel and then by WireGuard. flannel is different: its `wireguard` backend replaces `vxlan` rather than wrapping it, so a flannel node pays for one layer, not two. Below both, the underlay itself may be smaller than Ethernet's 1500 bytes, for example a provider link that uses the Point-to-Point Protocol over Ethernet (PPPoE).

**What each layer costs.**

| Layer | What it adds | Bytes |
|---|---|---|
| PPPoE on the underlay link | PPPoE header 6, protocol number 2: the IP packet may be at most 1492 | 8 |
| VXLAN over IPv4 | outer IPv4 20, UDP 8, VXLAN 8, and the inner Ethernet header 14 that VXLAN carries | 50 |
| WireGuard over IPv4 | outer IPv4 20, UDP 8, WireGuard's data header 16 (type 1, reserved 3, receiver index 4, counter 8), authentication tag 16 | 60 |
| WireGuard over IPv6 | the same with the 40-byte IPv6 header | 80 |
| TCP inside the pod, IPv4 | IPv4 20 and TCP 20 without options: the largest segment, the Maximum Segment Size (MSS), is the MTU minus 40 | 40 |

**One sum, end to end.** Two nodes run Cilium with VXLAN and WireGuard over IPv4, and the path between them crosses a PPPoE link:

| Step | Bytes | Left for the next layer in |
|---|---|---|
| the smallest underlay link (PPPoE) | 1500 − 8 | 1492 |
| WireGuard over IPv4 | − 60 | 1432 |
| VXLAN over IPv4 | − 50 | 1382 |
| the pod's MTU | | 1382 |
| the pod's TCP MSS (IPv4) | − 40 | 1342 |

A pod left at 1450, the VXLAN-only figure for a 1500-byte underlay (flannel's documentation shows `FLANNEL_MTU=1450` in an example), would send 1450 + 50 + 60 = 1560 bytes onto a 1492-byte link. flannel, for one, uses the MTU of the node's external interface when none is set (its backend documentation), so it can't see a smaller hop further along. That is when a correct MTU depends on discovery, and discovery depends on ICMP.

```show
title: Three layers and a smaller link
text: Step through the MTU budget of a pod on w2 whose traffic is wrapped in VXLAN, then WireGuard, and crosses a PPPoE link to w1.
simplifies: One direction, IPv4 everywhere, and the fabric drawn as one provider router; WireGuard's padding and the TCP handshake are left out. The sizes are the sums from the tables above.
stage:
  nodes:
    pod: {at: [40, 60], kind: host, label: "pod on w2"}
    vx: {at: [40, 240], kind: server, label: "w2 · VXLAN"}
    wg: {at: [300, 240], kind: server, label: "w2 · WireGuard"}
    isp: {at: [560, 240], kind: router, label: provider router}
    w1: {at: [820, 240], kind: server, label: w1}
  links: [pod-vx, vx-wg, wg-isp, {isp-w1: PPPoE}]
tables:
  "MTU budget":
    columns: [layer, bytes, left]
    rows:
      - [underlay, "1500 − 8", "1492"]
simulate:
  - caption: "The provider's link to w1 runs PPPoE. Its 8 bytes of headers leave 1492 for each IP packet, and that is the smallest link on the path."
    ports: {isp:w1: {text: "MTU 1492", tone: warn}}
  - caption: "WireGuard's outer IPv4 and UDP headers, its 16-byte header and its 16-byte tag take 60 bytes. Packets it encrypts may be at most 1432."
    tables: {"MTU budget": {set: [[WireGuard, "− 60", "1432"]]}}
    ports: {wg:isp: {text: "inner ≤ 1432", tone: info}}
  - caption: "VXLAN sits inside WireGuard and takes another 50 bytes. The pod's MTU must be 1382, and a TCP segment may carry 1342 bytes of data."
    tables: {"MTU budget": {set: [[VXLAN, "− 50", "1382"], [TCP MSS, "− 40", "1342"]]}}
    ports: {vx:pod: {text: "pod MTU 1382", tone: ok}}
  - caption: "But the pod's MTU was set to 1450, for VXLAN on a 1500-byte link. A full-size packet leaves the pod and grows to 1560 bytes on the way out of w2."
    send: [{from: pod, to: vx, label: "1450 B, DF"}, {from: vx, to: wg, label: "1500 B"}, {from: wg, to: isp, label: "1560 B"}]
    ports: {vx:pod: {text: "pod MTU 1450", tone: bad}}
  - caption: "The provider router can't put 1560 bytes on a 1492-byte link. With DF set on the outer packet it drops it and sends ICMP fragmentation needed to the outer packet's source."
    send: [{from: isp, to: w1, label: "1560 B", drop: "1560 > 1492"}, {from: isp, to: wg, label: "ICMP frag needed", drop: filtered}]
    ports: {isp:w1: {text: "too big", tone: bad}}
  - caption: "A filter dropped the ICMP. Even had it arrived, it was addressed to w2's tunnel endpoint, not the pod. The pod never learns, and large transfers hang while small ones pass."
    ports: {pod:vx: {text: never told, tone: warn}}
```

**Why the warning may never reach the pod.** Path MTU Discovery (PMTUD) has the sender set the Don't Fragment bit; a router whose next link is too small drops the packet and returns ICMP "fragmentation needed" for IPv4 (RFC 1191), or ICMPv6 "Packet Too Big" for IPv6 (RFC 8201; in IPv6 only the source fragments, never a router, RFC 8200).

RFC 2923 calls the failure a black hole: firewalls often suppress all ICMP, so pings and small exchanges work while bulk transfers fail with the first large packet.

An overlay adds a second trap. The router sees only the outer packet, whose source is the sending node's tunnel endpoint, so that is where its message goes. RFC 4459 describes what the endpoint must then do for the pod to learn: lower the tunnel's MTU and send its own Packet Too Big to the inner packet's source.

**Why discovery was built on that message.** Routers already sent an ICMP error for a packet they weren't allowed to fragment, so RFC 1191 only asked them to add one number to it, the MTU of the next link ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)). It was cheap to deploy, but the design rests on every router sending the error and every filter letting it through, and the sender can't tell silence from success.

<details class="deeper"><summary>Going deeper: where Path MTU Discovery came from</summary>

Before RFC 1191, a host that sent to a distant network used the smaller of 576 bytes and its own link's MTU. That was often far smaller than the path allowed, and still no guarantee against fragmentation where a link was smaller yet. Jeffrey Mogul and Stephen Deering's answer, published in November 1990 from an idea they credit to Geof Cooper, needed almost nothing new, since routers already sent the error ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

</details>

**Mitigation one: clamp TCP's MSS.** Each TCP side announces its MSS in the opening SYN segment. A router or node that rewrites that number on the way through makes both ends send smaller segments from the first byte, with no ICMP needed. With iptables:

```
iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
```

| Argument | Meaning |
|---|---|
| `-t mangle` | the mangle table, the one for altering packets |
| `-A FORWARD` | append the rule to the mangle table's chain for packets routed through this host |
| `-p tcp` | TCP only; the `TCPMSS` target works only with it |
| `--tcp-flags SYN,RST SYN` | examine SYN and RST; match when SYN is set and RST is not |
| `-j TCPMSS --clamp-mss-to-pmtu` | set the MSS to the path MTU minus 40 (IPv4) or 60 (IPv6); `--set-mss <value>` sets a fixed value instead, and never raises a lower one |

The nftables equivalent, in a chain that sees forwarded packets, is `tcp flags syn tcp option maxseg size set rt mtu`: match SYN segments and set the MSS option's size to `rt mtu`, the TCP maximum segment size of the route. Two limits: clamping only helps TCP, since UDP and ICMP carry no MSS; and it can only use the MTU that box knows. If the small hop is further on, `--set-mss 1342`, from the sum above, is the honest value.

**Mitigation two: probe instead of trusting ICMP.** Packetization Layer PMTUD (RFC 4821 for TCP, RFC 8899 for datagram protocols) sends probes of chosen sizes and learns from what is acknowledged, so a filtered ICMP no longer hides the limit. Linux enables it for TCP with `net.ipv4.tcp_mtu_probing`: `0` off, `1` only after an ICMP black hole is detected, `2` always. The fix itself is still the sum: set the pod's MTU for every layer and the smallest link, or raise the underlay's MTU, as Cilium's routing page suggests with jumbo frames.

**What probing trades away.** RFC 4821 turns the logic around: start with packets small enough to arrive, send a larger one now and then, and believe only what the far end acknowledges ([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)). Only the sender has to change, and no router has to cooperate.

The cost is that the sender learns by losing packets. A probe that is too big is lost like any other, and the search takes several round trips, while one ICMP message would have given the answer at once. That is why the ICMP message is still worth letting through your filters, and why probing is a safety net for a wrong MTU, not a replacement for the right one.

<details class="deeper"><summary>Going deeper: padding, IPv6 and relayed ICMP</summary>

- **WireGuard's padding.** The WireGuard paper (§5.4.6) pads the encrypted packet with zeros to a multiple of 16 bytes to complicate traffic analysis, and says the padding should never take the UDP packet beyond the MTU. So the 60-byte figure is the fixed cost; padding uses only room that is left.
- **IPv6 underlay.** Each outer header grows by 20 bytes: WireGuard costs 80, and VXLAN over IPv6 costs 70 (40 + 8 + 8 + 14). Inside the pod, TCP over IPv6 loses 60 to headers, which is why RFC 9293's default IPv6 MSS is 1220 (1280 − 60), and why IPv6 requires every link to carry at least 1280 bytes (RFC 8200 §5).
- **Relayed ICMP.** RFC 4459 (§3.2) adds that relaying only works if the router quoted enough of the original packet for the endpoint to find the inner flow, and if the tunnel's MTU is reasonable; it also warns that forged Packet Too Big messages with a tiny MTU can cut throughput. RFC 7348 (§4.3) forbids VXLAN endpoints to fragment and lets the far endpoint silently discard fragments, so "let the network fragment it" is not a fix either.
- **Probing on Linux.** With probing on, `net.ipv4.tcp_base_mss` is where the search starts, and `net.ipv4.tcp_mtu_probe_floor` is the smallest MSS it will go down to (48 by default). RFC 4821 treats a timeout with no ICMP explanation as a black hole and steps the packet size down.
- **Who published probing.** Matt Mathis and John Heffner published the method that probes instead of waiting for ICMP in 2007 ([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)).

</details>

```quiz
question: "Cilium runs VXLAN with WireGuard over IPv4 on nodes whose links are all 1500 bytes. What pod MTU leaves room for both layers?"
choices:
  - text: "1390"
    correct: true
    why: "1500 − 60 for WireGuard leaves 1440 for what it encrypts, and VXLAN takes 50 more, leaving 1390 for the pod."
  - text: "1450"
    why: "That leaves room for VXLAN only; with WireGuard's 60 bytes on top, a full-size packet becomes 1560 bytes."
  - text: "1440"
    why: "That leaves room for WireGuard only; the VXLAN header inside it still needs its 50 bytes."
```

```quiz
question: "ICMP is filtered on the path, and an MSS-clamping rule on the node fixes large web downloads. A video call that uses UDP still breaks up with large packets. Why?"
choices:
  - text: "Clamping rewrites the MSS in TCP SYN segments; UDP has no MSS, so its packet size is untouched"
    correct: true
    why: "Only TCP announces a segment size the network can rewrite; UDP needs a correct pod MTU, working ICMP, or probing such as RFC 8899's."
  - text: "The rule needs `-p udp` added"
    why: "The TCPMSS target works only with `-p tcp`; there is no MSS in a UDP header to change."
  - text: "UDP is never encapsulated by VXLAN"
    why: "VXLAN wraps every packet the pod sends, whatever its protocol."
```

## Question 6: is an old conntrack entry in the way?

**The plain idea.** A receptionist who remembers "Mr. Lee's calls go to room 12" keeps sending them there after Mr. Lee moved, until someone tells her. Connection tracking is that memory: the kernel decides a connection's translation once, on its first packet, and every later packet of the connection follows the remembered entry, whatever the rules now say.

**When it matters.** Most of the time conntrack is why Services work at all: the reply from the pod is translated back to the ClusterIP because the entry remembers the rewrite. It becomes the fault when the memory outlives the truth (a backend replaced while a long connection or a stream of UDP packets with the same addresses keeps the old entry alive), or when the table is full and new connections can't get an entry. Calico's troubleshooting guide names table exhaustion on busy hosts as a cause of degraded performance and shows raising `net.netfilter.nf_conntrack_max`.

**How long the memory lasts.** The kernel can't see a UDP conversation end, because UDP has no closing handshake, so it uses timers. By default an entry goes 30 seconds after the last packet of a one-off exchange, and 120 seconds after the last packet once the kernel has seen a stream; an established TCP connection may sit silent for five days ([kernel: conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html)). Each packet starts the timer again.

So a client that sends to the same address from the same port every few seconds keeps its entry alive for as long as it runs, and waiting doesn't cure it, while a client that stops for a couple of minutes seems to heal by itself. A fault that disappears when you pause to look at it is a hint toward this question.

**How the table fills.** The kernel also limits how many connections it remembers, and when the table is full, a new connection that needs an entry can't have one. Timers matter here as well: many short UDP exchanges, DNS lookups above all, each leave an entry behind for its 30 seconds. Existing connections keep working while new ones fail now and then, which looks like a flaky network and affects one node at a time. Compare the current count with the limit on that node before you suspect the path.

| Stack | Command | What to look for |
|---|---|---|
| kube-proxy (flannel, Calico) | `conntrack -L -p tcp --dport 80`, or `-p udp`, on the sending node | the original destination (the ClusterIP) and the reply's source (the backend chosen); an entry to a backend that no longer exists |
| Cilium | `cilium-dbg bpf ct list` inside the agent's pod | Cilium's own connection-tracking entries, kept in eBPF maps rather than the kernel's conntrack table |
| any, when nothing else explains it | `pwru '<pcap filter>'` on the node | every kernel function the matching packet passes through, up to where it is dropped (`k8s-ebpf`) |

Arguments: `conntrack -L` lists the table; `-p tcp --dport 80` keeps entries for TCP to port 80. Each entry shows the original direction and the reply direction, so a translated connection shows the ClusterIP in one and the pod's address in the other. `pwru` (from Cilium's project, Apache-2.0) takes a packet filter in the same syntax as `tcpdump` and needs a kernel of 5.3 or later.

```show
title: The memory that outlived the backend
text: Step through a long-lived UDP flow from a client pod to a Service whose only backend is replaced.
simplifies: One flow; timers, the replacement's start and the conntrack cleanup kube-proxy may do are left out.
stage:
  nodes:
    cli: {at: [40, 140], kind: host, label: "client pod"}
    node: {at: [300, 140], kind: server, label: "node · conntrack"}
    old: {at: [560, 40], kind: host, label: "old backend"}
    new: {at: [560, 240], kind: host, label: "new backend"}
  links: [cli-node, node-old, node-new]
tables:
  "conntrack entry":
    columns: [field, value]
    rows:
      - [original dst, ClusterIP]
      - [reply src, old backend]
simulate:
  - caption: "The first packet matches the Service's rules, which pick the old backend. The kernel records the choice in a conntrack entry."
    send: [{from: cli, to: node, label: "to ClusterIP"}, {from: node, to: old, label: "to old backend"}]
  - caption: "The old backend is replaced. The rules now point at the new backend only."
    ports: {node:old: {text: "gone", tone: muted}, node:new: {text: "in the rules", tone: ok}}
  - caption: "The client keeps sending with the same addresses and ports. Each packet finds the existing entry, which still says old backend, so the rules are never consulted."
    send: [{from: cli, to: node, label: "to ClusterIP"}, {from: node, to: old, label: "by the entry", drop: "backend gone"}]
  - caption: "The rules are right and the traffic is still wrong: conntrack -L on the node shows the entry. When it is cleared or times out, the next packet takes the rules and reaches the new backend."
    tables: {"conntrack entry": {set: [[reply src, new backend]]}}
    send: [{from: cli, to: node, label: "to ClusterIP"}, {from: node, to: new, label: "to new backend"}]
```

```quiz
question: "After a backend is replaced, a UDP client keeps failing, while new clients of the same Service work. The rules on the node point at the new backend. What do you check?"
choices:
  - text: "The conntrack entry of the old client's flow, which still names the old backend"
    correct: true
    why: "New flows take the rules; an existing flow follows its entry until it is removed or expires."
  - text: "The Service's EndpointSlice"
    why: "New clients work, so the slice and the rules already list the new backend."
  - text: "The pod's MTU"
    why: "An MTU problem would affect new clients' large packets too, not one old flow."
```

## The whole method on one page

| # | Question | Every stack | flannel + kube-proxy | Calico | Cilium | Taught in |
|---|---|---|---|---|---|---|
| 1 | DNS | `nslookup` in the pod, `/etc/resolv.conf`, CoreDNS pods, `kube-dns` EndpointSlice, CoreDNS logs | capture UDP 53 on the pod's host interface | the same | `hubble observe --pod` (query names need an L7 DNS rule) | `platform-kubernetes-services`, `platform-kubernetes-troubleshooting` |
| 2 | Policy | `kubectl get networkpolicy -A` | `iptables-save \| grep KUBE-NWPLCY`, `tcpdump -nni nflog:100` | `calicoctl get networkpolicy`, `globalnetworkpolicy`; Whisker (operator or Helm installs) | `hubble observe --verdict DROPPED`, `cilium-dbg monitor --type drop` | `platform-kubernetes-network-policy`, `k8s-policy` |
| 3 | Service and EndpointSlice | `kubectl get endpointslices -l kubernetes.io/service-name=` | `iptables-save \| grep <svc>` | the same (kube-proxy) | `cilium-dbg service list`, `cilium-dbg bpf lb list` | `platform-kubernetes-services`, `k8s-services`, `k8s-cilium` |
| 4 | Node routing | the far pod's address, both directions | `ip route`, `ip neigh` and `bridge fdb` on `flannel.1` | `ip route` (`proto bird`), `calicoctl node status`, `birdcl show route`; the leaf's `show ip bgp` | `cilium-dbg bpf ipcache list`; `cilium bgp peers`, `cilium bgp routes` | `platform-kubernetes-pod-network`, `calico-fabric-bgp-tor`, `k8s-cilium` |
| 5 | Encapsulation and MTU | `ping -M do -s` from the pod; a capture on the fabric | VXLAN UDP 8472, 50 bytes | IP-in-IP (20) or VXLAN UDP 4789 (50) | VXLAN UDP 8472 (50) or Geneve UDP 6081 | `platform-kubernetes-pod-network`, `calico-fabric-encap`, `k8s-cilium` |
| 6 | Conntrack | the entry for the failing flow | `conntrack -L` | `conntrack -L` | `cilium-dbg bpf ct list`; `pwru` | `platform-kubernetes-services`, `k8s-ebpf` |

**Write it down as you go.** For each question, note the command, its answer and what it rules out. A ticket closed with "question 3: the EndpointSlice was empty because the selector said app=shop and the pods said app=shop-v2" teaches the next person; "fixed the Service" doesn't. In the labs of this module, `k8sops-packet-walk` asks you to prove every hop of a working request this way, and `k8sops-incident` gives you a failing one.

**Why the "no" answers matter.** A question that comes back clean is a result, not wasted time: it removes a whole family of causes, and the next person doesn't have to check it again. The SRE book makes the same case for experiments, and says that a clear negative result can settle some of the hardest questions.

It also warns that a complex system often has several factors, none of which is the cause alone and which together are ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). So when a fix makes the symptom better but not gone, don't undo your notes: keep what was ruled out, look at the new symptom's shape, and start the questions again from there.

```show
title: A ticket, worked with the method
text: Step through a ticket that says "orders can't reach shop since this morning", one question at a time, recording what each answer rules out.
simplifies: One ticket with one fault; each step is one check and its answer. The fault here is the empty EndpointSlice from Question 3.
stage:
  nodes:
    q1: {at: [40, 60], kind: host, label: "1 DNS"}
    q2: {at: [300, 60], kind: host, label: "2 policy"}
    q3: {at: [560, 60], kind: host, label: "3 Service"}
    q4: {at: [40, 240], kind: host, label: "4 routing"}
    q5: {at: [300, 240], kind: host, label: "5 encap, MTU"}
    q6: {at: [560, 240], kind: host, label: "6 conntrack"}
  links: [q1-q2, q2-q3, q3-q4, q4-q5, q5-q6]
simulate:
  - caption: "The shape first: the request fails at once with connection refused. Something answered, so start with questions 1 and 3."
    ports: {q1:q2: {text: "error at once", tone: info}}
  - caption: "Question 1: nslookup shop from the orders pod returns the Service's ClusterIP. DNS is ruled out."
    ports: {q1:q2: {text: "DNS ok", tone: ok}}
  - caption: "Question 3: kubectl get endpointslices for shop shows ENDPOINTS <none>, while both shop pods are Ready. Their labels no longer match the Service's selector."
    ports: {q3:q2: {text: "no endpoints", tone: bad}}
  - caption: "The selector is fixed, the slice lists both pods, and the request works. Questions 4 to 6 were never needed; the note in the ticket says which check found it and why."
    ports: {q3:q2: {text: "fixed", tone: ok}}
```

```quiz
question: "Which note, closing a ticket, helps the next engineer most?"
choices:
  - text: "\"Q1: shop resolves to its ClusterIP. Q3: EndpointSlice empty, the selector says app=shop, the pods say app=shop-v2; selector fixed.\""
    correct: true
    why: "It records each check, its answer and what it ruled out, so the next person can follow the evidence and spot the same fault faster."
  - text: "\"Fixed the Service.\""
    why: "True, but it says neither what was wrong nor how it was found, so it teaches nothing."
  - text: "\"Restarted CoreDNS and the shop pods; works now.\""
    why: "A restart doesn't change a Service's selector; the note records an action, not the cause or the evidence for it."
```

## Summary

- Six pieces stand between a pod and its destination, each made by a different component, so a healthy pod rules out none of them.
- Ask in one order: name, policy, Service and EndpointSlice, node routing, encapsulation and MTU, connection tracking. It runs from the cheapest check near the application to the kernel's memory.
- The shape of the failure tells you where to start. An error at once means something answered, a hang means packets vanish, and only large transfers failing points at the MTU.
- The questions are the same on flannel with kube-proxy, Calico and Cilium; only the command that answers each one changes.
- Policy drops are silent and happen on either side, so read the verdict on the client's node and on the server's.
- Without a tunnel every router on the path needs a route to the pod ranges; with one, the fabric needs to know only the nodes.
- When overlays stack, add up all their headers and subtract them from the smallest link on the path. That is the pod's MTU.
- Write down each question, its command, its answer and what it rules out. A clean answer is a result too.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Triage | Deciding what to look at first, from the evidence you have | Concepts for this lesson |
| Symptom shape | How a failure looks from the client: an error at once, a hang, or only large transfers failing | Concepts for this lesson |
| Bisection | Testing in the middle of a stack and keeping the half that fails | The order: six questions from the name to the kernel's memory |
| Search list | The domains a resolver appends to a short name before it tries the name as written | Question 1: does the name resolve? |
| Verdict | What policy decided for one flow: forwarded or dropped | Concepts for this lesson |
| EndpointSlice | The object that lists the ready pod addresses and ports behind a Service | Concepts for this lesson |
| Service proxy | Whatever rewrites a Service's virtual address to a pod's address on the sending node | Concepts for this lesson |
| Encapsulation | Wrapping a pod's packet in an outer packet between two nodes | Concepts for this lesson |
| Path MTU Discovery | Finding the largest packet a path carries from the ICMP errors that routers send back | Going further on Question 5: adding up MTU across stacked layers |
| MSS clamping | Rewriting the segment size in a TCP SYN so that both ends send smaller segments | Going further on Question 5: adding up MTU across stacked layers |
| Connection tracking | The kernel's table of live connections and the address translation chosen for each | Concepts for this lesson |

## Check your understanding

1. A request hangs until it times out. Which three questions do you ask first, and why not DNS?

   <details class="deeper"><summary>Answer</summary>

   Policy (2), routing (4) and encapsulation (5): a hang means packets vanish with no answer, which is what a silent drop, a missing route or a blocked tunnel does. A failed DNS lookup usually ends in an answer (NXDOMAIN) or, if the query itself is dropped, in a resolver error before any connection is tried, so check whether the client got as far as connecting.

   </details>

2. On a Calico cluster with no encapsulation, pods in rack 1 reach each other and pods in rack 2 reach each other, but no pod reaches across racks. Which question, and where do you look?

   <details class="deeper"><summary>Answer</summary>

   Question 4. Within a rack the nodes share a subnet; across racks every router must know the pod blocks. Look at `ip route` on the node (`proto bird`), then `show ip bgp` on each leaf and the spine along the path, to find where the block stops being announced.

   </details>

3. Hubble shows the request from frontend as `FORWARDED` on frontend's node and `DROPPED` on api's node. What do you tell the team?

   <details class="deeper"><summary>Answer</summary>

   Their egress policy allows the flow; an ingress policy on api's side drops it. The fix belongs in the policy that selects api, not the one for frontend.

   </details>

4. Why does the method check the EndpointSlice before the node's routes?

   <details class="deeper"><summary>Answer</summary>

   Because routing only makes sense once you know the destination pod. If the Service has no backends, there is no pod address to route to, and the check is one `kubectl` command, much cheaper than reading routing tables on several nodes and routers.

   </details>

5. What makes question 6 different from the others?

   <details class="deeper"><summary>Answer</summary>

   The rules can all be right while the traffic is wrong, because conntrack's entries outlive the decisions that made them. Questions 1 to 5 read configuration and state that should match the intent; question 6 reads the kernel's memory of past decisions.

   </details>

## Where you'll see this

- `k8sops-packet-walk` and `k8sops-incident` in this module: one working request proved hop by hop on two clusters (flannel with kube-proxy, and Cilium), then an incident whose faults sit on different questions of this method.
- `platform-kubernetes-troubleshooting`: three tickets that each sit on one question.
- `cni-troubleshooting` and `calico-troubleshooting`: tickets on the CNI plugin and on Calico's routing.
- Each check in depth: `platform-kubernetes-services` (DNS, the Service chains, conntrack), `platform-kubernetes-network-policy` (kube-router's chains and NFLOG), `platform-kubernetes-pod-network` (flannel's routes, the tunnel, the MTU), `calico-fabric-encap` and `calico-fabric-bgp-tor` (Calico's tunnels and BGP), and the modules `k8s-services`, `k8s-ebpf`, `k8s-cilium` and `k8s-policy`.

## Reference

- [Kubernetes: Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): the order of checks (pods serving, the Service exists, DNS by name, the EndpointSlice and `ENDPOINTS <none>` with the selector, kube-proxy running and its `KUBE-SERVICES`, `KUBE-SVC-<hash>` and `KUBE-SEP-<hash>` chains in `iptables-save`, `ipvsadm -ln`, hairpin traffic).
- [Kubernetes: Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): `nslookup` from a pod, `/etc/resolv.conf` with `search` and `ndots:5`, the CoreDNS pods and their label `k8s-app=kube-dns`, the `kube-dns` Service and its EndpointSlice, CoreDNS logs and the `log` plugin.
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): Service names within a namespace, the search list, `dnsPolicy` and `dnsConfig`.
- [Kubernetes: Debug Running Pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/): `kubectl exec` and `kubectl debug` with an ephemeral debug container and `--target`.
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): non-isolated pods, policies that only allow and add up, egress and ingress both needed.
- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the `kubernetes.io/service-name` label and ready endpoints.
- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy's iptables, ipvs and nftables modes, iptables as the default on Linux, the `ipvs` mode deprecated, connection handling in nftables mode.
- [Cilium 1.20: Troubleshooting](https://docs.cilium.io/en/v1.20/operations/troubleshooting/): `cilium status`, `cilium-dbg status`, `cilium-dbg monitor --type drop`, `hubble observe --pod`, `cilium-dbg service list`, `cilium-dbg bpf lb list`, `cilium-dbg endpoint list` and `get`, `cilium-dbg bpf ipcache list`, `cilium sysdump`.
- [Cilium 1.20: Inspecting network flows with the CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): `hubble observe --pod`, `--verdict DROPPED`, `--protocol`.
- [Cilium 1.20: `cilium-dbg bpf ct list`](https://docs.cilium.io/en/v1.20/cmdref/cilium-dbg_bpf_ct_list/): "List connection tracking entries".
- [Cilium 1.20: Routing](https://docs.cilium.io/en/v1.20/network/concepts/routing/): encapsulation as the default, VXLAN on UDP 8472 by default and Geneve on UDP 6081, 50 bytes per packet for VXLAN, native routing and what the network must provide, jumbo frames as the mitigation for encapsulation overhead.
- [Cilium 1.20: BGP control plane operation](https://docs.cilium.io/en/v1.20/network/bgp-control-plane/bgp-control-plane-operation/): `cilium bgp peers` (`established`, routes received and advertised), `cilium bgp routes available` and `advertised ipv4 unicast`.
- [Calico 3.33: Troubleshooting and diagnostics](https://docs.tigera.io/calico/latest/operations/troubleshoot/troubleshooting): `calicoctl node status` and BGP on TCP 179, "BIRD is not ready: BGP not established", conntrack table exhaustion and `nf_conntrack_max`.
- [Calico 3.33: Troubleshooting commands](https://docs.tigera.io/calico/latest/operations/troubleshoot/commands): `kubectl get ippools`, `calicoctl get networkpolicy` and `globalnetworkpolicy`, `ip r | grep bird`, `birdcl` and `show route` inside `calico-node`.
- [Calico 3.33: View flow logs in Calico Whisker](https://docs.tigera.io/calico/latest/observability/view-flow-logs): each flow's source, destination, action (`allow` or `deny`) and policies; operator or Helm installations only, not manifests.
- [Calico 3.33: Configure MTU](https://docs.tigera.io/calico/latest/networking/configuring/mtu): 20 bytes for IP-in-IP, 50 for IPv4 VXLAN, `ip link show` for the tunnel's MTU.
- [Flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): VXLAN, its device and UDP port 8472 on Linux; the `MTU` option defaulting to the external interface's MTU; the `wireguard` backend as a separate backend that encapsulates and encrypts.
- [pwru](https://github.com/cilium/pwru): "Packet, where are you?", an eBPF-based kernel networking debugger with a pcap filter, kernel 5.3 or later, Apache-2.0.
- [conntrack-tools: conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L` to list, `-p` and `--dport` to filter.
- [RFC 1191, Path MTU Discovery](https://www.rfc-editor.org/rfc/rfc1191.html): the DF bit and the ICMP "fragmentation needed" message a router sends back.
- [Cilium 1.20: Layer 7 Protocol Visibility](https://docs.cilium.io/en/v1.20/observability/visibility/): only L3/L4 events by default; a CiliumNetworkPolicy with L7 rules redirects DNS to port 53 through the proxy so `hubble observe` shows the L7 details, and such rules also restrict traffic (Security Implications, Limitations).
- [Cilium 1.20: Locking Down External Access with DNS-Based Policies](https://docs.cilium.io/en/v1.20/security/dns/): `rules: dns` inspects and allows the lookups that match, `matchPattern: "*"` for all queries (Apply DNS Egress Policy), the in-agent DNS proxy (Limitations).
- [Cilium 1.20: WireGuard Transparent Encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/): in tunnel routing mode pod traffic is encapsulated twice, VXLAN or Geneve first, then WireGuard (Which traffic is encrypted); the pod MTU and fragmentation note with CNI chaining.
- [WireGuard: Next Generation Kernel Network Tunnel (paper)](https://www.wireguard.com/papers/wireguard.pdf): the transport data message, type 1, reserved 3, receiver 4 and counter 8 bytes, the 16-byte authentication tag, zero padding that should not exceed the MTU (§5.4.6, Subsequent Messages: Transport Data Messages).
- [RFC 7348, VXLAN](https://www.rfc-editor.org/rfc/rfc7348.html): the 8-byte VXLAN header, outer UDP and IPv4 and the inner Ethernet header (§5, VXLAN Frame Format); endpoints must not fragment and may discard fragments (§4.3, Physical Infrastructure Requirements).
- [RFC 2516, PPP over Ethernet](https://www.rfc-editor.org/rfc/rfc2516.html): the 6-byte PPPoE header and 2-byte protocol ID, MTU at most 1492 (§7, LCP Considerations).
- [RFC 8200, IPv6](https://www.rfc-editor.org/rfc/rfc8200.html): the 40-byte fixed header (§3, IPv6 Header Format), fragmentation by sources only (§4.5), 1280 as every link's minimum MTU (§5, Packet Size Issues).
- [RFC 9293, TCP](https://www.rfc-editor.org/rfc/rfc9293.html): the MSS as the effective MTU minus the fixed IP and TCP headers, defaults 536 (576 − 40) and 1220 (1280 − 60) (§3.7.1, Maximum Segment Size Option).
- [RFC 8201, Path MTU Discovery for IPv6](https://www.rfc-editor.org/rfc/rfc8201.html): ICMPv6 Packet Too Big from the node that can't forward, its MTU field (§3 Protocol Overview, §4 Protocol Requirements), no DF bit in IPv6 (Appendix A).
- [RFC 2923, TCP Problems with Path MTU Discovery](https://www.rfc-editor.org/rfc/rfc2923.html): black holes from firewalls that suppress ICMP, pings working while bulk transfers fail (§2.1, Black Hole Detection).
- [RFC 4459, MTU and Fragmentation Issues with In-the-Network Tunneling](https://www.rfc-editor.org/rfc/rfc4459.html): the encapsulator lowering the tunnel MTU and originating Packet Too Big to the inner source, the need for enough quoted packet, IPv4 PMTUD "far from reliable" (§1 Introduction, §3.2 Signalling the Lower MTU to the Sources), forged Packet Too Big (§5, Security Considerations).
- [RFC 4821, Packetization Layer Path MTU Discovery](https://www.rfc-editor.org/rfc/rfc4821.html): probing instead of relying on ICMP, a full-stop timeout as an ICMP black hole (§7, §7.7 Full-Stop Timeout).
- [RFC 8899, Packetization Layer Path MTU Discovery for Datagram Transports](https://www.rfc-editor.org/rfc/rfc8899.html): the same for datagram transports, not relying on Packet Too Big, updating RFC 4821 (Abstract, §1.2).
- [iptables-extensions(8)](https://ipset.netfilter.org/iptables-extensions.man.html): the `TCPMSS` target, `--clamp-mss-to-pmtu` (path MTU − 40 for IPv4, − 60 for IPv6), `--set-mss` never raising a lower MSS, `-p tcp` only, the mangle FORWARD example; the tcp match's `--tcp-flags mask comp`.
- [iptables(8)](https://ipset.netfilter.org/iptables.man.html): `-t`, `-A`, `-p`, `-j`, the mangle table for packet alteration and its FORWARD chain.
- [nft(8)](https://manpages.debian.org/bookworm/nftables/nft.8.en.html): `tcp flags syn tcp option maxseg size set rt mtu` (Extension Header Statement), `rt mtu` as the route's TCP maximum segment size (Routing Expressions).
- [Linux kernel: IP Sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_mtu_probing` 0, 1 and 2, `tcp_base_mss`, `tcp_mtu_probe_floor` default 48.
- [Flannel: configuration](https://github.com/flannel-io/flannel/blob/master/Documentation/configuration.md): MTU set automatically and reported in `subnet.env`, the `FLANNEL_MTU=1450` example.
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/), by Chris Jones: theory and test as a loop, latching on to past causes, bisection, inertia and recent changes, negative results, several factors that are causes only together.
- [kubernetes issue 33554, comment by Tim Hockin](https://github.com/kubernetes/kubernetes/issues/33554#issuecomment-266251056) (10 December 2016): why a pod's search list exists and what it trades.
- [Linux kernel: Netfilter conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): the UDP timeouts of 30 and 120 seconds, five days for an established TCP connection, the limit on entries.

# EndpointSlices: who is behind a Service

## Introduction

**Where this topic starts.** `svc-primer` tells the story of Services: one stable address in front of pods that come and go, an EndpointSlice that lists the pods behind it, and kube-proxy on every node that turns both into kernel rules. It also tells where EndpointSlices came from. This lab puts one on a running cluster.

**The problem this lab looks at.** A Service names its pods only by a label. Something has to keep the list of which pods may take traffic right now, while pods start, fail their checks and shut down, and every release that replaces pods puts that list to work. The EndpointSlice is that list, and it says more about each pod than ready or not: whether it answers, and whether it is on its way out.

**Where it's used today.** Every Service with a selector gets EndpointSlices, and they are the list to read: since Kubernetes 1.33 the older Endpoints application programming interface (API) is deprecated, and the API server warns when a program uses it ([Kubernetes blog: Endpoints deprecation](https://kubernetes.io/blog/2025/04/24/endpoints-deprecation/)).

**Where this lab fits.** This is the first of four labs in the `svc-fabric` series of the Service data planes module, on one three-node k3s cluster in two racks of an FRR leaf-spine fabric. The next labs keep the cluster and its `web` Service: `svc-fabric-nftables` switches kube-proxy's mode, `svc-fabric-traffic-policy` narrows which endpoints a node uses, and `svc-fabric-affinity-conntrack` follows single flows to their backend.

## Before you start

- `svc-primer` (required): what a ClusterIP is, the EndpointSlice and its three conditions, and kube-proxy's contract.
- `platform-kubernetes-services` (recommended): a first Service on this cluster, its iptables chains and CoreDNS.

This lab explains again everything it uses.

## Scenario

Your team runs its web shop on a three-node k3s cluster in two racks of the data center. Releases are getting
more frequent, and every release replaces pods while users are shopping. Before the next one, you want to see
exactly how the cluster decides which pods get traffic: when a new pod joins, when one is sick, and when one is
on its way out. In this lab you put a Deployment of web pods behind a Service and watch its EndpointSlice through
all three.

| Node | Role | Address | Where |
|---|---|---|---|
| `spine1` | spine router, FRR, autonomous system (AS) 65001 | `10.255.0.1` (loopback) | links to both leaves |
| `leaf1` | rack 1 top-of-rack router, AS 65101 | `192.168.1.1/24` on `br0` (a bridge over eth2, eth3) | spine1 on eth1 (`10.0.1.0/31`) |
| `leaf2` | rack 2 top-of-rack router, AS 65102 | `192.168.2.1/24` eth2, `192.168.20.1/24` eth3 | spine1 on eth1 (`10.0.2.0/31`) |
| `cp` | Kubernetes control plane (k3s server), zone `rack1` | `192.168.1.10/24` eth1 | leaf1 eth2 |
| `w1` | Kubernetes worker (k3s agent), zone `rack1` | `192.168.1.11/24` eth1 | leaf1 eth3 |
| `w2` | Kubernetes worker (k3s agent), zone `rack2` | `192.168.2.12/24` eth1 | leaf2 eth2 |
| `client` | a user's machine outside the cluster | `192.168.20.100/24` eth1 | leaf2 eth3 |

Pods get addresses in `10.42.0.0/16`, one `/24` per node (cp `10.42.0.0/24`, w1 `10.42.1.0/24`, w2
`10.42.2.0/24`), and flannel carries them between nodes in a Virtual Extensible LAN (VXLAN) overlay. Services get
ClusterIPs in `10.43.0.0/16`. Every node's kube-proxy starts in iptables mode, the default.

## Concepts for this lab

**A Service selects pods; a controller lists them.** A Service names its pods only by a label selector, here
`app: web`. It never lists them itself. The **EndpointSlice controller**, part of the controller manager on cp,
watches the Service and every pod, and writes the matches into one or more **EndpointSlice** objects labeled
`kubernetes.io/service-name: web`. Each slice holds up to 100 endpoints by default; a bigger Service gets more
slices. kube-proxy on every node reads the slices, not the pods. So whatever the slices say is what the data
plane does.

**Why slices, and why 100.** Before slices, one Endpoints object held every address of a Service, and any change
to one pod meant sending the whole object to every node.

The EndpointSlice design proposal (Kubernetes Enhancement
Proposal 752, KEP-752) chose 100 per slice from data on user clusters: more than 99% of Services have fewer than 100
endpoints, so most Services fit in one slice, while much smaller slices would stop the controller batching changes
and multiply the writes to etcd, the cluster's store ([KEP-752, questions and answers](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#faq)).
You see the effect in Part 2: six pods, still one slice.

**An endpoint and its three conditions.** Each endpoint in a slice carries the pod's address, the node it runs on,
the node's zone (from the label `topology.kubernetes.io/zone`, `rack1` or `rack2` here), a reference to the pod,
and three conditions. Two of them rest on what the **kubelet**, the agent that runs the pods on each node, reports:

| Condition | True when | Set from |
|---|---|---|
| `serving` | the pod's Ready condition is true: its readiness probe passes | the kubelet's probe results |
| `terminating` | the pod has been deleted and is shutting down | the pod's deletion timestamp |
| `ready` | serving and not terminating | the two above |

kube-proxy sends new connections to `ready` endpoints. A pod that is `serving` and `terminating` at once is
draining: still able to answer, but on its way out.

**Why three conditions and not one.** The old Endpoints object knew only ready or not ready. The two newer
conditions were added beside ready instead of changing what ready means: ready stays false for every terminating pod
"for compatibility reasons", so older programs that read only ready keep working, while serving carries the probe's
verdict through the drain ([Kim, "Advancements in Kubernetes Traffic Engineering", 2022](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/)).

kube-proxy uses that extra information: when a Service has no ready endpoint left, it can still send
traffic to the ones that are serving while terminating, so a rolling update doesn't drop it.

**Readiness probes.** A **readiness probe** is a check the kubelet runs against a container over and over, here an
Hypertext Transfer Protocol (HTTP) GET of `/ready` every 2 seconds. While it fails, the pod is running but not Ready, so its endpoint is not
serving, and the pod gets no traffic through Services. Restarting a container is a different probe's job: when a
**liveness** probe fails, the kubelet kills the container and starts it again.

**Graceful termination.** Deleting a pod doesn't stop it at once. The pod gets a **grace period**
(`terminationGracePeriodSeconds`, here 900 seconds). If the container has a **preStop hook**, the kubelet runs it
first; only when the hook ends does the container get its stop signal. This lab's web pods have a preStop hook of
`sleep 840`, standing in for "finish the open sessions first": for 14 minutes a deleted web pod keeps running and
answering, so you can read it in that state.

**The web pods.** Each web pod runs BusyBox's small web server, `httpd`, on port 80. Its page `/` is one line,
the pod's name and its node, such as `web-66986cf49-d5g8n on w2`, so every answer tells you which pod got the
request. The file `/www/ready` is what the readiness probe asks for; remove it and the probe gets a 404.

## Part 1 — A Service and its slice

**Why.** You want one name for three pods that come and go. Before trusting it, you want to see the list the
cluster keeps behind that name, and see it agree with the pods.

**How.** You create three things on cp: the Deployment `web` with three replicas spread one per node (a
**topology spread constraint** on the node name), the Service `web` that selects `app: web`, and two client pods,
`cli-w1` on w1 and `cli-w2` on w2, that only run `sleep`.

```show
title: From a Service and three pods to rules on every node
text: Step through what the control plane and kube-proxy do once the Service and the Deployment exist.
simplifies: Only cp's controller and two of the three nodes' kube-proxy are drawn; the API server between them is left out. The pod names and addresses are from one run of this lab.
scene:
  type: ladder
  from: "svc-fabric-endpointslices, k3s v1.37.4"
  parties: [{ctl: "controller (cp)"}, {slice: "slice web-…"}, {kp1: "kube-proxy w1"}, {kp2: "kube-proxy w2"}]
simulate:
  - caption: The controller sees Service web with the selector app=web and three pods that match. It creates a slice labeled kubernetes.io/service-name=web.
    send: [{from: ctl, to: slice, label: "create: 3 endpoints"}]
  - caption: As each pod's readiness probe passes, the controller sets its endpoint to serving and ready.
    send: [{from: ctl, to: slice, label: "10.42.2.2, 10.42.0.3, 10.42.1.2 ready"}]
    mark: {slice: {text: "3 ready", tone: ok}}
  - caption: Every node's kube-proxy watches the slices and writes the Service's ClusterIP with the three ready backends into its own rules.
    send: [{from: slice, to: kp1, label: "watch: 3 ready"}, {from: slice, to: kp2, label: "watch: 3 ready"}]
    mark: {kp1: {text: "3 backends", tone: ok}, kp2: {text: "3 backends", tone: ok}}
```

**Predict.** How many endpoints will the slice list, and in which zones?

**Task 1.** Create the Deployment, the Service and the two client pods.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 3
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      topologySpreadConstraints:
        - {maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: DoNotSchedule, labelSelector: {matchLabels: {app: web}}}
      terminationGracePeriodSeconds: 900
      containers:
        - name: web
          image: busybox:1.36.1
          env:
            - name: NODE
              valueFrom: {fieldRef: {fieldPath: spec.nodeName}}
          command:
            - sh
            - -c
            - |
              mkdir -p /www/cgi-bin
              echo "$(hostname) on $NODE" > /www/index.html
              printf '#!/bin/sh\nprintf "Content-Type: text/plain\\n\\n%%s from %%s\\n" "$(cat /www/index.html)" "$REMOTE_ADDR"\n' > /www/cgi-bin/who
              chmod +x /www/cgi-bin/who
              touch /www/ready
              exec httpd -f -p 0.0.0.0:80 -h /www
          readinessProbe:
            httpGet: {path: /ready, port: 80}
            periodSeconds: 2
          lifecycle:
            preStop:
              exec: {command: ["sleep", "840"]}
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: cli-w1
spec:
  nodeName: w1
  terminationGracePeriodSeconds: 0
  containers:
    - {name: cli, image: busybox:1.36.1, command: ["sleep", "infinity"]}
---
apiVersion: v1
kind: Pod
metadata:
  name: cli-w2
spec:
  nodeName: w2
  terminationGracePeriodSeconds: 0
  containers:
    - {name: cli, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
```

| Piece | Does |
|---|---|
| `topologySpreadConstraints` with `topologyKey: kubernetes.io/hostname`, `maxSkew: 1` | the scheduler keeps the number of web pods per node within one of each other, so three replicas land one per node |
| `terminationGracePeriodSeconds: 900` | a deleted pod may take up to 15 minutes to stop |
| `env` `NODE` from `fieldRef: spec.nodeName` | the downward application programming interface (API): the container learns the name of its node |
| the `command` script | writes the page (`<pod> on <node>`), a Common Gateway Interface (CGI) script `/cgi-bin/who` that adds the client's address (the next labs use it), the file the probe asks for, then runs `httpd` in the foreground (`-f`) on port 80 |
| `readinessProbe` `httpGet /ready` every 2 s | the kubelet asks for `/ready`; a 404 means not ready |
| `preStop` `sleep 840` | on deletion, the kubelet waits 14 minutes before it stops the container |
| Service `web`, `selector: {app: web}`, `port: 80`, `targetPort: 80` | the ClusterIP's port 80 goes to port 80 of every matching pod |
| pods `cli-w1`, `cli-w2` with `nodeName` | a client pod pinned to each worker, one per rack |

Read the pods, the Service and its slice:

```bash on:cp
kubectl get pods -o wide
kubectl get svc web
kubectl get endpointslice -l kubernetes.io/service-name=web
```

`-l kubernetes.io/service-name=web` selects the slices of Service `web` by the label the controller puts on them.
From one run:

```text
NAME                  READY   STATUS    RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
cli-w1                1/1     Running   0          4s    10.42.1.3   w1     <none>           <none>
cli-w2                1/1     Running   0          4s    10.42.2.3   w2     <none>           <none>
web-66986cf49-d5g8n   1/1     Running   0          4s    10.42.2.2   w2     <none>           <none>
web-66986cf49-lcqx6   1/1     Running   0          4s    10.42.1.2   w1     <none>           <none>
web-66986cf49-vnvwf   1/1     Running   0          4s    10.42.0.3   cp     <none>           <none>

NAME   TYPE        CLUSTER-IP      EXTERNAL-IP   PORT(S)   AGE
web    ClusterIP   10.43.145.142   <none>        80/TCP    4s

NAME        ADDRESSTYPE   PORTS   ENDPOINTS                       AGE
web-7wp78   IPv4          80      10.42.0.3,10.42.2.2,10.42.1.2   5s
```

Now the slice in full:

```bash on:cp
kubectl get endpointslice -l kubernetes.io/service-name=web -o yaml
```

```text
- addressType: IPv4
  apiVersion: discovery.k8s.io/v1
  endpoints:
  - addresses:
    - 10.42.0.3
    conditions:
      ready: true
      serving: true
      terminating: false
    nodeName: cp
    targetRef:
      kind: Pod
      name: web-66986cf49-vnvwf
      namespace: default
      uid: f08b7f25-32c6-432c-81ae-4a594a838d93
    zone: rack1
  - addresses:
    - 10.42.2.2
    ...
    nodeName: w2
    ...
    zone: rack2
  ...
  metadata:
    ...
    generateName: web-
    labels:
      endpointslice.kubernetes.io/managed-by: endpointslice-controller.k8s.io
      kubernetes.io/service-name: web
    name: web-7wp78
    namespace: default
    ownerReferences:
    - apiVersion: v1
      blockOwnerDeletion: true
      controller: true
      kind: Service
      name: web
    ...
  ports:
  - name: http
    port: 80
    protocol: TCP
```

And six requests from `cli-w1`. `wget -qO- -T2` fetches the page quietly to standard output, with a 2-second
timeout; `http://web/` is the Service by name, which CoreDNS resolves to its ClusterIP.

```bash on:cp
for i in 1 2 3 4 5 6; do kubectl exec cli-w1 -- wget -qO- -T2 http://web/; done
```

```text
web-66986cf49-vnvwf on cp
web-66986cf49-d5g8n on w2
web-66986cf49-d5g8n on w2
web-66986cf49-lcqx6 on w1
web-66986cf49-lcqx6 on w1
web-66986cf49-vnvwf on cp
```

### What happened

The slice `web-7wp78` lists three endpoints, one per pod, each with its address, its node and its zone: two in
`rack1` (cp, w1) and one in `rack2` (w2), copied from each node's zone label. Its name comes from `generateName:
web-` plus a random suffix; its labels name the Service and the controller that manages it, and its
`ownerReferences` make the Service its owner, so deleting the Service deletes the slice. The `ports` section says
the endpoints answer on port 80 for the Service port named `http`.

All three conditions read `ready: true, serving: true, terminating: false`: probes pass, nothing is being deleted.
kube-proxy on each node turned that into backends for `10.43.145.142:80`, and the six requests from `cli-w1` landed
on all three pods, picked at random for each new connection. Nothing in the slice says "cp's pod": kube-proxy on
w1 picks among the three in its own rules, regardless of rack. The next labs change that.

```quiz
question: "Who writes the endpoints into the slice web-7wp78?"
choices:
  - text: "kube-proxy on each node, from the pods it sees"
    why: "kube-proxy only reads slices; it never writes them."
  - text: "The EndpointSlice controller in the controller manager, from the Service's selector and the matching pods"
    correct: true
    why: "The controller watches the Service and the pods, and keeps the slices labeled kubernetes.io/service-name=web in step."
  - text: "The kubelet on each node, for its own pods"
    why: "The kubelet reports each pod's Ready condition, which the controller reads; it doesn't write slices."
```

## Part 2 — Scaling: the slice follows the pods

**Why.** A Deployment grows and shrinks all the time, by hand or by an autoscaler. The Service's backends must
follow without anyone touching the Service.

**How.** `kubectl scale deployment web --replicas=6` changes the Deployment's desired count. Its ReplicaSet, the
object that keeps the Deployment's number of pods running, starts three more pods, the spread constraint places them one more per node, and as each probe passes the controller adds
its endpoint. The `ENDPOINTS` column shows the first three addresses and counts the rest.

```show
title: Three new web pods join the Service
text: Step through scaling web from three to six replicas, as seen from the pods and from w1's kube-proxy.
simplifies: The three new pods are drawn as one step each; in the lab they start within a second or two. Addresses are from one run.
start:
  ports:
    cp:eth1: {text: "web: 1 pod", tone: info}
    w1:eth1: {text: "web: 1 pod", tone: info}
    w2:eth1: {text: "web: 1 pod", tone: info}
tables:
  "web's slice":
    columns: [address, node, ready]
    rows: [["10.42.0.3", cp, "true"], ["10.42.1.2", w1, "true"], ["10.42.2.2", w2, "true"]]
simulate:
  - caption: You scale web to six. The scheduler places the three new pods one per node, keeping the spread within one.
    ports: {cp:eth1: {text: "web: 2 pods", tone: warn}, w1:eth1: {text: "web: 2 pods", tone: warn}, w2:eth1: {text: "web: 2 pods", tone: warn}}
  - caption: Each new pod's probe passes within a few seconds, and the controller adds its endpoint as ready.
    tables: {"web's slice": {set: [["10.42.0.4", cp, "true"], ["10.42.1.4", w1, "true"], ["10.42.2.4", w2, "true"]]}}
  - caption: Every kube-proxy reads the new slice and lists six backends for the ClusterIP. A new connection from cli-w1 can land on any of them.
    send: [{path: [w1, leaf1, spine1, leaf2, w2], label: "new connection", color: "#e8590c"}]
    ports: {w1:eth1: {text: "6 backends", tone: ok}}
```

**Task 2.** Scale web to six pods.

```bash on:cp
kubectl scale deployment web --replicas=6
kubectl get pods -l app=web -o wide
kubectl get endpointslice -l kubernetes.io/service-name=web
```

```text
NAME                  READY   STATUS    RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
web-66986cf49-d5g8n   1/1     Running   0          13s   10.42.2.2   w2     <none>           <none>
web-66986cf49-lcqx6   1/1     Running   0          13s   10.42.1.2   w1     <none>           <none>
web-66986cf49-m8bpk   1/1     Running   0          1s    10.42.1.4   w1     <none>           <none>
web-66986cf49-pgb4c   1/1     Running   0          1s    10.42.0.4   cp     <none>           <none>
web-66986cf49-q7bkz   1/1     Running   0          1s    10.42.2.4   w2     <none>           <none>
web-66986cf49-vnvwf   1/1     Running   0          13s   10.42.0.3   cp     <none>           <none>

NAME        ADDRESSTYPE   PORTS   ENDPOINTS                                   AGE
web-7wp78   IPv4          80      10.42.0.3,10.42.2.2,10.42.1.2 + 3 more...   13s
```

### What happened

The Deployment's ReplicaSet created three pods, two per node now, and the controller added them to the same
slice: six endpoints are far below the 100 a slice holds, so it updated `web-7wp78` instead of making a second
one. You changed nothing on the Service and nothing on any node. That is the division of labor: the Service is a
selector, the slice is the current answer to it, and kube-proxy follows the slice.

```quiz
question: "web grows to 150 pods. What do you expect to find?"
choices:
  - text: "Two or more EndpointSlices labeled kubernetes.io/service-name=web, because one holds 100 endpoints by default"
    correct: true
    why: "The controller splits a Service's endpoints across slices of up to 100 (by default), and kube-proxy reads them all."
  - text: "One slice with 150 endpoints"
    why: "The default maximum is 100 per slice; the controller manager's --max-endpoints-per-slice can raise it, up to 1000."
  - text: "A second Service for the extra pods"
    why: "The Service stays one object; only its slices multiply."
```

## Part 3 — A pod that fails its readiness probe

**Why.** A pod can be running and still useless: its database connection is down, or it is warming a cache. You
want it out of rotation without killing it, and back when it recovers.

**How.** You remove `/www/ready` inside one web pod on w2. The kubelet's next probe gets a 404, the pod's Ready
condition turns false, and the controller sets its endpoint to `serving: false, ready: false`. The endpoint stays
in the slice: the pod still exists and still matches the selector.

```show
title: One web pod on w2 leaves the rotation
text: Step through a failing readiness probe, from the kubelet on w2 to a request from cli-w2.
simplifies: The probe's retries are one step; the pod name and address are from one run.
tables:
  "web pods on w2":
    columns: [pod, serving, ready]
    rows: [["…-d5g8n (10.42.2.2)", "true", "true"], ["…-q7bkz (10.42.2.4)", "true", "true"]]
simulate:
  - caption: You remove /www/ready in the pod 10.42.2.2. Its container keeps running.
    ports: {w2:eth1: {text: "probe: 404", tone: warn}}
  - caption: The kubelet's readiness probe fails. The pod's Ready condition turns false; the controller marks its endpoint not serving and not ready.
    tables: {"web pods on w2": {set: [["…-d5g8n (10.42.2.2)", "false", "false"]]}}
  - caption: kube-proxy on every node drops 10.42.2.2 from its backends. Twelve requests from cli-w2 land on the other five pods; none on 10.42.2.2.
    send: [{path: [w2, leaf2, spine1, leaf1, cp], label: "to a ready pod", color: "#e8590c"}]
    ports: {w2:eth1: {text: "5 backends", tone: ok}}
```

**Predict.** Will the pod disappear from `kubectl get endpointslice`, or stay? Will Kubernetes restart it?

**Task 3.** Take one web pod on w2 out of rotation by failing its readiness probe.

```bash on:cp
p=$(kubectl get pod -l app=web --field-selector spec.nodeName=w2 -o name | sort | head -1)
kubectl exec $p -- rm -f /www/ready
sleep 5
kubectl get pods -l app=web -o wide
kubectl get endpointslice -l kubernetes.io/service-name=web -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name}{"\t"}{.nodeName}{"\t"}{.conditions}{"\n"}{end}'
```

| Piece | Does |
|---|---|
| `--field-selector spec.nodeName=w2 -o name` | lists the web pods on w2 as `pod/<name>`; `sort | head -1` picks the first |
| `kubectl exec $p -- rm -f /www/ready` | deletes the probe's file inside that pod |
| `-o jsonpath='{range .items[*].endpoints[*]}…{end}'` | prints one line per endpoint: its pod, its node and its three conditions |

```text
web-66986cf49-vnvwf	cp	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-d5g8n	w2	{"ready":false,"serving":false,"terminating":false}
web-66986cf49-lcqx6	w1	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-q7bkz	w2	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-m8bpk	w1	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-pgb4c	cp	{"ready":true,"serving":true,"terminating":false}
```

The pod's own view, and twelve requests from cli-w2 counted by the pod that answered (`sort | uniq -c`):

```bash on:cp
kubectl describe pod $p | sed -n '/Conditions:/,/Volumes:/p;/Events:/,$p'
for i in $(seq 1 12); do kubectl exec cli-w2 -- wget -qO- -T2 http://web/; done | sort | uniq -c
```

```text
Conditions:
  Type                        Status
  PodReadyToStartContainers   True 
  Initialized                 True 
  Ready                       False 
  ContainersReady             False 
  PodScheduled                True 
Volumes:
Events:
  Type     Reason     Age              From               Message
  ----     ------     ----             ----               -------
  Normal   Scheduled  21s              default-scheduler  Successfully assigned default/web-66986cf49-d5g8n to w2
  Normal   Pulled     22s              kubelet            spec.containers{web}: Container image "busybox:1.36.1" already present on machine and can be accessed by the pod
  Normal   Created    21s              kubelet            spec.containers{web}: Container created
  Normal   Started    21s              kubelet            spec.containers{web}: Container started
  Warning  Unhealthy  1s (x5 over 7s)  kubelet            spec.containers{web}: Readiness probe failed: HTTP probe failed with statuscode: 404
```

```text
      3 web-66986cf49-lcqx6 on w1
      1 web-66986cf49-m8bpk on w1
      4 web-66986cf49-pgb4c on cp
      2 web-66986cf49-q7bkz on w2
      2 web-66986cf49-vnvwf on cp
```

### What happened

`web-66986cf49-d5g8n` is still in the slice, with `serving: false` and `ready: false`. Its `STATUS` is still
`Running` and its `READY` column `0/1`: the container runs, it just isn't Ready. The events show why, in the
kubelet's words: the probe got status code 404, five times in seven seconds, the last one second ago. Nothing restarted it: this pod has no liveness
probe, and a readiness probe only decides traffic.

The twelve requests went to the other five pods; `d5g8n` never answered. The slice is the data plane's list, and
the data plane takes only ready endpoints. Put the file back (`kubectl exec $p -- touch /www/ready`) and the next
probe brings the pod back; you leave it out of rotation here, and the next labs keep it that way.

```quiz
question: "Why does the not-ready pod stay in the slice at all, if kube-proxy never uses it?"
choices:
  - text: "So that other consumers of the slice can see it exists and why it gets no traffic, and so it can come back the moment its probe passes"
    correct: true
    why: "The slice lists every pod the selector matches, with conditions; kube-proxy filters on ready. Other readers, such as a load balancer controller, decide for themselves."
  - text: "The controller is slow and will remove it soon"
    why: "It stays as long as the pod exists and matches; only its conditions changed."
  - text: "Because Kubernetes is about to restart it"
    why: "A failing readiness probe only keeps traffic away; restarting a container is what a failing liveness probe does."
```

## Part 4 — A pod that drains

**Why.** When a release replaces a pod, its users are in the middle of something. You want the old pod to stop
getting new connections at once, but to finish what it has.

**How.** You delete one ready web pod on w1 with `--wait=false`, so `kubectl` returns at once. The API server gives
the pod a deletion timestamp and a grace period of 900 seconds. The controller sets its endpoint to
`terminating: true`, and so `ready: false`, while `serving` stays true as long as the probe still passes. The
kubelet runs the preStop hook, `sleep 840`, and only then stops the container. Meanwhile the Deployment notices it
is one pod short and starts a replacement.

```show
title: A web pod on w1 is deleted and drains
text: Step through the deletion of one web pod and what its endpoint says at each moment.
simplifies: Fourteen minutes of draining are one step; the replacement pod's start is one step too. Names and the grace period are from one run.
tables:
  "the deleted pod's endpoint":
    columns: [condition, value]
    rows: [[serving, "true"], [terminating, "false"], [ready, "true"]]
simulate:
  - caption: You delete the pod. It gets a deletion timestamp and a grace period of 900 seconds, and the kubelet starts its preStop hook. The container still runs.
    ports: {w1:eth1: {text: "preStop: sleep", tone: warn}}
    tables: {"the deleted pod's endpoint": {set: [[terminating, "true"], [ready, "false"]]}}
  - caption: Its probe still passes, so the endpoint stays serving. kube-proxy stops giving it new connections, because it is not ready.
    send: [{path: [w2, leaf2, spine1, leaf1, w1], label: "new: not to it", color: "#e8590c"}]
  - caption: The ReplicaSet is one pod short and starts a replacement; its endpoint joins the slice as ready.
    ports: {w1:eth1: {text: "+1 new pod", tone: ok}}
  - caption: When the preStop hook ends, 14 minutes later, the kubelet stops the container and the endpoint leaves the slice.
    ports: {w1:eth1: null}
    tables: {"the deleted pod's endpoint": {del: [serving, terminating, ready]}}
```

**Task 4.** Delete one ready web pod on w1, without waiting for it to go.

```bash on:cp
p=$(kubectl get pod -l app=web --field-selector spec.nodeName=w1 -o name | sort | head -1)
kubectl delete $p --wait=false
sleep 5
kubectl get pods -l app=web -o wide
kubectl get endpointslice -l kubernetes.io/service-name=web -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name}{"\t"}{.nodeName}{"\t"}{.conditions}{"\n"}{end}'
```

`--wait=false` returns as soon as the API server has accepted the deletion, instead of waiting until the pod is
gone, which here would take 14 minutes. Pick a pod that is ready: on w1 all of them are.

```text
NAME                  READY   STATUS        RESTARTS   AGE   IP          NODE   NOMINATED NODE   READINESS GATES
web-66986cf49-d5g8n   0/1     Running       0          34s   10.42.2.2   w2     <none>           <none>
web-66986cf49-lcqx6   1/1     Terminating   0          34s   10.42.1.2   w1     <none>           <none>
web-66986cf49-m8bpk   1/1     Running       0          22s   10.42.1.4   w1     <none>           <none>
web-66986cf49-pgb4c   1/1     Running       0          22s   10.42.0.4   cp     <none>           <none>
web-66986cf49-q7bkz   1/1     Running       0          22s   10.42.2.4   w2     <none>           <none>
web-66986cf49-vnvwf   1/1     Running       0          34s   10.42.0.3   cp     <none>           <none>
web-66986cf49-xbvtd   1/1     Running       0          5s    10.42.1.5   w1     <none>           <none>
```

```text
web-66986cf49-vnvwf	cp	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-d5g8n	w2	{"ready":false,"serving":false,"terminating":false}
web-66986cf49-lcqx6	w1	{"ready":false,"serving":true,"terminating":true}
web-66986cf49-q7bkz	w2	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-m8bpk	w1	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-pgb4c	cp	{"ready":true,"serving":true,"terminating":false}
web-66986cf49-xbvtd	w1	{"ready":true,"serving":true,"terminating":false}
```

The deletion as the API server recorded it, and twelve requests from cli-w2:

```bash on:cp
kubectl get pod -l app=web -o jsonpath='{range .items[?(@.metadata.deletionTimestamp)]}{.metadata.name} deletionTimestamp={.metadata.deletionTimestamp} grace={.metadata.deletionGracePeriodSeconds}{"\n"}{end}'
for i in $(seq 1 12); do kubectl exec cli-w2 -- wget -qO- -T2 http://web/; done | sort | uniq -c
```

```text
web-66986cf49-lcqx6 deletionTimestamp=2026-12-24T07:42:21Z grace=900
```

```text
      2 web-66986cf49-m8bpk on w1
      3 web-66986cf49-q7bkz on w2
      2 web-66986cf49-vnvwf on cp
      5 web-66986cf49-xbvtd on w1
```

### What happened

`lcqx6` shows `Terminating` and still `1/1` ready to the kubelet: its probe passes, so its endpoint reads
`serving: true`, and it is `terminating: true`, so `ready: false`. The `deletionTimestamp` is when the grace period
runs out, 900 seconds after the delete. Its replacement `xbvtd` is already in the slice, ready. The slice now has
seven endpoints: five ready, one draining, one out of rotation.

None of the twelve new requests reached `lcqx6`. A connection it already had would have carried on: conntrack
keeps every packet of an open connection on its backend, and the pod still answers. That is the point of the
drain. In 14 minutes the hook ends, the container stops and the endpoint goes; until then the check below can see
it. If the drain is over by the time you check, delete another ready pod on w1.

```quiz
question: "web had no ready endpoints left, only draining ones. What do the Kubernetes docs say kube-proxy does for a NodePort with externalTrafficPolicy Local?"
choices:
  - text: "It sends traffic to the local terminating endpoints that are still serving, so connections drain gracefully"
    correct: true
    why: "Traffic to terminating endpoints (stable since 1.28) is used only when a node's local endpoints are all terminating; it prefers ready ones otherwise."
  - text: "It drops the traffic, because no endpoint is ready"
    why: "That would cut users off during a rollout; the serving condition exists to avoid it."
  - text: "It sends traffic to the not-ready pod instead"
    why: "A not-serving endpoint never gets traffic."
```

## Part 5 — A Service with no ClusterIP

**Why.** Some clients don't want one address that hides the pods: a database driver that picks its own replica, a
cluster of peers that must find each other, a client that balances requests itself. For them a Service can be
**headless**: `clusterIP: None`. It still selects pods, and the controller still keeps its EndpointSlice, but there is
no virtual address, so kube-proxy has nothing to write. The cluster's Domain Name System (DNS) server, CoreDNS,
reads the same slice and answers the Service's name with the ready pods' own addresses, one address record each.

**How.** You create `web-headless` over the same web pods, then compare three things: the Service has no
ClusterIP; the slice lists the pods as for `web`; and a DNS lookup from cli-w1 returns the addresses of the endpoints
that are ready, no more.

The not-ready pod from Part 3 and the draining pod from Part 4 are in the slice but not in
the answer: DNS follows the same `ready` condition kube-proxy does.

A Service of type `ExternalName` goes one step
further: no selector, no slice, no rules, only a DNS alias (a canonical name, CNAME, record) to a name outside the cluster.

```show
title: The same pods, behind a headless Service
text: Step through what web-headless gets, and who reads its EndpointSlice.
simplifies: Addresses and conditions are those of the Task 4 run above; your pods have their own. The DNS answer is drawn as a table, one row per address record, with the pod each address belongs to.
tables:
  "DNS answer for web-headless":
    columns: [address, pod]
    rows: [["(no lookup yet)", ""]]
simulate:
  - caption: "The Service has selector app=web and clusterIP: None. The controller writes its slice with the same seven endpoints as web's, conditions and all."
    ports: {cp:eth1: {text: "slice: 7 endpoints", tone: info}}
  - caption: kube-proxy on every node watches the Service too, finds no ClusterIP, and writes nothing for it.
    ports: {w1:eth1: {text: "no rules", tone: info}}
  - caption: cli-w1 looks up the name. CoreDNS answers with one address per ready endpoint; the not-ready pod and the draining pod are left out.
    send: [{path: [w1], label: "DNS query", color: "#1971c2"}]
    tables: {"DNS answer for web-headless": {del: ["(no lookup yet)"], set: [[10.42.0.3, vnvwf], [10.42.0.4, pgb4c], [10.42.1.4, m8bpk], [10.42.1.5, xbvtd], [10.42.2.4, q7bkz]]}}
  - caption: The client picks an address itself and connects straight to that pod. No DNAT, no conntrack translation, no load balancing by the node.
    send: [{path: [w1, leaf1, spine1, leaf2, w2], label: "to 10.42.2.4", color: "#2f9e44"}]
```

**Task 5.** Create the headless Service `web-headless` over the web pods, and compare its DNS answer with its slice.

```bash on:cp
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-headless
spec:
  clusterIP: None
  selector: {app: web}
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
kubectl get svc web-headless
kubectl get endpointslice -l kubernetes.io/service-name=web-headless -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{"\t"}{.targetRef.name}{"\t"}{.conditions.ready}{"\n"}{end}'
kubectl exec cli-w1 -- nslookup web-headless.default.svc.cluster.local
iptables-save | grep -c web-headless
```

`clusterIP: None` is what makes the Service headless; it can only be set when the Service is created. The slice
query prints each endpoint's address, its pod and whether it is ready. `nslookup` asks the cluster's DNS server for
the full name, `<service>.<namespace>.svc.cluster.local`, so no search path is involved; its `Address:` lines
after the server's own are the answer. `iptables-save` prints every iptables rule on cp, and `grep -c` counts the
lines that name the Service: kube-proxy writes a comment with the Service's name into each of its rules, as you
saw for `web`.

Compare the `Address:` lines with the endpoints whose `ready` is `true`: they are the same set. The rule count is
`0`. Try `kubectl exec cli-w1 -- wget -qO- -T2 http://web-headless/` too: it answers, from whichever pod address
the client tried first.

```quiz
question: "web-headless's slice lists seven endpoints, five of them ready. How many addresses does the DNS answer for web-headless hold?"
choices:
  - text: "Five: CoreDNS answers with the endpoints that are ready"
    correct: true
    why: "DNS follows the ready condition, like kube-proxy. A Service with publishNotReadyAddresses true would answer with all of them."
  - text: "Seven: every endpoint in the slice"
    why: "The not-ready and the draining endpoints are in the slice, but not in the answer."
  - text: "One: the Service's ClusterIP"
    why: "A headless Service has no ClusterIP; that is what clusterIP None means."
```

```quiz
question: "Why does kube-proxy write no rules for web-headless?"
choices:
  - text: "There is no virtual address to translate: clients connect to the pods' own addresses, which need no DNAT"
    correct: true
    why: "kube-proxy's job is to turn a ClusterIP into a pod address. With no ClusterIP there is nothing to turn."
  - text: "kube-proxy only handles Services in iptables mode"
    why: "kube-proxy handles ClusterIP Services in every mode; headless Services are skipped in all of them."
  - text: "The rules are written only once a client connects"
    why: "kube-proxy writes rules from the Services and slices, before any client connects."
```

## Summary

- You put three pods behind one Service and read the EndpointSlice the controller keeps for it: each pod's address, node, zone and three conditions.
- The Service only holds a selector. The controller turns it into a slice, and kube-proxy on every node follows the slice, so scaling to six pods needed no change to the Service.
- A slice holds up to 100 endpoints by default; a bigger Service gets more slices.
- A pod that fails its readiness probe keeps running and stays in the slice, but it is neither serving nor ready, so it gets no new connections. Nothing restarts it: that is a liveness probe's job.
- A deleted pod drains. While its preStop hook runs, its endpoint is serving and terminating, so not ready: new connections go elsewhere and open ones can finish.
- A headless Service has a slice but no virtual address. DNS answers with the ready pods' own addresses, and kube-proxy writes no rules.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Selector | The labels by which a Service chooses its pods | Concepts for this lab |
| EndpointSlice controller | The part of the controller manager that writes a Service's matching pods into slices | Concepts for this lab |
| Endpoint | One entry in a slice: a pod's address, node, zone and conditions | Part 1 — A Service and its slice |
| Serving | The condition that is true while the pod's readiness probe passes | Concepts for this lab |
| Terminating | The condition that is true once the pod has been deleted and is shutting down | Concepts for this lab |
| Ready | Serving and not terminating: the endpoint gets new connections | Concepts for this lab |
| Readiness probe | A repeated check that decides whether a pod gets traffic through Services | Part 3 — A pod that fails its readiness probe |
| Grace period | The time a deleted pod may take to stop | Part 4 — A pod that drains |
| preStop hook | A command the kubelet runs before the container gets its stop signal | Part 4 — A pod that drains |
| Headless Service | A Service with no ClusterIP, whose name resolves to its ready pods' addresses | Part 5 — A Service with no ClusterIP |

## Verify

```console
labctl check svc-fabric-endpointslices
```

## Security lens

- The selector is the whole membership rule. Anyone who can create a pod with `app: web` in this namespace adds a
  backend to Service `web` and gets its users' requests. Notice it: `kubectl get pods -l app=web -o wide` and
  compare with the Deployment's own pods (`kubectl get rs`). Stop it: limit who may create pods in the namespace
  (Role-Based Access Control, RBAC) and use labels an admission policy guards.
- EndpointSlices can be written by hand: a slice labeled `kubernetes.io/service-name: web` without the controller's
  `managed-by` label would add addresses of your choosing. Notice it: `kubectl get endpointslice -l
  kubernetes.io/service-name=web -L endpointslice.kubernetes.io/managed-by`. Stop it: grant no one but the control
  plane write access to EndpointSlices.
- A readiness probe that always passes sends users to a broken pod; one that a client can influence (a page anyone
  can make fail) lets an attacker take pods out of rotation. Keep probes on what the pod itself knows.

## Further consideration

1. Your pods take 30 seconds to warm their caches after they start. What happens to users if they have no readiness
   probe, and what if the probe passes only after warming?
2. The preStop hook here is a fixed `sleep`. What would a better hook wait for, and what bounds it in the end?

## Reference

- [Kubernetes: EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): the controller, the `kubernetes.io/service-name` and `managed-by` labels, 100 endpoints per slice and `--max-endpoints-per-slice`, addresses, `nodeName`, `zone`, the `ready`, `serving` and `terminating` conditions (Concepts, Parts 1–4)
- [Kubernetes: Service](https://kubernetes.io/docs/concepts/services-networking/service/): selectors, ports and `targetPort` (Part 1); headless Services (`clusterIP: None`, "kube-proxy does not handle these Services", DNS records pointing at the pods) and `ExternalName` (a CNAME, no proxying) (Part 5)
- [Kubernetes: DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): a headless Service's name resolving to the set of its pods' addresses, the `<service>.<namespace>.svc.cluster.local` name (Part 5)
- [Kubernetes API: Service](https://kubernetes.io/docs/reference/kubernetes-api/service-resources/service-v1/): `clusterIP` None for headless and not changed by updates, `publishNotReadyAddresses` and the ready condition for DNS (Part 5)
- [Kubernetes: Pod lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/): readiness and the Ready condition (Part 3)
- [Kubernetes: Termination of Pods](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/): the grace period, the preStop hook run before the TERM signal, terminating pods kept in EndpointSlices with ready false and serving to check (Concepts, Part 4)
- [Kubernetes: Configure liveness, readiness and startup probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/): `httpGet` probes and `periodSeconds`; a pod that is not ready gets no traffic through Services, a failing liveness probe restarts the container (Part 3)
- [Kubernetes: Pod topology spread constraints](https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/): `maxSkew`, `topologyKey`, `whenUnsatisfiable` (Task 1)
- [Kubernetes: Downward API](https://kubernetes.io/docs/concepts/workloads/pods/downward-api/): `fieldRef: spec.nodeName` (Task 1)
- [Kubernetes: Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): kube-proxy using ready endpoints, and terminating endpoints for `externalTrafficPolicy: Local` (stable since 1.28) (Part 4)
- [KEP-752: EndpointSlice API, questions and answers](https://github.com/kubernetes/enhancements/tree/master/keps/sig-network/0752-endpointslices#faq): the single Endpoints object sent whole to every node ("Motivation"), and its ready-or-not-ready flag; why 100 endpoints per slice (more than 99% of Services under 100, batching, etcd writes) (Concepts)
- [Kubernetes blog: Endpoints deprecation (Apr 2025)](https://kubernetes.io/blog/2025/04/24/endpoints-deprecation/): the Endpoints API deprecated, the API server's warnings from 1.33 (Introduction)
- Andrew Sy Kim (Google), [Kubernetes v1.26: Advancements in Kubernetes Traffic Engineering](https://kubernetes.io/blog/2022/12/30/advancements-in-kubernetes-traffic-engineering/), Kubernetes blog, December 30, 2022: serving and terminating conditions, ready false for terminating pods "for compatibility reasons", kube-proxy routing to terminating pods when only those are left (Concepts)

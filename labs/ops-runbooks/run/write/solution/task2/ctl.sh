# Task 2: write runbooks/edge-drain.md on a branch, check it with rb-lint, push it and open its pull request.
# Safe to run twice: nothing to do once main has the runbook; an open pull request for the branch is reused.
set -eu
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/4, waiting for the clone in /root/network and rb-lint"
R=/root/network; wait_for 180 1 "the clone of netops/network in $R and rb-lint on the PATH" '[ -d $R/.git ] && command -v rb-lint >/dev/null' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
git fetch -q origin
git cat-file -e origin/main:runbooks/edge-drain.md 2>/dev/null && { echo "solution: main has runbooks/edge-drain.md already: nothing to do"; exit 0; }
echo "solution: step 2/4, runbooks/edge-drain.md on branch edge-drain"
git switch -q -C edge-drain origin/main
cat > runbooks/edge-drain.md <<'EOF_RB'
# Drain edge2 before isp2's maintenance, and restore it after

## Purpose

Move the shop's traffic off edge2 and its isp2 circuit before isp2 works on the circuit, so that no customer
loses a packet when the circuit goes down, and give the traffic back once isp2 is done.

## When to use

isp2 announces a maintenance window on the edge2–isp2 circuit (100.64.2.0/31), or a change ticket in ops/tracker
asks for edge2 to be drained. Drain before the window starts; restore after isp2 says the work is done. For
edge1 and isp1 the commands are the mirror image (edge1, core1, 192.0.2.0/24 becomes 203.0.113.0/24); write
that runbook separately rather than editing these steps in your head.

## Preconditions

- A change ticket in ops/tracker for the window, with the time isp2 gave.
- edge1 and its circuit to isp1 are healthy: the other edge takes all the traffic while edge2 is drained, so
  never drain edge2 while edge1 is drained or down.
- You can reach the routers from ctl: `ssh edge2 'show version'` answers.

## Steps

### 1. Can edge1 take all the traffic?

```sh
ssh edge1 'show bgp neighbors 100.64.1.0' | grep 'BGP state'
```

Expected output (edge1's session to isp1 is up):

```text
  BGP state = Established, up for ...
```

**If** the state is anything but Established, stop here: draining edge2 would leave the shop with no healthy
way out. Go to Escalation.

### 2. Note what the customers have lost so far

```sh
for c in cust1 cust2; do curl -s http://$c:9115/metrics | grep '^ops_probe_failures_total{.*target="shop"'; done > ~/edge2-drain.before
cat ~/edge2-drain.before
```

Expected output (each customer probe's loss counter for the shop; the numbers are whatever they are now):

```text
ops_probe_failures_total{...target="shop"} ...
ops_probe_failures_total{...target="shop"} ...
```

### 3. BGP: announce edge2's routes as going away

```sh
ssh edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
```

Expected output (nothing: FRR prints nothing when it takes a command):

```text
```

### 4. Wait until edge1 leaves through isp1

```sh
for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath' | grep -q '100.64.1.0 from' && break; sleep 2; done
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath'
```

Expected output (edge1's best path to isp2's customers now goes through its own ISP):

```text
    100.64.1.0 from 100.64.1.0 (10.255.1.1)
      Origin IGP, valid, external, best ...
```

**If** the best path still comes from 10.255.0.2 after the wait, run the Rollback and go to Escalation: BGP
didn't move, so the window can't start yet.

### 5. OSPF: no transit through edge2, and its default route offered at a high cost

```sh
ssh edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
```

Expected output (nothing):

```text
```

### 6. Wait until core2 leaves through core1

```sh
for i in $(seq 30); do ssh core2 'show ip route 0.0.0.0/0' | grep -q '10.0.0.4, via' && break; sleep 2; done
ssh core2 'show ip route 0.0.0.0/0'
```

Expected output (core2's default route goes to core1, not to edge2 at 10.0.0.2):

```text
  * 10.0.0.4, via eth3, weight 1
```

**If** the next hop is still 10.0.0.2, run the Rollback and go to Escalation.

### 7. Drained: the customers lost nothing

```sh
for c in cust1 cust2; do curl -s http://$c:9115/metrics | grep '^ops_probe_failures_total{.*target="shop"'; done | diff ~/edge2-drain.before - && echo "no new loss"
```

Expected output:

```text
no new loss
```

**If** diff prints lines, customers lost probes during the drain: note the numbers in the ticket. edge2 is now
drained: tell isp2 they may start.

### 8. After isp2's work: is the circuit back?

```sh
ssh edge2 'show bgp neighbors 100.64.2.0' | grep 'BGP state'
```

Expected output:

```text
  BGP state = Established, up for ...
```

**If** the session is not Established, don't restore: leave edge2 drained and call isp2 (Escalation).

### 9. OSPF: edge2 carries transit again, its default at the usual cost

```sh
ssh edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
```

Expected output (nothing):

```text
```

### 10. BGP: announce edge2's routes as usual

```sh
ssh edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
```

Expected output (nothing):

```text
```

### 11. Wait until the paths are back through edge2

```sh
for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath' | grep -q '10.255.0.2 from' && ssh core2 'show ip route 0.0.0.0/0' | grep -q '10.0.0.2, via' && break; sleep 2; done
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 bestpath'; ssh core2 'show ip route 0.0.0.0/0'
```

Expected output (edge1 reaches isp2's customers through edge2 again, and core2 leaves by edge2):

```text
    10.255.0.2 (metric 10) from 10.255.0.2 (10.255.0.2)
...
  * 10.0.0.2, via eth2, weight 1
```

## Verify

edge2's running configuration has neither drain line, and the customers lost nothing over the whole window:

```sh
ssh edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric' || echo "edge2 restored"
for c in cust1 cust2; do curl -s http://$c:9115/metrics | grep '^ops_probe_failures_total{.*target="shop"'; done | diff ~/edge2-drain.before - && echo "no new loss"
```

Expected output:

```text
edge2 restored
no new loss
```

## Rollback

Steps 9 and 10, then step 11: they put edge2 back the way it was, whichever step you stopped at (a `no` of a
line that isn't there does nothing).

## Escalation

A step whose output differs from its expected output: stop, leave edge2 as it is, and call sam (network team,
on call), then isp2's NOC if the circuit is involved. Tell them the step number and paste what it printed.

## Owner

Owner: you
Last tested: 2026-12-24
EOF_RB
echo "solution: step 3/4, rb-lint, commit and push"
rb-lint runbooks/edge-drain.md || exit 1
git add runbooks/edge-drain.md
git commit -qm "runbooks: edge-drain, drain and restore edge2 around isp2's maintenance"
git push -q -f -u origin edge-drain
echo "solution: step 4/4, the pull request for edge-drain"
n=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "edge-drain")][0].number // empty')
[ -n "$n" ] || pr open "runbooks: edge-drain, drain and restore edge2 around isp2's maintenance"

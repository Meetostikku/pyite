# Task 1: on a branch, the stale step fixed (ISP-OUT for TO-ISP2, step 3 reads the session's list, step 4 shows its
# own result), committed, pushed and opened as a pull request; rb-lint still finds two problems (Task 2's)
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
echo "solution: step 1/3, waiting for the clone in /root/network and ctl's Gitea token"
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
R=/root/network; wait_for 180 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
wait_for 120 1 "ctl's Gitea token (/root/.config/gitea/token)" '[ -s /root/.config/gitea/token ]' || exit 1
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
F=runbooks/isp-prefix-missing.md
git fetch -q origin
open=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "fix-runbook")][0].number // empty')
if git show origin/main:$F | grep -q TO-ISP2 && [ -z "$open" ]; then
  echo "solution: step 2/3, the stale step fixed on branch fix-runbook"
  git switch -q -C fix-runbook origin/main
  cat > $F <<'EOF_RB'
# An ISP doesn't see our prefix

## Purpose

Find out why one of our ISPs doesn't have our prefix 198.51.100.0/24 from us, and fix it.

## When to use

An ISP's NOC, or a ticket, says they don't receive 198.51.100.0/24 from our edge router on their circuit, or
receive it only through the other ISP. isp1 peers with edge1, isp2 with edge2. The commands below are for isp2
and edge2; for isp1, use edge1 and isp1's address 100.64.1.0.

## Preconditions

- You can reach edge2 from ctl: `ssh edge2 'show version'` answers.
- The ticket says which ISP.

## Steps

### 1. Is the BGP session to the ISP up?

```sh
ssh edge2 'show bgp summary'
```

Expected output (the line for isp2, 100.64.2.0: a number of prefixes received under State/PfxRcd, not a state
like Active or Idle; PfxSnt is how many we send it, 1 when all is well):

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
100.64.2.0      4      64512 ... 2        1 isp2
```

### 2. What do we send to the ISP?

```sh
ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'
```

Expected output (our /24, as the best path; when it is missing, step 3 shows why):

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
...
Total number of prefixes 1
```

### 3. Does the outbound prefix list permit our prefix?

```sh
ssh edge2 'show running-config' | grep 'neighbor 100.64.2.0 prefix-list'
ssh edge2 'show ip prefix-list ISP-OUT'
```

Expected output (the session to isp2 filters what it sends through ISP-OUT, and ISP-OUT permits our /24):

```text
  neighbor 100.64.2.0 prefix-list ISP-OUT out
ZEBRA: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
OSPF: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
BGP: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
```

### 4. Correct the prefix list

```sh
ssh edge2 'configure terminal
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
ssh edge2 'show ip prefix-list ISP-OUT'
```

Expected output (FRR takes the rule without a word; then the list shows it):

```text
BGP: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
```

### 5. Send our routes to the ISP again

```sh
ssh edge2 'clear bgp ipv4 unicast 100.64.2.0 soft out'
```

Expected output (nothing: the routes go out again at once):

```text
```

## Verify

Step 2 again: 198.51.100.0/24 is in what edge2 sends. From cust2 (a customer of isp2), the shop answers:
`curl -s http://198.51.100.74/healthz` prints `ok`.

## Rollback

Nothing to roll back: the steps put the prefix list back the way the network design says it is.

## Owner

Owner: priya
Last tested: 2026-10-14
EOF_RB
  rb-lint $F || true   # it still finds two problems, Task 2's: its exit code is 1 here on purpose
  git add $F
  git commit -qm "isp-prefix-missing: ISP-OUT, and step 4 shows the list it changed"
  echo "solution: step 3/3, pushing fix-runbook and opening its pull request"
  pr open "isp-prefix-missing: the renamed list, a safe step 4, decision points and an escalation"
else
  echo "solution: steps 2-3/3 done already (main has no TO-ISP2, or fix-runbook has an open pull request)"
fi
git log --oneline -1
} </dev/null

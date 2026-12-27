# Task 2: the decision points (**If**) and the Escalation section rb-lint asked for, and today's Last tested;
# pushed to the same pull request; wait for the runbook-lint check and sam's approval on the new commit
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
echo "solution: step 1/5, waiting for the clone in /root/network"
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
R=/root/network; wait_for 180 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
# api PATH: Gitea's reply on stdout; a refused call (HTTP 400 or more) prints it on stderr and fails
api() {
  local r; r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -w '\n%{http_code}' "$U$1") || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: GET $1 refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
F=runbooks/isp-prefix-missing.md
n=$(api "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "fix-runbook")][0].number // empty')
if [ -n "$n" ]; then
  echo "solution: step 2/5, decision points and Escalation on fix-runbook, pushed to PR #$n"
  git switch -q fix-runbook
  if ! grep -q '^## Escalation' $F; then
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

**If** the line shows a state (Active, Idle, Connect) instead of a number: the session is not Established, and
this runbook doesn't fix that. Go to Escalation.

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

**If** the `out` line names another list, or `show ip prefix-list` prints `% Can't find specified prefix-list`:
the runbook is out of date. Don't run step 4: it would create a new list that no session uses. Go to Escalation.

**If** ISP-OUT's seq 10 permits anything but 198.51.100.0/24: that is the fault. Note the rule as it is (Rollback
needs it), then go to step 4.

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

## Escalation

Stop and escalate when a step prints something that is neither its expected output nor named in an **If** line,
or when Verify fails. Network on call: lee, then sam (netops/docs, contacts.md). Tell them the ticket, the step
you stopped at and what it printed. When step 2 shows edge2 sends our /24 and isp2 still doesn't have it, the
problem is on isp2's side: call isp2's NOC, noc@isp2.example, +1 555 0102, circuit 100.64.2.0/31.

## Owner

Owner: priya
Last tested: @DATE@
EOF_RB
    sed -i "s/^Last tested: @DATE@\$/Last tested: $(date +%F)/" $F
    rb-lint $F
    git commit -qam "isp-prefix-missing: decision points and an escalation section"
    git push -q origin fix-runbook
  fi
  # the runbook-lint check runs on the Gitea Actions runner: is a runner of netops online?
  echo "solution: step 3/5, checking the Actions runner"
  runner_check() {   # print the runner's state; fail only when Gitea says no runner of netops is online
    for i in $(seq 60); do
      r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -w '\n%{http_code}' http://git:3000/api/v1/orgs/netops/actions/runners 2>/dev/null)
      c=${r##*$'\n'}; b=${r%$'\n'*}
      [ "$c" = 200 ] || { echo "solution: runner online: unknown (HTTP ${c:-no answer}); carrying on"; return 0; }
      jq -e '(.runners // []) | length == 0' >/dev/null 2>&1 <<<"$b" && { echo "solution: runner online: unknown (no runner listed); carrying on"; return 0; }
      jq -e 'any(.runners[]; .status == "online")' >/dev/null 2>&1 <<<"$b" && { echo "solution: runner online: yes"; return 0; }
      sleep 2
    done
    echo "solution: runner online: no (netops's runner is offline after ~120s)" >&2; return 1
  }
  runner_check || exit 1
  # sam's reviews come from pyite-bots on git, which ctl can't reach: its review of an earlier commit shows it answers
  echo "solution: step 4/5, checking that sam's review bot answers"
  sam_reviewed() { api "/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
  if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
  else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
  echo "solution: step 5/5, waiting for runbook-lint and sam's approval on PR #$n's head"
  lint_and_approval() {
    s=$(api "/pulls/$n" | jq -r .head.sha)
    api "/pulls/$n/reviews" | jq -e --arg s "$s" 'any(.[]; .user.login == "sam" and .state == "APPROVED" and .commit_id == $s)' >/dev/null 2>&1 &&
      api "/commits/$s/statuses?limit=50" | jq -e '[.[] | select(.context | startswith("runbook-lint"))] | sort_by(.id) | last | .status == "success"' >/dev/null 2>&1
  }
  wait_for 60 3 "runbook-lint to pass and sam to approve PR #$n's head commit" lint_and_approval || { pr checks "$n"; exit 1; }
  pr checks "$n"
else
  echo "solution: no open pull request from fix-runbook: nothing to do"
fi
} </dev/null

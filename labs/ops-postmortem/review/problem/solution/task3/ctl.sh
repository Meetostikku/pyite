#!/bin/bash
# Reference solution, task 3 of pm-review-problem (1: the path labels on the incidents; 2: the problem record linking #1, #2 and #3; 3: its known error
# and the label known-error; 4: the workaround runbook, merged into netops/network, named in the record).
# Safe to run twice: the record is found by its title and edited; the runbook's pull request only once.
# wait for the lab: ctl clones the repositories once git's seed is done
echo "solution: pm-review-problem, task 3/4 (ctl.sh on ctl)"
set -euo pipefail
for i in $(seq 300); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; [ $i = 300 ] && { echo "solution: gave up waiting after about 600 s (see the line above)" >&2; exit 1; }; sleep 2; done
STAGE=2
T=$(cat /root/.config/gitea/token)
api() {  # one Gitea API call; a refused call (HTTP 400 or more) prints the reply and fails
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w "\n%{http_code}" -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://git:3000/api/v1/repos/$p" "$@") || { echo "api $m $p: no answer from Gitea" >&2; return 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "$code" -lt 400 ] || { echo "api $m $p: HTTP $code: $out" >&2; return 1; }
  printf "%s\n" "$out"
}
TITLE="Problem: large packets lost on edge2's link to isp2"
labels=$(api GET "netops/ops/labels?limit=50" | jq "[.[] | select(.name == \"problem\" $([ $STAGE -ge 2 ] && echo 'or .name == "known-error"')) | .id]")
body="Three incidents that looked different all touched only the path through isp2, and only large packets:

- #1 checkout hangs for isp2's customers: full-size segments from web2 retransmitted, small packets fine
- #2 edge2's BGP session to isp2 flaps while isp2 sends large updates; isp2 moved our circuit onto a tunnel with MTU 1400
- #3 product images missing for isp2's customers; \`ping -M do -s 1472\` fails from edge2, \`-s 1372\` works"
[ $STAGE -ge 2 ] && body="$body

## Known error

edge2's eth2 sends 1500-byte packets; isp2's side of the circuit takes at most 1400 since its tunnel move
(netops/ops#2). Packets over 1400 bytes are dropped with no ICMP back, so TCP never learns a smaller size.
Confirmed on edge2: \`ping -M do -s 1372 100.64.2.0\` answers, \`ping -M do -s 1472 100.64.2.0\` gets nothing.
Permanent fix: isp2 restores 1500 on the circuit, or we set eth2's MTU to 1400 in a change."
[ $STAGE -ge 3 ] && body="$body

## Workaround

Clamp TCP's maximum segment size on edge2 for connections through eth2: runbooks/edge2-isp2-mss-clamp.md."
n=$(api GET "netops/ops/issues?type=issues&state=all&labels=problem" | jq -r --arg t "$TITLE" '.[] | select(.title == $t) | .number' | head -1)
if [ -z "$n" ]; then
  api POST netops/ops/issues -d "$(jq -n --arg t "$TITLE" --arg b "$body" --argjson l "$labels" '{title: $t, body: $b, labels: $l}')" | jq -r '"#\(.number) \(.title)"'
else
  api PATCH "netops/ops/issues/$n" -d "$(jq -n --arg b "$body" '{body: $b}')" >/dev/null
  api PUT "netops/ops/issues/$n/labels" -d "$(jq -n --argjson l "$labels" '{labels: $l}')" >/dev/null
  echo "#$n updated"
fi
[ $STAGE -ge 3 ] || exit 0
cd /root/network && git checkout -q main && git pull -q
[ -f runbooks/edge2-isp2-mss-clamp.md ] && exit 0
git checkout -q -B you/mss-clamp-runbook
cat > runbooks/edge2-isp2-mss-clamp.md <<'MD'
# Runbook: clamp TCP's segment size on edge2 (the isp2 MTU known error)

## Purpose

Keep TCP through isp2 working while isp2's side of the circuit takes only 1400-byte packets: edge2 rewrites the
maximum segment size (MSS) that new connections announce, so neither end sends a segment that doesn't fit.

## When to use

Customers behind isp2 report pages or images that hang while small pages load, and step 1 shows the size limit.
The problem record is netops/ops "Problem: large packets lost on edge2's link to isp2".

## Preconditions

A shell on edge2 (`labctl connect edge2`), and a change request for the workaround (standard change).

## Steps

### 1. Confirm the size limit on the circuit

```sh
ping -c 2 -W 1 -M do -s 1372 100.64.2.0; ping -c 2 -W 1 -M do -s 1472 100.64.2.0
```

Expected output

```text
2 packets transmitted, 2 received, 0% packet loss
2 packets transmitted, 0 received, 100% packet loss
```

**If** both sizes answer, the limit is gone: this runbook doesn't apply; escalate to the network on-call.

### 2. Clamp the MSS of new connections through eth2, both directions

```sh
iptables -t mangle -A FORWARD -o eth2 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360
iptables -t mangle -A FORWARD -i eth2 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360
iptables -t mangle -L FORWARD -n
```

Expected output

```text
TCPMSS     6    --  0.0.0.0/0            0.0.0.0/0            tcp flags:0x06/0x02 TCPMSS set 1360
TCPMSS     6    --  0.0.0.0/0            0.0.0.0/0            tcp flags:0x06/0x02 TCPMSS set 1360
```

**If** a rule is already there, don't add it twice: go to Verify.

## Verify

`iptables -t mangle -L FORWARD -n -v` on edge2 shows both rules, and their packet counters grow as customers
behind isp2 open connections.

## Rollback

`iptables -t mangle -F FORWARD` on edge2 removes both rules.

## Escalation

Network on-call, then sam (isp2's contact for the circuit).

## Owner

Owner: sam
Last tested: 2026-12-24
MD
git add runbooks/edge2-isp2-mss-clamp.md
git commit -qm "runbooks: the MSS clamp workaround for the isp2 MTU known error"
git push -q -f -u origin you/mss-clamp-runbook
pr=$(api POST netops/network/pulls -d '{"title": "runbooks: MSS clamp workaround for isp2", "head": "you/mss-clamp-runbook", "base": "main"}' | jq -r .number)
api POST "netops/network/pulls/$pr/merge" -d '{"Do": "merge"}' >/dev/null
git checkout -q main && git pull -q && python3 tools/rb-lint.py runbooks/edge2-isp2-mss-clamp.md

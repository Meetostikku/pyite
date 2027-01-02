# What passes the WAF

## Introduction

**What this lab is about.** A web application firewall (WAF) judges each request by its form. Some
attacks are made of requests that are perfectly normal in form, and some never pass through the WAF
at all. This lab tests both kinds, and asks for each one which layer knows enough to fix it: the
code, the WAF or the network firewall.

**The story so far.** `websec-primer` set out the three layers, secure code, a WAF and Transport
Layer Security (TLS), and the Top 10:2025 of the Open Worldwide Application Security Project (OWASP).
The `waf` series then built a WAF that, after `websec-waf-tuning`, refuses every replayed attack and
fails no customer in the recorded day.

**Why this question matters.** OWASP keeps broken access control and insecure design as their own
categories, and says an access check works only in trusted server-side code, where the attacker
can't modify it ([OWASP Top 10:2025,
A01](https://top10.owasp.org/2025/A01_2025-Broken_Access_Control/)). No proxy in front can supply a
decision the code never makes.

**Where this lab fits.** This is the last lab of the `waf` series, after `websec-waf-tuning`.
`websec-troubleshooting` then hides faults in the WAF and TLS setups of this module.

## Before you start

- `websec-waf-tuning`: the web application firewall (WAF) on `waf` blocks at paranoia level 2 with narrow
  exclusions and a virtual patch for `/ping`. This lab starts where it ended.
- `security-reading-threat-model`: defense in layers, and why one control is never the whole answer.
- Reading a firewall's rule list from top to bottom. The rules here are nftables; the one you change is pointed out.

## Scenario

The WAF now refuses all nine replayed attacks and fails no customer in the recorded day. That is the
moment to ask what it doesn't see. Some attacks are made of requests that are perfectly normal in form,
and some never reach the WAF at all. You test both kinds, decide for each finding where its fix belongs,
and close the one path that goes around the WAF.

| Node | Address | Here |
|---|---|---|
| `client` | `198.51.100.10` | a customer; in **Tests**, alice reading order 2 and one coupon used five times |
| `attacker` | `203.0.113.66` | replays the review's attacks, in **Tests**: through the WAF, and straight at shop around it |
| `fw1` | `10.0.1.1`, `.1` inside | the firewall; its rules are in `/etc/nftables.d/fw1.nft` |
| `waf` | `192.168.20.10` | nginx, ModSecurity and the Core Rule Set (CRS), tuned; `/root/waf/decisions.md` |
| `shop` | `192.168.30.10` | the stand-in backend; it says what reached it |

## Concepts for this lab

### What a WAF judges

A WAF judges each request by its **form**: the characters in its path, arguments, cookies and headers.
It doesn't know the application's rules: who owns which order, how often a coupon may be used, which
user may see which page. So an attack that uses the application's own requests, in their normal form,
scores nothing. Two such attacks, both in the Open Worldwide Application Security Project (OWASP)
Top 10:2025:

| Attack | Category | The requests |
|---|---|---|
| alice reads bob's order by changing `/orders/1` to `/orders/2` (an insecure direct object reference, IDOR) | A01 Broken Access Control | one ordinary `GET` with alice's own valid cookie |
| alice applies a one-off coupon five times | A06 Insecure Design (a business logic flaw) | five ordinary `POST`s |

Only the code knows that order 2 is bob's, or that `SPRING10` was already used, so only the code can
refuse them (OWASP Top 10:2025, A01 and A06).

The two are different kinds of mistake. In the first, the rule "customers see only their own orders"
exists in everyone's head and is missing from the code. OWASP says such a check works only in
trusted server-side code, where the attacker can't modify it ([OWASP Top 10:2025,
A01](https://top10.owasp.org/2025/A01_2025-Broken_Access_Control/)). In the second, perhaps nobody
ever decided how often a coupon may be used.

OWASP keeps insecure design apart because its root cause and remedy differ: a
perfect implementation can't fix a control that was never created ([OWASP Top 10:2025,
A06](https://top10.owasp.org/2025/A06_2025-Insecure_Design/)).

Would long random order numbers solve the first one? They make guessing impractical, and OWASP
suggests them as an extra layer. But an address can leak, and the application
must still refuse someone who has the right number and the wrong account ([OWASP, Insecure Direct
Object Reference
Prevention](https://cheatsheetseries.owasp.org/cheatsheets/Insecure_Direct_Object_Reference_Prevention_Cheat_Sheet.html)).
A number that is hard to guess is not a permission.

### The path around

A reverse proxy protects only the traffic that goes through it. If the firewall still lets the internet
reach the application's own address, an attacker who finds that address skips the WAF entirely, and
nothing is logged where you look. The fix is in the network: the application accepts web traffic only
from the proxy, and the firewall lets the internet reach only the proxy.

This path is easy to leave open, because nothing looks broken. Customers use the shop's name, the
name leads to the proxy, and every test passes. The old address keeps working for the few who try
it. It takes a test from outside, aimed at the address and not the name, to notice.

### Where a fix belongs

| Fix in | When | Here |
|---|---|---|
| the code | always, for a flaw in the application | every finding of the security review |
| the WAF | as a second layer, or while the code fix waits (a virtual patch) | CRS's scoring, rule `1101` |
| the firewall | when traffic takes a path it shouldn't | the route around the WAF |

It helps to ask who **knows** enough to decide. The firewall knows addresses and ports, the WAF
knows what a request looks like, and the code knows who is asking and what they own. A fix put in a
layer that doesn't know enough either misses attacks or refuses customers. That is why the WAF row
says "while the code fix waits": OWASP describes the two as work that runs side by side, not as
alternatives ([OWASP Virtual Patching Cheat
Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html)).

## Part 1 — Valid requests, invalid actions

```show
title: Order 2 crosses the WAF untouched
text: Run "alice asks for order 2 (bob's)" from Tests and watch the request arrive at shop.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** At paranoia level 2, with every rule you didn't exclude, what score will
`GET /orders/2` with alice's cookie get?

Run **alice asks for order 2 (bob's)** and **The same coupon, five times** in **Tests**, or:

```bash on:client
curl -s -b 'session=alice' http://waf/orders/2
for i in 1 2 3 4 5; do curl -s -b 'session=alice' http://waf/cart/coupon --data-urlencode code=SPRING10; done
```

```text
shop: GET /orders/2 reached the application, from 192.168.20.10, for 198.51.100.10
shop: POST /cart/coupon reached the application, from 192.168.20.10, for 198.51.100.10
...
```

Then look for them in the audit log:

```bash on:waf
jq -c 'select(.transaction.request.uri | test("^/(orders|cart)")) | .transaction.request.uri' /var/log/nginx/modsec_audit.log
```

It prints nothing: no rule matched, so there is no entry at all.

**Task 1.** Fill in `/root/waf/decisions.md` on `waf`: for each finding, what the WAF did and where the fix
belongs, `code`, `waf` or `firewall`.

```bash on:waf
cat > /root/waf/decisions.md <<'MD'
| finding | what the WAF did | fix belongs in |
|---|---|---|
| sqli-login | blocked: 942100, score 5 | code |
| cmd-semicolon | blocked by virtual patch 1101 only; no CRS rule scores it | code |
| idor | passed: a valid request, no rule matched | code |
| coupon | passed: five valid requests, no rule matched | code |
| direct | never saw it: the requests went to shop around the WAF | firewall |
MD
```

**What happened.** Both requests scored 0 and reached the shop: nothing in `/orders/2` or `code=SPRING10`
looks like an attack, because nothing in them is one. The attack is in what they ask for, and only the
application knows that.

```show
title: "What happened: two ordinary requests, two attacks"
text: Step through alice's order and coupon requests at paranoia level 2.
tables:
  "waf: what CRS saw":
    columns: [request, score, audit entry]
    rows: []
simulate:
  - caption: client sends GET /orders/2 with alice's own valid cookie, through r1 and fw1 to waf.
    send: [{path: [client, r1, fw1, waf], label: GET /orders/2, color: "#1c7ed6"}]
  - caption: No rule matches anything in it, so its score is 0 and there is no audit log entry. waf proxies it to shop.
    send: [{path: [waf, fw1, shop], label: GET /orders/2, color: "#1c7ed6"}]
    tables: {"waf: what CRS saw": {set: [[GET /orders/2, "0", none]]}}
  - caption: Then the same coupon, code=SPRING10, five times. Each POST scores 0 as well, and all five reach shop.
    send:
      - {path: [client, r1, fw1, waf], label: "POST coupon ×5", color: "#1c7ed6"}
      - {path: [waf, fw1, shop], label: "POST coupon ×5", color: "#1c7ed6", at: 2.2}
    tables: {"waf: what CRS saw": {set: [[POST /cart/coupon ×5, "0", none]]}}
```

Even the two blocked findings belong in the code: the WAF stops today's form of
the login injection and the semicolon, but the flaw is still in the shop, waiting for a form nobody wrote
a rule for. The fixes the developers need are in the code: an owner check in `get_order()`, a
parameterized query, an argument list instead of a shell.

```quiz
question: "Could a CRS rule stop alice reading order 2?"
choices:
  - text: "Yes, at paranoia level 4"
    why: "Higher levels look harder at the form of a request. /orders/2 has no suspicious form at any level."
  - text: "Yes, with a virtual patch that blocks /orders/2"
    why: "That would also block bob from his own order. The WAF can't tell whose session owns which order without the application's data."
  - text: "No: whether order 2 is alice's is known only to the application"
    correct: true
    why: "Authorization depends on the application's data (who owns what). A WAF sees a valid request with a valid cookie, so the owner check must be in the code."
```

## Part 2 — The path around the WAF

```show
title: Two ways into shop
text: Run the attacks straight at shop from Tests, before and after Task 2. Before, they arrive from the attacker's own address.
live:
  link: shop:eth1
  filter: HTTP
  match: "GET|POST"
```

**Predict.** `fw1` lets the internet reach `waf`, and still `shop` on port 80. If the attacker sends
the nine attacks to `http://shop` instead, what will the WAF's audit log show?

Run **Test your defense: the attacks, straight at shop** in **Tests**: the same nine requests, sent to the shop's own address. All nine answer `200`, and `shop`'s log shows them from the attacker's own address, with no
`X-Forwarded-For`:

```bash on:shop
grep 'peer=203.0.113.66' /var/log/shop/access.log | tail -3
```

```text
2026-12-18T13:06:50 peer=203.0.113.66 xff=- GET /ping?host=warehouse%3B+id
2026-12-18T13:06:50 peer=203.0.113.66 xff=- POST /stock
2026-12-18T13:06:50 peer=203.0.113.66 xff=- GET /?foo=/etc/passwd&bar=/bin/sh
```

The audit log on `waf` has nothing for them. Find the rule that lets them in:

```bash on:fw1
nft -a list chain inet fw forward
```

```text
table inet fw {
	chain forward { # handle 1
		type filter hook forward priority filter; policy drop;
		ct state established,related accept # handle 2
		ct state invalid drop # handle 3
		ip protocol icmp accept # handle 4
		iifname "eth1" ip daddr 192.168.20.10 tcp dport { 80, 443 } accept comment "outside to waf" # handle 6
		iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 accept comment "outside to shop (from before the WAF)" # handle 7
		ip saddr 192.168.20.10 ip daddr 192.168.30.10 tcp dport 80 accept comment "waf to shop" # handle 8
		ip saddr 192.168.20.10 ip daddr 192.168.40.10 udp dport 514 accept comment "waf logs to log1" # handle 9
	}
}
```

**Task 2.** Remove the rule that lets the internet reach `shop` directly, in `fw1`'s rule file so it stays
removed, and load the file again.

```bash on:fw1
sed -i '/outside to shop (from before the WAF)/d' /etc/nftables.d/fw1.nft
nft -f /etc/nftables.d/fw1.nft
```

The file starts with `flush ruleset`, so loading it replaces the whole policy at once. (Deleting the live
rule, `nft delete rule inet fw forward handle 7`, would work until the next reload of the file.) Try
both paths again: **Test your defense: the attacks, straight at shop** in **Tests**, then a customer's visit:

```bash on:client
shop-browse | tail -1
```

**What happened.** The direct attacks now get `000`: the policy's last word, `policy drop`, ends them at
`fw1` with no answer. Customers still reach the shop through `waf`, because `outside to waf` and
`waf to shop` remain. Now every request the shop sees has come through the WAF, so its audit log and the
copy on `log1` cover all of the shop's web traffic, and `X-Forwarded-For` at the shop comes only from a
proxy you run.

```show
title: "What happened: the path around waf, and closing it"
text: Step through the direct attacks before and after Task 2.
tables:
  "fw1: forward rules for the web":
    columns: [handle, rule]
    rows:
      - ["6", outside to waf]
      - ["7", outside to shop]
      - ["8", waf to shop]
simulate:
  - caption: Before Task 2, attacker sends the nine attacks to shop's own address. fw1's rule 7, left from before the WAF, accepts them.
    send: [{path: [attacker, r1, fw1, shop], label: 9 attacks, color: "#c92a2a"}]
    ports: {waf:eth1: {text: never saw them, tone: warn}}
  - caption: "shop answers 200 to all nine. Its log shows peer=203.0.113.66 and xff=-, and waf's audit log has nothing."
    send: [{path: [shop, fw1, r1, attacker], label: "200 ×9", color: "#2b8a3e"}]
  - caption: Task 2 deletes the rule from fw1's rule file and loads the file again, which replaces the whole policy.
    tables: {"fw1: forward rules for the web": {del: ["7"]}}
    ports: {waf:eth1: null}
  - caption: The direct attacks come again. No rule accepts them, so the chain's policy drop ends them at fw1, and attacker gets 000.
    send: [{path: [attacker, r1, fw1, shop], label: 9 attacks, color: "#c92a2a", drop: policy drop}]
  - caption: "client's visit still works, through waf: rule 6 lets it reach waf, and rule 8 lets waf reach shop."
    send:
      - {path: [client, r1, fw1, waf], label: shop-browse, color: "#1c7ed6"}
      - {path: [waf, fw1, shop], label: shop-browse, color: "#1c7ed6", at: 2.2}
```

```quiz
question: "After Task 2, shop's log still shows peer=192.168.20.10 for every request. What does that tell you?"
choices:
  - text: "The WAF blocked everything"
    why: "Blocked requests never reach shop at all; the ones in shop's log passed the WAF."
  - text: "Every request reaching shop now comes through waf"
    correct: true
    why: "The firewall allows web traffic to shop only from waf, so the peer is always the proxy, and the audit log sees every request first."
  - text: "Customers' addresses are now hidden from shop"
    why: "They still arrive in X-Forwarded-For, which shop can now trust because only waf can reach it."
```

## Security lens

- A WAF is one layer. The attacks that matter most to a shop, someone else's order, a coupon used five
  times, are invisible to it; they need tests of the application's logic, not more rules.
- The path around a proxy is a classic failure: after a migration, an emergency fix, a second listener.
  Test from outside, as Task 2 did, after every firewall change: **Test your defense: the attacks, straight at shop**.
- Defense in depth on `shop` too: it could accept port 80 only from `192.168.20.10` itself, so one
  firewall mistake doesn't undo the design.
- Decisions like `/root/waf/decisions.md` belong in the change record: each WAF rule says which code fix
  it is waiting for, and goes when that fix ships.

## Summary

- A WAF judges a request by its form. A request that is normal in form scores nothing, whatever it asks for.
- You showed two such attacks passing: a customer reading someone else's order, and one coupon used five times.
- Broken access control is a check missing from the code. A business logic flaw is a control nobody designed. Neither can be supplied by a rule set.
- A number that is hard to guess is not a permission: the application must still refuse the wrong account.
- Put each fix in the layer that knows enough to decide. The firewall knows addresses, the WAF knows form, and the code knows who owns what.
- The WAF protects only traffic that goes through it. You found the firewall rule that led around it, removed it and proved it from outside.
- Test the application's own address from outside after every firewall change, because nothing looks broken while that path is open.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Insecure direct object reference | Reaching someone else's record by changing its number in a request | Concepts for this lab |
| Broken access control | Users can act outside what they are allowed, because a check is missing | Concepts for this lab |
| Business logic flaw | Valid requests that do something the shop never meant to allow | Concepts for this lab |
| Insecure design | A control that was never created, which no implementation can fix | Concepts for this lab |
| Path around the WAF | A route that lets the internet reach the application without the proxy | Concepts for this lab |
| Defense in depth | More than one layer, so that one mistake doesn't undo the design | Security lens |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check websec-waf-limits
```

## Further consideration

1. `fw1` now allows the internet only to `waf`. What would an attacker inside the demilitarized zone (DMZ), on a compromised
   `waf`, be able to reach, and how would you limit it?
2. How would you find business logic flaws like the coupon before an attacker does, when no rule set can
   describe them?

## Reference

- [OWASP Top 10:2025](https://top10.owasp.org/2025): A01 Broken Access Control, A06 Insecure Design (Concepts, Part 1)
- [OWASP Cheat Sheet: Insecure Direct Object Reference Prevention](https://cheatsheetseries.owasp.org/cheatsheets/Insecure_Direct_Object_Reference_Prevention_Cheat_Sheet.html): why the owner check belongs in the code (Part 1)
- [CRS documentation: Anomaly scoring](https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/): a request with no matched rule scores 0 and passes (Part 1)
- [ModSecurity v3 reference manual](https://github.com/owasp-modsecurity/ModSecurity/wiki/Reference-Manual-(v3.x)): `SecAuditEngine RelevantOnly` logs only transactions that matched (Part 1)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `list chain -a` handles, `delete rule ... handle`, `-f` and `flush ruleset` (Part 2)
- [OWASP Top 10:2025, A01](https://top10.owasp.org/2025/A01_2025-Broken_Access_Control/): access control works only in trusted server-side code (Concepts)
- [OWASP Top 10:2025, A06](https://top10.owasp.org/2025/A06_2025-Insecure_Design/): why an implementation can't fix a missing control (Concepts)
- [OWASP: Insecure Direct Object Reference Prevention](https://cheatsheetseries.owasp.org/cheatsheets/Insecure_Direct_Object_Reference_Prevention_Cheat_Sheet.html), "Identifier complexity" and "Mitigation": random identifiers as an extra layer only (Concepts)
- [OWASP Virtual Patching Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Virtual_Patching_Cheat_Sheet.html): code fixes and virtual patches run in tandem (Concepts)

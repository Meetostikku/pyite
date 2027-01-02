# Policy as code: a compliance stage that can fail a pull request

## Introduction

**The pipeline so far.** `cicd-primer` tells the story of continuous integration (CI), and the labs before
this one built a whole pipeline on it: lint, validate, staging, an approval and prod, and in
`cicd-pipe-rollback` a post-check that came out of an incident.

**What this lab adds: policy as code.** A security policy usually starts as a document, and a document can be
read, agreed and forgotten. **Policy as code** writes each rule down as data a person can read and as a program
that tests every configuration against it, and the pipeline runs that program on every change. Concepts
explains the idea and the three rules.

**Where the first rule came from.** The security team's first rule rests on a standard of the Internet
Engineering Task Force (IETF), Request for Comments (RFC) 8212, which changed the default of the Border
Gateway Protocol (BGP) for sessions with other networks. The standard is from July 2017, by J. Mauch (Akamai),
J. Snijders (NTT) and G. Hankins (Nokia) ([RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html)).

**Where this lab fits.** This is the fifth and last lab of the series *A pipeline from pull request to
production* in the module on pipelines for network changes (`auto-cicd`). It adds a policy stage to the
pipeline from `cicd-pipe-rollback`, and a way to record an exception. `cicd-troubleshooting` ends the module.

## Before you start

- `cicd-pipe-rollback`: the whole pipeline, lint, validate, staging, the approval and prod, and a post-check that came out of an incident. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `bgp-ebgp`: an external Border Gateway Protocol (eBGP) session, prefix lists and route maps on a neighbor.
- `baseline-scan-remediate` and `baseline-scan-drift` (Cybersecurity) checked a server against a written baseline with OpenSCAP. This lab does the same kind of checking for router configurations, inside the pipeline. You don't need those labs here; the aside at the end connects the two.

## Scenario

The security team has finished its review of the network. Its report has three lines about BGP: every eBGP neighbor needs an import and an export policy, the router's built-in safeguard for that must stay on, and every neighbor needs a limit on how many prefixes it may send. They don't want a promise; they want a check that runs on every change, so that a configuration that breaks the rules can't reach a router.

They have sent you their policy kit in `/root/policy-kit` on ctl: a checker, its rules and an empty list of exceptions. Today you make it a stage of the pipeline, bring the network into line, and handle the first request for an exception.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: the repository in `/root/routers`, the helper `pr`, the kit in `/root/policy-kit` | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions; alex-bot | `192.168.0.20` |
| `runner` | the runner, label `pyite` | `192.168.0.30` |
| `s1`, `s2` | staging, FRRouting (FRR) 10.4, loopbacks `10.255.1.1`, `10.255.1.2` | `192.168.0.11`, `.12` |
| `p1`, `p2` | prod, FRR 10.4, loopbacks `10.255.0.1`, `10.255.0.2` | `192.168.0.1`, `.2` |

## Concepts for this lab

### Policy as code

A security policy usually starts as a document: "every external peering has a filter in each direction". A document can be read, agreed and forgotten. **Policy as code** writes the same rule twice over: once as data a person can read (`rules.yml`, each rule with its source), and once as a program that tests every configuration against it (`policy.py`).

Both live in the repository, so a change to a rule is a pull request with a reviewer, like any other change. The program runs in the pipeline, so every change is tested the same way, by the same rules, before anything is deployed.

This is the same idea as validate, one stage earlier in this series, with a different question. Validate asks "will FRR accept this file?". Policy asks "should we accept it?". A configuration can be perfectly valid to FRR and still break the team's rules: the template you have been deploying all along is one.

Keeping the judging apart from the blocking is a design of its own. Open Policy Agent, a general-purpose policy engine and a graduated project of the Cloud Native Computing Foundation, describes itself in those terms: it "decouples policy decision-making from policy enforcement" ([Open Policy Agent docs](https://www.openpolicyagent.org/docs)).

The kit here is far smaller, but it splits the same way. The checker only decides: it reads files and returns a verdict. The pipeline and the branch rule enforce: they refuse to go on without a good one. So you can run the checker on your own workstation, as Part 1 does, and get the pipeline's answer without risking anything.

### The three rules, and where they come from

**An import and an export policy on every eBGP neighbor.** Request for Comments (RFC) 8212, a standard of the Internet Engineering Task Force (IETF), changed BGP's default for external sessions. Routes from an eBGP peer "SHALL NOT be considered eligible" without an explicit import policy, and routes "SHALL NOT be added" to what is sent to it without an explicit export policy (RFC 8212, section 3).

The reason is history: a router with no filter that passes on everything it hears is how one network's mistake becomes everyone's outage. An import policy says what you accept from a peer; an export policy says what you send it.

The standard is honest about what a safe default can't do: "There is of course no protection against a malicious or incorrect explicit configuration" ([RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4)). A route map that permits everything satisfies the router. The same goes for a checker that only asks whether a policy is there. Whether it is the right policy is still for the reviewer to judge.

**FRR's safeguard stays on.** FRR implements RFC 8212 as `bgp ebgp-requires-policy`: "Without the incoming filter, no routes will be accepted. Without the outgoing filter, no routes will be announced." It is on by default with `frr defaults traditional`, the profile these routers use (FRR docs, Require policy on EBGP). The team's template turns it off with `no bgp ebgp-requires-policy`, which is why its sessions exchanged routes with no filter at all. The rule says: put the filters in, and leave the safeguard alone.

**A prefix limit on every eBGP neighbor.** RFC 7454, the operators' guide to BGP security, recommends "a limit on the number of routes to be accepted from a peer", set per peer to what it should send "plus some headroom to permit growth", and reviewed regularly (RFC 7454, section 8). In FRR it is `neighbor PEER maximum-prefix NUMBER`: "If this number is exceeded, the BGP session will be destroyed."

The import policy decides which prefixes are welcome; the limit is a separate check on how many a peer sends. RFC 7454's own example is a peer that "suddenly advertises the full table".

The FRR documentation is frank about the price: "Tearing down the BGP session when a limit is exceeded is far more destructive than merely rejecting undesired prefixes", so it generally prefers a prefix list for choosing what to accept. It also says what is counted. By default FRR counts only the prefixes it accepted; the option called force counts all of them ([FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html)).

So what the limit counts depends on that choice: with the default, prefixes the import policy refuses are not counted, and with force they are. The docs' advice is to use the prefix list or route map for what to accept, and the limit as a separate safeguard. That is why the team asks for both rules.

### Waivers: exceptions you can see

Sometimes a rule shouldn't apply to one case: during a migration or a test, for example, or because of a vendor's bug. Conftest, a tool that tests configuration files against policies, lets you write exceptions to a rule, and counts them separately in its output so you can see when one was made ([Conftest docs, Exceptions](https://www.conftest.dev/exceptions/)). A **waiver** is an exception written down next to the rules: which rule, on which router, who answers for it (the owner), why, and until when.

It is reviewed in a pull request like the change it permits. When it expires, the finding comes back on its own. Two of the kit's three rules can't be waived at all: a missing filter is never a temporary need.

## Part 1 — The rules as a stage

### The idea

Put the kit into the repository, run it against the rendered configurations on ctl, then add a `policy` job to the pipeline. The job renders both environments and runs the checker: the step's exit code fails the job when a rule fails, and the deploy jobs wait for it.

```show
title: "A pull request meets the policy job"
text: Step through a pull request's run with the new stage.
simplifies: "Each job is one exchange between the runner and Gitea; the checker reads files and talks to no router."
tables:
  "checks on the pull request":
    columns: [check, state]
    rows: []
simulate:
  - caption: "The runner fetches the pull request's commit for each job: lint first."
    send: [{path: [git, sw1, runner], label: "job: lint", color: "#1c7ed6"}]
    tables: {"checks on the pull request": {set: [["pipeline / lint (pull_request)", success]]}}
  - caption: "validate sends each staging candidate to FRR's dry run, as before. The file is valid."
    send: [{path: [runner, sw1, s1], label: "POST /check", color: "#e8590c"}]
    tables: {"checks on the pull request": {set: [["pipeline / validate (pull_request)", success]]}}
  - caption: "policy renders all four routers and tests them against rules.yml, on the runner. No router is asked anything."
    send: [{path: [git, sw1, runner], label: "job: policy", color: "#1c7ed6"}]
  - caption: "A rule fails, the checker exits with 1, and the job is red. Gitea shows it on the pull request."
    send: [{path: [runner, sw1, git], label: "policy: failure", color: "#c92a2a"}]
    tables: {"checks on the pull request": {set: [["pipeline / policy (pull_request)", failure]]}}
```

**Predict.** The template has been deployed to four routers through four labs, and every post-check passed. How many findings will the checker report?

**Task 1.** On a branch `policy-stage`, add the kit and the job, run the checker yourself, then open the pull request:

```bash on:ctl
cd /root/routers && git switch main && git pull -q && git switch -c policy-stage
cat /root/policy-kit/README.txt
mkdir -p policy
cp /root/policy-kit/policy.py tools/policy.py
cp /root/policy-kit/rules.yml /root/policy-kit/waivers.yml policy/
cat policy/rules.yml
python3 tools/render.py staging prod >/dev/null && python3 tools/policy.py staging prod; echo "exit code $?"
```

Then add this job to `.gitea/workflows/pipeline.yaml`, above `staging:` (same indentation as `lint:`):

```yaml
  policy:
    needs: lint
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render both environments
        run: python3 tools/render.py staging prod
      - name: Every router meets policy/rules.yml
        run: python3 tools/policy.py staging prod
```

and make both deploy jobs wait for it as well as for validate:

```bash on:ctl
sed -i 's/^    needs: validate$/    needs: [validate, policy]/' .gitea/workflows/pipeline.yaml
git diff --stat; grep -n "needs:" .gitea/workflows/pipeline.yaml
git add -A && git commit -m "pipeline: a policy stage, with the security team's rules"
pr open
sleep 40; pr checks 15
```

| Part | What it does |
|---|---|
| `tools/policy.py staging prod` | reads `build/staging/*.conf` and `build/prod/*.conf`; one line per finding; exit code 0 (nothing fails), 1 (a rule fails) or 2 (the rules or waivers file itself is wrong) |
| `needs: [validate, policy]` | a job starts only when every job it names succeeded, so a push whose policy job fails deploys nothing |
| `pr checks 15` | your pull request is #15 on every start of this lab |

### What happened

The checker, on ctl:

```text
policy: 4 routers, 3 rules from policy/rules.yml, judged on 2026-12-21
FAIL   s1 ebgp-requires-policy: 'no bgp ebgp-requires-policy' turns off RFC 8212's default (no routes without a policy)
FAIL   s1 ebgp-import-export: neighbor 10.0.1.1 (AS65002) has no inbound and no outbound policy
FAIL   s1 max-prefix: neighbor 10.0.1.1 (AS65002) has no maximum-prefix
FAIL   s2 ebgp-requires-policy: 'no bgp ebgp-requires-policy' turns off RFC 8212's default (no routes without a policy)
FAIL   s2 ebgp-import-export: neighbor 10.0.1.0 (AS65001) has no inbound and no outbound policy
FAIL   s2 max-prefix: neighbor 10.0.1.0 (AS65001) has no maximum-prefix
FAIL   p1 ebgp-requires-policy: 'no bgp ebgp-requires-policy' turns off RFC 8212's default (no routes without a policy)
FAIL   p1 ebgp-import-export: neighbor 10.0.2.1 (AS65002) has no inbound and no outbound policy
FAIL   p1 max-prefix: neighbor 10.0.2.1 (AS65002) has no maximum-prefix
FAIL   p2 ebgp-requires-policy: 'no bgp ebgp-requires-policy' turns off RFC 8212's default (no routes without a policy)
FAIL   p2 ebgp-import-export: neighbor 10.0.2.0 (AS65001) has no inbound and no outbound policy
FAIL   p2 max-prefix: neighbor 10.0.2.0 (AS65001) has no maximum-prefix
policy: 12 failed, 0 waived: FAILED
exit code 1
```

The Predict: twelve, three on each router. Four labs of green post-checks said nothing about these rules, because no check asked. FRR accepted the configuration every time, too: it is valid, just not what the team's rules allow. `pr checks 15` shows the same verdict from the pipeline:

```text
pull request #15, head a8e0bf5628:
  check  pipeline / lint (pull_request): success (Successful in 1s)
  check  pipeline / policy (pull_request): failure (Failing after 1s)
  check  pipeline / prod (pull_request): skipped (Skipped)
  check  pipeline / staging (pull_request): skipped (Skipped)
  check  pipeline / staging (push): skipped (Skipped)
  check  pipeline / validate (pull_request): success (Successful in 0s)
```

alex-bot comments that the pipeline is red and doesn't approve, so the pull request can't merge. That is the point of the stage: a change that breaks a rule stops here. Leave it open; Part 2 makes it pass.

```quiz
question: "Why does the policy job read the rendered configurations rather than ask the routers what they run?"
choices:
  - text: "It judges the change before it is deployed: the rendered files are exactly what the deploy jobs would send"
    correct: true
    why: "Checking the routers would test what is already deployed, after the fact. The files from the commit under test are the proposal itself."
  - text: "The routers' deploy API refuses to show their configuration"
    why: "Reading what runs is a separate question (drift). The stage is about the proposal, before anyone deploys it."
  - text: "The pull request jobs don't have the staging token"
    why: "They do: validate uses it for its dry run. The reason is when the check happens, not access."
```

## Part 2 — Bring the network into line, then require the check

### The idea

Change the template so that every eBGP neighbor gets a route map in each direction and a prefix limit, and drop `no bgp ebgp-requires-policy`. Push it to the same branch: the pull request runs again, and this time every stage, policy included, should pass. Merge it, promote it to prod, and only then add `pipeline / policy (pull_request)` to `main`'s required checks.

The import list accepts only what this address plan uses: loopbacks (`/32` inside `10.255.0.0/16`) and customer space (up to `/24` inside `10.1.0.0/16`). The export list sends only the router's own loopback and the prefixes it originates. That includes the loopback, the lesson of `cicd-pipe-rollback`. The limit is 100, with room for an override per router in `envs/<environment>.yaml` (`max_prefix`).

```show
title: "With filters and a limit, the same routes still flow"
text: Step through the prod deploy of the compliant template.
simplifies: "BGP updates are drawn as one dot per direction."
tables:
  "p2's routes from p1":
    columns: [prefix, before, after]
    rows:
      - [10.1.1.0/24, bgp, bgp]
      - [10.255.0.1/32, bgp, bgp]
simulate:
  - caption: "The prod job applies p1's new configuration: route-map peer-in in, peer-out out, maximum-prefix 100."
    send: [{path: [runner, sw1, p1], label: "POST /apply", color: "#e8590c"}]
  - caption: "p1's export policy permits its loopback and the customer prefix: exactly what it announced before."
    send: [{path: [p1, p2], label: "10.255.0.1/32, 10.1.1.0/24", color: "#2f9e44"}]
  - caption: "p2's import policy accepts both: a loopback, and customer space up to /24. Two prefixes, well under the limit."
    tables: {"p2's routes from p1": {set: [[10.1.1.0/24, bgp, "bgp, through peer-in"], [10.255.0.1/32, bgp, "bgp, through peer-in"]]}}
  - caption: "The post-check: sessions Established, the customer prefix received, and the loopbacks ping. Green."
    send: [{path: [runner, sw1, p2], label: "GET /ping", color: "#1c7ed6"}, {path: [p2, p1], label: "ping 10.255.0.1", color: "#2f9e44", at: 0.5}]
```

**Predict.** You add `pipeline / policy (pull_request)` to `main`'s required checks. Your own pull request #4 from `cicd-pipe-validate`, `r1-bad-prefix`, is still open and never ran a policy job. Could someone merge it now?

**Task 2.** Write the compliant template on `policy-stage`, merge the pull request once it is green, promote it, then require the check:

```bash on:ctl
cat > templates/frr.conf.j2 <<'EOF'
frr defaults traditional
hostname {{ hostname }}
service integrated-vtysh-config
!
interface lo
 ip address {{ router_id }}/32
!
interface eth2
 description to {{ peer_hostname }}
 ip address {{ address }}
!
{% for p in originate %}
ip route {{ p }} blackhole
!
{% endfor %}
! Import policy: from the peer, only loopbacks (/32) and customer space (up to /24) of the address plan
ip prefix-list from-peer seq 5 permit 10.255.0.0/16 ge 32
ip prefix-list from-peer seq 10 permit 10.1.0.0/16 le 24
! Export policy: this router's own loopback and the prefixes it originates, nothing it only learned
ip prefix-list to-peer seq 5 permit {{ router_id }}/32
{% for p in originate %}
ip prefix-list to-peer seq {{ loop.index * 5 + 5 }} permit {{ p }}
{% endfor %}
!
route-map peer-in permit 10
 match ip address prefix-list from-peer
!
route-map peer-out permit 10
 match ip address prefix-list to-peer
!
router bgp {{ asn }}
 bgp router-id {{ router_id }}
 neighbor {{ peer }} remote-as {{ peer_asn }}
 neighbor {{ peer }} description {{ peer_hostname }}
 !
 address-family ipv4 unicast
  network {{ router_id }}/32
{% for p in originate %}
  network {{ p }}
{% endfor %}
  neighbor {{ peer }} route-map peer-in in
  neighbor {{ peer }} route-map peer-out out
  neighbor {{ peer }} maximum-prefix {{ max_prefix | default(100) }}
 exit-address-family
!
EOF
python3 tools/render.py staging prod >/dev/null && python3 tools/policy.py staging prod
git commit -am "template: import and export policy and a prefix limit on the eBGP neighbor"
git push -q
pr merge 15
sleep 40; pr promote
pr merge 16 fast-forward-only
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  http://git:3000/api/v1/repos/netops/routers/branch_protections/main \
  -d '{"enable_status_check": true, "status_check_contexts": ["pipeline / lint (pull_request)", "pipeline / validate (pull_request)", "pipeline / policy (pull_request)"]}' \
  | jq -c .status_check_contexts
```

| Part | What it does |
|---|---|
| `ip prefix-list from-peer … ge 32` | permits prefixes inside `10.255.0.0/16` whose length is at least 32, so loopbacks only (FRR docs, Filtering) |
| `… le 24` | permits prefixes inside `10.1.0.0/16` up to `/24` long |
| `route-map peer-in permit 10` / `match ip address prefix-list` | a route map that permits what the list matches; anything else falls through to the route map's implicit deny |
| `neighbor … maximum-prefix {{ max_prefix \| default(100) }}` | the limit, 100 unless the router's entry in `envs/<environment>.yaml` sets `max_prefix` |

### What happened

The checker on ctl, after the template change:

```text
policy: 4 routers, 3 rules from policy/rules.yml, judged on 2026-12-21
policy: 0 failed, 0 waived: passed
```

After the promotion, p2's view of its session with p1 (`vtysh -c "show bgp neighbors 10.0.2.0"`, the lines about policy and prefixes):

```text
  BGP state = Established, up for 00:05:14
  Inbound path policy configured
  Outbound path policy configured
  2 accepted, 1 sent prefixes
  Maximum prefixes allowed 100
```

*BGP routes on p2* in **Tests** still lists `10.1.1.0/24` and `10.255.0.1/32` from p1, and *Ping p1's loopback from p2's* gets `3 received`.

The routes didn't change: the filters permit exactly what each router announced before, and FRR's safeguard is back on, quietly satisfied.

The Predict: no. A required check must report success on the pull request's newest commit, and `r1-bad-prefix`'s commit has no policy result at all, so it can't merge until it runs again with the new stage (Gitea docs, Protected branches: "Each pattern must match at least one context on the pull request's head commit. All matches must pass."). A missing check blocks the merge, just like a failed one.

The order of Task 2, comply first and enforce second, has a precedent in the standard itself. RFC 8212's authors knew that turning on a stricter default would hurt networks that relied on the old one: operators using undefined behavior "will always be surprised by changes to said behavior". Their appendix, which is informative rather than part of the standard, suggests spreading the change over releases.

One release adds the setting and warns about incomplete configurations; the next release or a later one makes the strict behavior the default ([RFC 8212, Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A)). Your pull request does the same on a smaller scale. The findings came first, then the fix, and only then the rule that blocks.

```quiz
question: "Why merge the compliant template first and require the check second?"
choices:
  - text: "Required first, nothing could merge into main until the template complied, including the pull request that adds the stage"
    correct: true
    why: "Your pull request would still pass, since it fixes the template. But any other change opened in between would be stuck on findings it didn't cause. Make the code comply, then make the rule binding."
  - text: "Gitea refuses a required check that hasn't run on main yet"
    why: "Gitea accepts any pattern. It just waits for a matching success on each pull request."
  - text: "The prod job needs the policy check to be required"
    why: "The prod job waits for policy through needs:, required or not. Branch protection is about merging into main."
```

## Part 3 — An exception with an owner and an expiry

### The idea

alex opens a pull request of his own once the limit is on prod: for a two-week test of a route-server feed on staging, s2 should accept up to 5000 prefixes from s1. The rule allows at most 1000. The test is real and temporary, and the limit is the one rule the security team made waivable.

The right answer is neither "no" nor loosening `rules.yml` for everyone: it is a waiver for this rule, on this router, with alex as its owner, a reason, and an expiry inside `max_waiver_days` (30).

```show
title: "A waiver turns one finding from FAIL to WAIVED"
text: Step through alex's pull request, before and after the waiver.
simplifies: "Only the policy check is shown."
tables:
  "s2, rule max-prefix":
    columns: [commit, waivers.yml, policy check]
    rows: []
simulate:
  - caption: "alex's commit sets max_prefix: 5000 for s2. Rendered, s2's neighbor 10.0.1.0 has maximum-prefix 5000."
    send: [{path: [git, sw1, runner], label: "job: policy", color: "#1c7ed6"}]
    tables: {"s2, rule max-prefix": {set: [["alex's", "empty", "FAIL: more than 1000"]]}}
  - caption: "You add a waiver on his branch: rule max-prefix, router s2, owner alex, a reason, an expiry 14 days ahead."
    send: [{path: [ctl, sw1, git], label: "git push", color: "#e8590c"}]
  - caption: "The checker finds the same limit, and a valid waiver for it. One WAIVED line, nothing failed: the job is green."
    send: [{path: [git, sw1, runner], label: "job: policy", color: "#1c7ed6"}]
    tables: {"s2, rule max-prefix": {set: [["with the waiver", "max-prefix, s2, alex", "WAIVED: passed"]]}}
  - caption: "After the expiry the same files fail again, on the next run of any change. No one has to remember."
    tables: {"s2, rule max-prefix": {set: [["any, after expiry", "expired", "FAIL: waiver expired"]]}}
```

**Predict.** Will the waiver also let a commit remove s2's import route map?

**Task 3.** Read alex's pull request and its policy finding, add the waiver on his branch, approve it and merge it:

```bash on:ctl
pr list
pr checks 17
cd /root/routers && git fetch -q && git switch alex/s2-route-server-test
cat >> policy/waivers.yml <<EOF
  - rule: max-prefix
    router: s2
    owner: alex
    reason: "route-server feed test on staging, about 3000 prefixes; pull request #17"
    expires: $(date -d '+14 days' +%F)
EOF
sed -i 's/^waivers: \[\]$/waivers:/' policy/waivers.yml
cat policy/waivers.yml
python3 tools/render.py staging >/dev/null && python3 tools/policy.py staging
git commit -am "policy: waive max-prefix on s2 for the route-server test"
git push -q
sleep 40; pr checks 17
T=$(cat ~/.config/gitea/token)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/routers/pulls/17/reviews -d '{"event": "APPROVED", "body": "Waiver added: owner alex, 14 days."}'
pr merge 17
```

The heredoc has no quotes around `EOF`, so the shell fills in `$(date -d '+14 days' +%F)`, today's date plus 14 days as `YYYY-MM-DD` (GNU coreutils, date). The `sed` line turns the empty list `waivers: []` into a list header for the entry below it.

### What happened

alex's commit alone, as `pr checks 17` shows it:

```text
pull request #17, head be528840eb:
  check  pipeline / lint (pull_request): success (Successful in 1s)
  check  pipeline / policy (pull_request): failure (Failing after 1s)
  check  pipeline / prod (pull_request): skipped (Skipped)
  check  pipeline / staging (pull_request): skipped (Skipped)
  check  pipeline / staging (push): skipped (Skipped)
  check  pipeline / validate (pull_request): success (Successful in 1s)
```

The checker's line for it names the rule, the router and the number:

```text
FAIL   s2 max-prefix: neighbor 10.0.1.0 (AS65001) has maximum-prefix 5000, more than 1000
```

With the waiver, on ctl:

```text
policy: 2 routers, 3 rules from policy/rules.yml, judged on 2026-12-21
WAIVED s2 max-prefix: neighbor 10.0.1.0 (AS65001) has maximum-prefix 5000, more than 1000 (owner alex, until 2027-01-04: route-server feed test on staging, about 3000 prefixes; pull request #17)
policy: 0 failed, 1 waived: passed
```

To see the expiry work, judge the same files on a day after it, with the checker's `POLICY_TODAY`:

```bash on:ctl
POLICY_TODAY=$(date -d '+20 days' +%F) python3 tools/policy.py staging | grep s2
```

```text
FAIL   s2 max-prefix: neighbor 10.0.1.0 (AS65001) has maximum-prefix 5000, more than 1000 (waiver expired on 2027-01-04)
```

The Predict: no. A waiver names one rule, and `ebgp-import-export` is not waivable at all. Tried on a copy, with a waiver for it and the import route map deleted from the template, the checker answers:

```text
FAIL   s2 ebgp-import-export: neighbor 10.0.1.0 (AS65001) has no inbound policy (rule ebgp-import-export can't be waived)
```

The waiver is in `main`'s history with the pull request that needed it, so anyone can see who asked, who approved and why. When it runs out, the next pipeline run on any change fails on it until someone removes the limit or renews the waiver in a new pull request.

```quiz
question: "The test is over early. What is the clean way to end the exception?"
choices:
  - text: "One pull request that removes max_prefix from s2 and the waiver from waivers.yml"
    correct: true
    why: "The setting and its exception leave together, reviewed, and the history shows when the exception ended."
  - text: "Leave both: the waiver will expire on its own"
    why: "It will, and then every pipeline run fails until someone cleans up. Ending it on purpose is cheaper than an alarm."
  - text: "Remove only the waiver"
    why: "The limit of 5000 would still be there, and the policy check would fail on the next change."
```

## Aside: the same gate for servers

In `baseline-scan-drift` a systemd timer ran `oscap xccdf eval` every day and treated its exit code 2 ("some rule failed") as success, because a scan that finds something is not a broken service. In a pipeline the same exit code is the verdict: a job that runs `oscap xccdf eval` against a server built from the commit under test, with the tailored profile from `baseline-scan-remediate`, fails on exit code 2 just as `policy.py` fails on 1.

The waivers there are OpenSCAP's own: a tailoring file that deselects a rule is an exception too, and deserves the same owner, reason and expiry, in the same repository. The SCAP Security Guide (SCAP: Security Content Automation Protocol) content used there describes operating systems, not FRR configurations, which is why the team here has its own checker.

## Summary

- Policy as code keeps each rule as data a person can read and as a program that tests every configuration against it. Both live in the repository, so changing a rule needs a review too.
- Validate asks whether FRR will accept the file; policy asks whether the team should. The template you had deployed all along was valid and still broke three rules on each of four routers.
- The checker only decides. The pipeline and the branch rule enforce, so you can run the same checker on your workstation without risk.
- Every eBGP neighbor needs an import policy, an export policy and a prefix limit, and FRR's safeguard against a missing policy stays on.
- You made the template comply, and the same routes still flowed. A checker that only asks whether a policy exists can't say whether it is the right one.
- You required the policy check only after the template complied. A pull request with no policy result is blocked just like one with a red result.
- You granted one exception as a waiver with an owner, a reason and an expiry. After the expiry the finding comes back on its own.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Policy as code | a rule written once as readable data and once as a program that tests every configuration | Policy as code |
| Decision and enforcement | the checker returns a verdict; the pipeline and the branch rule refuse to go on without a good one | Policy as code |
| Import policy | says which routes a router accepts from a peer | The three rules, and where they come from |
| Export policy | says which routes a router sends to a peer | The three rules, and where they come from |
| Prefix limit | the number of prefixes a peer may send before FRR ends the session | The three rules, and where they come from |
| Finding | one line of the checker's output: a rule, a router and what is wrong | Part 1 — The rules as a stage |
| Waiver | a written exception: which rule, on which router, who owns it, why, and until when | Waivers: exceptions you can see |
| Required check | a check that must report success on the newest commit; a missing one blocks the merge too | Part 2 — Bring the network into line, then require the check |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-pipe-policy
```

## Security lens

- A pull request's run executes the pull request's own workflow and files, as `cicd-pipe-validate` showed. So a pull request can also edit `rules.yml`, `waivers.yml` or the policy job itself, and its own run would pass. The required check proves only that a job named `policy` succeeded. What protects the rules is review: changes to `policy/` and to the workflow should be read by someone from the security team, not only by a teammate of the author.
- Keep waivers few, short and owned. A waiver list that only grows is a second, unwritten policy; the expiry and the 30-day limit make each exception come back to a person.
- The policy job reads files and talks to no router, so it needs no deploy token. Keep it that way: the job that judges changes shouldn't hold the keys to apply them.
- Filtering and the prefix limit protect your routers from your peers' mistakes, and theirs from yours. They are the cheapest part of BGP security; RFC 7454 describes the rest, including filtering by prefix length.

## Further consideration

1. The checker parses FRR configuration text with regular expressions. What would break it, and what would you check instead if the template ever produced configuration for a second vendor?
2. Gitea can require a review before merging. How would you make sure that a change to `policy/rules.yml` or `policy/waivers.yml` is approved by the security team and not only by any teammate?
3. Some teams run policy checks in "report" mode for a while first: findings are shown, nothing is blocked. When is that the better start, and how do you decide when to switch it to blocking?

## Reference

- [RFC 8212, Default External BGP (EBGP) Route Propagation Behavior without Policies](https://www.rfc-editor.org/rfc/rfc8212.html), J. Mauch, J. Snijders and G. Hankins, July 2017: no routes accepted or sent on eBGP without an explicit import and export policy, section 3; what it can't protect against, section 4; a two-release transition, appendix A; the authors and the date (Introduction, Concepts, Part 2)
- [RFC 7454, BGP Operations and Security](https://www.rfc-editor.org/rfc/rfc7454.html#section-8): section 8, Maximum Prefixes on a Peering (Concepts, Part 3)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): Require policy on EBGP (`bgp ebgp-requires-policy`, default with the traditional profile); `neighbor PEER maximum-prefix NUMBER`, what it counts and why a prefix list is generally preferable; `neighbor PEER route-map NAME in|out` (Concepts, Part 2)
- [Open Policy Agent documentation](https://www.openpolicyagent.org/docs): policy decisions decoupled from enforcement (Concepts)
- [Conftest documentation, Exceptions](https://www.conftest.dev/exceptions/): exempting inputs from named rules; exceptions reported as a separate tally (Concepts)
- [FRR docs, Filtering: IP prefix list](https://docs.frrouting.org/en/latest/filter.html): `ge` and `le`, implicit deny at the end (Part 2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): status check patterns, a matching success on the pull request's head commit (Part 2)
- [GitHub Docs, Workflow syntax: jobs.<job_id>.needs](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idneeds): a job waits for every job it needs to succeed (Part 1)
- [GNU coreutils, date invocation](https://www.gnu.org/software/coreutils/manual/html_node/date-invocation.html): `-d` with a relative date, `+%F` (Part 3)
- [OpenSCAP user manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap xccdf eval` and its exit codes (Aside)

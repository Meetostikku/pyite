# A pipeline: validate, apply, verify

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story. Since then, Ansible has
learned to configure the routers from one source of truth, `fabric.yml` (`auto-iac-roles`), and OpenTofu
manages the routers' names on the name server (`auto-iac-tofu-state`). Both tools are still run by hand.

**The problem this lab solves.** Two tools run by hand, each with its own copy of the router list, will
disagree one day. And a change can look fine in a dry run and still be rejected by the router it lands on.
The answer is one way to make every change, in three stages: prove it is valid before anything is touched,
apply it with both tools from the same data, and prove afterwards that the network works. That sequence is
a **pipeline**.

**Where it came from.** The idea comes from software delivery. Martin Fowler calls Jez Humble and Dave
Farley's book "the foundation book" on continuous delivery ([Fowler, 2013a](https://martinfowler.com/bliki/ContinuousDelivery.html)).
"Continuous delivery for networks" under Concepts gives Fowler's definition, and why a pipeline is split
into stages.

**Where this lab fits.** It is the last of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps", and it joins the two halves of the series. It follows `auto-iac-tofu-state`.
`auto-iac-troubleshooting` comes next and closes the module.

## Before you start

- `auto-iac-roles`: `fabric.yml`, the `frr` role and the Open Shortest Path First (OSPF) underlay.
- `auto-iac-tofu-state`: OpenTofu manages `r1`–`r3.lab.example` and `controller.lab.example`.
- `auto-config-as-code-frr`: the hand-built `deploy.sh` that pushed, validated and rolled back one router. This lab does the same job with the standard tools.

From those labs you need check mode and the drift check, a plan and the state, and how OSPF adds up link costs to choose a path.

## Scenario

Two tools now manage the network, but each is run by hand, and OpenTofu still has its own copy of the router list (a `variable` in `main.tf`). The team wants one way to make every change.

You edit `fabric.yml`, and a pipeline does the rest: it proves the change is valid before it touches anything, applies it with both tools, and proves afterwards that the network works. The platform team has written that pipeline, `/root/iac/pipeline/pipeline.sh`. In this lab you work in four steps:

1. Connect OpenTofu to the source of truth.
2. Watch a typo get past a dry run.
3. Close that hole.
4. Deliver a real routing change: make the `r1–r3` link a last resort.

| Link | Subnet | OSPF cost now | Cost wanted |
|---|---|---|---|
| `r1–r2` | `10.0.1.0/31` | 10 | 10 |
| `r2–r3` | `10.0.2.0/31` | 10 | 10 |
| `r1–r3` | `10.0.3.0/31` | 10 | **100** |

| Router | Loopback | Name in the Domain Name System (DNS) |
|---|---|---|
| `r1` | `10.255.0.1` | `r1.lab.example` |
| `r2` | `10.255.0.2` | `r2.lab.example` |
| `r3` | `10.255.0.3` | `r3.lab.example` |

## Concepts for this lab

### Continuous delivery for networks

In software, **continuous integration and delivery** means every change goes through the same automatic steps: build, test, deploy, check. For a network the steps are:

```mermaid
flowchart LR
  E["edit fabric.yml<br/>(review in git)"] --> V{"1 validate<br/>nothing changes"}
  V -->|fail| R1["REJECTED<br/>network untouched"]
  V -->|pass| A["2 apply<br/>ansible, then tofu"]
  A -->|fail| R2["REJECTED<br/>at apply"]
  A --> C{"3 verify<br/>post-checks"}
  C -->|fail| R3["REJECTED<br/>investigate or roll back"]
  C -->|pass| OK["PIPELINE_OK"]
```

Each stage only runs if the one before it passed, and every run leaves one line in `reports/history.log`. That record is what an auditor, or you at 3 a.m., reads first.

The vocabulary comes from software. Martin Fowler defines continuous delivery as building software so that it "can be released to production at any time" ([Fowler, 2013a](https://martinfowler.com/bliki/ContinuousDelivery.html)). The tool for it is a **deployment pipeline**, "a way to deal with this by breaking up your build into stages". The reason for stages is a trade-off between speed and thoroughness: "Early stages can find most problems yielding faster feedback, while later stages provide slower and more through probing" ([Fowler, 2013b](https://martinfowler.com/bliki/DeploymentPipeline.html)).

A network adds one twist. Here the apply stage itself changes the routers and the name server, so a problem found after it is found on a live network. Checks that can run before the apply, such as FRR's own parser in Part 3, run there.

### Three kinds of check

- **Validation (before):** is the change well formed and accepted by the devices? `ansible-playbook --syntax-check`, `--check --diff`, `tofu validate`, `tofu plan`. Nothing changes.
- **Apply:** the change itself, from the same code that was validated. OpenTofu applies a **saved plan** (`tofu plan -out=…` then `tofu apply <file>`), so what runs is exactly what was reviewed, even if something changed in between.
- **Verification (after):** does the network do what we wanted? Not "did the commands succeed" but "is OSPF `Full` on every link, does every loopback answer, does DNS give the right address". This is `pipeline/verify.yml`, a read-only playbook.

`auto-config-as-code-frr` taught the same three layers with home-made scripts. Here they are standard tools. The verification reads `fabric.yml`, so it checks what the source of truth says should be true.

<details class="deeper"><summary>Going deeper: what a saved plan holds, and why apply can refuse it</summary>

`tofu plan -out=/tmp/pipeline.tfplan` writes a binary file holding the full set of planned changes,
the configuration they came from, the provider versions, and a reference to the exact state they
were planned against (its `lineage` and `serial`). `tofu apply /tmp/pipeline.tfplan` then does
**no new planning**: it carries out exactly those actions, without asking for `yes`.

Two safety rules follow from that:

- **A stale plan is refused.** If anything wrote the state after the plan was made (another
  apply, an import), the serial no longer matches and OpenTofu stops with a "saved plan is stale"
  error. The pipeline must plan again; it can never apply something nobody reviewed.
- **Reality may still have moved.** The check is against the state, not against `ns1`. A record
  someone changed by hand between plan and apply is not noticed until the next refresh, which is
  one reason the pipeline's verify stage reads the network again afterwards.

A plan file can contain sensitive values (anything the provider reported), so it is treated like
the state: kept short-lived, and encrypted if stored (OpenTofu 1.7 can encrypt plans as well as state).

</details>

### Check mode is not validation

`--check` asks each module what it *would* change. The `template` module answers by comparing text: it has no idea whether FRRouting (FRR) will accept the text. A typo in `fabric.yml` renders into a perfectly valid file, as far as Ansible can tell.

Only the device's own parser can say whether `ip ospf cost 1OO` is a command. FRR's is available without touching the running router: `vtysh -C -f <file>` (dry run) parses a file and reports the first bad line. Rendering a **candidate** file on the router, even in check mode, and parsing it there, turns check mode into real validation.

### One source of truth for two tools

OpenTofu can read YAML Ain't Markup Language (YAML): `yamldecode(file("../fabric.yml"))` turns the file into a value that `for_each` can loop over. When both tools read `fabric.yml`, adding a router to it gives the router its configuration *and* its DNS name in the same pipeline run. The two can never disagree.

## Part 1 — Two tools, one source of truth

### Replacing OpenTofu's own copy

`main.tf` lists the routers in `variable "routers"`. That is a second source of truth, and it will drift from `fabric.yml` the first time someone adds a router to only one of them.

```show
title: One file, two tools
text: "What each tool reads, and what it does with each router, before and after Task 1. Step through it."
simplifies: "Each tool's run is one cell per router: Ansible's three role tasks, OpenTofu's refresh. controller's own DNS record is left out."
scene:
  type: lanes
  from: "auto-iac-pipeline run: ansible-playbook site.yml, tofu plan (Ansible 2.17.0, OpenTofu 1.7.2)"
  lanes: [{ansible: Ansible frr role}, {tofu: OpenTofu}]
  slots: [{src: reads}, r1, r2, r3, {sum: result}]
simulate:
  - caption: "Ansible's play loads ../fabric.yml with vars_files, so the frr role reads the routers and links from it."
    pins: {now: src}
    mark: {ansible.src: {text: fabric.yml, tone: info}, tofu.src: {text: own list in main.tf, tone: warn}}
  - caption: "site.yml renders each router's file from that data: the file and the running configuration match on all three."
    pins: {now: r2}
    mark: {ansible.r1: {text: ok, tone: ok}, ansible.r2: {text: ok, tone: ok}, ansible.r3: {text: ok, tone: ok}}
  - caption: "The summary (PLAY RECAP): changed=0 on every router. Meanwhile OpenTofu still has its own copy of the router list in main.tf: a second source of truth."
    pins: {now: sum}
    mark: {ansible.sum: {text: changed=0, tone: ok}}
  - caption: "After Task 1, main.tf reads the same file with yamldecode."
    pins: {now: src}
    mark: {tofu.src: {text: fabric.yml, tone: info}}
  - caption: "tofu plan refreshes one record per router in fabric.yml: same keys r1, r2, r3, so the same resource addresses."
    pins: {now: r2}
    mark: {tofu.r1: {text: refresh r1.lab.example., tone: ok}, tofu.r2: {text: refresh r2.lab.example., tone: ok}, tofu.r3: {text: refresh r3.lab.example., tone: ok}}
  - caption: "Every value comes out as before: No changes. Your infrastructure matches the configuration."
    pins: {now: sum}
    mark: {tofu.sum: {text: No changes, tone: ok}}
```

**Predict.** You will replace the variable with a `locals` block that reads `fabric.yml`. The card shows OpenTofu then finding no changes. Lab 5 needed a `moved` block for a change of code. Why is none needed this time?

**Task 1.** Replace everything after the `provider` block in `/root/iac/tofu/main.tf` (leave `imported.tf` as it is) with:

```hcl
# One source of truth for both tools: the file Ansible's frr role reads.
locals {
  fabric = yamldecode(file("${path.module}/../fabric.yml")).fabric
}

resource "dns_a_record_set" "router" {
  for_each  = local.fabric.routers
  zone      = "${local.fabric.domain}."
  name      = each.key
  addresses = [each.value.loopback]
  ttl       = 300
}

output "router_names" {
  description = "Fully qualified name => loopback"
  value       = { for k, r in dns_a_record_set.router : "${k}.${local.fabric.domain}" => r.addresses }
}
```

```bash on:controller
cd /root/iac/tofu
source /root/iac/secrets/dns-key.env
tofu plan
```

```text
dns_a_record_set.router["r2"]: Refreshing state... [id=r2.lab.example.]
dns_a_record_set.router["r1"]: Refreshing state... [id=r1.lab.example.]
dns_a_record_set.router["r3"]: Refreshing state... [id=r3.lab.example.]
dns_a_record_set.controller: Refreshing state... [id=controller.lab.example.]

No changes. Your infrastructure matches the configuration.
```

### What happened

The keys of `local.fabric.routers` are `r1`, `r2` and `r3`, the same keys the variable had. So every instance kept its address, and every value came out the same: no change. The `moved` block from lab 5 is gone, which is fine once its move has been applied. `each.value` is now a map (`loopback`, `mgmt`), so the resource picks `each.value.loopback`. From now on, a router added to `fabric.yml` gets a DNS name in the same change that gives it an OSPF configuration.

```quiz
question: "After main.tf reads fabric.yml through a locals block, why does tofu plan show no changes?"
choices:
  - text: "The keys stay r1, r2 and r3 and the values are the same, so every resource keeps its address and value"
    correct: true
    why: "for_each addresses come from the keys; same keys, same addresses."
  - text: "OpenTofu doesn't read YAML"
    why: "yamldecode reads it fine; nothing changed because the data is identical."
  - text: "The moved block hides the change"
    why: "The moved block is gone; there is no change to hide."
```

```quiz
question: "What is gained by making Ansible and OpenTofu read the same fabric.yml?"
choices:
  - text: "A router added once gets its OSPF configuration and its DNS name in the same change"
    correct: true
    why: "One source of truth means the two tools can't disagree."
  - text: "OpenTofu can now configure FRR"
    why: "OpenTofu still manages DNS only; they share data, not jobs."
  - text: "Ansible no longer needs an inventory"
    why: "Ansible still uses its inventory; fabric.yml feeds the templates."
```

## Part 2 — A typo that check mode can't see

### Reading the pipeline

```bash on:controller
cat /root/iac/pipeline/pipeline.sh
```

```bash
source /root/iac/secrets/dns-key.env
LOG=/root/iac/reports/history.log
stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }
stage() { printf '\n=== %s\n' "$1"; }
reject() { echo "PIPELINE_REJECTED stage=$1 $(stamp) $2" | tee -a "$LOG"; exit 1; }

stage "1/3 validate: nothing changes in this stage"
cd /root/iac/ansible || exit 2
ansible-playbook site.yml --syntax-check >/dev/null || reject validate "playbook syntax"
ansible-playbook site.yml --check --diff || reject validate "ansible check run"
cd /root/iac/tofu || exit 2
tofu validate -no-color || reject validate "tofu validate"
tofu plan -no-color -input=false -out=/tmp/pipeline.tfplan || reject validate "tofu plan"

stage "2/3 apply"
cd /root/iac/ansible && ansible-playbook site.yml || reject apply "ansible-playbook"
cd /root/iac/tofu && tofu apply -no-color -input=false /tmp/pipeline.tfplan || reject apply "tofu apply"

stage "3/3 verify"
sleep 5   # let OSPF settle after a change
cd /root/iac/ansible && ansible-playbook ../pipeline/verify.yml || reject verify "post-checks failed"
echo "PIPELINE_OK $(stamp)" | tee -a "$LOG"
```

(The file starts with a comment block explaining the stages.) Read `/root/iac/pipeline/verify.yml` too: three read-only checks per router, each computed from `fabric.yml`.

```show
title: The typo gets past the dry run
text: "The pipeline run in the What if below, before Task 2: one row per router, the stages' tasks in the order they run."
simplifies: "Two tasks of each Ansible run; OpenTofu's validate and plan (both pass) and the handler are left out."
scene:
  type: lanes
  from: "auto-iac-pipeline run: pipeline.sh with cost 1OO, before Task 2 (Ansible 2.17.0)"
  lanes: [r1, r2, r3]
  slots: [{vtpl: "1/3: template --check"}, {vdrift: "1/3: drift check"}, {atpl: "2/3: template"}, {adrift: "2/3: drift check"}, {recap: apply recap}]
simulate:
  - caption: "Validate: check mode, a dry run, compares text only. The files for r1 and r3 differ by one line, ip ospf cost 1OO, so they say changed. Nothing parses that line."
    pins: {now: vtpl}
    mark: {r1.vtpl: {text: changed, tone: warn}, r2.vtpl: {text: ok, tone: ok}, r3.vtpl: {text: changed, tone: warn}}
  - caption: "The drift check compares running with the file still on each router, which check mode didn't touch: ok. The validate stage passes."
    pins: {now: vdrift}
    mark: {r1.vdrift: {text: ok, tone: ok}, r2.vdrift: {text: ok, tone: ok}, r3.vdrift: {text: ok, tone: ok}}
  - caption: "Apply: the template task writes the bad file to r1 and r3 for real."
    pins: {now: atpl}
    mark: {r1.atpl: {text: changed, tone: warn}, r2.atpl: {text: ok, tone: ok}, r3.atpl: {text: changed, tone: warn}}
  - caption: "frr-reload.py --test hands the new file to FRR's parser, which rejects line 20: Unknown command. r1 and r3 fail; running configuration is untouched."
    pins: {now: adrift}
    mark: {r1.adrift: {text: FAILED!, tone: bad}, r2.adrift: {text: ok, tone: ok}, r3.adrift: {text: FAILED!, tone: bad}}
  - caption: "The summary (PLAY RECAP) counts the failures, and pipeline.sh stops: PIPELINE_REJECTED stage=apply. Two intended files are now wrong."
    pins: {now: recap}
    mark: {r1.recap: {text: ok=1 changed=1 failed=1, tone: bad}, r2.recap: {text: ok=2 changed=0, tone: ok}, r3.recap: {text: ok=1 changed=1 failed=1, tone: bad}}
```

### What if the change has a typo?

The change request says "cost 100 on `r1–r3`". Someone types two capital letters O instead of zeros. Make that change and run the pipeline as it is:

```bash on:controller
sed -i '/node: r1, port: eth3/s/cost: [0-9A-Za-z]*}/cost: 1OO}/' /root/iac/fabric.yml
grep 'r1, port: eth3' /root/iac/fabric.yml
/root/iac/pipeline/pipeline.sh
```

```text
    - {a: {node: r1, port: eth3, ip: 10.0.3.0}, b: {node: r3, port: eth3, ip: 10.0.3.1}, prefix: 31, cost: 1OO}

=== 1/3 validate: nothing changes in this stage
...
--- before: /etc/frr/intended/frr.conf
+++ after: /root/.ansible/tmp/ansible-local-21532cm82bw1/tmpq28wjazh/frr.conf.j2
@@ -17,7 +17,7 @@
  ip address 10.0.3.0/31
  ip ospf area 0.0.0.0
  ip ospf network point-to-point
- ip ospf cost 10
+ ip ospf cost 1OO
 exit
...
PLAY RECAP *********************************************************************
r1                         : ok=2    changed=1    unreachable=0    failed=0    skipped=2    rescued=0    ignored=0
r2                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r3                         : ok=2    changed=1    unreachable=0    failed=0    skipped=2    rescued=0    ignored=0

Success! The configuration is valid.
...
No changes. Your infrastructure matches the configuration.

=== 2/3 apply
...
TASK [frr : Put the rendered configuration on the router] **********************
ok: [r2]
changed: [r3]
changed: [r1]

TASK [frr : Look for drift between running and the file] ***********************
fatal: [r1]: FAILED! => {"changed": true, "cmd": ["/usr/lib/frr/frr-reload.py", "--test", "/etc/frr/intended/frr.conf"], ... "rc": 1, ...
 ERROR: vtysh failed to process new configuration: vtysh (mark file) exited with status 2:
b'line 20: % Unknown command:  ip ospf cost 1OO\n\n'
...
PIPELINE_REJECTED stage=apply 2026-12-07T03:56:16Z ansible-playbook
```

Look at `r1`: the running configuration is untouched, but the file the playbook wrote is not.

```on:r1
show running-config
```

```vendors
junos:
  cmd: |
    show configuration
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuartion-viewing.html
```

```bash on:r1
grep -n cost /etc/frr/intended/frr.conf
```

```text
12: ip ospf cost 10
20: ip ospf cost 1OO
```

### What happened

The dry run passed: the `template` module compared text, saw a one-line difference, and reported a clean `changed`. Then the apply stage wrote the bad file to `r1` and `r3`, and only there did FRR's parser, inside `frr-reload.py`, reject it. FRR refuses a whole file if any line is wrong, so the running configuration survived. But the pipeline failed halfway through a real change, and two routers now hold a broken intended file.

A router operating system that applied files line by line would have taken the good lines and dropped the bad one. Validation must happen where the language is understood, before anything is written for real.

```quiz
question: "Why did the dry run pass a configuration with a typo in it?"
choices:
  - text: "The template module compares text only; nothing parsed the new line until frr-reload.py ran on the routers"
    correct: true
    why: "Validation must happen where the language is understood, which is FRR."
  - text: "Check mode skips templates"
    why: "It ran the template task and reported a clean change."
  - text: "Ansible fixed the typo automatically"
    why: "The bad file reached r1 and r3 in the apply stage."
```

```quiz
question: "FRR refused the bad file in the apply stage. Why was that still a failure of the pipeline?"
choices:
  - text: "It failed halfway through a real change and left broken intended files on two routers"
    correct: true
    why: "The running configuration survived only because FRR rejects whole files; another router operating system might have applied part of it."
  - text: "FRR's running configuration was lost"
    why: "FRR kept its running configuration; the damage was the half-done change."
  - text: "The pipeline never reached the apply stage"
    why: "It did, and that's where the typo was first caught, too late."
```

## Part 3 — Validate on the device, then deliver

### Making check mode ask FRR

Step through the validate stage once each router checks the candidate itself:

```show
title: Validate on every router before any router changes
text: "Live: SSH on controller's management port during the validate stage: a candidate file and a vtysh -C dry run per router."
live:
  link: controller:eth1
  filter: tcp port 22
  label: "SSH (Ansible)"
  color: "#1c7ed6"
simulate:
  - caption: "Validate: each router gets candidate.conf (written even in --check mode) and parses it with vtysh -C. Running config is untouched."
    send:
      - {path: [controller, sw1, r1], label: "candidate + vtysh -C", color: "#1c7ed6"}
      - {path: [controller, sw1, r2], label: "candidate + vtysh -C", color: "#1c7ed6"}
      - {path: [controller, sw1, r3], label: "candidate + vtysh -C", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "line 20: Unknown command", tone: bad}, r3:eth1: {text: "line 20: Unknown command", tone: bad}}
  - caption: "Two routers refused the candidate, so the pipeline stops at validate. Nothing was applied anywhere."
    ports: {controller:eth1: {text: "PIPELINE_REJECTED stage=validate", tone: bad}}
```

```show
title: Every router validates before any router changes
text: "The validate stage as a grid: one row per router, columns in the order they run. The apply column comes only after every router has passed."
simplifies: "Two of the validate stage's tasks and the apply stage as one column; OpenTofu's validate and plan are left out."
scene:
  type: lanes
  from: "auto-iac-pipeline, pipeline.sh after Task 2 with the typo (output below)"
  lanes: [r1, r2, r3]
  slots: [{cand: "draft file (candidate)"}, {parse: "FRR parses (vtysh -C)"}, {apply: "2/3 apply"}]
simulate:
  - caption: "Each router gets candidate.conf, written even in --check mode. The running configuration is not touched: ok on all three."
    pins: {now: cand}
    mark: {r1.cand: {text: ok, tone: ok}, r2.cand: {text: ok, tone: ok}, r3.cand: {text: ok, tone: ok}}
  - caption: "FRR's own parser reads the candidate. r2 passes; r1 and r3, the two ends of the changed link, fail: line 20, Unknown command."
    pins: {now: parse}
    mark: {r1.parse: {text: "FAILED! rc=2", tone: bad}, r2.parse: {text: ok, tone: ok}, r3.parse: {text: "FAILED! rc=2", tone: bad}}
  - caption: "The check run failed, so pipeline.sh stops: PIPELINE_REJECTED stage=validate. The apply stage never starts, on any router."
    pins: {now: apply}
    mark: {r1.apply: muted, r2.apply: muted, r3.apply: muted}
```

**Predict.** The card shows the typo stopping at validate. Which routers will the `PLAY RECAP` mark as failed, and why does one router pass?

**Task 2.** Put two tasks at the top of `roles/frr/tasks/main.yml`: render a candidate on the router even in check mode, and parse it with `vtysh -C`. Add the candidate's path to `roles/frr/defaults/main.yml`, and point the drift check at the candidate, so a stale file left by a failed run can't block the next one. Then run the pipeline with the typo still in `fabric.yml`:

```yaml
- name: Render a candidate configuration on the router (also in --check mode)
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_candidate }}"
    mode: "0640"
  check_mode: false
  changed_when: false

- name: Let FRR's parser check the candidate (vtysh -C is a dry run)
  ansible.builtin.command: vtysh -C -f {{ frr_candidate }}
  check_mode: false
  changed_when: false

```

```bash on:controller
cd /root/iac/ansible
echo 'frr_candidate: /etc/frr/intended/candidate.conf' >> roles/frr/defaults/main.yml
sed -i 's/--test {{ frr_intended }}/--test {{ frr_candidate }}/' roles/frr/tasks/main.yml
/root/iac/pipeline/pipeline.sh
```

```text
=== 1/3 validate: nothing changes in this stage

TASK [frr : Render a candidate configuration on the router (also in --check mode)] ***
ok: [r2]
ok: [r3]
ok: [r1]

TASK [frr : Let FRR's parser check the candidate (vtysh -C is a dry run)] ******
ok: [r2]
fatal: [r1]: FAILED! => {"changed": false, "cmd": ["vtysh", "-C", "-f", "/etc/frr/intended/candidate.conf"], ... "rc": 2, ... "stderr": "line 20: % Unknown command[21]:  ip ospf cost 1OO\nConfiguration file[/etc/frr/frr.conf] processing failure: 2", ...}
fatal: [r3]: FAILED! => {"changed": false, "cmd": ["vtysh", "-C", "-f", "/etc/frr/intended/candidate.conf"], ... "rc": 2, ...}
...
PLAY RECAP *********************************************************************
r1                         : ok=1    changed=0    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0
r2                         : ok=4    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r3                         : ok=1    changed=0    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0

PIPELINE_REJECTED stage=validate 2026-12-07T03:56:46Z ansible check run
```

### Delivering the change

**Predict.** After the fix, `r1` will reach `r3`'s loopback through which neighbor, and at what OSPF metric (the total cost of the path)?

**Task 3.** Fix the typo (`cost: 100`) and run the pipeline again. Then look at `r1`'s path to `r3` (or run **Path from r1 to r3's loopback** from **Tests**):

```bash on:controller
sed -i '/node: r1, port: eth3/s/cost: [0-9A-Za-z]*}/cost: 100}/' /root/iac/fabric.yml
/root/iac/pipeline/pipeline.sh
cat /root/iac/reports/history.log
```

The validate stage now shows the real change and, because the drift check compares running with the candidate, exactly what a reload will send:

```text
TASK [frr : Show the drift] ****************************************************
ok: [r1] => {
    "drift.stdout_lines": [
        "",
        "Lines To Delete",
        "===============",
        "interface eth3",
        " no ip ospf cost 10",
        "exit",
        "",
        "Lines To Add",
        "============",
        "interface eth3",
        " ip ospf cost 100",
        "exit"
    ]
}
```

The apply stage reloads `r1` and `r3` only (`changed=3` for them, `changed=0` for `r2`), OpenTofu applies its saved plan (`Apply complete! Resources: 0 added, 0 changed, 0 destroyed.`), and verify reports:

```text
=== 3/3 verify

TASK [One Full OSPF neighbor for every fabric link this router has] ************
ok: [r1] => {
    "changed": false,
    "msg": "r1: 2 Full OSPF neighbors"
}
...
TASK [Ping every other router's loopback, sourced from this router's loopback] ***
ok: [r1] => (item=r2 10.255.0.2)
ok: [r2] => (item=r1 10.255.0.1)
ok: [r3] => (item=r1 10.255.0.1)
ok: [r2] => (item=r3 10.255.0.3)
ok: [r3] => (item=r2 10.255.0.2)
ok: [r1] => (item=r3 10.255.0.3)

TASK [ns1 answers this router's name with its loopback] ************************
ok: [r1 -> localhost]
ok: [r3 -> localhost]
ok: [r2 -> localhost]
...
PIPELINE_OK 2026-12-07T03:56:57Z
```

```text
PIPELINE_REJECTED stage=apply 2026-12-07T03:56:16Z ansible-playbook
PIPELINE_REJECTED stage=validate 2026-12-07T03:56:46Z ansible check run
PIPELINE_OK 2026-12-07T03:56:57Z
```

```on:r1
show ip route 10.255.0.3/32
```

```vendors
junos:
  cmd: |
    show route 10.255.0.3/32
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: |
    show router route-table 10.255.0.3/32
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```text
Routing entry for 10.255.0.3/32
  Known via "ospf", distance 110, metric 20, best
  Last update 00:00:09 ago
  * 10.0.1.1, via eth2, weight 1
```

```bash on:r1
traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.3
```

```text
traceroute to 10.255.0.3 (10.255.0.3) from 10.255.0.1, 30 hops max, 46 byte packets
 1  10.0.1.1  0.005 ms
 2  10.255.0.3  0.002 ms
```

### What happened

With the candidate parsed on each router, the typo was caught in the validate stage. `r1` and `r3`, the two ends of the changed link, refused the candidate. Ansible marked them failed, and the pipeline stopped before writing anything for real.

The corrected run did four things:

1. It validated on all three routers.
2. It showed the exact lines a reload would send: `no ip ospf cost 10` and `ip ospf cost 100` on `eth3` of `r1` and `r3`.
3. It applied them only where needed.
4. It proved the result from the source of truth: two `Full` neighbors per router, every loopback reachable, every name correct.

<details class="deeper"><summary>Going deeper: what OSPF does on the routers when one cost changes</summary>

A cost is part of the router link-state advertisement (LSA), so changing it on `r1 eth3` makes `r1`
originate a new router-LSA with a higher **sequence number** (Request for Comments (RFC) 2328 §12.1.6) listing the `eth3` link at cost 100; `r3`
does the same for its end. Each LSA is flooded to every router in area 0, which acknowledges it
and replaces the older copy because the sequence number is newer.

Every router then reruns the shortest-path-first (SPF) calculation. FRR doesn't run it the instant an LSA
arrives: its SPF throttle (`timers throttle spf`, defaults 0 ms initial delay, 50 ms hold, 5000 ms
maximum) batches changes that arrive close together and backs off if they keep coming, so a flapping
link can't keep the central processing unit (CPU) busy recomputing. How long the new tree takes depends on the throttle delays, the size of the link-state database and the router's CPU; when it is ready,
`zebra` swaps the route for `10.255.0.3/32` from the direct link to the path through `r2`.

Note the direction: OSPF costs are per interface and outgoing. `r1` uses its own `eth3` cost to
reach `r3`, and `r3` uses its own `eth3` cost to reach `r1`. That is why `fabric.yml` stores the
cost once, on the link, and the template writes it at both ends: traffic then takes the same path
in both directions.

</details>

The route proves the change did what it was for. `r3`'s loopback is now at metric 20 through `r2` (`10.0.1.1`), instead of metric 10 over the direct link, because 10 + 10 is less than 100. The direct link still carries OSPF, so if `r2` fails, traffic falls back to it. One line of data changed; the pipeline's history records each attempt.

```quiz
question: "With vtysh -C parsing a candidate on each router, where does the typo stop the pipeline?"
choices:
  - text: "In the validate stage, before any intended file is written"
    correct: true
    why: "The candidate is parsed by FRR itself even in check mode."
  - text: "In the apply stage, as before"
    why: "The new tasks move the parse earlier, into the dry run."
  - text: "In the verify stage, when OSPF neighbors are checked"
    why: "The typo never gets that far."
```

```quiz
question: "After the fix, r1 reaches r3's loopback through r2 at metric 20. Why not the direct link?"
choices:
  - text: "The direct link now costs 100, and 10 + 10 through r2 is less"
    correct: true
    why: "OSPF picks the lowest total cost; the direct link stays as a backup."
  - text: "The direct link no longer runs OSPF"
    why: "It still runs OSPF; it is just more expensive."
  - text: "r2 has a higher router ID"
    why: "Router IDs don't affect path cost."
```

## Implementation notes

- **What a full pipeline adds.** Here `pipeline.sh` runs by hand. In production it runs in a continuous integration system (GitLab, Jenkins, a Gitea or GitHub Actions runner) on every merge request. Validate runs on the request; apply and verify run after merge, and the plan and the diff are posted for reviewers. The stages stay the same.
- **No automatic rollback here.** `auto-config-as-code-frr` rolled back on a failed verify. With Ansible, rolling back usually means applying the previous git revision of the source of truth through the same pipeline. FRR has no `commit confirmed` to make that automatic.
- **`vtysh -C` parses, it does not check meaning.** It catches unknown commands and bad values, not a cost of `1` where `100` was meant, or an address in the wrong subnet. Semantic checks (both ends of a `/31` in the same subnet, unique router IDs) belong in a validation step on `fabric.yml` itself, before rendering. Tools such as Batfish model whole networks for that.
- **OpenTofu has nothing to change** in this lab's runs. It is in the pipeline so that a router added to `fabric.yml` gets its DNS name in the same run. `tofu apply` of a saved plan refuses to run if the state changed since the plan was made.

## Summary

- A pipeline makes every change the same way: validate, apply, verify. Each stage runs only if the one before it passed, and every run leaves one line in the history.
- When both tools read one file, a router added to it gets its configuration and its DNS name in the same run. You replaced OpenTofu's own list, and the plan showed no changes.
- Check mode compares text. It can't tell whether FRR will accept a line, so a typo passed the dry run and stopped the pipeline halfway through the apply.
- You made each router parse a candidate file with FRR's own parser during validation. The same typo then stopped the pipeline before anything was written for real.
- A saved plan makes the apply carry out exactly what was reviewed.
- Verification asks whether the network does what was wanted, not whether the commands succeeded, and reads the expected result from the source of truth.
- You raised the r1–r3 cost to 100. r1 now reaches r3's loopback through r2 at metric 20, and the direct link remains as a fallback.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Continuous integration and delivery | every change goes through the same automatic steps: build, test, deploy, check | Continuous delivery for networks |
| Deployment pipeline | the delivery work broken up into stages | Continuous delivery for networks |
| Validation | the check before the change: is it well formed, and will the devices accept it | Three kinds of check |
| Apply | the change itself, from the same code that was validated | Three kinds of check |
| Verification | the check after the change: does the network do what we wanted | Three kinds of check |
| Saved plan | a plan written to a file, so that what runs is exactly what was reviewed | Three kinds of check |
| Dry run | parsing a file with FRR's own parser without touching the running router | Check mode is not validation |
| Candidate | a file rendered on the router so it can be parsed before the real one is written | Check mode is not validation |
| History log | the file with one line per run | Continuous delivery for networks |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-pipeline
```

## Security lens

- The pipeline holds the keys to every router and to DNS. Whoever can change `pipeline.sh` or `verify.yml` can change what "validated" means: protect them like `fabric.yml`, with review.
- A pipeline is also a defense: if every change must pass through it, a change that appears on a router without a matching `PIPELINE_OK` line is suspect. Notice it by comparing drift reports with `reports/history.log`.
- Stop shortcuts: run the pipeline from a dedicated runner, not from engineers' shells, and give humans read-only router access by default.

## Further consideration

1. Validation caught a typo. What change would pass every stage of this pipeline and still break the network, and which extra check would catch it?
2. The pipeline applies Ansible, then OpenTofu. When would the order matter, and what should happen if Ansible succeeds and OpenTofu fails?
3. The verify stage runs five seconds after apply. How would you decide how long to wait, for OSPF here and for Border Gateway Protocol (BGP) in a large network?
4. Compare this pipeline with `deploy.sh` in `auto-config-as-code-frr`. What did the standard tools give you, and what did you lose (automatic rollback, for one)?
5. How would you roll a change out to 300 routers through this pipeline without risking all of them at once?

## Reference

- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html): LSA sequence numbers (§12.1.6, Going deeper) and the shortest-path calculation, why cost 100 moves the path (§16, Going deeper, Task 3).
- [FRR `lib/libospf.h`](https://github.com/FRRouting/frr/blob/master/lib/libospf.h): SPF throttle defaults 0 ms delay, 50 ms hold, 5000 ms maximum (Going deeper); [FRR OSPFv2: `timers throttle spf`](https://docs.frrouting.org/en/latest/ospfd.html).
- [OpenTofu `internal/backend/local/backend_local.go`](https://github.com/opentofu/opentofu/blob/main/internal/backend/local/backend_local.go): the "Saved plan is stale" error when the state serial changed (Going deeper).
- [Ansible: Validating tasks, check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): `check_mode: false` for the candidate tasks (Task 2).
- [FRR: VTY shell, `vtysh -C` (dry run)](https://docs.frrouting.org/en/latest/vtysh.html): parsing a configuration file without applying it (Concepts, Task 2).
- [OpenTofu: `yamldecode` function](https://opentofu.org/docs/language/functions/yamldecode/): reading `fabric.yml` (Task 1).
- [OpenTofu: `tofu plan -out` and applying a saved plan](https://opentofu.org/docs/cli/commands/plan/): apply exactly what was validated (Concepts).
- [Batfish](https://batfish.readthedocs.io/): network configuration analysis before deployment (Implementation notes).
- Martin Fowler, ["Continuous Delivery"](https://martinfowler.com/bliki/ContinuousDelivery.html), martinfowler.com, May 30, 2013: released "to production at any time"; Humble and Farley's book "the foundation book" (Introduction; Concepts).
- Martin Fowler, ["Deployment Pipeline"](https://martinfowler.com/bliki/DeploymentPipeline.html), martinfowler.com, May 30, 2013: "breaking up your build into stages"; "Early stages can find most problems" (Concepts).

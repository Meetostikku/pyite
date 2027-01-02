# Infrastructure as code troubleshooting

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story. The seven labs of the
`auto-iac` series, from `auto-iac-inventory` to `auto-iac-pipeline`, then built one project: an inventory,
a role and a source of truth for Ansible, Domain Name System (DNS) records and their state for OpenTofu, and
a pipeline that delivers every change.

**What troubleshooting means here.** When a network is managed as code, a problem has more places to hide.
Between one line in the project and the network sit two tools, the project's own files, and the machines
at the far end. A symptom shows up at one end, reported by someone who saw it, while its
cause sits somewhere along that path. The work is to follow the path back from the symptom to its cause in the
project, fix it there with the smallest change, and deliver the fix the way every other
change is delivered. "A method for an infrastructure-as-code problem" under Concepts gives the steps.

**Where this lab fits.** It closes the module "Ansible and OpenTofu, first steps", after `auto-iac-pipeline`,
with three tickets to work through. The modules that build on it teach each tool in depth, starting with
`ans-primer` and `tofu-primer`.

## Before you start

- `auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence`, `auto-iac-roles`: the inventory, the
  `frr` role, `fabric.yml`, handlers and check mode.
- `auto-iac-tofu-basics`, `auto-iac-tofu-state`, `auto-iac-pipeline`: OpenTofu's DNS
  records, its state, the Transaction Signature (TSIG) key in `secrets/`, and `pipeline.sh`.

You also need to be at home in a Linux shell, to read the answer that dig prints for a name, and to know that
routers running a routing protocol first become neighbors and then learn each other's loopbacks.

## Scenario

The team's fabric grew on Friday, Dec 18: a third router, `r3`, arrived pre-staged by the vendor, was cabled
to `r1` and `r2`, and was added to `inventory.yml` and `fabric.yml`. The nightly job runs
`/root/iac/pipeline/pipeline.sh` at 02:00, as in `auto-iac-pipeline`. Since Friday, three tickets have
come in. Each comes from someone who saw a symptom, not a cause. Find the cause, fix it in the project with the
smallest change, and deliver it the way the nightly job does.

| Node | Role | Management address (`eth1`) | Loopback |
|---|---|---|---|
| `controller` | Ansible 2.17 and OpenTofu 1.7; the project in `/root/iac` | `192.168.0.10/24` | — |
| `ns1` | BIND, authoritative for `lab.example`, accepts updates signed with the key `tofu` | `192.168.0.53/24` | — |
| `sw1` | management switch (Linux bridge) | — | — |
| `r1`, `r2` | FRRouting (FRR) 10.4, in the fabric since November | `.1`, `.2` | `10.255.0.1`, `.2` |
| `r3` | FRR 10.4, new on Friday | `.3` | `10.255.0.3` |

The fabric runs Open Shortest Path First (OSPF) over `r1–r2` (`10.0.1.0/31`), `r2–r3` (`10.0.2.0/31`) and
`r1–r3` (`10.0.3.0/31`, cost 100). Every name `rN.lab.example` should answer with the router's loopback.
`/var/log/oncall.log` on controller is the team's change log.

> **What's real here.** Ansible, OpenTofu, BIND, OpenSSH and FRR are the real programs; every message you read
> comes from them. The history in `reports/history.log` before today was written when the lab started.

## Concepts for this lab

### A method for an infrastructure-as-code problem

Two tools and three kinds of machine sit between a line in `fabric.yml` and the network. The method is the
same for every ticket:

1. **Reproduce the symptom** the way the person saw it: the nightly line, the recap, the `dig` answer.
2. **Run the stage that failed on its own**, with more detail: an ad-hoc command with `-vvv`, a playbook with
   `--check --diff`, `tofu plan` with the key loaded.
3. **Ask the far end what it saw**: the router's Secure Shell (SSH) answer, the file on the router, the name server's log.
4. **Find where the wrong value comes from** in the project: inventory, variables, template, secrets.
5. **Fix it there**, then **deliver it with `pipeline.sh`**, and confirm with the person's evidence.

### Where each answer lives

| Question | Where to ask |
|---|---|
| Did last night's run pass, and which stage stopped it | `tail /root/iac/reports/history.log` |
| Which variables a host ends up with | `ansible-inventory --host r3` (the merged result of every place a variable is set) |
| Which user, address and key Ansible really used | the same command with `-vvv`: one `ESTABLISH SSH CONNECTION` line per host |
| What a run would change, line by line | `ansible-playbook site.yml --check --diff` |
| What OpenTofu would change, and its error if it can't | `source ../secrets/dns-key.env; tofu plan` in `/root/iac/tofu` |
| What ns1 accepted or refused, and why | `/var/log/named.log` on ns1 |

### Reading Ansible's three outcomes

A host's recap line counts `ok`, `changed`, `unreachable` and `failed`. **Unreachable** means Ansible never
ran a task there: the SSH login failed. **Failed** means a task ran and returned an error. **Changed** means
a module changed something, or claims to. Each points at a different party: the connection, the task, or
the comparison the module makes before it acts.

### How a signed DNS update is judged

OpenTofu's DNS provider sends updates (Request for Comments (RFC) 2136) signed with TSIG: a code computed
from the message and a shared secret. ns1 computes the same code with its own copy of the secret and compares.

When they differ, RFC 8945 has the server answer "with RCODE 9 (NOTAUTH) and TSIG ERROR 16 (BADSIG)": the
request is refused and nothing in the zone changes. The provider signs its queries as well as its updates,
so a key ns1 doesn't accept stops `tofu plan` already, before anything is applied. Both ends must hold the
same secret; nothing in the message carries it.

The strictness is deliberate. RFC 2136's own security considerations (§8) warn that, without such
protection, dynamic update "makes it possible for anyone who can reach an authoritative name server" to
"alter the contents of any zones on that server" ([RFC 2136 §8](https://www.rfc-editor.org/rfc/rfc2136.html#section-8)).
A name server that refuses an update it can't verify is doing what the standard asks of it.

## Part 1 — Ticket 1: r3 is unreachable

> **Ticket.** "Since r3 joined on Friday, every nightly run stops at validate with r3 UNREACHABLE. But I can
> ssh from the controller to 192.168.0.3 fine, so the network and r3 are OK. — network operations"

### Where to look

Reproduce it, then compare the login that works with the one that doesn't:

```bash on:controller
tail -n 4 /root/iac/reports/history.log
cd /root/iac/ansible
ansible all -m ansible.builtin.ping -o
ssh 192.168.0.3 hostname
```

```show
title: "Live: SSH from the controller to r3"
text: "Live: TCP port 22 on r3's management port. Run the ping to r3 and the ssh that works, and compare what each does."
live:
  link: r3:eth1
  filter: tcp port 22
```

Then ask Ansible what it really does, and where its values come from:

```bash on:controller
ansible r3 -m ansible.builtin.ping -vvv 2>&1 | grep -E 'ESTABLISH|UNREACHABLE|Permission'
ansible-inventory --host r3
grep -rn . /root/.ssh/config inventory.yml group_vars host_vars ansible.cfg
```

**Predict.** Your `ssh` and Ansible both use the same key file. If the address were wrong, what would
Ansible's error say instead of `Permission denied`?

**Task 1.** Make Ansible log in to r3 the way it logs in to r1 and r2, without changing anything on r3. Test it
with **Ansible reaches every router**.

**What the check confirms.** On controller, `ansible r3 -m ansible.builtin.ping` reports `r3 | SUCCESS`.

## Part 2 — Ticket 2: changed on every router, every night

> **Ticket.** "Before Friday, every nightly report said changed on all routers, and FRR reloaded every night,
> even on nights with no change. We can't tell a real change from noise any more. Please make a quiet night
> look quiet. — team lead"

### Where to look

Run the play for real once (r3 now needs its first configuration), then run it twice in check mode and read
the second one closely:

```bash on:controller
cd /root/iac/ansible
ansible-playbook site.yml
ansible-playbook site.yml --check --diff
ansible-playbook site.yml --check --diff 2>&1 | tail -n 5
```

```show
title: "Which task says changed, and why"
text: Step through one run of the frr role on r1 when nothing in fabric.yml changed.
simplifies: "The role's five tasks drawn as four steps."
simulate:
  - caption: "The role renders a candidate file on r1 and lets FRR's parser check it. Both tasks are marked changed_when false: they never report changed."
    send: [{path: [controller, sw1, r1], label: "candidate + vtysh -C", color: "#1c7ed6"}]
  - caption: "The template task renders the template again and compares the result with /etc/frr/intended/frr.conf on r1. If one character differs, it writes the file and reports changed."
    send: [{path: [controller, sw1, r1], label: "compare frr.conf", color: "#e8590c"}]
  - caption: "The drift check compares FRR's running configuration with the candidate. It reports changed only if they differ."
    send: [{path: [controller, sw1, r1], label: "frr-reload.py --test", color: "#1c7ed6"}]
  - caption: "Any changed task above notifies the reload handler, so a task that always says changed also reloads FRR on every run."
```

Compare what the second run's diff shows with what you changed since the first: nothing.

**Predict.** The diff of a template task shows lines from the file on r1 and from the newly rendered text. On
a night with no change, which lines can differ at all?

**Task 2.** Make a run with no change in the source of truth report `changed=0` on r1, r2 and r3. Test it with
**A dry run of site.yml**.

**What the check confirms.** On controller, `ansible-playbook site.yml --check` reports `changed=0`,
`unreachable=0` and `failed=0` for r1, r2 and r3.

## Part 3 — Ticket 3: r3 has no name

> **Ticket.** "r3.lab.example doesn't resolve. r1 and r2 do. fabric.yml has r3 with 10.255.0.3, so OpenTofu
> should have made it on the first run after Friday. — monitoring team"

### Where to look

Ask ns1, then run the pipeline and note which stage stops it and what OpenTofu says:

```bash on:controller
dig +short @192.168.0.53 r1.lab.example r3.lab.example
/root/iac/pipeline/pipeline.sh 2>&1 | tail -n 25
```

Run OpenTofu's stage on its own, with the environment the pipeline uses, then ask ns1 what it made of the
request:

```bash on:controller
cd /root/iac/tofu && source ../secrets/dns-key.env && tofu plan -no-color
tail -n 5 /var/log/oncall.log
```

```bash on:ns1
tail -n 10 /var/log/named.log
```

```show
title: "A signed update, judged by ns1"
text: Step through how ns1 decides whether to accept an update from OpenTofu.
simplifies: "One of the provider's signed messages drawn; it sends one per record it reads, then one per change."
simulate:
  - caption: "OpenTofu loads the key name, algorithm and secret from the environment, and the provider signs each message with them, queries and updates alike."
  - caption: "During tofu plan the provider asks ns1 for each record in the state, each query with its TSIG signature."
    send: [{path: [controller, sw1, ns1], label: "query + TSIG", color: "#e8590c"}]
  - caption: "ns1 recomputes the signature with its own copy of the key named in the message, and compares. It logs what it decided, then answers."
    send: [{path: [ns1, sw1, controller], label: "answer", color: "#1c7ed6"}]
```

**Predict.** OpenTofu's error comes while it only *reads* records it already manages. What does that tell
you about which of its messages to ns1 carry the signature?

**Task 3.** Make ns1 accept OpenTofu's signed requests again and deliver r3's name through the pipeline. Test it
with **Names in the lab.example zone** and **The nightly runs**.

**What the check confirms.** ns1 answers `r3.lab.example` with `10.255.0.3`, and the last line of
`reports/history.log` is `PIPELINE_OK`.

## Summary

- Two tools and three kinds of machine sit between a line in the source of truth and the network, so a symptom alone doesn't say where the cause is.
- Reproduce the symptom the way the person saw it, before you change anything.
- Run the stage that failed on its own, with more detail than the nightly run prints.
- Ask the far end what it saw. The machine that received a request has its own record of it, independent of the tool that sent it.
- Fix the cause where it lives in the project, with the smallest change, and deliver the fix through the same pipeline as every other change.
- You worked three tickets with these five steps and confirmed each one with the evidence of the person who filed it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom | what the person who filed the ticket saw; it is not yet the cause | Scenario |
| Nightly job | the scheduled run of the pipeline, at 02:00 | Scenario |
| Reproduce | to make the symptom happen again the way the person saw it | A method for an infrastructure-as-code problem |
| Stage | one step of the pipeline, which you can also run on its own | A method for an infrastructure-as-code problem |
| Far end | the machine that received the request, such as a router or the name server | A method for an infrastructure-as-code problem |
| History log | the file that says whether each run passed, and which stage stopped it | Where each answer lives |
| Recap line | Ansible's count of outcomes for one host at the end of a run | Reading Ansible's three outcomes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-troubleshooting
```

## Security lens

- A vendor's staging settings are credentials of a kind: an account name that only works on their network.
  Read a pre-staged device's variables before it joins the inventory.
- `-vvv` prints every connection's user and address; keep that output out of tickets other teams can read.
- A rotated key must be rotated everywhere it is used. Keep a list of every consumer of each secret, and
  rotate in one change, so the rotation is one event and not a week of failures.
- `history.log` and ns1's log are independent records: the pipeline says what it tried, the server says what
  it accepted.

## Further consideration

1. Ticket 1 broke the whole nightly run at validate, though only one router was affected. Would you rather
   the pipeline go on with the routers it can reach? What could that hide?
2. The template change behind ticket 2 wanted to show on the router when Ansible last wrote the file. Where
   could that information live without making every run report changed?
3. Ticket 3's cause sat for two nights behind ticket 1. How would you make a stage that can't run say so,
   instead of hiding behind the stage before it?
4. Both tools held a copy of the same secret in different files. How would one secret store, read by both,
   change the rotation?

## Reference

- [How to build your inventory](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): `ansible_host` and `ansible_user`, "The username to use when connecting (logging in) to the host" (Ticket 1).
- [ansible-inventory](https://docs.ansible.com/ansible/latest/cli/ansible-inventory.html): `--host` prints one host's variables (Ticket 1).
- [Using variables: variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): host variables over group variables (Ticket 1).
- [Validating tasks: check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): "Check mode is just a simulation", "before-and-after comparisons" (Ticket 2).
- [Handlers: running operations on change](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_handlers.html): "Handlers are tasks that only run when notified." (Ticket 2).
- [The now function](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_templating_now.html): the current time in a template, with `utc` and `fmt` (Ticket 2).
- [Ansible glossary: idempotency](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html) (Ticket 2).
- [OpenTofu: tofu plan](https://opentofu.org/docs/cli/commands/plan/): what a plan compares (Ticket 3).
- [RFC 2136, DNS UPDATE](https://www.rfc-editor.org/rfc/rfc2136.html) (Ticket 3); §8, security considerations: without protection, "anyone who can reach an authoritative name server" can "alter the contents of any zones on that server" (Concepts).
- [RFC 8945, TSIG](https://www.rfc-editor.org/rfc/rfc8945.html): a shared secret; a signature that fails to verify is answered with NOTAUTH and BADSIG (Ticket 3).
- [BIND 9 reference: logging](https://bind9.readthedocs.io/en/latest/reference.html): channels and categories, as ns1 logs to `/var/log/named.log` (Ticket 3).

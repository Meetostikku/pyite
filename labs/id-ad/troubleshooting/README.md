# Active Directory troubleshooting
<!-- leak-ok: dc2.ad.harbor.test -->

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD), and the `ad-domain` series
built the Harbor office's domain on Samba, one piece at a time. Now the domain has been running for a while,
and people report problems in their own words.

**The problem it solves.** In a domain, one sign-in crosses several services, often on several machines, as
`ad-primer` showed: every domain controller (DC) is at once a directory, a Kerberos server and a name
server, and each member has settings of its own. So the message a person sees rarely names the real cause.
This lab practices the method of `krb-troubleshooting` on a whole domain: find who said it, what each side
expected, and compare with what works.

**Where this lab fits.** This is the last lesson of the module "Active Directory on Samba", after the ten
labs of the `ad-domain` series, from `ad-domain-provision` to `ad-domain-sites`.

## Before you start

- The whole `ad-domain` series: the Active Directory (AD) domain `ad.harbor.test` on two Domain
  Controllers (DC), `dc1` and `dc2`, which replicate with each other; `srv1`, joined with `adcli` and
  signing people in through the System Security Services Daemon (SSSD); `fs1`, the file server, joined
  with `net ads join` and using `winbind`; and `ws1`, the admin workstation.
- `ad-reading-dns`: how a member finds a DC through the Domain Name System (DNS), with service records
  (SRV) such as `_ldap._tcp.ad.harbor.test`.
- `krb-troubleshooting`: the method this lab uses again: who said it, what each side expected, and
  compare with what works.

## Scenario

Harbor's domain has run for a week. Six tickets came in this morning:

1. **Ticket 1, alice:** "I have my ticket, `klist` shows it, but `ssh` to `srv1` just says
   `Permission denied`. Everyone I've asked says the same about `srv1` today."
2. **Ticket 2, bob (ops):** "I'm setting up `fs1` as the new file server. `net ads join` refuses every
   time, and I'm typing the administrator's password right. The domain is fine for everyone else."
3. **Ticket 3, carol (help desk):** "frank started today. I made his account on `dc1` this morning, and
   `dc1` shows him. But `dc2` says there's no user called frank."
4. **Ticket 4, alice:** "`srv2`, the build server, came back from maintenance over the weekend. My
   ticket gets me into `srv1`, but `srv2` just says `Permission denied`."
5. **Ticket 5, alice:** "Same with `srv3`, the backup server: `Permission denied` with my ticket. Nobody
   has touched `srv3` for weeks, as far as I know."
6. **Ticket 6, bob (ops):** "Since this morning I can't get a ticket at all, and I'm sure of my password,
   `Bob-2026`."

Each ticket has one cause, on one machine. Find it, fix it there, and change nothing wider than the ticket
needs: no new DNS records, no lowered security settings, and both DCs keep their roles.

| Node | Role | Address |
|---|---|---|
| `dc1` | the first DC: the Lightweight Directory Access Protocol (LDAP), the Kerberos Key Distribution Center (KDC), and DNS for `ad.harbor.test` | 10.40.0.11 |
| `dc2` | the second DC, with the same services, replicating with `dc1` | 10.40.0.12 |
| `ns1` | the office's other name server, for the public names in `harbor.test` (BIND) | 10.40.0.2 |
| `srv1` | the Linux server alice signs in to with Secure Shell (SSH), a member through SSSD | 10.40.0.21 |
| `fs1` | the new file server, Samba as a member, not yet joined | 10.40.0.22 |
| `srv2` | the build server, a Linux member through SSSD, like `srv1` | 10.40.0.23 |
| `srv3` | the backup server, a Linux member through SSSD, like `srv1` | 10.40.0.24 |
| `ws1` | the admin workstation, with `kinit`, `ssh`, `samba-tool`, `ldapsearch` and `smbclient` | 10.40.0.31 |

**Lab credentials** (lab-local test values): alice `Alice-2026`, bob `Bob-2026`, frank `Frank-2026`, the
domain's `administrator` `Harbor-Admin-2026`.

**Never set a clock in this lab.** The nodes are containers that share one real clock with the virtual
machine (VM) they run on: `date -s` or `timedatectl set-time` on any node would change the time of every
lab on that machine. If a node's programs ever see a different time from the others, find what makes
them see it, and fix that; the clock itself is right.

> **What's real here.** Samba 4.22 as the AD DCs and as `fs1`'s member server, `adcli` and SSSD on
> `srv1`, BIND on `ns1`, all Debian 13's own packages, set up as the `ad-domain` labs set them up. The
> tickets were planted when the lab started. This lab has no timeline view: it would show the answer.

## Concepts for this lab

No new mechanism here: a way of working with the ones the series taught.

### Who said it

An AD failure is reported by one of a few parties, each in its own place:

| Party | Takes part in | Where it reports |
|---|---|---|
| the member's resolver | turning names and services into addresses | `/etc/resolv.conf`, and what `host` and `getent hosts` answer on that machine |
| a DNS server | answering for `ad.harbor.test`, or not | the answer it gives: records, or `NXDOMAIN` |
| the member's own daemon, SSSD or `winbind` | finding a DC, keeping a cache of users | `id`, `getent passwd`, and its journal |
| a DC | LDAP, Kerberos, the join, replication | the error the client prints, and `samba-tool drs showrepl` |

The first question for every ticket is which of these refused, or never got asked.

### How a member finds a DC

A member doesn't know its DCs by heart. It asks DNS for the domain's SRV records, gets back DC names and
ports, then looks up each name's address, and connects (Request for Comments (RFC) 2782; `ad-reading-dns`).
SSSD does this on its own when `sssd.conf` names no server: "If no servers are specified, the back end
automatically uses service discovery" (sssd-ad(5)).

Each step has its own question to ask, on the machine that has the problem:

| Step | Ask with |
|---|---|
| which DNS servers does this machine ask? | `cat /etc/resolv.conf` (resolv.conf(5)) |
| what do they say about the domain's services? | `host -t SRV _ldap._tcp.ad.harbor.test` |
| what address does a DC's name have, in DNS? | `host dc1.ad.harbor.test` |
| what address does the system use for it? | `getent hosts dc1.ad.harbor.test`, which follows the `hosts:` line of `/etc/nsswitch.conf` (nsswitch.conf(5), getent(1)) |

`host` asks DNS and nothing else (host(1)). `getent hosts` asks the way programs on the machine do, and
`net` resolves DC names through the system's lookup as one of its methods (net(8), `--name-resolve`).
When the two give different answers, the difference itself is evidence.

Windows clients find DCs the same way, through their DC locator. Microsoft recommends DNS-based discovery
over the older kind based on NetBIOS, Windows' earlier naming system, as "more reliable and secure", and
from Windows Server 2025 the locator doesn't allow NetBIOS-style location by default ([Microsoft Learn, DC
locator](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator)). DNS is the
path every member in this lab uses.

### Compare with what works

Each ticket has a working twin: `ws1` gets alice a ticket while `srv1` won't let her in; the other members
are in the domain while `fs1` isn't; `dc1` shows frank while `dc2` doesn't. Run the same command on both
sides of the twin and read the outputs line by line. The first difference points at the layer to look in.

The tools and terms you will meet while comparing:

| Word | Means here |
|---|---|
| `sssctl domain-status` | SSSD's own view: online or offline, and which servers it found (sssctl(8)); it needs SSSD's InfoPipe responder, `ifp`, in `services` |
| `net ads join -d 3` | the join, printing each step it takes at debug level 3 (net(8)) |
| `samba-tool drs showrepl` | a DC's replication status: for each partner and naming context, the last attempt and its result (samba-tool(8)) |
| `klist -k` | the keys in a keytab, each with its key version number (KVNO) (klist(1)) |
| `kvno PRINCIPAL` | gets a service ticket and prints the KVNO of the key the KDC used for it (kvno(1)) |
| `date -u` | the time a machine's programs see, in Coordinated Universal Time (UTC) |

## Part 1 — Ticket 1: alice and srv1

### Where it can stop

```show
title: "Where alice's sign-in to srv1 can stop"
text: "Step through what srv1 needs before it can let a domain user in, who answers each step, and how to read it."
simplifies: "The Kerberos exchanges are one step; the TGS exchange and sshd's GSSAPI check are left out."
scene:
  type: table
  from: "ad-troubleshooting, alice on ws1 and SSSD on srv1"
tables:
  "the path":
    columns: [step, answered by, read it with, compare]
    rows: []
simulate:
  - caption: "alice's TGT: the AS exchange between ws1 and a DC. klist on ws1 shows it, so this step worked."
    tables: {"the path": {set: [[1 TGT, "a DC (KDC)", "klist on ws1", "-"]]}}
    mark: {"the path": {1 TGT: ok}}
  - caption: "sshd on srv1 must turn alice@ad.harbor.test into an account. It asks SSSD, and SSSD asks a DC, or its cache."
    tables: {"the path": {set: [[2 account, "SSSD on srv1", "id alice@ad.harbor.test", "-"]]}}
    mark: {"the path": {2 account: warn}}
  - caption: "To ask a DC, SSSD must find one: the SRV records, from the DNS servers srv1 asks."
    tables: {"the path": {set: [[3 find a DC, "srv1's DNS servers", "resolv.conf, host -t SRV", "ws1, the same commands"]]}}
  - caption: "Then a DC answers SSSD's LDAP and Kerberos questions about alice."
    tables: {"the path": {set: [[4 the DC, "dc1 or dc2", "SSSD's journal on srv1", "-"]]}}
  - caption: "Read the steps in order on srv1. The first one whose answer differs from ws1's, the machine that works, is the layer to look in."
```

### Work it

Reproduce it on `ws1`, as the check does (`-n` stops `ssh` reading the rest of the block):

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/t
kinit alice
ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes alice@ad.harbor.test@srv1.ad.harbor.test id
```

- `kinit` asks for alice's password, `Alice-2026`. `KRB5CCNAME` keeps this test's tickets in their own cache.
- `alice@ad.harbor.test@srv1...`: the user name is `alice@ad.harbor.test`, as SSSD names domain users
  with `use_fully_qualified_names`, then `@` and the host. `BatchMode=yes` forbids a password prompt, so
  a password can't hide a failed ticket sign-in (ssh_config(5)).

```text
alice@ad.harbor.test@srv1.ad.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

`srv1` offers `gssapi-with-mic`, so `sshd` is willing to take a ticket. Now ask `srv1` about alice:

```bash on:srv1
id alice@ad.harbor.test
sssctl domain-status ad.harbor.test
journalctl -u sssd --no-pager | tail -5
```

```text
id: ‘alice@ad.harbor.test’: no such user
InfoPipe operation failed. Check that SSSD is running and the InfoPipe responder is enabled. Make sure 'ifp' is listed in the 'services' option in sssd.conf.Unable to get online status
...
Dec 24 04:07:31 srv1 sssd_be[357]: Backend is offline
```

`srv1` doesn't know alice at all, so `sshd` has no account to let her into, whatever her ticket says.
`sssctl` can't answer here, because `srv1`'s `sssd.conf` doesn't list `ifp`; the journal says what it
would have: SSSD's back end, the part that talks to the DCs, is offline. In offline mode SSSD answers
from its cache, and tries the network again every 30 seconds (sssd-ad(5)).

**Predict.** SSSD says it is offline, but `ws1` reaches the DCs. Which step of the card does SSSD take
before it ever speaks to a DC, and on which machine would that step's answer come from?

**Task 1.** Let alice sign in to `srv1` with her ticket. Walk the card's path on `srv1`, then on `ws1`,
with the same commands, and compare line by line:

```bash on:srv1
cat /etc/resolv.conf
host -t SRV _ldap._tcp.ad.harbor.test
```

```bash on:ws1
cat /etc/resolv.conf
host -t SRV _ldap._tcp.ad.harbor.test
```

When `ad-domain-join-linux` was built, `srv1` answered that SRV question like this:

```text
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

That was before `dc2` existed; today a working member lists both DCs. The two outputs are yours to compare.
Fix the cause on `srv1`, the machine that has it, and leave the zones on every name server as they are.
Then restart SSSD, so it looks for a DC at once instead of at its next retry, and wait until
`id alice@ad.harbor.test` on `srv1` knows her.

### What happened

When the `ssh` command above prints alice's `id` with no password prompt, the ticket is closed. Say which
step of the card first gave a different answer on `srv1` than on `ws1`, and why alice's ticket was never
the problem.

## Part 2 — Ticket 2: fs1 won't join

### Where it can stop

```show
title: "What net ads join does before it creates an account"
text: "Step through the join's first steps, where each takes its answer from, and what to compare."
simplifies: "The Kerberos sign-in as administrator and the account's creation are one step; NetBIOS name lookups are left out."
scene:
  type: table
  from: "ad-troubleshooting, net ads join on fs1"
tables:
  "the join":
    columns: [step, takes its answer from, read it with, compare]
    rows: []
simulate:
  - caption: "net ads join needs a DC for the realm AD.HARBOR.TEST. It finds DC names through DNS, as every member does."
    tables: {"the join": {set: [[1 DC names, "fs1's DNS servers", "host -t SRV _ldap._tcp…", "-"]]}}
  - caption: "It turns a DC's name into an address. net uses the system's own lookup among its methods (net(8))."
    tables: {"the join": {set: [[2 address, "the system's lookup", "getent hosts dc1…", "host dc1… (DNS only)"]]}}
  - caption: "It connects to that address, on SMB port 445 first, then 139. net ads join -d 3 prints each address it tries."
    tables: {"the join": {set: [[3 connect, "the address from step 2", "net ads join -d 3", "the address in DNS"]]}}
  - caption: "Only after that does the DC get the administrator's password and create the machine account."
    tables: {"the join": {set: [[4 join, "a DC", "Join is OK", "-"]]}}
  - caption: "An error about reaching the DC stops at step 3, before any password was checked. Compare the address it tried with each source of addresses on fs1."
```

### Work it

On `fs1`, try the join as bob did:

```bash on:fs1
net ads join -U administrator
```

- `-U administrator`: join as the domain's administrator; `net` asks for the password,
  `Harbor-Admin-2026` (net(8)).

```text
Failed to join domain: failed to lookup DC info for domain 'AD.HARBOR.TEST' over rpc: The remote system is not reachable by the transport.
```

"Not reachable by the transport": `net` never got as far as a DC that could read the password. bob's
password isn't the layer to look in. The question is where `net` tried to go.

**Predict.** `net` found the domain's name, and then tried to reach a DC. Which two things does it need
to know about that DC, and where on `fs1` could each come from?

**Task 2.** Join `fs1` to the domain, so `winbind` knows the domain's users. First, see each address the
join tries, and compare it with each source of addresses on `fs1`:

```bash on:fs1
net ads join -d 3 -U administrator 2>&1 | grep -i -E "connecting to|dc_address"
host dc1.ad.harbor.test
getent hosts dc1.ad.harbor.test
grep '^hosts:' /etc/nsswitch.conf
```

- `-d 3` raises `net`'s debug level so it prints its steps (net(8)); `grep` keeps the lines that name
  an address.
- `host` asks DNS only; `getent hosts` asks the way programs on `fs1` do, in the order of the `hosts:`
  line (nsswitch.conf(5)).

The outputs are yours to compare: which address the join used, which one DNS gives for the same name,
and which source on `fs1` the join's address came from. Fix the cause on `fs1`. `net` keeps a cache of
what it has looked up; `net cache flush` empties it (net(8)). Then join, start `winbind` and `smbd` as
`ad-domain-file-share` did, and check:

```bash on:fs1
net ads testjoin
getent passwd 'HARBOR\alice'
```

When `ad-domain-file-share` was built, a joined `fs1` printed:

```text
Join is OK
HARBOR\alice:*:11107:10513::/home/alice:/bin/bash
```

### What happened

When `net ads testjoin` says `Join is OK` and `getent` knows `HARBOR\alice`, the ticket is closed. Say
which address the join first tried, and which of the sources you compared gave it.

## Part 3 — Ticket 3: frank on dc2

### Where it can stop

```show
title: "How a new user reaches the other DC"
text: "Step through a change made on dc1 and how dc2 comes to hold it, and where each DC reports."
simplifies: "Only the domain naming context is shown; the schema, configuration and DNS partitions replicate the same way."
scene:
  type: ladder
  from: "ad-troubleshooting, samba-tool on dc1 and dc2"
  parties: [{dc1: "dc1 (Samba AD DC)"}, {dc2: "dc2 (Samba AD DC)"}]
simulate:
  - caption: "carol creates frank on dc1. dc1 writes him into its own copy of the directory: samba-tool user show frank on dc1 finds him."
    mark: {dc1: {text: "frank: yes", tone: ok}}
  - caption: "dc2 has an inbound connection from dc1: replication to a DC is set up on the receiving side (Microsoft Learn, replication concepts). dc2 asks dc1 for changes."
    send: [{from: dc2, to: dc1, label: "get changes, DC=ad,DC=harbor,DC=test"}]
  - caption: "dc1's answer decides it: changes, or an error with a result code."
    send: [{from: dc1, to: dc2, label: "changes, or an error"}]
  - caption: "dc2 records the attempt in its inbound neighbors: the time, and was successful or failed, with the result code. That is where dc2 says what happened."
    mark: {dc2: {text: "frank: ?", tone: warn}}
  - caption: "So read both sides: dc2's inbound view says what dc2 got back; dc1's settings say what dc1 was willing to give."
```

### Work it

On `dc2`, look for frank, and at the replication summary:

```bash on:dc2
samba-tool user show frank
samba-tool drs showrepl --summary
```

```text
ERROR: Failed to get password for user 'frank': Unable to find user "frank"
There are failing connections
Failing inbound connection:
...
```

frank isn't in `dc2`'s copy of the directory, and `dc2` reports failing inbound connections: the pulls
from `dc1`. When `ad-domain-second-dc` was built, a healthy inbound line looked like this:

```text
DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC1 via RPC
		DSA object GUID: ab498a4c-5e8b-4916-ab0b-2316f0636d02
		Last attempt @ Thu Dec 24 03:53:31 2026 UTC was successful
		0 consecutive failure(s).
		Last success @ Thu Dec 24 03:53:31 2026 UTC
```

**Predict.** A pull from `dc1` fails. Is the reason more likely to be written on the side that asked, or
the side that answered, and where would you read each?

**Task 3.** Get frank, created on `dc1`, into `dc2`'s database, by replication: an account you make on
`dc2` by hand would be a different frank, with its own object globally unique identifier (GUID). Read the full inbound section on
`dc2`: the `Last attempt` line of each failing connection ends with a result code and its name. Then
compare both DCs' views:

```bash on:dc2
samba-tool drs showrepl
```

```bash on:dc1
samba-tool drs showrepl --summary
samba-tool drs showrepl
```

- `showrepl` without `--summary` prints every partner and naming context, healthy or not, and, at the
  top, the DC's own settings (samba-tool(8)).
- Look the result code up: Samba prints the Windows error names, and Microsoft lists each `ERROR_DS_DRA_*` code, the same
  numbers, with its meaning (Microsoft Learn,
  System Error Codes). It says which side refused, and what to ask that side about.

The outputs are yours to compare. Change only what the comparison points at, on the machine that has it,
and leave both DCs' roles as they are. Then you need not wait for the next scheduled pull: on `dc1`, ask
for one now, and check on `dc2`:

```bash on:dc1
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator
```

```bash on:dc2
samba-tool user show frank
```

- `drs replicate DESTINATION SOURCE NC`: the destination DC pulls the naming context from the source
  (samba-tool(8)). `-U administrator` asks for its password.

### What happened

When `samba-tool user show frank` on `dc2` finds the same account as on `dc1`, the ticket is closed;
`showrepl --summary` on `dc2` turns `[ALL GOOD]` once every partition has pulled again. Say which side wrote down the
failure, and which comparison showed you where to make the change.

## Part 4 — Ticket 4: srv2 refuses tickets

### Where it can stop

```show
title: "What a member needs to accept alice's ticket"
text: "Step through what srv2 needs from the domain before sshd can take a ticket, and which pairs of values to compare."
simplifies: "SSSD's own sign-in to the DC and sshd's check of the ticket are each one step."
scene:
  type: table
  from: "ad-troubleshooting, a member such as srv1, srv2 or srv3"
tables:
  "a member's side":
    columns: [needs, compare, with]
    rows: []
simulate:
  - caption: "SSSD signs in to a DC as the machine, SRV2$, with the key in /etc/krb5.keytab, to read users and groups."
    tables: {"a member's side": {set: [[1 machine sign-in, "SSSD's journal on srv2", "the same on srv1"]]}}
  - caption: "alice's service ticket for host/srv2 is encrypted by the KDC with the key it holds for SRV2$. kvno on ws1 prints that key's version number."
    tables: {"a member's side": {set: [[2 the KDC's key, "kvno host/srv2… on ws1", "-"]]}}
  - caption: "sshd on srv2 must open the ticket with a key from its keytab, of the same version. klist -k on srv2 lists the versions it has."
    tables: {"a member's side": {set: [[3 the server's key, "klist -k on srv2", "the version from step 2"]]}}
  - caption: "And the ticket's time must agree with the server's clock, within the allowed skew."
    tables: {"a member's side": {set: [[4 the time, "date -u on srv2", "date -u on a DC"]]}}
  - caption: "Compare each pair. The first that differs, on the failing member but not on srv1, is the layer to look in."
```

### Work it

Reproduce it on `ws1`, and compare with `srv1`, which works:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/t
kinit alice
ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes alice@ad.harbor.test@srv2.ad.harbor.test id
ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes alice@ad.harbor.test@srv1.ad.harbor.test id
```

**Predict.** `srv1` lets alice in and `srv2` doesn't, with the same ticket cache. Which of the card's
pairs of values can differ between the two servers?

**Task 4.** Let alice sign in to `srv2` with her ticket. Walk the card's steps on `srv2` and on `srv1`
with the same commands, and compare:

```bash on:srv2
id alice@ad.harbor.test
journalctl -u sssd --no-pager | tail -5
klist -k /etc/krb5.keytab | grep -i host/
date -u
```

```bash on:ws1
kvno host/srv2.ad.harbor.test host/srv1.ad.harbor.test
```

- `klist -k FILE` lists each key in the keytab with its KVNO (klist(1)); `grep -i host/` keeps the host
  principal.
- `kvno` asks the KDC for a ticket to each principal and prints the KVNO of the key it used (kvno(1)).
  It uses alice's ticket from the block above.
- `journalctl -u sssd` is SSSD's journal: what it said when it last tried the DC.

The outputs are yours to compare. Fix the cause on `srv2`, the machine that has it, with the tool that
joined it (`ad-domain-join-linux`, adcli(8)); then restart SSSD and wait until `id alice@ad.harbor.test`
on `srv2` knows her.

### What happened

When `ssh` to `srv2` prints alice's `id` with no password prompt, the ticket is closed. Say which pair of
values first differed, and what on the DC's side had changed while the server's side had not.

## Part 5 — Ticket 5: srv3 refuses tickets too

### Where it can stop

The card of Part 4 holds for `srv3` as well: the same four steps, the same pairs of values to compare.
`srv3` is a different machine, and its fault need not be `srv2`'s.

```show
title: "Two members, one symptom"
text: "Step through comparing srv3 with srv1, layer by layer, as the method of Part 4 does."
simplifies: "Each layer is one row; the commands are those of Part 4."
scene:
  type: table
  from: "ad-troubleshooting, srv1 and srv3"
tables:
  "srv3 against srv1":
    columns: [layer, srv1, srv3]
    rows:
      - [DNS, "SRV records: yes", "?"]
      - [SSSD, "online, knows alice", "?"]
      - [keys, "keytab KVNO = the KDC's", "?"]
      - [time, "date -u = the DC's", "?"]
simulate:
  - caption: "srv1 works: every layer agrees with the domain. That is the column to compare against."
    mark: {"srv3 against srv1": {DNS: ok, SSSD: ok, keys: ok, time: ok}}
  - caption: "Run the same commands on srv3, one layer at a time, and fill in its column."
  - caption: "The first layer where srv3 differs from srv1 is the one to look in. Fix only that, on srv3."
```

### Work it

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/t
kinit alice
ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes alice@ad.harbor.test@srv3.ad.harbor.test id
```

**Predict.** On a member whose SSSD knows alice and whose keytab matches the KDC, what could still make
`sshd` refuse her ticket?

**Task 5.** Let alice sign in to `srv3` with her ticket. Use Part 4's commands on `srv3`, and compare
with `srv1` and with a DC:

```bash on:srv3
id alice@ad.harbor.test
journalctl -u sssd --no-pager | tail -5
journalctl -u ssh --no-pager | tail -5
klist -k /etc/krb5.keytab | grep -i host/
date -u
```

```bash on:dc1
date -u
```

The outputs are yours to compare. Fix the cause on `srv3`, the machine that has it, then restart the
services that read it, `sssd` and `ssh`, so they start with the fix.

### What happened

When `ssh` to `srv3` prints alice's `id`, the ticket is closed. Say which layer differed, and how you
found the cause on `srv3`.

## Part 6 — Ticket 6: bob gets no ticket

### Where it can stop

```show
title: "What the KDC checks before it gives bob a ticket"
text: "Step through the KDC's checks on an account at sign-in, and where each one is written."
simplifies: "Only the account checks are shown; the encryption types and the pre-authentication exchange are left out."
scene:
  type: table
  from: "ad-troubleshooting, kinit bob on ws1, samba-tool user show on each DC"
tables:
  "bob's account":
    columns: [check, written in]
    rows: []
simulate:
  - caption: "kinit bob: the KDC answers with a ticket, or with an error that names the reason (RFC 4120 §7.5.9)."
  - caption: "Does the account exist, and is it enabled? userAccountControl."
    tables: {"bob's account": {set: [[exists and enabled, userAccountControl]]}}
  - caption: "Has it expired? accountExpires."
    tables: {"bob's account": {set: [[not expired, accountExpires]]}}
  - caption: "Is it locked out? lockoutTime, and badPwdCount, which each DC keeps on its own."
    tables: {"bob's account": {set: [[not locked out, "lockoutTime, badPwdCount"]]}}
  - caption: "Is the password right? If every check above passes, a wrong password is the last reason left."
    tables: {"bob's account": {set: [[the password, "-"]]}}
  - caption: "Read the KDC's error first, then the attribute it points to, on each DC."
```

### Work it

On `ws1`, ask each KDC in turn, with a `krb5.conf` that names one KDC:

```bash on:ws1
for ip in 10.40.0.11 10.40.0.12; do
  printf '[libdefaults]\n default_realm = AD.HARBOR.TEST\n[realms]\n AD.HARBOR.TEST = {\n  kdc = %s\n }\n' $ip > /tmp/k.conf
  echo "== KDC $ip"
  echo Bob-2026 | KRB5_CONFIG=/tmp/k.conf kinit -c FILE:/tmp/bob bob
done
```

- `[realms] AD.HARBOR.TEST = { kdc = ADDRESS }` sends the request to one KDC, not to whichever DNS lists
  first (krb5.conf(5)).
- `echo Bob-2026 |` gives `kinit` the password on its input.

**Predict.** bob's password is right. Name two account attributes that could still make a KDC refuse him.

**Task 6.** Let bob get a ticket from each DC. Look up the error `kinit` printed (RFC 4120 §7.5.9; Massachusetts Institute of Technology (MIT)
Kerberos, krb5 error codes), then read bob's account on each DC:

```bash on:dc1
samba-tool user show bob --attributes=userAccountControl,accountExpires,lockoutTime,badPwdCount
samba-tool domain passwordsettings show
```

```bash on:dc2
samba-tool user show bob --attributes=userAccountControl,accountExpires,lockoutTime,badPwdCount
```

- `badPwdCount` is kept by each DC on its own and isn't replicated; that is why you read both
  (Microsoft Learn, Bad-Pwd-Count attribute).
- `passwordsettings show` prints the domain's policy, lockout settings included (samba-tool(8)).

The outputs are yours to compare. Fix it on the DCs that need it, with `samba-tool`, without changing
the domain's policy, and run the `kinit` loop again.

### What happened

When both KDCs give bob a ticket, the ticket is closed. Say which attribute the KDC's error pointed to,
and what bob, or something set up with his old password, should change so it doesn't happen again.

## Summary

- An AD failure is reported by one of a few parties: the member's resolver, a DNS server, the member's own
  daemon or a DC. The first question is which of them refused, or never got asked.
- A member finds its DCs in steps: which DNS servers it asks, what they say about the domain's services, and
  what address each DC's name has. Each step has its own command.
- Ask each question on the machine that has the problem, since another machine may get another answer.
- A tool that asks DNS only and a lookup made the way programs do can give different answers. The difference
  itself is evidence.
- Every ticket has a working twin. Run the same command on both sides, read the outputs line by line, and
  let the first difference point at the layer to look in.
- SSSD's own status, the join's debug output and a DC's replication report each show one party's view of
  what happened.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SRV record | a DNS record that gives the name and port of a server for a service, such as a DC | How a member finds a DC |
| Service discovery | finding the domain's servers through DNS when the configuration names none | How a member finds a DC |
| DC locator | the way Windows clients find a DC, by DNS | How a member finds a DC |
| Resolver | the part of a member that turns names and services into addresses | Who said it |
| Member's daemon | SSSD or winbind, which finds a DC and keeps a cache of users | Who said it |
| Replication status | for each partner and naming context, the last attempt and its result | Compare with what works |
| Working twin | the machine or account beside the broken one that does work, run through the same commands | Compare with what works |

## Verify

```console
labctl check ad-troubleshooting
```

## Security lens

- **Fix the machine that has the fault.** Each ticket here could be made to go away with a wider change:
  a record on another name server, a security setting loosened. That hides the next fault of the same kind.
- **Where a member finds its DCs decides who it talks to.** Name lookups and SRV answers are part of
  the domain's security: protect every machine's name settings, and the zones, as you protect the DCs.
- **Replication is security too.** A password change, a disabled account or a group removal made on one DC
  takes effect on the others only once it has replicated. Watch `showrepl --summary` on every DC.
- **Logs are the audit trail.** SSSD's journal, `net`'s debug output and `showrepl` say who was asked and
  what they said; read them before you change anything, and record what you changed.

## Further consideration

1. Ticket 1 hit everyone on `srv1`, ticket 2 one machine being set up, ticket 3 one account, ticket 6
   one person. What does the
   number of people a fault affects tell you, before you read any log, about where to look first?
2. For Ticket 3, how long could the fault have gone unnoticed if nobody had created a user that day? What
   would you run every morning to see it sooner?
3. Which of the six tickets would have shown up in the check a member's own `adcli testjoin` or
   `net ads testjoin` makes, and which would not?

## Reference

- [Locating Active Directory domain controllers (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator):
  DNS-based and NetBIOS-based discovery, Microsoft's recommendation, the Windows Server 2025 default
- [RFC 4120: Kerberos V5](https://www.rfc-editor.org/rfc/rfc4120.html): §7.5.9, the error codes
- [klist(1)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html): `-k`, key
  version numbers
- [kvno(1)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kvno.html)
- [krb5.conf(5)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `[realms]`, `kdc`, `clockskew`
- [adcli(8)](https://manpages.debian.org/trixie/adcli.8.en.html): `join`, `testjoin`
- [Microsoft Learn: Bad-Pwd-Count attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-badpwdcount):
  kept on each DC, not replicated
- [Microsoft Learn: System Error Codes](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--8200-8999-):
  the `ERROR_DS_DRA_*` codes

- [RFC 2782: A DNS RR for specifying the location of services (DNS SRV)](https://www.rfc-editor.org/rfc/rfc2782.html)
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): `ad_server` and service
  discovery, offline mode and its 30-second retry
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `services`,
  `use_fully_qualified_names`
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `domain-status`
- [net(8)](https://www.samba.org/samba/docs/4.22/man-html/net.8.html): `ads join`, `ads testjoin`,
  `cache flush`, `-d`, `-U`, `--name-resolve`
- [samba-tool(8)](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html): `drs showrepl`,
  `drs options`, `drs replicate`, `user show`
- [Active Directory replication concepts (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts):
  connection objects, inbound replication on the destination DC
- [resolv.conf(5)](https://manpages.debian.org/trixie/manpages/resolv.conf.5.en.html)
- [nsswitch.conf(5)](https://manpages.debian.org/trixie/manpages/nsswitch.conf.5.en.html): the `hosts:` line
- [getent(1)](https://manpages.debian.org/trixie/manpages/getent.1.en.html)
- [host(1)](https://manpages.debian.org/trixie/bind9-host/host.1.en.html)
- [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html):
  `GSSAPIAuthentication`, `BatchMode`

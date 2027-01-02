# Kerberos troubleshooting

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and the `krb-tickets` labs built Harbor's
realm one service at a time. This lab practices a way of working, not a new mechanism. Every sign-in has
three parties, and the exchanges are separate: the Authentication Service (AS) and Ticket-Granting Service
(TGS) exchanges run between the client and the Key Distribution Center (KDC), and the Application (AP)
exchange between the client and the server, which checks a ticket with its own key and doesn't ask the KDC
(Request for Comments (RFC) 4120 §3.1–§3.3). So the first question for any failed sign-in is which of the
three parties refused.

**Where this lab fits.** This is the last lab of the Kerberos module, `id-kerberos`, after the
`krb-tickets` series that ends with `krb-tickets-crossrealm`. It uses the same office network.

## Before you start

- `krb-tickets-keys`, and the whole `krb-tickets` series before it: the realm `HARBOR.TEST` on `kdc1`,
  `srv1`'s host principal and keytab for Secure Shell (SSH), `web1`'s `HTTP` principal for the intranet,
  how the client builds a service name from the Domain Name System (DNS), and key version numbers (kvno).
- `krb-primer`: the three exchanges, Authentication Service (AS), Ticket-Granting Service (TGS) and the
  Application (AP) exchange between client and service, and which party takes part in each.

## Scenario

Harbor's realm has been running for a month. Four tickets came in this morning:

1. **Ticket 1, alice:** "I have my ticket-granting ticket (TGT), `klist` shows it, but `ssh srv1.harbor.test` won't let me in
   with it. Everyone else says the same about `srv1` since yesterday."
2. **Ticket 2, alice:** "The intranet on `web1` keeps answering `401` from `curl --negotiate`, and my
   browser keeps asking for a password. It used to just greet me."
3. **Ticket 3, bob:** "`kinit` won't give me a ticket at all. My password is right; I typed it carefully."
4. **Ticket 4, the web team:** "On `web1` itself, `kinit alice` fails, so we can't get a ticket to run `kadmin`
   or test anything from there. From `ws1` the same `kinit` works."

Each ticket has one cause. Find it, fix it, and open nothing wider than the ticket needs: every machine
keeps the office's `krb5.conf`, `srv1` and `web1` keep accepting only tickets for their own names, every
principal keeps its password and pre-authentication, and `kdc1` keeps everything else it enforces.

| Node | Role | Address |
|---|---|---|
| `kdc1` | the Key Distribution Center (KDC) for `HARBOR.TEST`, and `kadmind` | 10.30.0.11 (`kdc1.harbor.test`) |
| `ns1` | the office's DNS server, forward and reverse zones, and its time server | 10.30.0.2 |
| `srv1` | the application server alice and bob sign in to with SSH | 10.30.0.21 |
| `web1` | the intranet, Apache with `mod_auth_gssapi` | 10.30.0.22 |
| `ws1` | alice's workstation, with `kinit`, `klist`, `kvno`, `ssh` and `curl` | 10.30.0.31 |

**Lab credentials** (lab-local test values): alice `Alice-2026`, bob `Bob-2026`, the administrator
principal `alice/admin` `Admin-2026`. On `kdc1` itself, `kadmin.local` needs no password.

> **What's real here.** The Massachusetts Institute of Technology (MIT) Kerberos, OpenSSH, BIND, Apache
> and `mod_auth_gssapi` are Debian's own packages, configured as the `krb-tickets` labs configured them.
> The tickets were planted when the lab started. This lab has no timeline view: it would show the answer.

## Concepts for this lab

No new mechanism here: a way of working with the ones the series taught.

### Who said it

Three parties take part in a sign-in, and the exchanges are separate: the AS and TGS exchanges run between
the client and the KDC, and the AP exchange runs between the client and the application server. A server checks
a ticket with its own key and does not ask the KDC (Request for Comments (RFC) 4120 §3.1–§3.3).

So a failure is reported by one of the three parties, in its own place:

| Party | Takes part in | Where it reports |
|---|---|---|
| the KDC, `kdc1` | the AS exchange (`kinit`), the TGS exchange (a service ticket) | the error the client prints, and `journalctl -u krb5-kdc` on `kdc1` |
| the client, `ws1` | builds the service name, asks for tickets, keeps the cache | its own error message, `klist`, `kvno` |
| the service, `srv1` or `web1` | the AP exchange: opens the ticket with its keytab | its reply to the client, and its own log |

The first question for every ticket is which of the three refused. If the KDC journal shows `ISSUE` for
the ticket in question, the KDC is done: look past it, at the service. If the KDC refused, the journal
line says what it was asked for, and what it didn't like.

### What each side expected

Once you know who refused, ask what that party was looking for, and compare it with what the other side
holds. The client's screen shows only what the refusing party chose to send back, so read the refusing side's
own record, then compare both sides directly:

| The refusing side expected | Compare | With |
|---|---|---|
| a ticket it can open with a key it holds (RFC 4120 §3.2.3) | the kvno in a fresh ticket, from `kvno SERVICE` on `ws1` | the kvno in the service's keytab, `klist -k` on the server |
| a service principal that exists (RFC 4120 §3.3.3) | the name typed, its forward and reverse DNS answers | the principal the KDC journal says was asked for, and the one the service's keytab holds |
| a client principal it may issue for (RFC 4120 §3.1.3) | `getprinc` of the principal that fails | `getprinc` of one that works, line by line |

### Compare with what works

Each ticket has a working twin: alice's TGT works while her SSH doesn't; `ssh` and `curl` run from the
same cache; alice can `kinit` and bob can't. Run the same command on both sides of the twin and read the
outputs line by line. The first difference points at the layer to look in.

| Word | Means here |
|---|---|
| `kvno SERVICE` | ask the KDC for a ticket for that principal, and print the key version number it came with (MIT kvno docs) |
| `klist -k -t` | read a keytab: each entry's kvno, the time it was written, and its principal (MIT klist docs) |
| `getprinc` | print a principal's entry in the KDC's database: its dates, ticket lifetimes, and keys with their kvno (MIT kadmin docs) |
| `KRB5_TRACE` | an environment variable that makes MIT's tools print each step they take, such as `env KRB5_TRACE=/dev/stdout kinit` (MIT Kerberos troubleshooting docs) |

## Part 1 — Ticket 1: SSH to srv1

### Where it can stop

```show
title: "Where alice's ticket sign-in to srv1 can stop"
text: "Step through the three exchanges of an SSH sign-in, who answers each, and where each leaves evidence."
simplifies: "The SSH messages around the GSS-API token are left out."
scene:
  type: table
  from: "krb-troubleshooting, MIT Kerberos and OpenSSH on ws1, kdc1 and srv1"
tables:
  "who said it":
    columns: [step, answered by, evidence]
    rows: []
simulate:
  - caption: "kinit: the AS exchange with kdc1. alice's klist shows krbtgt/HARBOR.TEST, so this step worked."
    tables: {"who said it": {set: [[1 TGT, "kdc1 (AS)", "klist: krbtgt/HARBOR.TEST"]]}}
    mark: {"who said it": {1 TGT: ok}}
  - caption: "The TGS exchange: alice asks kdc1 for host/srv1.harbor.test. The KDC journal says whether it issued one, and kvno prints what the ticket carries."
    tables: {"who said it": {set: [[2 service ticket, "kdc1 (TGS)", "journal: ISSUE or refusal"]]}}
    mark: {"who said it": {2 service ticket: ok}}
  - caption: "The AP exchange: srv1 opens the ticket and checks the authenticator (RFC 4120 §3.2.3). kdc1 isn't asked."
    tables: {"who said it": {set: [[3 sign-in, "srv1 (AP)", "ssh -v; srv1 journal"]]}}
  - caption: "Read each step's evidence in order. The first step with no sign that it worked is the party to question: what did it need, and what does it hold?"
```

### Work it

Reproduce it as alice on `ws1`. The first time, `ssh` asks whether to trust `srv1`'s host key: answer
`yes`. If it then asks for a password, press Ctrl-C: alice has no password on `srv1`, so a password
prompt means the ticket wasn't accepted. (`-n` stops `ssh` reading the rest of the block.)

```bash on:ws1
su - alice
kinit alice
ssh -n srv1.harbor.test id
klist
kvno host/srv1.harbor.test
exit
```

- `kinit` asks `Password for alice@HARBOR.TEST:`; type `Alice-2026`.
- `kvno` gets a ticket for `host/srv1.harbor.test` and prints the key version number it came with.

Then read the KDC's side, and the server's:

```bash on:kdc1
journalctl -u krb5-kdc --since '-10 min' | grep 'host/srv1'
```

```bash on:srv1
journalctl -u ssh --since '-10 min' | tail -3
```

Read the three against the card. If `kdc1`'s line for `host/srv1.harbor.test` says `ISSUE`, the KDC knows
the principal and locked a ticket for it. If `srv1`'s journal has only `Connection closed ... [preauth]`, the
server turned the sign-in down and says no more than that. Then the ticket traveled from `kdc1` to `ws1` to
`srv1`, and only the last party turned it down.

**Predict.** The KDC issued a ticket, and `srv1` still turned alice away. What does `srv1` need in order to
open a ticket (RFC 4120 §3.2.3), and where would you look to see what it has?

**Task 1.** Let alice sign in to `srv1` with her ticket. Find what the party that refused needed, and
compare it with what it holds. Change only what's needed: no copies of keys between machines, and `sshd`'s
settings stay as they are. You have `kadmin -p alice/admin` on `srv1`, as in `krb-tickets-ssh`.

### What happened

When `ssh srv1.harbor.test id` as alice prints `uid=1000(alice)` without a password prompt, the ticket is
closed. Before moving on, say what you compared, which party each side of the comparison came from, and why
`kdc1`'s journal had nothing to complain about.

## Part 2 — Ticket 2: the intranet on web1

### Where it can stop

```show
title: "From the name typed to the principal asked for"
text: "Step through how curl turns a URL into a service principal, and where each step leaves evidence."
simplifies: "The 401 challenge and the SPNEGO wrapping are left out; only the name's path is shown."
scene:
  type: table
  from: "krb-troubleshooting, MIT Kerberos and curl on ws1, BIND on ns1, the KDC on kdc1"
tables:
  "the name's path":
    columns: [step, who answers, read it with, on this lab]
    rows: []
simulate:
  - caption: "The name typed: the host in the URL. curl hands it to the Kerberos library with the service HTTP."
    tables: {"the name's path": {set: [[1 typed, alice, the URL, web1.harbor.test]]}}
  - caption: "Forward lookup: by default, MIT Kerberos looks the name up in DNS before it builds the principal (krb5.conf, dns_canonicalize_hostname)."
    tables: {"the name's path": {set: [[2 forward, ns1, "host web1.harbor.test", 10.30.0.22]]}}
  - caption: "Reverse lookup: with rdns true, its default, the library also asks DNS who that address is, and uses the answer (krb5.conf, rdns)."
    tables: {"the name's path": {set: [[3 reverse, ns1, "host 10.30.0.22", "your turn"]]}}
  - caption: "The principal asked for: the TGS request, as the KDC journal records it. If the KDC has no such principal, it says Server not found."
    tables: {"the name's path": {set: [[4 asked for, kdc1, "journalctl -u krb5-kdc", "TGS_REQ … for HTTP/…"]]}}
  - caption: "What the service holds: the principal in web1's keytab. All four names should agree; the first step where they don't is the layer to look in."
    tables: {"the name's path": {set: [[5 held, web1, "klist -k on web1", "your turn"]]}}
```

### Work it

Reproduce it as alice on `ws1`, and read what her cache holds afterwards:

```bash on:ws1
su - alice
kinit alice
curl -s -i --negotiate -u : http://web1.harbor.test/intranet/ | head -5
klist
exit
```

- `--negotiate -u :` makes curl answer the server's Negotiate challenge with a ticket from alice's cache
  (curl(1)). `-i` prints the reply's headers; `head -5` keeps only those.

Read the reply's status and her cache. If the cache holds no ticket for any `HTTP/` principal, `curl` asked
for one and got none: it had nothing to answer the challenge with, and `web1` was never shown a ticket. Then
`web1` didn't refuse anything; the question is what `ws1` asked the KDC for.

```bash on:kdc1
journalctl -u krb5-kdc --since '-10 min' | grep 'HTTP/' | tail -1
```

The line is a `TGS_REQ` from `10.30.0.31` with a status word, `alice@HARBOR.TEST for` a service principal, and
the KDC's reason. Read the principal it names.


If the reason is `Server not found in Kerberos database`, the KDC refused in the TGS exchange: it has no principal by
the name it was asked for, KDC_ERR_S_PRINCIPAL_UNKNOWN (RFC 4120 §7.5.9). Compare that name with the one in the
Uniform Resource Locator (URL). If they differ, the client built the one it asked for: follow the card's path to see
where it came from.

**Predict.** If the principal asked for has another host name than the URL's, which lookups did the client
make between the two, and which machine answered them?

**Task 2.** Let the intranet greet alice by name again. Ask DNS each question on the card's path, from
`ws1`, and compare with what `web1` holds:

```bash on:ws1
host web1.harbor.test
host 10.30.0.22
```

```bash on:web1
klist -k /etc/apache2/http.keytab
```

`ws1`, the forward lookup:

```text
web1.harbor.test has address 10.30.0.22
```

The reverse lookup is yours to read. Fix the cause where it lives, not on the clients: every machine
keeps the office's `krb5.conf`. If you change a zone on `ns1`, raise its serial number and restart
`named`, and remember that `ns1` hands out its records with a time to live (TTL) of 300 seconds.

### What happened

When `curl -s --negotiate -u : http://web1.harbor.test/intranet/` as alice prints
`Signed in as alice@HARBOR.TEST`, the ticket is closed. Say which of the card's steps first gave a name
that didn't agree with the others, and why the KDC, not `web1`, was the party that refused.

## Part 3 — Ticket 3: bob's kinit

### Where it can stop

```show
title: "Reading the KDC's journal"
text: "Step through the words the KDC writes in its journal, the RFC 4120 errors behind them, and what to compare next."
simplifies: "Only the outcomes this lab's journal shows are listed; MIT logs others."
scene:
  type: table
  from: "krb-troubleshooting, journalctl -u krb5-kdc on kdc1; error codes from RFC 4120 §7.5.9"
tables:
  "the KDC's journal":
    columns: [journal says, RFC 4120 error, what it tells you, compare next]
    rows: []
simulate:
  - caption: "NEEDED_PREAUTH: the KDC's normal first answer to an AS request, since every principal here must pre-authenticate. The client then proves it knows the password."
    tables: {"the KDC's journal": {set: [[NEEDED_PREAUTH, "KDC_ERR_PREAUTH_REQUIRED (25)", "send proof of the password", "-"]]}}
    mark: {"the KDC's journal": {NEEDED_PREAUTH: ok}}
  - caption: "ISSUE: the KDC issued the ticket. If the sign-in still fails, the KDC is done: look at the client or the service."
    tables: {"the KDC's journal": {set: [[ISSUE, "-", "a ticket was issued", "the service's keytab"]]}}
    mark: {"the KDC's journal": {ISSUE: ok}}
  - caption: "LOOKING_UP_SERVER … Server not found: the service principal asked for isn't in the database."
    tables: {"the KDC's journal": {set: [[LOOKING_UP_SERVER, "KDC_ERR_S_PRINCIPAL_UNKNOWN (7)", "no such service principal", "the name typed and DNS"]]}}
    mark: {"the KDC's journal": {LOOKING_UP_SERVER: warn}}
  - caption: "A refusal of the client itself. RFC 4120 has several, such as KDC_ERR_C_PRINCIPAL_UNKNOWN (6), KDC_ERR_NAME_EXP (1), KDC_ERR_CLIENT_REVOKED (18) and KDC_ERR_KEY_EXPIRED (23); each is about the client's own entry in the database."
    tables: {"the KDC's journal": {set: [["a client refusal", "6, 1, 18, 23 …", "the client's own entry", "getprinc vs a working one"]]}}
    mark: {"the KDC's journal": {"a client refusal": warn}}
  - caption: "Where in the exchange a refusal comes matters too. One that comes before NEEDED_PREAUTH was made before any proof of the password was asked for."
```

### Work it

Reproduce it as bob on `ws1`, then compare with alice, who gets her TGT:

```bash on:ws1
su - bob -c 'kinit bob'
su - alice -c 'kinit alice'
```

Read what `kinit` printed for each, and whether each asked for a password at all. Then the KDC's side:

```bash on:kdc1
journalctl -u krb5-kdc --since '-10 min' | grep -E 'bob@|alice@'
```

alice's requests go `NEEDED_PREAUTH`, then `ISSUE`, as in the card. Find bob's lines, and the word after
`10.30.0.31:` on each. If his first request is refused at once, with no `NEEDED_PREAUTH` before it, the KDC
turned him down before it asked for any proof of his password: whatever bob typed was never checked, and his
password isn't the layer to look in. Then match the reason at the end of his line with the card.

**Predict.** `getprinc` prints a dozen lines about a principal. Which of them could make the KDC refuse a
client before it checks a password, and which of them would you expect to be the same for alice and bob?

**Task 3.** Let bob get a ticket on `ws1`. Compare his principal with alice's on `kdc1`, line by line:

```bash on:kdc1
kadmin.local -q "getprinc bob"
kadmin.local -q "getprinc alice"
```

The two outputs are yours to compare. Change only the attribute the comparison points at, and leave bob's
password, his pre-authentication and the realm's settings as they are. `Last modified` in the output says
who changed the principal last, and when: on a real realm, ask them why before you change it back.

### What happened

When `kinit bob` on `ws1` asks for bob's password and `Bob-2026` gets him a TGT, the ticket is closed. Say
how the KDC's journal told you whether the password was checked, and which line of `getprinc` differed.

## Part 4 — Ticket 4: kinit on web1

### Where it can stop

Before a client can be refused by the KDC, it must reach one. `kinit` finds the KDC's address from the
`kdc =` lines of its realm in `krb5.conf` (or DNS, if those are missing), then sends its request over User
Datagram Protocol (UDP) or Transmission Control Protocol (TCP) to port 88 (krb5.conf(5)). Setting
`KRB5_TRACE` to a file name, or `/dev/stdout`, makes any MIT program write each step it takes there (MIT,
Troubleshooting, trace logging). This is what `ws1`, which works, printed as root for `kinit alice`,
trimmed (the number in brackets is the process, the next the time):

```text
[374] 1798249112.489418: Getting initial credentials for alice@HARBOR.TEST
[374] 1798249112.489421: Sending unauthenticated request
[374] 1798249112.489422: Sending request (183 bytes) to HARBOR.TEST
[374] 1798249112.489423: Resolving hostname kdc1.harbor.test
[374] 1798249112.489424: Sending initial UDP request to dgram 10.30.0.11:88
[374] 1798249112.489425: Received answer (233 bytes) from dgram 10.30.0.11:88
[374] 1798249112.489427: Received error from KDC: -1765328359/Additional pre-authentication required
[374] 1798249112.489432: Selected etype info: etype aes256-cts, salt "HARBOR.TESTalice", params ""
[374] 1798249112.489439: Sending request (278 bytes) to HARBOR.TEST
[374] 1798249112.489441: Sending initial UDP request to dgram 10.30.0.11:88
[374] 1798249112.489442: Received answer (833 bytes) from dgram 10.30.0.11:88
[374] 1798249112.489448: Decrypted AS reply; session key is: aes256-cts/FACE
```

The first request goes out with no proof, the KDC asks for pre-authentication, and the second request gets
the reply. Each send names the address and port, and each answer the address it came from. The full trace
also has a line about the `pkinit` plug-in, which the lab's image doesn't install.

```show
title: "Before the KDC answers"
text: "Step through what a client needs before the KDC can say yes or no, and where each step leaves evidence."
simplifies: "DNS lookups of the KDC's name and the TCP fallback for large replies are folded into the steps."
scene:
  type: table
  from: "krb-troubleshooting, MIT Kerberos clients: KRB5_TRACE output and the KDC's journal"
tables:
  "reaching the KDC":
    columns: [step, evidence]
    rows: []
simulate:
  - caption: "The realm's kdc = line gives a name; DNS turns it into an address."
    tables: {"reaching the KDC": {set: [["which KDC", "trace: realm, host, address"]]}}
  - caption: "The request leaves for port 88: the trace names each address and port it sends to."
    tables: {"reaching the KDC": {set: [["sending", "trace: Sending … port 88"]]}}
  - caption: "A reply comes back, an error or a ticket. If none does, the trace says what happened to the request instead."
    tables: {"reaching the KDC": {set: [["reply", "trace: an answer, or not"]]}}
  - caption: "The KDC's journal is the other side. A request the KDC never received leaves no line there at all."
    tables: {"reaching the KDC": {set: [["on kdc1", "journal: AS_REQ line, or none"]]}}
    mark: {"reaching the KDC": {"on kdc1": warn}}
```

### Work it

Reproduce it on `web1`, with the trace on, into a cache of its own:

```bash on:web1
KRB5_TRACE=/dev/stdout KRB5CCNAME=FILE:/tmp/t4 kinit alice
```

Compare its steps with the ones above from `ws1`. Find the first line where the two differ, then look on
`kdc1` for a line from `web1`'s address, `10.30.0.22`:

```bash on:kdc1
journalctl -u krb5-kdc --since '-10 min' | grep 10.30.0.22
```

**Predict.** If `kdc1`'s journal has no line from `web1` at all, which of the parties in the card are left
to ask, and what could stand between two machines on the same local network?

**Task 4.** Let alice get a ticket on `web1`. Find what `web1`'s request met on the way, and on which
machine that lives. `web1` keeps the office's `krb5.conf`, and `kdc1` keeps everything else it enforces:
change only what stands between `web1` and the KDC.

### What happened

When `kinit alice` on `web1` asks for alice's password and `Alice-2026` gets her a TGT, the ticket is
closed. Say which trace line first differed from `ws1`'s, what `kdc1`'s journal had to say about `web1`,
and why that was evidence too.

## Summary

- A sign-in has three parties: the client, the KDC and the service. Each one takes part in different
  exchanges and reports a failure in its own place.
- The first question for any failure is which party refused. A ticket the KDC issued means the KDC is
  done, and the service is next to look at.
- A service checks a ticket with its own key and never asks the KDC, so the KDC's journal can't show what
  a service decided.
- The client's screen shows only what the refusing party chose to send back; the refusing side's own
  record says more.
- Once you know who refused, ask what it expected, and compare that with what the other side holds.
- Something that works is the best reference: run the same command on both and look for the first
  difference.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authentication Service (AS) exchange | the client and the KDC; it gets a TGT | Who said it |
| Ticket-Granting Service (TGS) exchange | the client and the KDC; it gets a service ticket | Who said it |
| Application (AP) exchange | the client and the service, which opens the ticket with its own key | Who said it |
| KDC journal | the KDC's own record of what it was asked for and what it answered | Who said it |
| Service principal | the Kerberos name of a service, which the client builds and asks the KDC for | What each side expected |
| Keytab | the file that holds a service's keys, each with its key version number | What each side expected |
| Key version number (kvno) | the number that says which version of a key a ticket was locked with | What each side expected |
| Working twin | a similar sign-in that works, to compare line by line with the one that fails | Compare with what works |
| Trace | a step-by-step record that MIT's client tools print when asked | Compare with what works |

## Verify

```console
labctl check krb-troubleshooting
```

## Security lens

- **Read before you change.** Each ticket in this lab could be made to go away with a wider change than it
  needs. Turning off a check hides the next fault of the same kind and opens the door for someone else: keep
  pre-authentication on every principal, and `sshd`'s strict acceptor check on.
- **A keytab is a password.** MIT calls it "analogous to a user's password" (MIT application servers docs).
  Make a server's keys on the server, with `kadmin`, and never copy a keytab file between machines to fix
  a sign-in.
- **The client trusts DNS for the service name.** A reverse record decides which principal a client asks for
  (krb5.conf, `rdns`). Protect the DNS your Kerberos clients use as you protect the KDC.
- **A principal's attributes are someone's decision.** Dates and flags on a principal are controls an
  administrator set. Find out why before you change one, and record what you changed.
- **The KDC's journal is the audit trail.** It records every request with the client's address and the
  principals named: the first place to look for a failure, and for a name being tried that shouldn't be.

## Further consideration

1. Ticket 1 affected everyone, ticket 3 one person. What does the number of people a fault affects tell you,
   before you read any log, about which party to look at first?
2. For ticket 2, what single check, run after every change to `ns1`'s zones, would have caught the cause
   before anyone signed in?
3. Which of the first three tickets would `KRB5_TRACE` on `ws1` have helped with, and which would it not,
   because the cause was decided on another machine?

## Reference

- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html):
  the AS reply and the client's entry (§3.1.3), receiving KRB_AP_REQ and the key version (§3.2.3), the TGS
  exchange and the server's record (§3.3, §3.3.3), the kvno in a ticket (§5.3, §5.2.9), error codes (§7.5.9)
- [MIT Kerberos: troubleshooting](https://web.mit.edu/kerberos/krb5-latest/doc/admin/troubleshoot.html):
  trace logging with `KRB5_TRACE`
- [MIT Kerberos: kvno](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kvno.html)
- [MIT Kerberos: klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html): `-k`, `-t`
- [MIT Kerberos: kadmin and kadmin.local](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  `getprinc`, `modprinc`, `ktadd`
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `kdc`, `dns_canonicalize_hostname`, `rdns`
- [MIT Kerberos: principal names and DNS](https://web.mit.edu/kerberos/krb5-latest/doc/admin/princ_dns.html)
- [MIT Kerberos: application servers](https://web.mit.edu/kerberos/krb5-latest/doc/admin/appl_servers.html):
  keytabs
- [mod_auth_gssapi README](https://github.com/gssapi/mod_auth_gssapi)
- [curl(1)](https://curl.se/docs/manpage.html): `--negotiate`, `-i`
- [host(1)](https://manpages.debian.org/trixie/bind9-host/host.1.en.html)
- [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html):
  `GSSAPIStrictAcceptorCheck`

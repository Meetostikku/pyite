# A partner realm

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and the `krb-tickets` labs so far kept
everything inside one realm, `HARBOR.TEST`. Harbor works with a partner company, which runs its own Kerberos realm, `PARTNER.TEST`, in its own Domain
Name System (DNS) domain, `partner.test`. Harbor's people need to sign in to the partner's server without a
second account and a second password. Kerberos answers that with **cross-realm** authentication: the two
realms' Key Distribution Centers (KDCs) share a key, so a ticket-granting ticket (TGT) from one realm can buy a ticket in the other
(Request for Comments (RFC) 4120 §1.2).

**How realms find each other.** RFC 4120's model for many realms is a hierarchy, in which each realm
shares a key with its parent (§1.2). Two realms can also share a key directly, as Harbor and its partner
do today; Concepts explains how a client finds the path.

**Where this lab fits.** This is the last of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-replica`. After the series, `krb-troubleshooting` practices finding
faults in the realm these labs built.

## Before you start

- `krb-tickets-replica`, and every lab of the series before it: the realm `HARBOR.TEST` on `kdc1`, host
  keys and keytabs, `.k5login` from `krb-tickets-ssh`, and the second `kdc =` line. This lab starts with all
  of that in place.
- `krb-reading-trust`: the `krbtgt` key that locks every ticket-granting ticket (TGT). Today a second one
  joins it, shared with another realm.

## Scenario

Today you build the partner's realm on `kdc3`, set up the shared
key, tell alice's workstation about the partner, and sign alice in to the partner's server.

| Node | Role today |
|---|---|
| `kdc3` | the partner's machine, `kdc3.partner.test` at 10.30.0.13: a KDC installed and off, OpenSSH on |
| `kdc1` | Harbor's primary KDC for `HARBOR.TEST`; it gets the shared key |
| `ws1` | alice's workstation; it learns where `PARTNER.TEST` is |
| `kdc2`, `srv1`, `web1` | Harbor's replica, server and intranet, as the series left them |
| `ns1` | DNS: it serves `partner.test` too in the lab |

**Lab credentials** (lab-local test values): alice `Alice-2026`; the partner's master key
`Partner-Master-2026`; dave, a partner employee, `Dave-Partner-2026`; the shared cross-realm password
`Harbor+Partner-Trust-2026-q7Lw`.

> **What's real here.** Kerberos from the Massachusetts Institute of Technology (MIT), release 1.21.3, from
> Debian 13's own packages, configured as on any pair of realms that trust each other directly. Only the
> network is small: the partner's machine sits on Harbor's switch, and one DNS server answers for both
> domains. On a real network, the partner's server would not be its KDC; here one machine plays both.

## Concepts for this lab

### One key between two realms

A realm's own TGTs are tickets for `krbtgt/HARBOR.TEST@HARBOR.TEST`. To connect two realms, their
administrators register each realm's ticket-granting service as a principal in the other realm (RFC 4120
§1.2). The key of that shared principal is the **inter-realm key**. RFC 4120 does not say why inter-realm keys
are separate from a realm's own krbtgt key; it only describes the mechanism. Practically, the partner KDC then
holds a key for the inter-realm principal and not Harbor's own realm TGT key.

A ticket for `krbtgt/PARTNER.TEST@HARBOR.TEST` is a **cross-realm TGT**: `kdc1` issues it and `kdc3` reads
it. `kdc1` locks it with that principal's key, and `kdc3` can open it only if it holds the same key. So the
principal goes into **both** databases, and MIT says these principals "must all have the same passwords, key
version numbers, and encryption types" (MIT, Database administration, cross-realm authentication).

Each direction has its own principal:

| Principal | Lets | Where |
|---|---|---|
| `krbtgt/PARTNER.TEST@HARBOR.TEST` | Harbor's people get tickets in `PARTNER.TEST` | both KDCs |
| `krbtgt/HARBOR.TEST@PARTNER.TEST` | the partner's people get tickets in `HARBOR.TEST` | both KDCs (not today) |

RFC 4120 allows a separate key for each direction (§1.2), so trust is one way until the second principal
exists. Today you make only the first.

### How the client finds the way

A client in the Harbor realm has no way to know that kdc3.partner.test belongs to a different realm, where
that realm's KDC lives, or whether a direct trust exists between them. The client gets all three answers
from its own `krb5.conf` (krb5.conf(5)):

| Question | Section | Today's answer |
|---|---|---|
| which realm is the server in? | `[domain_realm]` | `.partner.test` is `PARTNER.TEST` |
| where is that realm's KDC? | `[realms]` | `kdc = kdc3.partner.test` |
| which realms lie between? | `[capaths]` | none: `PARTNER.TEST = .`, the realms "share keys directly" |

RFC 4120's model for many realms is a hierarchy: "Each realm shares a key with its parent" (§1.2), which
makes it straightforward to build an authentication path through intermediate realms. Without a
hierarchy, the RFC notes that a database may be needed to find the path. In MIT Kerberos, `[capaths]`
writes the path down explicitly, and "The server will use this section to verify the authentication
path used by the client" (krb5.conf(5)).

Each ticket records the realms involved in its **transited field**, which the KDC extends as the client
crosses realms. Application servers should check that list and reject the authentication if a realm is
untrusted (RFC 4120 §1.2, §2.7, §3.3.3.2).

For a direct trust like today's, MIT's client asks its own KDC for the other realm's TGT first; Part 3 shows
what `[capaths]` changes for it then.

## Part 1 — The partner's realm

### The idea

`kdc3` gets a realm of its own, made the way you made `HARBOR.TEST` in `krb-tickets-realm`: a `kdc.conf`, a
database with a master key and its stash, and the KDC service. Then a host principal for the partner's
server, `host/kdc3.partner.test`, with its key in `kdc3`'s keytab, and one partner employee, dave. `kdc3`
runs no `kadmind`: everything is done there with `kadmin.local`.

```show
title: "PARTNER.TEST on kdc3"
text: "Step through the partner's realm as it is built."
simplifies: "Each host principal stands for two keys, aes256 and aes128."
scene:
  type: table
  from: "krb-tickets-crossrealm, MIT Kerberos 1.21.3: kdb5_util and kadmin.local on kdc3"
tables:
  "kdc3":
    columns: [piece, state]
    rows:
      - [realm, none]
      - [krb5-kdc, "off"]
      - [/etc/krb5.keytab, missing]
simulate:
  - caption: "Before: Debian's sample kdc.conf, no database, the KDC off."
    mark: {"kdc3": {realm: bad}}
  - caption: "kdc.conf for PARTNER.TEST and kdb5_util create -s: the database, the master key and its stash."
    tables: {"kdc3": {set: [[realm, "PARTNER.TEST"]]}}
    mark: {"kdc3": {realm: ok}}
  - caption: "systemctl enable --now krb5-kdc: kdc3 answers on port 88."
    tables: {"kdc3": {set: [[krb5-kdc, "running: 88"]]}}
  - caption: "host/kdc3.partner.test, with its key in kdc3's keytab, and dave, a partner employee."
    tables: {"kdc3": {set: [[/etc/krb5.keytab, "host/kdc3.partner.test"]]}}
    mark: {"kdc3": {/etc/krb5.keytab: ok}}
  - caption: "Outcome: two realms, two KDCs, no key in common yet."
```

**Predict.** `kdc3`'s `krb5.conf` says `default_realm = PARTNER.TEST`. Which realm would `kinit alice` on
`kdc3` ask for, and which KDC?

**Task 1.** On `kdc3`, create the realm `PARTNER.TEST`, start its KDC, and add the host principal and dave:

```bash on:kdc3
sed -e 's/HARBOR.TEST/PARTNER.TEST/' > /etc/krb5kdc/kdc.conf <<'CONF'
[kdcdefaults]
    kdc_listen = 88
    kdc_tcp_listen = 88

[realms]
    HARBOR.TEST = {
        database_name = /var/lib/krb5kdc/principal
        key_stash_file = /etc/krb5kdc/stash
        acl_file = /etc/krb5kdc/kadm5.acl
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal
        default_principal_flags = +preauth
    }
CONF
kdb5_util create -s -r PARTNER.TEST
systemctl enable --now krb5-kdc
kadmin.local -q "addprinc -randkey host/kdc3.partner.test"
kadmin.local -q "ktadd -k /etc/krb5.keytab host/kdc3.partner.test"
chmod 600 /etc/krb5.keytab
kadmin.local -q "addprinc dave"
kadmin.local -q listprincs
```

- The `sed` writes `kdc1`'s `kdc.conf` with the realm's name changed.
- `kdb5_util create` asks for the master password twice: `Partner-Master-2026`. `addprinc dave` asks for
  `Dave-Partner-2026`.

### What happened

The realm on `kdc3`, from `kadmin.local -q listprincs`:

```text
K/M@PARTNER.TEST
dave@PARTNER.TEST
host/kdc3.partner.test@PARTNER.TEST
kadmin/admin@PARTNER.TEST
kadmin/changepw@PARTNER.TEST
krbtgt/PARTNER.TEST@PARTNER.TEST
```

`kdb5_util create` made `K/M`, the master key's principal, the realm's own `krbtgt`, and the two `kadmin`
principals, as it did for `HARBOR.TEST`. The keytab and the KDC:

```text
KVNO Principal
---- --------------------------------------------------------------------------
   2 host/kdc3.partner.test@PARTNER.TEST
   2 host/kdc3.partner.test@PARTNER.TEST
-rw------- 1 root root 174 Dec 26 03:43 /etc/krb5.keytab
UNCONN 0      0            0.0.0.0:88         0.0.0.0:*    users:(("krb5kdc",pid=502,fd=8))
```

In a test run, alice asked for the partner ticket at this point, with `ws1` already told where
`PARTNER.TEST` is. `kdc1` refused, and its journal says why (enctypes cut):

```text
Dec 26 03:46:43 kdc1 krb5kdc[506]: TGS_REQ (4 etypes {...}) 10.30.0.31: LOOKING_UP_SERVER: authtime 0,  alice@HARBOR.TEST for host/kdc3.partner.test@HARBOR.TEST, Server not found in Kerberos database
```

That request had no realm typed, so it named `host/kdc3.partner.test@HARBOR.TEST`, a principal Harbor's
database doesn't have. The right name needs a key the two realms share, which Part 2 makes.

```quiz
question: "kdc3 now has a working realm. Can alice, with her Harbor TGT, get a ticket for host/kdc3.partner.test yet?"
choices:
  - text: "No: no KDC holds a key that both realms know, so no ticket can pass from one to the other"
    correct: true
    why: "kdc1 can only issue tickets for principals in its own database, and has nothing for PARTNER.TEST."
  - text: "Yes: kdc3 is on the same network, so it trusts kdc1"
    why: "KDCs don't trust each other by address; trust is a shared key."
  - text: "Yes, if alice also has a principal in PARTNER.TEST"
    why: "That would be a second account with a second password: what cross-realm authentication avoids."
```

## Part 2 — The shared key

### The idea

Both KDCs get `krbtgt/PARTNER.TEST@HARBOR.TEST`, made from the same password. A key made from a password
depends on the password and a **salt**, extra text mixed in with it. `krb-tickets-time-dns`'s trace showed
alice's salt, `HARBOR.TESTalice`: her realm and name. So the same principal name and the same password give the
same key in both databases. A new principal starts at key version 1 in both.

MIT's example makes these principals with `-requires_preauth`, and asks for "good passwords":
at least 26 random characters (MIT, Database administration).

```show
title: "krbtgt/PARTNER.TEST@HARBOR.TEST in two databases"
text: "Step through the cross-realm principal on each KDC."
simplifies: "One row per KDC; the aes128 key follows the aes256 one."
scene:
  type: table
  from: "krb-tickets-crossrealm, kadmin.local getprinc krbtgt/PARTNER.TEST@HARBOR.TEST on kdc1 and kdc3"
tables:
  "krbtgt/PARTNER.TEST@HARBOR.TEST":
    columns: [KDC, key]
    rows:
      - [kdc1, none]
      - [kdc3, none]
simulate:
  - caption: "On kdc1: addprinc with the trust password. kdc1 can now issue TGTs for PARTNER.TEST."
    tables: {"krbtgt/PARTNER.TEST@HARBOR.TEST": {set: [[kdc1, "vno 1, aes256 + aes128"]]}}
    mark: {"krbtgt/PARTNER.TEST@HARBOR.TEST": {kdc1: ok, kdc3: warn}}
  - caption: "On kdc3: the same principal, the same password. kdc3 can now open those TGTs."
    tables: {"krbtgt/PARTNER.TEST@HARBOR.TEST": {set: [[kdc3, "vno 1, aes256 + aes128"]]}}
    mark: {"krbtgt/PARTNER.TEST@HARBOR.TEST": {kdc3: ok}}
  - caption: "Outcome: Harbor's people can be trusted in PARTNER.TEST. The other way needs krbtgt/HARBOR.TEST@PARTNER.TEST."
```

**Predict.** `kdc2`, Harbor's replica, has a copy of `kdc1`'s database from the last `kprop`. Does it know
the new principal?

**Task 2.** On `kdc1` and on `kdc3`, make the cross-realm principal with the same password, and compare:

```bash on:kdc1
kadmin.local -q "addprinc -requires_preauth krbtgt/PARTNER.TEST@HARBOR.TEST"
kadmin.local -q "getprinc krbtgt/PARTNER.TEST@HARBOR.TEST"
```

```bash on:kdc3
kadmin.local -q "addprinc -requires_preauth krbtgt/PARTNER.TEST@HARBOR.TEST"
kadmin.local -q "getprinc krbtgt/PARTNER.TEST@HARBOR.TEST"
```

- Each `addprinc` asks for the password twice: `Harbor+Partner-Trust-2026-q7Lw`. A typing mistake on one
  side gives two different keys, and the next Part fails.
- `-requires_preauth` turns pre-authentication off for this principal (kadmin, `add_principal`).

### What happened

`getprinc` on `kdc1`, trimmed:

```text
Principal: krbtgt/PARTNER.TEST@HARBOR.TEST
Last modified: Sat Dec 26 03:47:12 UTC 2026 (root/admin@HARBOR.TEST)
Number of keys: 2
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
MKey: vno 1
Attributes:
Policy: [none]
```

On `kdc3`, the same lines, except who made it:

```text
Last modified: Sat Dec 26 03:47:12 UTC 2026 (root/admin@PARTNER.TEST)
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
```

Same name, same key versions, same enctypes, and an empty `Attributes:` line: no `REQUIRES_PRE_AUTH` on
either side. `getprinc` never prints a key, so it can't show the two keys are equal; Part 3 does.

```quiz
question: "An administrator types the trust password differently on kdc3. What happens when alice asks for a partner ticket?"
choices:
  - text: "kdc1 issues her the cross-realm TGT, and kdc3 can't open it"
    correct: true
    why: "Each KDC derives its own key from what was typed: kdc1's ticket is locked with a key kdc3 doesn't have."
  - text: "kdc1 refuses to issue the cross-realm TGT"
    why: "kdc1 only needs its own copy of the key; it can't know what kdc3 holds."
  - text: "Both KDCs agree on a key over the network"
    why: "Nothing in Kerberos does that: the shared key is set up by hand, on each side."
```

## Part 3 — alice asks for a partner ticket

### The idea

`ws1` learns the three answers from the Concepts. Then alice, with her Harbor TGT, asks for a ticket for
`host/kdc3.partner.test@PARTNER.TEST` in two Ticket-Granting Service (TGS) exchanges. The client asks `kdc1`
for a TGT for `PARTNER.TEST`, then takes that TGT to `kdc3`, which issues the service ticket. `kvno` takes a
principal name, and in a test run a name with no realm came out in the default realm, `HARBOR.TEST`: so type
the realm.

```show
title: "alice@HARBOR.TEST gets a ticket in PARTNER.TEST"
text: "Step through the two TGS exchanges, one in each realm."
simplifies: "The AS exchange for alice's own TGT happened earlier and isn't drawn."
scene:
  type: ladder
  from: "krb-tickets-crossrealm, MIT Kerberos 1.21.3: kvno on ws1, the journals of kdc1 and kdc3"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1 (HARBOR.TEST)"}, {kdc3: "kdc3 (PARTNER.TEST)"}]
simulate:
  - caption: "The ticket asked for is in PARTNER.TEST, and [capaths] says the path from HARBOR.TEST is direct."
    mark: {ws1: "PARTNER.TEST"}
  - caption: "TGS exchange with kdc1, with alice's TGT: a ticket for krbtgt/PARTNER.TEST@HARBOR.TEST, locked with the shared key."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ krbtgt/PARTNER.TEST"}, {from: kdc1, to: ws1, label: "TGS-REP: cross-realm TGT"}]
  - caption: "TGS exchange with kdc3, found from [realms]: kdc3 opens the cross-realm TGT with its copy of the key."
    send: [{from: ws1, to: kdc3, label: "TGS-REQ host/kdc3.partner.test"}, {from: kdc3, to: ws1, label: "TGS-REP: service ticket"}]
    mark: {kdc3: "ISSUE"}
  - caption: "Outcome: alice@HARBOR.TEST holds a ticket for a PARTNER.TEST server; kdc3 has never seen her password."
```

**Predict.** After `kvno`, how many tickets will alice's cache hold, and which realm issued each?

**Task 3.** On `ws1`, add the partner realm to `krb5.conf`, then ask for the partner ticket as alice:

```bash on:ws1
sed -i '/^\[domain_realm\]/i\    PARTNER.TEST = {\n        kdc = kdc3.partner.test\n    }\n' /etc/krb5.conf
sed -i '/^\[domain_realm\]/a\    .partner.test = PARTNER.TEST\n    partner.test = PARTNER.TEST' /etc/krb5.conf
printf '\n[capaths]\n    HARBOR.TEST = {\n        PARTNER.TEST = .\n    }\n' >> /etc/krb5.conf
cat /etc/krb5.conf
su - alice -c 'kinit alice; kvno host/kdc3.partner.test@PARTNER.TEST; klist'
```

- The first `sed` adds a `PARTNER.TEST` block in `[realms]`, before `[domain_realm]`; the second adds two
  lines after `[domain_realm]`; `printf` adds the `[capaths]` section at the end.
- `kinit` asks for `Alice-2026`.

Then read both KDCs' journals:

```bash on:kdc1
journalctl -u krb5-kdc --since '-5 min' | grep 'krbtgt/PARTNER'
```

```bash on:kdc3
journalctl -u krb5-kdc --since '-5 min' | grep alice
```

### What happened

`ws1`'s `krb5.conf` after the three changes, the end of it:

```text
    PARTNER.TEST = {
        kdc = kdc3.partner.test
    }

[domain_realm]
    .partner.test = PARTNER.TEST
    partner.test = PARTNER.TEST
    .harbor.test = HARBOR.TEST
    harbor.test = HARBOR.TEST

[capaths]
    HARBOR.TEST = {
        PARTNER.TEST = .
    }
```

alice's cache holds three tickets, each from a different step:

```text
Valid starting     Expires            Service principal
12/26/26 06:48:19  12/26/26 16:48:19  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/27/26 06:48:19
12/26/26 06:48:19  12/26/26 16:48:19  krbtgt/PARTNER.TEST@HARBOR.TEST
	renew until 12/27/26 06:48:19
12/26/26 06:48:19  12/26/26 16:48:19  host/kdc3.partner.test@PARTNER.TEST
	renew until 12/27/26 06:48:19
```

The same request with the trace on, as root with a cache of its own, trimmed:

```text
[857] 1798267699.481882: Requesting TGT krbtgt/PARTNER.TEST@HARBOR.TEST using TGT krbtgt/HARBOR.TEST@HARBOR.TEST
[857] 1798267699.481887: Sending request (1007 bytes) to HARBOR.TEST
[857] 1798267699.481889: Sending initial UDP request to dgram 10.30.0.11:88
[857] 1798267699.481894: TGS reply is for alice@HARBOR.TEST -> krbtgt/PARTNER.TEST@HARBOR.TEST with session key aes256-cts/461C
[857] 1798267699.481897: Received TGT for service realm: krbtgt/PARTNER.TEST@HARBOR.TEST
[857] 1798267699.481898: Requesting tickets for host/kdc3.partner.test@PARTNER.TEST, referrals on
[857] 1798267699.481903: Sending request (1016 bytes) to PARTNER.TEST
[857] 1798267699.481905: Sending initial UDP request to dgram 10.30.0.13:88
[857] 1798267699.481910: TGS reply is for alice@HARBOR.TEST -> host/kdc3.partner.test@PARTNER.TEST with session key aes256-cts/DA00
[857] 1798267699.481912: Received creds for desired service host/kdc3.partner.test@PARTNER.TEST
host/kdc3.partner.test@PARTNER.TEST: kvno = 2
```

Two TGS exchanges, two KDCs: `10.30.0.11` for the cross-realm TGT, `10.30.0.13` for the service ticket. Each
KDC's journal has its half (enctypes cut):

```text
Dec 26 06:48:19 kdc1 krb5kdc[506]: TGS_REQ (4 etypes {...}) 10.30.0.31: ISSUE: authtime 1798267699, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for krbtgt/PARTNER.TEST@HARBOR.TEST
Dec 26 06:48:19 kdc3 krb5kdc[494]: TGS_REQ (4 etypes {...}) 10.30.0.31: ISSUE: authtime 1798267699, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for host/kdc3.partner.test@PARTNER.TEST
```

`kdc3` opened the ticket `kdc1` locked: the two keys from Part 2 are the same. Both lines carry the same
`authtime`, the moment alice signed in at `kdc1`: the time travels with her tickets into the other realm.

In a test run, the same `kvno` with a copy of `krb5.conf` that had no `[capaths]` section gave the same
trace: for a direct trust, MIT's client asked `kdc1` for `krbtgt/PARTNER.TEST@HARBOR.TEST` first anyway.
`[capaths]` matters when the path has realms in between, and to the servers that check it.

The other direction, in the same run: dave on `kdc3`, asking for `host/srv1.harbor.test@HARBOR.TEST`, got
`Server krbtgt/HARBOR.TEST@PARTNER.TEST not found in Kerberos database`, and `kdc3` logged
`UNKNOWN_SERVER: authtime 0,  dave@PARTNER.TEST for krbtgt/HARBOR.TEST@PARTNER.TEST`. Trust goes one way.

```quiz
question: "Which KDC checked alice's password today?"
choices:
  - text: "kdc1, at her kinit; kdc3 trusted kdc1's word, carried in the cross-realm TGT"
    correct: true
    why: "kdc3 never sees alice's key. It opens a ticket locked with the key it shares with HARBOR.TEST."
  - text: "kdc3, when it issued the service ticket"
    why: "kdc3 has no principal for alice and no key of hers."
  - text: "Both: each realm checks the password again"
    why: "Kerberos sends the password to nobody; only her own KDC can check her pre-authentication."
```

## Part 4 — Signing in to the partner's server

### The idea

A ticket proves who alice is; it doesn't give her an account on `kdc3`. There is no alice there, and the
default `auth_to_local` rule does not map a principal from another realm: "If the principal
has more than one component or is not in the default realm, this rule is not applicable" (krb5.conf(5)).
Mapping would have to be written explicitly.

The partner keeps a `guest` account for visitors. A `.k5login` in its home, as in
`krb-tickets-ssh`, lists the principals allowed to use it: "Anyone with valid tickets for a principal in
the file is allowed host access" (MIT, .k5login).

```show
title: "alice@HARBOR.TEST signs in as guest"
text: "Step through how kdc3's sshd decides which account a foreign principal may use."
simplifies: "The SSH key exchange before the Kerberos sign-in isn't drawn."
scene:
  type: table
  from: "krb-tickets-crossrealm, OpenSSH on kdc3 with MIT krb5_kuserok, journalctl -u ssh"
tables:
  "kdc3's sshd":
    columns: [step, result]
    rows:
      - [ticket, "-"]
      - [account guest, "-"]
simulate:
  - caption: "sshd opens alice's ticket for host/kdc3.partner.test with the key in /etc/krb5.keytab: alice@HARBOR.TEST."
    tables: {"kdc3's sshd": {set: [[ticket, "alice@HARBOR.TEST"]]}}
    mark: {"kdc3's sshd": {ticket: ok}}
  - caption: "She asks for guest. ~guest/.k5login lists alice@HARBOR.TEST: allowed."
    tables: {"kdc3's sshd": {set: [[account guest, "in .k5login"]]}}
    mark: {"kdc3's sshd": {account guest: ok}}
  - caption: "Outcome: one sign-in, no partner password. Who may use guest is the partner's decision, in a file the partner keeps."
```

**Predict.** Harbor's bob has a TGT too. What will `kdc3` say when he asks for `guest`?

**Task 4.** On `kdc3`, let `alice@HARBOR.TEST` use `guest`. Then, as alice on `ws1`, sign in:

```bash on:kdc3
printf 'alice@HARBOR.TEST\n' > /home/guest/.k5login
chown guest:guest /home/guest/.k5login
chmod 644 /home/guest/.k5login
```

```bash on:ws1
su - alice -c 'ssh -o GSSAPIAuthentication=yes guest@kdc3.partner.test id'
```

```bash on:kdc3
journalctl -u ssh --since '-5 min' | grep -E 'Authorized|Accepted'
```

- The first time, `ssh` asks whether to trust `kdc3`'s host key: answer `yes`. alice's `~/.ssh/config`
  turns on Kerberos sign-in for `*.harbor.test` only, so the `-o` turns it on for this host.

### What happened

`kdc3`'s journal:

```text
Dec 26 03:58:22 kdc3 sshd-session[2566]: Authorized to guest, krb5 principal alice@HARBOR.TEST (krb5_kuserok)
Dec 26 03:58:22 kdc3 sshd-session[2566]: Accepted gssapi-with-mic for guest from 10.30.0.31 port 36396 ssh2: alice@HARBOR.TEST
```

`ssh` printed `uid=1000(guest) gid=1000(guest) groups=1000(guest)`. alice's cache, after the sign-in:

```text
Valid starting     Expires            Service principal
12/26/26 03:58:19  12/26/26 13:58:19  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/27/26 03:58:19
12/26/26 03:58:22  12/26/26 13:58:19  krbtgt/PARTNER.TEST@HARBOR.TEST
	renew until 12/27/26 03:58:19
12/26/26 03:58:22  12/26/26 13:58:19  host/kdc3.partner.test@PARTNER.TEST
	renew until 12/27/26 03:58:19
```

`ssh` built the principal from the host name, and the realm came out `PARTNER.TEST`: `[domain_realm]`
at work. Both new tickets end when her Harbor TGT ends. bob, with a TGT of his own, was turned away:

```text
guest@kdc3.partner.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

`kdc3` logged only `Connection closed by authenticating user guest 10.30.0.31 port 34268 [preauth]`, as
`srv1` did in `krb-tickets-ssh`. The `.k5login` names alice alone.

```quiz
question: "The partner ends the project. What is the smallest change that stops Harbor's people signing in to kdc3?"
choices:
  - text: "Delete krbtgt/PARTNER.TEST@HARBOR.TEST on kdc3, or the .k5login line on each account"
    correct: true
    why: "Without its copy of the shared key, kdc3 can't open any Harbor cross-realm TGT; the .k5login decides per account."
  - text: "Change alice's password on kdc1"
    why: "That changes her key in HARBOR.TEST; she can still get a new TGT and a cross-realm one."
  - text: "Remove PARTNER.TEST from ws1's krb5.conf"
    why: "That is Harbor's file, and any Harbor client could add it back."
```

## Summary

- Two realms trust each other by sharing a key: the same krbtgt principal, with the same password, key
  version and encryption types, goes into both databases.
- Each direction has its own principal. You made only the one that lets Harbor's people into the partner's
  realm, and dave's request in the other direction failed.
- The client learns three things from its own settings: which realm a server is in, where that realm's KDC
  is, and which realms lie between.
- alice's ticket took two exchanges: kdc1 issued a cross-realm TGT, and kdc3 opened it with the shared key
  and issued the service ticket. Only kdc1 ever checked her password.
- Each ticket records the realms it passed through, so a server can refuse a path it doesn't trust.
- Trust is not access. The partner's server let alice in only because its guest account listed her
  principal, and it turned bob away.
- Anyone who holds the shared key can make tickets the other realm believes, so it needs a long random
  password and a safe way to the partner.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cross-realm authentication | a TGT from one realm buys a ticket in another, because the two KDCs share a key | One key between two realms |
| Inter-realm key | the key of the krbtgt principal that two realms share, kept in both databases | One key between two realms |
| Cross-realm TGT | a ticket for the other realm's ticket-granting service, issued by the user's own KDC | One key between two realms |
| One-way trust | only one direction's principal exists, so only that realm's people get tickets in the other | One key between two realms |
| Domain-to-realm mapping | the client setting that says which realm a server's DNS name belongs to | How the client finds the way |
| Authentication path (capaths) | the realms between the client's realm and the server's, written down in the Kerberos settings | How the client finds the way |
| Transited field | the ticket's record of the realms involved, which servers should check | How the client finds the way |
| Salt | text mixed with a password when a key is made; here the realm and the principal's name | Part 2 — The shared key |

## Verify

```console
labctl check krb-tickets-crossrealm
```

## Security lens

- **A cross-realm key is a realm's key.** Anyone holding `krbtgt/PARTNER.TEST@HARBOR.TEST`'s key can make
  tickets that `kdc3` believes came from Harbor. Give it a long random password, as MIT asks, and send it to
  the partner by a channel you trust.
- **Trust one way at a time.** Each direction is its own principal. Make the second only when the partner's
  people need Harbor's services.
- **Trust is not access.** The shared key lets Harbor's principals be named on `kdc3`; `.k5login` and
  `auth_to_local` still decide which account each may use. Keep those lists short.
- **Paths are checked.** The transited field records the realms a ticket passed through (RFC 4120 §1.2), and
  the server checks it against `[capaths]` (krb5.conf(5)). Write the paths down even where the client
  doesn't need them.

## Further consideration

1. `dave@PARTNER.TEST` needs to read Harbor's intranet. Which principal, on which KDCs, and which lines in
   whose `krb5.conf`, would that take?
2. Harbor propagates its database to `kdc2` from cron. If `kdc1` is down, can `kdc2` issue alice a
   cross-realm TGT, and when?
3. A third company trusts `PARTNER.TEST` but not Harbor. What would a `[capaths]` entry through
   `PARTNER.TEST` mean, and who would decide whether to accept it?

## Reference

- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html):
  cross-realm operation, inter-realm keys, the transited field and transited policy checking (§1.2, §2.7, §3.3.3.2)
- [MIT Kerberos: Database administration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html):
  cross-realm authentication, matching passwords and key versions
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `[realms]`, `[domain_realm]`, `[capaths]`, `auth_to_local`
- [MIT Kerberos: .k5login](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_config/k5login.html)
- [MIT Kerberos: kadmin](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  `add_principal`, `-requires_preauth`

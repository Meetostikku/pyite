# A safe baseline for the domain

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD), and
`ad-reading-secure-defaults` explains a safe baseline for an AD domain, piece by piece. In this lab you
apply five of those pieces to Harbor's domain, and prove each one from a client.

**The problem: why the defaults are loose.** Each weak default has a compatibility reason in its own source. Rivest Cipher 4 (RC4) is in Kerberos because accounts upgraded
from Windows New Technology (NT) 4.0 had no Data Encryption Standard (DES) keys, and the Windows 2000
Kerberos used the NT password hash as the RC4 key "for compatibility reasons" ([Request for Comments (RFC) 4757
§2](https://www.rfc-editor.org/rfc/rfc4757.html#section-2)).

NT LAN Manager (NTLM) stays because Kerberos doesn't cover every case yet. Microsoft lists the gaps: a client with no line of
sight to a domain controller (DC), local accounts, applications hardcoded to NTLM, and a client that doesn't know the name of
the server it connects to. Its stated end goal is "eliminating the need to use NTLM at all" ([Microsoft, The
evolution of Windows authentication,
2023](https://techcommunity.microsoft.com/blog/windows-itpro-blog/the-evolution-of-windows-authentication/3926848)).

So every fallback this lab removes may have a client that still needs it, which is why Part 2 compares a run
before and after.

**Where it came from.** RFC 8429, in 2018, began the deprecation of RC4 in Kerberos and moved RFC 4757 to Historic ([RFC
8429](https://www.rfc-editor.org/rfc/rfc8429.html)).

**Where this lab fits.** This is the seventh lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-file-share`. Next, `ad-domain-operations` backs the domain up and builds a dead
domain controller again, with this baseline.

## Before you start

- `ad-domain-file-share`, and the series before it: the Active Directory (AD) domain `ad.harbor.test` on
  two Domain Controllers (DC), `dc1` and `dc2`, its organizational units (OUs), the password settings
  object (PSO) `admins-pso`, and the members `srv1` and `fs1`, all in place at the start.
- `ad-reading-secure-defaults`: the baseline itself, of which this lab applies five pieces: Kerberos with
  the Advanced Encryption Standard (AES) only, NT LAN Manager (NTLM) off, separate admin accounts, binds
  in the Lightweight Directory Access Protocol (LDAP), and audit records.
- `krb-reading-trust`: encryption types, and why Rivest Cipher 4 (RC4) is deprecated.

## Scenario

Harbor's domain works: people sign in, the file server serves, two DCs replicate. Today you make it safe
by the reading's baseline, and prove each change from `ws1`, the admin workstation, the way an auditor
would: a weak client must be refused, and a good one must still get in.

You limit the Kerberos Key Distribution Center (KDC) on both DCs to AES, turn NTLM off, give alice a
separate admin account, prove that LDAP refuses a clear-text password while clients with Transport Layer
Security (TLS) or a ticket get in, and turn on Samba's audit trail.

| Node | Role today |
|---|---|
| `dc1` | the first DC, at `10.40.0.11`: LDAP, Kerberos, Server Message Block (SMB) and the Domain Name System (DNS) for `ad.harbor.test` |
| `dc2` | the second DC, at `10.40.0.12`; a KDC too, so it gets the same Kerberos settings |
| `ws1` | the admin workstation, at `10.40.0.31`, with `kinit`, `klist`, `smbclient` and `ldapsearch` |
| `srv1`, `fs1` | the Linux server and the file server, members of the domain; not changed today |
| `ns1`, `sw1` | the office's own name server for `harbor.test`, and the switch |

**Lab credentials** (lab-local test values): alice `Alice-2026`, the domain's `administrator`
`Harbor-Admin-2026`, and alice's new admin account `alice-adm` `Alice-Admin-2026-Harbor`.

> **What's real here.** Samba 4.22 from Debian 13's own packages, as the AD DC on `dc1` and `dc2`, with
> Massachusetts Institute of Technology (MIT) Kerberos, Samba's `smbclient` and OpenLDAP's `ldapsearch` on `ws1`. Windows machines are not run in
> PYITE: where a Windows domain does the same thing another way, one line says how, with its source.

## Concepts for this lab

### An encryption type is a choice both ends make

A Kerberos key is made for one **encryption type** (enctype). In the Authentication Service (AS) exchange,
where `kinit` asks for a ticket-granting ticket (TGT), the client lists the types it can use, and the KDC
picks one it supports too; if there is none, it refuses with `KDC_ERR_ETYPE_NOSUPP`, error 14, "KDC has no
support for encryption type" (Request for Comments (RFC) 4120 §3.1.3, §7.5.9).

So a KDC limited to AES refuses a client that offers only RC4, but serves every client that offers AES as
well.

<details class="deeper"><summary>Going deeper: the client's side</summary>

On MIT's client side, three `krb5.conf` lines decide what is offered: `permitted_enctypes`,
`default_tkt_enctypes` for the AS request, and `default_tgs_enctypes` for service tickets (krb5.conf(5)).
The environment variable `KRB5_CONFIG` points one command at a file of its own, so a test can offer RC4
without touching `ws1`'s real `/etc/krb5.conf`.

</details>

### Two KDC settings on a Samba DC

| `smb.conf` option | Decides | Default (smb.conf(5), Samba 4.22) |
|---|---|---|
| `kdc supported enctypes` | the types the DC's own KDC will use | RC4 (`arcfour-hmac-md5`) and both AES types |
| `kdc default domain supported enctypes` | the types assumed for a service account with no `msDS-SupportedEncryptionTypes` | RC4, with AES-256 session keys |

<details class="deeper"><summary>Going deeper: type names and bit values</summary>

Both take type names, or a number made of bit flags: AES-128 is 8 (`0x8`) and AES-256 is 16 (`0x10`), so
AES only is 24 (`0x18`) (smb.conf(5)). Every DC runs its own KDC from its own `smb.conf`, and that file
is not replicated, so each DC needs the change.

</details>

### Tools that show what a DC runs with

| Command | Shows |
|---|---|
| `testparm -s` | the `smb.conf` settings Samba reads, without waiting for a key press; only settings that differ from the defaults, unless `-v` is added (testparm(1)) |
| `smbclient --use-kerberos=...` | whether `smbclient` signs in with Kerberos; turned off, it falls back to NTLM with a password (smbclient(1)) |
| `samba-tool group listmembers` | the members of an AD group (samba-tool(8)) |
| `ldapsearch -x` | a search after a simple bind, the name and password sent as they are (ldapsearch(1)) |

## Part 1 — Kerberos tickets with AES only

### The idea

You take RC4 out of both KDC settings on both DCs, then ask each KDC for a ticket as a client that offers
RC4 alone.

<details class="deeper"><summary>Going deeper: why a modern client never notices</summary>

Before the change, `dc1` and `dc2` still have RC4 among the types they support. A modern client never
notices: it offers AES first and gets AES. The baseline is about the client that offers RC4 alone, and
about the service accounts with no list of their own. Writing the two AES type names into each DC's
`[global]` section takes RC4 out of both settings (`ad-reading-secure-defaults`, Part 4).

</details>

```show
title: "What dc1's KDC can answer, before and after"
text: "Step through two clients asking dc1 for a TGT, with Samba's default enctypes and with AES only."
simplifies: "Only the enctype choice of the AS exchange is shown; pre-authentication and the ticket's contents are left out."
scene:
  type: table
  from: "ad-domain-secure-defaults, kinit on ws1 against dc1, kdc supported enctypes"
tables:
  "dc1's KDC":
    columns: [client offers, defaults (RC4 + AES), AES only]
    rows:
      - ["AES-256, AES-128, …", "?", "?"]
      - ["RC4 only", "?", "?"]
simulate:
  - caption: "alice's kinit on ws1, as it is set up: it offers AES-256 first. With Samba's defaults, klist -e shows an AES-256 TGT and session key."
    tables: {"dc1's KDC": {set: [["AES-256, AES-128, …", "AES-256", "?"], ["RC4 only", "?", "?"]]}}
    mark: {"dc1's KDC": {"AES-256, AES-128, …": ok}}
  - caption: "A client that offers only RC4 meets a KDC that still supports RC4. That is the case the baseline removes."
    tables: {"dc1's KDC": {set: [["AES-256, AES-128, …", "AES-256", "?"], ["RC4 only", "RC4 still possible", "?"]]}}
    mark: {"dc1's KDC": {"RC4 only": warn}}
  - caption: "kdc supported enctypes and kdc default domain supported enctypes are set to the two AES types; testparm now shows 24 for each. The AES client still gets AES."
    tables: {"dc1's KDC": {set: [["AES-256, AES-128, …", "AES-256", "AES"], ["RC4 only", "RC4 still possible", "?"]]}}
  - caption: "The RC4-only client: no type in common. The KDC answers KDC_ERR_ETYPE_NOSUPP (RFC 4120 §7.5.9) to its very first request, so kinit never asks for a password."
    tables: {"dc1's KDC": {set: [["AES-256, AES-128, …", "AES-256", "AES"], ["RC4 only", "RC4 still possible", "refused, error 14"]]}}
    mark: {"dc1's KDC": {"RC4 only": bad}}
  - caption: "Outcome: nothing changes for a client that speaks AES; one that speaks only RC4 is told no. dc2 runs a KDC too, and gets the same two lines."
```

First, look at what alice gets today. On `ws1`:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/c-a
kinit alice
klist -e
```

- `KRB5CCNAME` puts this test's tickets in a cache file of its own, `/tmp/c-a`, so root's normal cache
  stays as it is (MIT, ccache types).
- `kinit` asks for alice's password, `Alice-2026`; `klist -e` adds each ticket's encryption types (klist(1)).

```text
Valid starting     Expires            Service principal
12/24/26 03:56:14  12/24/26 13:56:14  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/25/26 03:56:14, Etype (skey, tkt): aes256-cts-hmac-sha1-96, aes256-cts-hmac-sha1-96 
```

<details class="deeper"><summary>Going deeper: reading the klist lines</summary>

`skey` is the session key, `tkt` the key that locks the ticket: both AES-256, with RC4 still allowed. That
is the point of the baseline: today's good clients don't need RC4, so taking it away costs them nothing.

</details>

A client that offers only RC4 is still served today. You make this request again after Task 1, where its
lines are explained:

```bash on:ws1
printf "[libdefaults]\n default_realm = AD.HARBOR.TEST\n dns_lookup_kdc = true\n permitted_enctypes = arcfour-hmac\n default_tkt_enctypes = arcfour-hmac\n default_tgs_enctypes = arcfour-hmac\n allow_rc4 = true\n" > /tmp/r.conf
echo Alice-2026 | KRB5_CONFIG=/tmp/r.conf KRB5CCNAME=FILE:/tmp/r kinit alice
klist -e -c FILE:/tmp/r
```

In a test run of this lab, before Task 1, it printed:

```text
Password for alice@AD.HARBOR.TEST: 
Warning: Your password will expire in 41 days on Fri Feb  5 04:51:01 2027
Warning: encryption type arcfour-hmac used for authentication is deprecated and will be disabled
Ticket cache: FILE:/tmp/r
Default principal: alice@AD.HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 04:56:46  12/25/26 14:56:46  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/26/26 04:56:46, Etype (skey, tkt): DEPRECATED:arcfour-hmac, aes256-cts-hmac-sha1-96
```

<details class="deeper"><summary>Going deeper: the two warnings</summary>

A ticket came back; both warnings are from `ws1`'s Kerberos library. The DC gave an RC4 session key
(`skey`, marked `DEPRECATED:`), though the ticket (`tkt`) is still locked with AES-256. The task changes
that.

</details>

**Predict.** After the change, which of the two clients in the card will notice anything?

**Task 1.** On `dc1` and on `dc2`, add the two KDC settings to the `[global]` section of
`/etc/samba/smb.conf`, restart Samba, and check what it reads:

```text
[global]
	kdc supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96
	kdc default domain supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96
```

```bash on:dc1
systemctl restart samba-ad-dc
testparm -s 2>/dev/null | grep -i -E "enctypes|ntlm"
```

- On Debian the AD DC's unit is `samba-ad-dc`. It takes a short while to answer again after a restart;
  `samba-tool domain info 10.40.0.11` succeeds once it does.
- `2>/dev/null` hides `testparm`'s notes on standard error, so only the settings are left to `grep`.
- Do the same on `dc2`, and check it with `samba-tool domain info 10.40.0.12`.

### What happened

```text
	kdc default domain supported enctypes = 24
	kdc supported enctypes = 24
```

`testparm` writes the names you typed as one number: 24 is 8 + 16, AES-128 and AES-256 (smb.conf(5)). Now
the refusal, from `ws1`. A small `krb5.conf` of its own offers RC4 and nothing else. A client that finds
its KDCs in DNS may get either DC, so this one names one KDC by address, and you run it once per DC:

```bash on:ws1
for ip in 10.40.0.11 10.40.0.12; do
  printf "[libdefaults]\n default_realm = AD.HARBOR.TEST\n permitted_enctypes = arcfour-hmac\n default_tkt_enctypes = arcfour-hmac\n default_tgs_enctypes = arcfour-hmac\n allow_rc4 = true\n[realms]\n AD.HARBOR.TEST = {\n  kdc = $ip\n }\n" > /tmp/r.conf
  echo "== KDC $ip"
  echo Alice-2026 | KRB5_CONFIG=/tmp/r.conf KRB5CCNAME=FILE:/tmp/r kinit alice
done
```

- `[realms] AD.HARBOR.TEST = { kdc = ADDRESS }` names the KDC to ask; with a `kdc` line for the realm,
  the library doesn't look it up in DNS (krb5.conf(5), `dns_lookup_kdc`).
- `allow_rc4` is an MIT setting for MIT's own KDC (krb5.conf(5)); `dc1` runs Samba's KDC, which doesn't
  read `ws1`'s file, so it changes nothing on the DC's side.

```text
kinit: KDC has no support for encryption type while getting initial credentials
kinit: KDC has no support for encryption type while getting initial credentials
== KDC 10.40.0.11
== KDC 10.40.0.12
```

<details class="deeper"><summary>Going deeper: the two refusals, and Windows</summary>

One refusal from each KDC. The lab's test run printed each command's error lines ahead of its other
output; on your screen each refusal follows its `== KDC` line. No `Password for` prompt came first: each KDC refused the first request,
before any password was asked for.
The viewer's Kerberos timeline shows the exchange from `ws1`'s side.

A Windows domain sets the same limit with the policy **Network security: Configure encryption types
allowed for Kerberos** (Microsoft Learn).

</details>

```quiz
question: "dc1 now supports only AES. alice's normal kinit on ws1 still works. Why?"
choices:
  - text: "Her client offers AES-256 and AES-128 as well, so the KDC and the client still share a type"
    correct: true
    why: "The KDC picks a type both support (RFC 4120 §3.1.3); her klist showed AES-256 even before the change."
  - text: "The setting only applies to service accounts, not to users"
    why: "kdc supported enctypes limits the KDC itself, for every request; that is why the RC4-only kinit failed."
  - text: "Her ticket is still cached from before"
    why: "The check runs a fresh kinit into a new cache; it works because AES is offered."
```

## Part 2 — Two runs side by side

### The idea

You run the same sign-in twice with only the encryption type changed, and compare the two answers.

<details class="deeper"><summary>Going deeper: why compare two runs</summary>

One refused `kinit` proves little on its own: it could be a typing mistake, or `dc1` being down. A
comparison does better. The viewer's **Runs** tab runs the same command twice, with one thing changed,
and keeps both answers on screen. Each run asks for a TGT as alice on `ws1` with the encryption types
the **enctypes** lever picks, through a `krb5.conf` of its own (`KRB5_CONFIG`), and prints what came back.
`ws1`'s own `/etc/krb5.conf` is never touched.

</details>

```show
title: "Two pinned runs, one lever apart"
text: "Step through a pinned AES run and an RC4-only run after Task 1, and read the lines that differ."
simplifies: "Each run prints three lines; the timestamps and the ticket's lifetime are left out."
scene:
  type: table
  from: "ad-domain-secure-defaults, Runs tab: kinit as alice on ws1, then klist -e"
tables:
  "runs":
    columns: [line, "run 1: AES (pinned)", "run 2: RC4 only"]
    rows:
      - ["asked for", "?", "?"]
      - ["kinit", "?", "?"]
      - ["Etype", "?", "?"]
simulate:
  - caption: "Run 1 with the lever on AES, the default, and pin it. It asks for the two AES types, kinit prints nothing wrong, and klist -e shows the TGT's types."
    tables: {"runs": {set: [["asked for", "aes256-cts…, aes128-cts…", "?"], ["kinit", "ticket issued", "?"], ["Etype", "aes256 (skey), aes256 (tkt)", "?"]]}}
    mark: {"runs": {"kinit": ok}}
  - caption: "Move the lever to RC4 only and run again. The only change between the two runs is the list the client offers."
    tables: {"runs": {set: [["asked for", "aes256-cts…, aes128-cts…", "arcfour-hmac"], ["kinit", "ticket issued", "?"], ["Etype", "aes256 (skey), aes256 (tkt)", "?"]]}}
  - caption: "Run 2's kinit line is the KDC's refusal, KDC has no support for encryption type, and there is no Etype line: no ticket to list."
    tables: {"runs": {set: [["asked for", "aes256-cts…, aes128-cts…", "arcfour-hmac"], ["kinit", "ticket issued", "KDC: no support for enctype"], ["Etype", "aes256 (skey), aes256 (tkt)", "none"]]}}
    mark: {"runs": {"kinit": bad, "Etype": bad}}
  - caption: "Outcome: same user, same password, same DC, same moment. One line differs in the request and one in the answer, so the enctype is the cause, not anything else."
```

**Explore in the Runs tab.** After Task 1, run once with the **enctypes** lever on **AES (the default)**,
and pin the run. Switch the lever to **RC4 only**, run again, and compare the two. Each run prints
`asked for:`, then `kinit:` (`ticket issued`, or the error `kinit` printed), then, when there is a
ticket, the `Etype` line from `klist -e`.

In a test run of this lab, after Task 1, the AES run printed:

```text
asked for: aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96
kinit: ticket issued
Etype (skey, tkt): aes256-cts-hmac-sha1-96, aes256-cts-hmac-sha1-96 
```

…and the RC4-only run:

```text
asked for: arcfour-hmac
kinit: kinit: KDC has no support for encryption type while getting initial credentials
```

<details class="deeper"><summary>Going deeper: why the two lines differ</summary>

The first line differs because the lever changed it. The second differs because the KDC answered
differently: a ticket for one, error 14 for the other. The RC4 run has no `Etype` line, because there is
no ticket to list. (`kinit:` appears twice in its line: the run's own label, then `kinit`'s message.)

</details>

<details class="deeper"><summary>Going deeper: a run before Task 1</summary>

If you have the lab freshly started, you can also make a run before Task 1: set the lever to RC4 only,
run it, pin it, then do Task 1 and run again with the same lever. That pair compares two DC settings
with the client held still, where the pair above compares two clients with the DC held still. Read for
yourself what the KDC gave the RC4-only client before the change.

</details>

**Predict.** Which of the three lines would you look at first, if a colleague told you "kinit is broken
on ws1"?

### What happened

<details class="deeper"><summary>Going deeper: why a pinned run is a control</summary>

A pinned run is a control: everything is the same except the one lever, so a difference in the answer
belongs to that lever. This is how the baseline is meant to be checked, in a lab or in an audit: with a
client that must be refused, next to one that must still work. If both runs had failed, the cause would
have been somewhere else, such as name lookup or the DC itself.

</details>

```quiz
question: "Both runs fail, the AES one and the RC4 one. What does that tell you?"
choices:
  - text: "The enctype is not the cause: something both runs share, such as finding or reaching the KDC, is"
    correct: true
    why: "The runs differ only in the enctype lever. When both fail, look at what they have in common."
  - text: "AES only is set too strictly; RC4 must be allowed back"
    why: "The AES run asks for AES, which dc1 supports; RC4 would not make it work."
  - text: "Nothing: runs can't be compared"
    why: "A pinned pair is exactly a comparison with one thing changed."
```

## Part 3 — NTLM off on both DCs

### The idea

Kerberos is the domain's normal way to sign in. NTLM is the older challenge and response that a client falls
back to when it can't use Kerberos. Samba's default, `ntlm auth = ntlmv2-only`, already refuses NTLMv1;
`ntlm auth = disabled` refuses NTLM and LanMan of every level, and NTLM password changes too (smb.conf(5)).

The reading calls `disabled` a decision, not a default, because Samba's man page warns that it breaks simple
binds that read-only domain controllers (RODCs) turn into NTLMv2 and forward to a full DC.

Harbor has no RODC, so today you take the step on both DCs: `smb.conf` is a local file, and a client refused
by `dc1` could still sign in with NTLM at `dc2`.

Threat: an NTLM sign-in can be relayed to another server by someone in the middle, or guessed offline.
Defense: Kerberos only, so there is no NTLM exchange to relay (Microsoft Learn, Restrict NTLM).

```show
title: "Two sign-ins to dc1's netlogon share"
text: "Step through an NTLM sign-in and a Kerberos sign-in from ws1, after ntlm auth = disabled."
simplifies: "The SMB negotiation and the Kerberos exchange with the KDC are each drawn as one message."
scene:
  type: ladder
  from: "ad-domain-secure-defaults, smbclient on ws1 against dc1, ntlm auth = disabled"
  parties: [{ws1: "smbclient (ws1)"}, {dc1: "dc1 (Samba AD DC)"}]
simulate:
  - caption: "smbclient --use-kerberos=disabled -U alice%Alice-2026: no ticket, so the session setup carries an NTLM response made from alice's password."
    send: [{from: ws1, to: dc1, label: "SESSION_SETUP, NTLM",
            pdu: {proto: SMB2 SESSION_SETUP, mechanism: NTLM, user: alice}, tag: [mechanism]}]
  - caption: "dc1 refuses it: session setup failed: NT_STATUS_NTLM_BLOCKED. Before the change, the same command listed the share."
    send: [{from: dc1, to: ws1, label: "NT_STATUS_NTLM_BLOCKED"}]
    mark: {dc1: {text: "no NTLM", tone: bad}}
  - caption: "kinit alice, then smbclient --use-kerberos=required: the session setup carries a ticket for dc1, and no password."
    send: [{from: ws1, to: dc1, label: "SESSION_SETUP, Kerberos",
            pdu: {proto: SMB2 SESSION_SETUP, mechanism: Kerberos, ticket: "for dc1"}, tag: [mechanism]}]
  - caption: "dc1 accepts it and the share is listed. ntlm auth doesn't change Kerberos at all."
    send: [{from: dc1, to: ws1, label: "session ok, ls"}]
    mark: {dc1: {text: "Kerberos: ok", tone: ok}}
  - caption: "Outcome: the client that can only send a password is refused; the one with a ticket gets in. Until dc2 has the same line, the same NTLM sign-in there still works."
```

Before the change, NTLM still gets in. On `ws1`:

```bash on:ws1
smbclient -U alice%Alice-2026 --use-kerberos=disabled //dc1.ad.harbor.test/netlogon -c ls 2>&1 | tail -2
```

- `-U alice%Alice-2026`: the user name and, after `%`, the password (smbclient(1)).
- `--use-kerberos=disabled` turns Kerberos off, so `smbclient` signs in with NTLM. The man page names this
  value `off`; Samba 4.22 accepted `disabled` too in this lab's test runs.
- `//dc1.ad.harbor.test/netlogon` is the DC's `netlogon` share; `-c ls` runs one `ls` and exits;
  `tail -2` keeps the last lines.

```text

		59848952 blocks of size 1024. 18192740 blocks available
```

The `blocks available` line is the end of a listing: alice is in, with NTLM.

**Predict.** After the change, will the Kerberos sign-in need anything new on `ws1`?

**Task 2.** On `dc1`, add `ntlm auth = disabled` to the `[global]` section of `/etc/samba/smb.conf`,
and restart Samba. Then do the same on `dc2`:

```text
[global]
	ntlm auth = disabled
```

```bash on:dc1
systemctl restart samba-ad-dc
testparm -s 2>/dev/null | grep -i ntlm
```

```bash on:dc2
systemctl restart samba-ad-dc
testparm -s 2>/dev/null | grep -i ntlm
```

Then try both sign-ins from `ws1`, to each DC. The Kerberos ones use alice's ticket in `/tmp/c-a` from
Part 1; run `kinit alice` again first if it has gone:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/c-a
for dc in dc1 dc2; do
  echo "== $dc"
  smbclient -U alice%Alice-2026 --use-kerberos=disabled //$dc.ad.harbor.test/netlogon -c ls 2>&1 | tail -2
  smbclient --use-kerberos=required //$dc.ad.harbor.test/netlogon -c ls 2>&1 | tail -3
done
```

- `--use-kerberos=required` makes `smbclient` use a ticket from the cache, or fail (smbclient(1)).

### What happened

```text
== dc1
Can't load /etc/samba/smb.conf - run testparm to debug it
session setup failed: NT_STATUS_NTLM_BLOCKED
  ..                                  D        0  Fri Dec 25 22:27:53 2026

		120791536 blocks of size 1024. 56777900 blocks available
== dc2
Can't load /etc/samba/smb.conf - run testparm to debug it
session setup failed: NT_STATUS_NTLM_BLOCKED
  ..                                  D        0  Fri Dec 25 22:27:53 2026

		120791536 blocks of size 1024. 56777880 blocks available
```

The same on both DCs: NTLM refused, Kerberos in.

<details class="deeper"><summary>Going deeper: reading the three lines</summary>

`Can't load /etc/samba/smb.conf` is `ws1` saying it has no Samba configuration of its own; `smbclient`
runs on its defaults, and the line is harmless. `NT_STATUS_NTLM_BLOCKED` is `dc1` refusing the NTLM
sign-in. The listing after it is the Kerberos sign-in, still working.

</details>

<details class="deeper"><summary>Going deeper: no new password hashes for NTLM</summary>

The man page adds one consequence: on an AD DC with `nt hash store` at its default, `auto`, `disabled`
also means new users, and users who change their password, get no NTLM password hash stored (smb.conf(5)).
That hash is the RC4 key, so new accounts from now on have AES keys only.

</details>

<details class="deeper"><summary>On Windows</summary>

A Windows domain reaches the same state with **Network security: Restrict NTLM: NTLM authentication in
this domain** set to a *Deny* value, after the *Audit* policy has shown nothing still needs NTLM
(Microsoft Learn).

</details>

```quiz
question: "Suppose you had set ntlm auth = disabled on dc1 only. alice runs smbclient to dc2 with --use-kerberos=disabled. What happens?"
choices:
  - text: "It works: ntlm auth is in dc1's smb.conf only, and dc2 still runs with ntlmv2-only"
    correct: true
    why: "smb.conf is a local file on each DC and isn't replicated; that is why Task 2 sets it on both DCs."
  - text: "It fails: settings on dc1 replicate to dc2"
    why: "Replication copies the directory, not smb.conf."
  - text: "It fails because the domain no longer stores NT hashes for alice"
    why: "alice's password was set before the change; the man page speaks of new users and password changes."
```

## Part 4 — A separate account for administration

### The idea

The settings so far protect messages. The reading's Part 5 protects people: an administrator who reads
email as a member of Domain Admins puts the domain's most powerful credential on an everyday machine.
Microsoft's tier model gives each administrator separate accounts: one for everyday work with no admin
rights, and one for administration, used only on machines kept for it (Microsoft Learn, the tier model).

<details class="deeper"><summary>Going deeper: why the OU matters</summary>

alice is an ordinary user in `OU=Staff`. Her admin account, `alice-adm`, goes in an OU of its own,
`OU=Admins`. Where an account lives matters: in `ad-domain-users-ous` the help desk got the right to
reset passwords in `OU=Staff`, so a Domain Admins account in `OU=Staff` could have its password reset by
the help desk.

</details>

```show
title: "alice's two accounts"
text: "Step through where alice and alice-adm live, which groups they are in, and which rights reach them."
simplifies: "Only the OUs and groups of this lab are drawn; the built-in containers are left out."
scene:
  type: tree
  layout: outline
  from: "ad-domain-secure-defaults, samba-tool on dc1: user show, group listmembers"
  nodes:
    - {id: top, label: "DC=ad,DC=harbor,DC=test"}
    - {id: staff, label: "OU=Staff (help desk)", parent: top}
    - {id: alice, label: "alice: staff", parent: staff}
    - {id: admins, label: "OU=Admins", parent: top, hidden: true}
    - {id: adm, label: "alice-adm: Domain Admins", parent: admins, hidden: true}
simulate:
  - caption: "alice is in OU=Staff and in the group staff. Her everyday account has no admin rights, and the help desk may reset its password, as it should."
    mark: {alice: {text: "everyday", tone: ok}}
  - caption: "samba-tool ou add OU=Admins: an OU outside the help desk's reach."
    add: [admins]
  - caption: "samba-tool user create alice-adm … --userou=OU=Admins: a second account for the same person, with its own long password."
    add: [adm]
  - caption: "samba-tool group addmembers \"Domain Admins\" alice-adm: the admin account gets the rights; alice herself stays out of Domain Admins."
    mark: {adm: {text: "admin work only", tone: warn}, alice: {text: "not an admin", tone: ok}}
  - caption: "Outcome: one person, two accounts. The help desk's right on OU=Staff doesn't reach OU=Admins, and admins-pso, applied to Domain Admins, now covers alice-adm's password."
```

**Predict.** Why not just add alice herself to Domain Admins, now that she is trusted with the domain?

**Task 3.** On `dc1`, make the OU, the account and the membership:

```bash on:dc1
samba-tool ou add OU=Admins
samba-tool user create alice-adm 'Alice-Admin-2026-Harbor' --userou=OU=Admins --given-name=Alice --surname='Harbor (admin)'
samba-tool group addmembers "Domain Admins" alice-adm
samba-tool group listmembers "Domain Admins"
samba-tool user show alice-adm --attributes=distinguishedName,memberOf
samba-tool user show alice --attributes=memberOf
```

- `ou add` takes the new OU's distinguished name (DN), relative to the domain (samba-tool(8)).
- `user create NAME PASSWORD`; `--userou` puts the account in that OU instead of `CN=Users`, and the given
  name and surname make its common name, `Alice Harbor (admin)`.
- The password is 23 characters. At `user create`, alice-adm isn't in Domain Admins yet, so the domain's
  own policy checks it. A moment later she is, and `admins-pso`, from `ad-domain-users-ous`, applies to
  her through the group (Samba wiki, Password Settings Objects): her next password change must have 16
  characters or more. Pick one that long from the start.
- `--attributes` limits `user show` to the attributes named.

### What happened

```text
Administrator
alice-adm
dn: CN=Alice Harbor (admin),OU=Admins,DC=ad,DC=harbor,DC=test
memberOf: CN=Domain Admins,CN=Users,DC=ad,DC=harbor,DC=test
distinguishedName: CN=Alice Harbor (admin),OU=Admins,DC=ad,DC=harbor,DC=test

dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
memberOf: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test
```

<details class="deeper"><summary>Going deeper: the built-in Administrator</summary>

Domain Admins has two members: the built-in `Administrator`, kept for building the domain and recovery
(Microsoft Learn, Implementing least-privilege administrative models), and `alice-adm`. alice's own
account is a member of `staff` only. From now on alice reads mail as `alice` and changes the domain as
`alice-adm`, and only from a machine kept for administration, such as `ws1` here.

</details>

```quiz
question: "Why does alice-adm live in OU=Admins and not in OU=Staff next to alice?"
choices:
  - text: "The help desk may reset passwords in OU=Staff; there it could reset a Domain Admins password"
    correct: true
    why: "Rights delegated on an OU reach the accounts in it. Admin accounts belong where only admins have rights."
  - text: "Domain Admins members must be in an OU called Admins"
    why: "AD has no such rule; the OU name is Harbor's choice. The reason is who has rights on the OU."
  - text: "Two accounts with the given name Alice can't share an OU"
    why: "They can; their names, alice and alice-adm, differ."
```

## Part 5 — A password over plain LDAP, and the clients that do it right

### The idea

The last piece is one Samba already has. A simple bind sends the user's name and password as they are;
on port 389 without Transport Layer Security (TLS), anyone on the path reads the password. Samba's
`ldap server require strong auth`, default `yes`, refuses simple binds without TLS, and accepts on such a
connection only binds that sign or seal their messages (smb.conf(5); `ad-reading-secure-defaults`, Part 1).

So the baseline here is to check the default, to know what the refusal looks like, and to prove the good
way in: a Kerberos bind, which carries a ticket and no password (Simple Authentication and Security Layer
(SASL) with the Generic Security Service Application Program Interface (GSSAPI) mechanism, RFC 4752). A
simple bind inside TLS (LDAP over TLS, LDAPS, port 636) is the other way the man page allows; on this
domain, with NTLM off since Part 3, you'll see what becomes of it.

For TLS, `ws1` must trust `dc1`'s certificate. At its first start, Samba made its own small certificate
authority (CA) and a certificate for `dc1` signed by it, in `/var/lib/samba/private/tls/` (`tls enabled`,
`tls cafile`, `tls certfile` in smb.conf(5); Samba wiki, Configuring LDAP over SSL (LDAPS) on a Samba AD
DC).

The CA's certificate, `ca.pem`, is public: it holds no key. You put it in `dc1`'s `netlogon` share, which
every domain user may read, and add it to `ws1`'s trusted CAs.

Threat: a password read off the wire. Defense: a Kerberos bind, or a simple bind only inside TLS, on
port 636 or after StartTLS.

```show
title: "A simple bind on port 389, without TLS"
text: "Step through ldapsearch -x as alice against dc1, and dc1's answer."
simplifies: "The search that would follow a successful bind is left out."
scene:
  type: ladder
  from: "ad-domain-secure-defaults, ldapsearch -x on ws1 against dc1, default strong auth"
  parties: [{ws1: "ldapsearch (ws1)"}, {dc1: "dc1 (Samba AD DC)"}]
simulate:
  - caption: "ldapsearch -x -H ldap://dc1.ad.harbor.test: a TCP connection to port 389, no TLS."
    send: [{from: ws1, to: dc1, label: "connect, port 389"}]
  - caption: "The BindRequest carries the name alice@ad.harbor.test and her password, readable by anyone on the path."
    send: [{from: ws1, to: dc1, label: "BindRequest, simple",
            pdu: {proto: LDAP BindRequest, name: "alice@ad.harbor.test", auth: "simple: the password, in clear text", transport: "TCP 389, no TLS"}, tag: [auth]}]
  - caption: "dc1 answers with result code 8, strongerAuthRequired (RFC 4511 §4.1.9), and says why: BindSimple: Transport encryption required."
    send: [{from: dc1, to: ws1, label: "BindResponse 8, strongerAuthRequired"}]
    mark: {dc1: {text: "refused", tone: ok}}
  - caption: "Outcome: no bind, no search. The password still crossed the wire once, which is why clients must be set up to use TLS or Kerberos: the DC can refuse a clear-text password, but not unsend it."
```

**Predict.** `dc1` has no line for `ldap server require strong auth` in its `smb.conf`. What will it do
with alice's simple bind?

**Task 4.** On `ws1`, as root, try a simple bind as alice over plain LDAP. `ldapsearch` asks for her
password, `Alice-2026`:

```bash on:ws1
ldapsearch -x -H ldap://dc1.ad.harbor.test -D alice@ad.harbor.test -W -b DC=ad,DC=harbor,DC=test -s base dn
```

- `-x` is a simple bind; `-H ldap://...` the server, port 389 with no TLS; `-D` the name to bind as;
  `-W` asks for the password instead of putting it on the command line (ldapsearch(1)).
- `-b` the search base, `-s base` only that one entry, and `dn` the one attribute to return.

Then see what `dc1` runs with, and publish its CA certificate in `netlogon`. You write it over SMB, as
the administrator, so the file gets the share's own permissions:

```bash on:dc1
testparm -s 2>/dev/null | grep -i "ldap server require strong auth"
openssl x509 -in /var/lib/samba/private/tls/ca.pem -noout -subject -enddate
export KRB5CCNAME=FILE:/tmp/admin
kinit administrator
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c 'put /var/lib/samba/private/tls/ca.pem harbor-dc1-ca.pem'
kdestroy
```

- `openssl x509 -noout -subject -enddate` prints whom the certificate names, and when it ends (x509(1ssl)).
- `put LOCAL REMOTE` copies a local file to the share (smbclient(1)).

On `ws1`, fetch it, trust it, and try a Kerberos bind with alice's ticket, then the simple bind once
more, inside TLS:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice-l
kinit alice
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c 'get harbor-dc1-ca.pem /usr/local/share/ca-certificates/harbor-dc1-ca.crt'
update-ca-certificates
ldapsearch -Y GSSAPI -N -H ldap://dc1.ad.harbor.test -b DC=ad,DC=harbor,DC=test -s base dn
ldapsearch -x -H ldaps://dc1.ad.harbor.test -D alice@ad.harbor.test -W -b DC=ad,DC=harbor,DC=test -s base dn
```

- `update-ca-certificates` adds every `.crt` file in `/usr/local/share/ca-certificates` to the system's
  list of trusted CAs (update-ca-certificates(8)); OpenLDAP's clients on `ws1` use that list (ldap.conf(5),
  `TLS_CACERT`).
- `ldaps://` is LDAP inside TLS from the first byte, on port 636. `ldapsearch` checks that the certificate
  is signed by a trusted CA and names `dc1.ad.harbor.test` (ldap.conf(5), `TLS_REQCERT`).
- `-N` uses the name in the Uniform Resource Locator (URL) for the ticket, `ldap/dc1.ad.harbor.test`, instead of the name a reverse
  DNS lookup of the address gives (ldapsearch(1)). `ws1` finds no reverse record for `10.40.0.11`, and
  without `-N` the KDC is asked for a service it doesn't know.
- `-Y GSSAPI` binds with SASL's GSSAPI mechanism: the ticket in the cache, no password (ldapsearch(1),
  RFC 4752).

The check runs all three: the plain simple bind must be refused, the Kerberos bind must work, and the
simple bind over LDAPS must get past TLS to `dc1`'s answer on the password.

### What happened

```text
ldap_bind: Strong(er) authentication required (8)
	additional info: BindSimple: Transport encryption required.
```

<details class="deeper"><summary>Going deeper: the refusal, and testparm -s</summary>

`dc1` refused the bind, and the second line names the reason. On `dc1`, `testparm -s` prints nothing for
the option: `-s` lists only settings that differ from the defaults (testparm(1)), so `dc1` runs with the
default, `yes`. The viewer's LDAP timeline records the exchange.

</details>

<details class="deeper"><summary>Going deeper: the CA, and the Kerberos bind over plain LDAP</summary>

On `dc1`, the CA and `dc1`'s own certificate are both Samba's, made at its first start:

```text
subject=O=Samba Administration, OU=Samba - temporary autogenerated CA certificate, CN=DC1.ad.harbor.test
notAfter=Nov 24 22:28:12 2028 GMT
putting file /var/lib/samba/private/tls/ca.pem as \harbor-dc1-ca.pem (164.8 kb/s) (average 164.8 kb/s)
```

On `ws1`, `update-ca-certificates` reported `1 added, 0 removed`, then the Kerberos bind over plain LDAP:

```text
SASL/GSSAPI authentication started
SASL username: alice@AD.HARBOR.TEST
SASL SSF: 256
SASL data security layer installed.
…
# ad.harbor.test
dn: DC=ad,DC=harbor,DC=test

# search result
search: 4
result: 0 Success
```

`SASL SSF: 256` is the security strength factor: the bind set up a 256-bit layer that protects the rest of
the connection, on port 389, without TLS (RFC 4752).

</details>

And the simple bind inside TLS:

```text
ldap_bind: Invalid credentials (49)
	additional info: 80090308: LdapErr: DSID-0C0903A9, comment: AcceptSecurityContext error, data 418, v1db1
```

<details class="deeper"><summary>Going deeper: why the simple bind fails even inside TLS</summary>

TLS worked: the answer is about the password, not the certificate. `data 418` is the end of
`0xC0000418`, `STATUS_NTLM_BLOCKED` (Microsoft Open Specifications, NTSTATUS values): with `ntlm auth = disabled`
from Part 3, this Samba refused alice's password even inside TLS. The man page names only simple binds
that a read-only DC forwards (smb.conf(5)); in this lab's test runs a DC's own simple binds were refused
as well. So on Harbor's domain the good LDAP client is a Kerberos one.

</details>

<details class="deeper"><summary>On Windows</summary>

The same default allows a simple bind inside TLS, where the password travels encrypted (smb.conf(5)). A
Windows DC gets the same protection from **Domain controller: LDAP server signing requirements** set to
*Require signing* (Microsoft Learn, How to enable LDAP signing).

</details>

```quiz
question: "A tool on srv1 can only do simple binds on port 389, and dc1 refuses it. What is the right fix?"
choices:
  - text: "Change the tool to bind with Kerberos (SASL GSSAPI), with an account and keytab of its own"
    correct: true
    why: "Loosening ldap server require strong auth would let every client send its password in clear text; and on this domain a simple bind fails even inside TLS."
  - text: "Set ldap server require strong auth = no on dc1"
    why: "That allows every kind of bind on every transport (smb.conf(5)): the password problem comes back."
  - text: "Nothing: the refusal means the password never left srv1"
    why: "It did leave: the DC refuses after reading the BindRequest, which carried the password."
```

## Part 6 — An audit trail, and no machine accounts for plain users

### The idea

The baseline so far refuses weak clients. Two pieces of the reading's Part 8 are left. First, a record: when
something goes wrong, the first question is who signed in where, and who changed what.

Samba writes both as JavaScript Object Notation (JSON) records, one per event, when its `log level` names
the audit classes: `auth_json_audit` at level 3 records sign-ins that fail and that succeed, and
`dsdb_json_audit` at level 5 records every change to the directory, replicated ones included. `@PATH` after
a class sends it to a file of its own (smb.conf(5), `log level`), so the records don't mix with Samba's
other messages.

Second, a default to close. In AD, the domain object's `ms-DS-MachineAccountQuota` says how many computer
accounts a plain user may add; it is 10 unless set otherwise (Microsoft Learn, ms-DS-MachineAccountQuota
attribute). An account that can make machine accounts is a step for an
attacker: Samba's advisory for CVE-2020-25717 tells administrators to set the quota to 0, so only
accounts given that right can join machines (Samba, CVE-2020-25717 security advisory). Harbor's joins
are done by the administrator, so nothing needs the quota.

```show
title: "A sign-in and a change, in dc1's audit log"
text: "Step through turning on JSON audit logging, then a sign-in from ws1 and the quota change, each written as one record."
simplifies: "Each record is drawn by its type and two of its fields; a real record has many more."
scene:
  type: table
  from: "ad-domain-secure-defaults, Samba 4.22.11 on dc1: log level and the JSON audit records"
tables:
  "dc1's audit log":
    columns: [record, says]
    rows:
      - [log level, "1: no audit records"]
      - [Authentication, "(none)"]
      - [DSDB Change, "(none)"]
simulate:
  - caption: "Before: Samba's default log level writes no audit records."
    mark: {"dc1's audit log": {log level: warn}}
  - caption: "log level with auth_json_audit:3 and dsdb_json_audit:5, each @ a file of its own, and a restart: from now on each sign-in and each change is one record."
    tables: {"dc1's audit log": {set: [[log level, "auth 3, dsdb 5"]]}}
    mark: {"dc1's audit log": {log level: ok}}
  - caption: "alice signs in from ws1, with Kerberos: one Authentication record names her and the service."
    tables: {"dc1's audit log": {set: [[Authentication, "alice, Kerberos"]]}}
    mark: {"dc1's audit log": {Authentication: ok}}
  - caption: "The administrator sets ms-DS-MachineAccountQuota to 0: one DSDB Change record names the attribute and who changed it."
    tables: {"dc1's audit log": {set: [[DSDB Change, "quota set to 0, by admin"]]}}
    mark: {"dc1's audit log": {DSDB Change: ok}}
  - caption: "Outcome: the change that closed a door is itself on record, with who made it and from where."
```

**Predict.** With the quota at 0, can the administrator still join a new server?

**Task 5.** On `dc1` and on `dc2`, add the audit classes to the `[global]` section of `smb.conf`, and
restart Samba:

```text
[global]
	log level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log
```

```bash on:dc1
systemctl restart samba-ad-dc
grep -n "log level" /etc/samba/smb.conf
```

- `1` keeps the general log as it was; `CLASS:LEVEL` raises one debug class, and `@PATH` gives it its
  own file (smb.conf(5)).
- `testparm -s` doesn't print this line in this lab's test runs, so `grep` reads the file itself.
- Do the same on `dc2`: each DC records the sign-ins and changes it handles itself.

From `ws1`, sign in as alice, so there is something to record:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice-t5
kinit alice
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c ls
```

On `dc1`, as the administrator, set the quota to 0, then read both records:

```bash on:dc1
export KRB5CCNAME=FILE:/tmp/admin-t5
kinit administrator
printf 'dn: DC=ad,DC=harbor,DC=test\nchangetype: modify\nreplace: ms-DS-MachineAccountQuota\nms-DS-MachineAccountQuota: 0\n' > /tmp/maq.ldif
ldbmodify -H ldap://dc1.ad.harbor.test --use-kerberos=required /tmp/maq.ldif
grep alice /var/log/samba/audit-auth.log | tail -1
grep -i MachineAccountQuota /var/log/samba/audit-dsdb.log | tail -1
```

- The LDAP Data Interchange Format (LDIF) file names the entry, `changetype: modify`, and the attribute
  to `replace` with its new value (ldbmodify(1); RFC 2849).
- `ldbmodify -H ldap://...` sends the change to `dc1`'s LDAP server, signed in with the ticket.
- Each record is one line of JSON in the class's file. `tail -1` keeps the newest.

Last, what a plain user may do now. On `ws1`, with alice's ticket, read the quota and try to add a
computer:

```bash on:ws1
ldbsearch -H ldap://dc1.ad.harbor.test --use-kerberos=required -b DC=ad,DC=harbor,DC=test -s base ms-DS-MachineAccountQuota
samba-tool computer create test-pc -H ldap://dc1.ad.harbor.test --use-kerberos=required
```

- `computer create NAME` adds a computer account (samba-tool(8)).

### What happened

On `dc1`, the two records, cut short (`…`): each is one long line.

```text
  {"timestamp": "2026-12-26T02:09:18.687826+0000", "type": "Authentication", "Authentication": {"version": {"major": 1, "minor": 3}, "eventId": 4624, "logonId": "75c2a7191698a5dd", "logonType": 3, "status": "NT_STATUS_OK", "localAddress": null, "remoteAddress": "ipv4:10.40.0.31:54558", "serviceDescription": "Kerberos KDC", "authDescription": "ENC-TS Pre-authentication", …
  {"timestamp": "2026-12-26T02:09:31.719791+0000", "type": "dsdbChange", "dsdbChange": {"version": {"major": 1, "minor": 0}, "statusCode": 0, "status": "Success", "operation": "Modify", "remoteAddress": "ipv4:10.40.0.11:50352", "performedAsSystem": false, "userSid": "S-1-5-21-1448789099-1248863507-2996244996-500", "dn": "DC=ad,DC=harbor,DC=test", …
```

<details class="deeper"><summary>Going deeper: reading the two records</summary>

The first is alice's `kinit`: a successful sign-in from `ws1`'s address, at the KDC, with encrypted
timestamp pre-authentication. `eventId` 4624 is the number Windows gives a successful logon (Microsoft
Learn, 4624: An account was successfully logged on). The second is the quota change: a `Modify` of the
domain object, by the security identifier (SID) ending in `-500`, the domain's Administrator. On `ws1`:

</details>

```text
ms-DS-MachineAccountQuota: 0
ERROR: User has insufficient access rights
```

<details class="deeper"><summary>Going deeper: why the lab can't show the quota at work</summary>

The quota is 0. In this lab's test runs, though, alice's `computer create` was refused before the change
too, at 10, with the same error; a plain LDAP add of a computer object was refused both times as well.
So this Samba didn't let alice add a computer either way, and the lab can't show the quota making a
difference. The quota is set to 0 all the same: the advisory asks for it, and the domain then doesn't
depend on how a given Samba version treats it.

</details>

```quiz
question: "Why does the quota matter if alice's password is safe?"
choices:
  - text: "Any one stolen user password would otherwise let an attacker add machine accounts, and with them a foothold for attacks such as CVE-2020-25717"
    correct: true
    why: "The quota is per user and applies to every user: one weak or stolen password is enough. Samba's advisory says to set it to 0."
  - text: "Machine accounts count against the domain's license"
    why: "AD has no such limit; the quota exists only to let users join their own machines."
  - text: "It doesn't: a user can only add computers she already owns"
    why: "The new computer account is made by her request; nothing checks that a machine exists."
```

## Summary

- You limited both KDCs to AES. A client that offers only RC4 is now refused before any password is asked
  for, and an ordinary client notices nothing.
- Samba's settings file isn't replicated, so each change was made on both DCs. A limit on one DC only leaves
  the other answering the old way.
- Two runs with one thing changed say more than one failed command. Test a setting with a client that must
  be refused next to one that must still work.
- You turned NTLM off, so clients sign in to the DCs with Kerberos only.
- alice has a second account for administration, in an OU of its own, where the help desk has no right to
  reset its password.
- A plain LDAP password is refused by default. On this domain the good LDAP client is one that binds with a
  ticket, because with NTLM off even the simple bind inside TLS was refused.
- The DCs now record sign-ins and directory changes, each DC its own. The quota that lets plain users add
  computer accounts is 0.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encryption type (enctype) | the algorithm a Kerberos key is made for; client and KDC must share one | An encryption type is a choice both ends make |
| KDC's supported types | the encryption types the DC's own KDC will use | Two KDC settings on a Samba DC |
| Domain default types | the types assumed for a service account that has no list of its own | Two KDC settings on a Samba DC |
| NTLM | the older challenge and response a client falls back to when it can't use Kerberos | Part 3 — NTLM off on both DCs |
| Admin account | a separate account for administration, used only on machines kept for it | Part 4 — A separate account for administration |
| Simple bind | an LDAP sign-in that sends the name and password as they are | Part 5 — A password over plain LDAP, and the clients that do it right |
| Kerberos bind (SASL GSSAPI) | an LDAP sign-in that carries a ticket and no password | Part 5 — A password over plain LDAP, and the clients that do it right |
| Audit record | one line of JSON for each sign-in or directory change | Part 6 — An audit trail, and no machine accounts for plain users |
| Machine account quota | how many computer accounts a plain user may add | Part 6 — An audit trail, and no machine accounts for plain users |

## Verify

```console
labctl check ad-domain-secure-defaults
```

## Security lens

- **Prove a setting with a client that must fail.** Each Task here has a weak client that is refused and a
  good one that still works. A setting checked only by reading `smb.conf` is a setting nobody has tested.
- **Every DC is its own KDC.** `smb.conf` is not replicated; a limit set on one DC and not the other leaves
  half the domain's KDCs answering the old way, and clients pick either from the service records (SRV records).
- **Turn NTLM off after you know who uses it.** `disabled` breaks forwarded simple binds from RODCs
  (smb.conf(5)); Microsoft's order is audit, add exceptions, then deny.
- **One person, two accounts.** The admin account lives where only admins have rights, has a stricter
  password policy, and is used only on machines kept for administration.
- **Keep the audit records off the DC.** A record that lives only on the DC it describes can be erased
  by whoever took the DC. Ship the log lines to a separate log server.
- **A refused clear-text bind has already been sent.** The DC protects itself; only the client's own
  settings keep the password off the wire.

## Further consideration

1. A service account was created years ago, before the domain stored AES keys, and its service stops
   after Task 1. What does the reading's Part 4 say to do, and why does it not mean turning RC4 back on?
2. Task 2 turned NTLM off on both DCs at once. Write down the steps you would take first in a domain with
   members you didn't build yourself.
3. alice needs to check replication from her everyday laptop at home. Which baseline rule does that meet,
   and what would you give her instead?

## Reference

- [RFC 4757](https://www.rfc-editor.org/rfc/rfc4757.html): the RC4-HMAC encryption types of Windows 2000
  Kerberos, §2 the NT password hash as the key for compatibility on upgrade from Windows NT 4.0
- [RFC 8429](https://www.rfc-editor.org/rfc/rfc8429.html): RC4 and triple DES deprecated for Kerberos, October
  2018; §7, RFC 4757 moved to Historic
- [The evolution of Windows authentication (Microsoft Windows IT Pro Blog, October 11, 2023)](https://techcommunity.microsoft.com/blog/windows-itpro-blog/the-evolution-of-windows-authentication/3926848):
  why NTLM is still used, the goal of removing the need for it
- [Microsoft Open Specifications: NTSTATUS values](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55):
  `0xC0000418`, `STATUS_NTLM_BLOCKED`
- [Microsoft Learn: 4624, An account was successfully logged on](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/auditing/event-4624)
- [Samba: CVE-2020-25717 security advisory](https://www.samba.org/samba/security/CVE-2020-25717.html):
  set `ms-DS-MachineAccountQuota` to 0
- [Microsoft Learn: ms-DS-MachineAccountQuota attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-ms-ds-machineaccountquota):
  how many computer accounts a user may create, 10 by default
- [ldbmodify(1)](https://manpages.debian.org/trixie/ldb-tools/ldbmodify.1.en.html)
- [RFC 2849: The LDAP Data Interchange Format (LDIF)](https://www.rfc-editor.org/rfc/rfc2849.html)
- [smb.conf(5), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/smb.conf.5.html):
  `kdc supported enctypes` and `kdc default domain supported enctypes` (defaults, names and bit values),
  `ntlm auth` (values, default, `disabled`, the RODC warning, `nt hash store`), `ldap server require
  strong auth`
- [samba-tool(8)](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html): `ou add`,
  `user create`, `user show`, `group addmembers`, `group listmembers`, `domain info`
- [smbclient(1)](https://www.samba.org/samba/docs/4.22/man-html/smbclient.1.html): `--use-kerberos`,
  `-U`, `-c`
- [testparm(1)](https://manpages.debian.org/trixie/samba-common-bin/testparm.1.en.html): `-s`, `-v`
- [Samba wiki: Password Settings Objects](https://wiki.samba.org/index.php/Password_Settings_Objects):
  PSOs applied to groups and their members
- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): the AS exchange and the KDC's choice of encryption
  type (§3.1.3), `KDC_ERR_ETYPE_NOSUPP` (§7.5.9)
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): LDAP, the simple bind (§4.2), result code 8
  `strongerAuthRequired` (§4.1.9, Appendix A)
- [krb5.conf (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `permitted_enctypes`, `default_tkt_enctypes`, `default_tgs_enctypes`, `allow_rc4`, `dns_lookup_kdc`,
  `KRB5_CONFIG`
- [klist (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html): `-e`
- [Credential cache types (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/basic/ccache_def.html):
  `KRB5CCNAME`, `FILE:` caches
- [ldapsearch(1)](https://manpages.debian.org/trixie/ldap-utils/ldapsearch.1.en.html): `-x`, `-H`, `-D`,
  `-W`, `-b`, `-s`
- [Network security: Configure encryption types allowed for Kerberos (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/network-security-configure-encryption-types-allowed-for-kerberos)
- [Network security: Restrict NTLM: NTLM authentication in this domain (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/network-security-restrict-ntlm-ntlm-authentication-in-this-domain):
  audit first, then deny; the NTLM threats
- [AD DS tier model (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/tier-model):
  separate accounts per tier, machines kept for administration
- [Implementing least-privilege administrative models (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/implementing-least-privilege-administrative-models):
  no everyday accounts in Domain Admins, the built-in Administrator kept for building and recovery
- [How to enable LDAP signing (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/enable-ldap-signing-in-windows-server):
  **Domain controller: LDAP server signing requirements**

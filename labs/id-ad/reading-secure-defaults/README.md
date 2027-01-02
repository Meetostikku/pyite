# A safe baseline for an AD domain

## Introduction

**What this lesson is about.** `ad-primer` told the story of Active Directory (AD): how it grew out of
Windows NT domains, and how Samba came to run an AD domain. This lesson is about keeping such a domain safe
from its first day.

**The problem: "works" is not "safe".** A freshly built domain works, but "works" is not the same as "safe". Some old protocols are still allowed
for compatibility, and nothing stops an administrator from reading email with the account that controls
every domain controller (DC). The sources below give the compatibility reason case by case rather than as one story. Rivest Cipher 4 (RC4) in
Kerberos, for one, was there so that accounts upgraded from Windows NT domains could keep working (Part 4).

**What a baseline is.** A **baseline** is the short list of settings and habits every domain should have from the first day. This
lesson builds one for Harbor's domain from two sources only: Microsoft's own guidance for Windows domains
and Samba's documentation for the DCs we run.

**Where this lesson fits.** This is the third lesson of the module "Active Directory on Samba", after
`ad-primer` and `ad-reading-dns`. Its eight Parts each take one piece of the baseline, from how members talk
to the DCs to who holds the powerful accounts and what the domain records. The `ad-domain` series builds the
domain next, and `ad-domain-secure-defaults` applies this baseline to it and checks each setting with a client.

## Before you start

- `ad-primer`: what an Active Directory (AD) domain is, domain controllers (DCs), members, and how
  Samba plays the DC role. This lesson hardens that domain.
- `krb-reading-trust`: long-term and session keys, encryption types, why RC4 is deprecated, and why the
  krbtgt key locks every ticket-granting ticket (TGT). Parts 4 and 7 build on it.
- `ldap-primer`: binds, and why a password sent in a simple bind must travel inside TLS.

## The big picture

The domain is the one you build in this module:

```text
AD.HARBOR.TEST (NetBIOS name HARBOR)       Samba 4.22 AD domain, function level 2008 R2
├── dc1   10.40.0.11   domain controller   LDAP 389/636, Kerberos 88, SMB 445, DNS 53
├── dc2   10.40.0.12   domain controller   a second DC, from ad-domain-second-dc
├── srv1  10.40.0.21   Linux member        SSSD, joined with adcli
├── fs1                file server         a Samba member, from ad-domain-file-share
└── ws1   10.40.0.31   admin workstation   samba-tool, ldapsearch, kinit, smbclient
```

Each Part takes one piece of the baseline. For each threat you get one line saying what it is, then the
defense, then the setting's name twice: the `smb.conf` option that `ad-domain-secure-defaults` sets on Samba,
and the Group Policy setting a Windows domain uses for the same thing. Windows machines aren't run in
PYITE, so Windows settings are named and explained, not practiced.

```mermaid
flowchart TD
  A["1 LDAP: signing, TLS,<br/>channel binding"] --> B["2 SMB signing"]
  B --> C["3 NTLM: v1 off,<br/>the rest limited"]
  C --> D["4 Kerberos: AES only"]
  D --> E["5 Tiers and<br/>separate admin accounts"]
  E --> F["6 Protected Users<br/>and AdminSDHolder"]
  F --> G["7 Keys and passwords:<br/>krbtgt, services, PSOs"]
  G --> H["8 Audit logs, and who<br/>may add computers"]
```

The eight Parts fall into three groups. Parts 1 to 4 protect the **messages** between members and DCs:
nobody on the path can read a password, change a request or pass a sign-in on. Parts 5 to 7 protect
the **people and secrets** behind them: who holds the powerful passwords, where they type them, and how
often the domain's own keys change. Part 8 makes the domain **answer for itself**: a record of who signed
in and who changed what, and a rule that ordinary users can't add computers to the domain.

```show
title: "Where each piece of the baseline sits"
text: "Step through Harbor's domain on its defaults, then add the baseline one group of Parts at a time."
simplifies: "Each arrow stands for a whole protocol; the messages inside it are the subject of the Parts. fs1 has no fixed address in this lesson, so none is drawn."
stage:
  nodes:
    ws1: {at: [80, 60], kind: host, label: "ws1 (admin workstation)"}
    dc1: {at: [400, 60], kind: server, label: "dc1 (DC)"}
    dc2: {at: [720, 60], kind: server, label: "dc2 (DC)"}
    srv1: {at: [240, 280], kind: host, label: "srv1 (Linux member)"}
    fs1: {at: [560, 280], kind: server, label: "fs1 (file server)"}
  links:
    - ws1-dc1
    - dc1-dc2
    - srv1-dc1
    - fs1-dc1
    - srv1-fs1
tables:
  "the baseline":
    columns: [group, what it protects, Parts]
    rows: []
simulate:
  - caption: "The domain on its defaults. Every member talks to the DCs all day: LDAP for lookups, Kerberos for tickets, SMB for policy files and shares."
    send:
      - {from: srv1, to: dc1, label: "LDAP, Kerberos", color: "#1c7ed6"}
      - {from: srv1, to: fs1, label: "SMB", color: "#1c7ed6", at: 0.6}
  - caption: "Parts 1 to 4 lock the messages: LDAP signed or inside TLS, SMB signed, NTLMv1 refused, Kerberos with AES keys only."
    ports: {srv1:dc1: {text: "signed, AES", tone: ok}, srv1:fs1: {text: "SMB signed", tone: ok}, ws1:dc1: {text: "signed, AES", tone: ok}}
    tables: {"the baseline": {set: [[messages, "nobody on the path reads or changes them", "1-4"]]}}
  - caption: "Parts 5 to 7 protect the secrets: admins use a separate account from ws1 only, the krbtgt key is changed now and then, and admins get a stricter password policy."
    ports: {ws1:dc1: {text: "admin account, from ws1 only", tone: ok}}
    tables: {"the baseline": {set: [[secrets, "admin passwords and the domain's keys", "5-7"]]}}
  - caption: "Part 8: dc1 and dc2 log every sign-in and every change, and an ordinary account can no longer create computer accounts."
    ports: {dc1:dc2: {text: "both log every event", tone: ok}}
    tables: {"the baseline": {set: [[accountability, "a record of who did what; joins only by admins", "8"]]}}
  - caption: "Outcome: the same five machines and the same protocols, but every message is protected, the strongest passwords stay on one machine, and the DCs keep a record. None of it needs new software, only settings and habits."
```

## Concepts for this lesson

- **Baseline**: the minimum set of security settings every system of one kind gets, before anything
  special is added.
- **Group Policy Object** (GPO): a bundle of Windows settings stored in the domain and applied to the
  computers and users in the sites, domains or organizational units (OUs) it is linked to (Microsoft
  Learn, Group Policy). Most Windows settings in this lesson live under *Computer Configuration >
  Windows Settings > Security Settings > Local Policies > Security Options*.
- **Signing**: adding a check value, made with a key only the two ends share, to every message, so a
  change on the way is detected. It does not hide the content; encryption (sealing) does.
- **Relay**: a man in the middle passes someone's sign-in on to another server, to be signed in there
  as them. Signing and channel binding are the main defenses (Microsoft Learn, SMB signing overview).
- **Privileged account**: an account that can change the domain itself or the computers in it, such as
  a member of Domain Admins.
- **Audit log**: a record, kept by the server, of who signed in, who failed, and who changed what;
  Samba writes one when its audit log classes are turned on (smb.conf(5), `log level`).
- **Machine account quota**: the number of computer accounts an ordinary user may create in the domain,
  the attribute `ms-DS-MachineAccountQuota` on the domain object (Microsoft Learn, Default workstation
  number).

## Part 1 — LDAP: signed, or inside TLS with channel binding

Every member asks the DCs questions over LDAP all day: who is alice, which groups is she in. Some clients
also *bind* (sign in) over LDAP: a **simple bind** sends a name and a password, and a **SASL bind** (Simple
Authentication and Security Layer) runs another sign-in method, here Kerberos or NTLM, inside LDAP. Two
things can go wrong on the wire.

**Threat:** a simple bind on port 389 without TLS sends the password in clear text, and unsigned LDAP
traffic can be changed in flight, so a DC could act on a forged request (Microsoft Learn, How to enable LDAP
signing). **Defense:** accept a simple bind only inside TLS, and a SASL bind only if it signs or seals every
message.

**Threat:** a sign-in captured on one connection is relayed into another TLS connection to the DC.
**Defense:** **channel binding**: the client puts a value taken from *its* TLS session into the SASL
bind, so a bind relayed into a different TLS session doesn't match and is refused (RFC 5929; smb.conf(5),
`ldap server require strong auth`; Microsoft, ADV190023).

<details class="deeper"><summary>Going deeper: where the channel binding values come from</summary>

Jeff Altman, Nicolas Williams and Larry Zhu wrote RFC 5929, which defines the
values of this Part, in July 2010 ([RFC 5929](https://www.rfc-editor.org/rfc/rfc5929.html)).

</details>

| | Samba (smb.conf on each DC) | Windows (Group Policy) |
|---|---|---|
| server: require signing, or TLS for simple binds | `ldap server require strong auth = yes` (the default) | **Domain controller: LDAP server signing requirements** = *Require signing* |
| server: require channel binding over TLS | the same option: `yes` requires correct channel bindings on SASL binds over TLS | **Domain controller: LDAP server channel binding token requirements** = *Always* (values *Never*, *When supported*, *Always*) |
| client: sign or seal what it sends | `client ldap sasl wrapping = seal` (the default; `sign` is the minimum an AD DC accepts) | **Network security: LDAP client signing requirements** = *Require signing* |

The `ldap server require strong auth` option has three values (smb.conf(5), Samba 4.22):

- **`yes`**, the default, allows simple binds and SASL binds with correct channel bindings only over TLS,
  and over a connection without TLS only SASL binds that sign or seal.
- **`allow_sasl_without_tls_channel_bindings`** drops the channel binding check over TLS, for clients that
  can't send one; the man page says to use it only if `yes` isn't possible.
- **`no`** allows every kind of bind on every transport, and matches the Windows registry value
  `LdapEnforceChannelBinding=0`.

The Samba 4.21 release notes add that the LDAP server now accepts SASL binds with Kerberos or NTLM over TLS,
so most domains can keep the default.

So on Samba the baseline is mostly *keeping* the default and checking it. Windows works the other way:
Microsoft's guide asks administrators to watch for Event ID 2887, which counts unsigned and clear-text
binds, fix those clients, and only then turn on *Require signing* (Microsoft Learn, How to enable LDAP
signing).

```show
title: "Three binds to dc1"
text: "Step through three LDAP binds from ws1 and see which ones dc1 accepts with the default ldap server require strong auth = yes."
simplifies: "Each bind is one message and one answer; the TLS handshake, the SASL exchange's rounds and the search that follows are left out."
scene:
  type: ladder
  from: "smb.conf(5) Samba 4.22, ldap server require strong auth; Microsoft Learn, How to enable LDAP signing"
  parties: [{ws1: "ws1 (ldapsearch)"}, {dc1: "dc1 (Samba AD DC)"}]
simulate:
  - caption: "A simple bind on port 389, no TLS: the password would cross the wire in clear text."
    send: [{from: ws1, to: dc1, label: "simple bind, port 389, no TLS",
            pdu: {proto: LDAP BindRequest, auth: simple, password: "in clear text", transport: "TCP 389, no TLS"}, tag: [password]}]
  - caption: "dc1 refuses it. Microsoft's page shows Windows answering Strong Authentication Required to the same bind."
    send: [{from: dc1, to: ws1, label: "bind refused"}]
    mark: {dc1: {text: "no clear-text binds", tone: bad}}
  - caption: "A Kerberos (GSSAPI) bind on port 389 that asks for signing and sealing. Every later message carries a check value made with the session key."
    send: [{from: ws1, to: dc1, label: "SASL GSSAPI bind, sign + seal",
            pdu: {proto: LDAP BindRequest, auth: "SASL GSSAPI", protection: "sign and seal", transport: "TCP 389"}, new: [protection]}]
  - caption: "dc1 accepts it: without TLS, a SASL bind that signs or seals is what the default allows."
    send: [{from: dc1, to: ws1, label: "bind success"}]
    mark: {dc1: {text: "signed: ok", tone: ok}}
  - caption: "A SASL bind inside TLS on port 636 carries the channel binding taken from this TLS session."
    send: [{from: ws1, to: dc1, label: "SASL bind over TLS + channel binding",
            pdu: {proto: LDAP BindRequest, auth: "SASL GSSAPI", transport: "TLS, port 636", channel binding: "value from this TLS session"}, new: [channel binding]}]
  - caption: "Outcome: dc1 accepts it, because the binding matches its own TLS session. A bind relayed in from another connection would carry the wrong value and be refused. ad-domain-secure-defaults shows the first case, the clear-text bind refused, on the real dc1."
    send: [{from: dc1, to: ws1, label: "bind success"}]
    mark: {dc1: {text: "binding matches", tone: ok}}
```

```quiz
question: "dc1 runs with the default ldap server require strong auth = yes. Which bind does it refuse?"
choices:
  - text: "A simple bind with a password on port 389 without TLS"
    correct: true
    why: "Without TLS the default allows only SASL binds that sign or seal; a simple bind would send the password in clear text."
  - text: "A Kerberos SASL bind on port 389 that signs and seals"
    why: "Signed or sealed SASL binds are exactly what the default allows on a connection without TLS."
  - text: "A simple bind inside TLS on port 636"
    why: "Inside TLS a simple bind is allowed, because the password travels encrypted."
```

When dc1 refuses a clear-text bind, the client sees it. In `ad-domain-secure-defaults` you try one from
ws1 with `ldapsearch -x` (a simple bind) against `ldap://dc1.ad.harbor.test`, and the test run printed:

```text
ldap_bind: Strong(er) authentication required (8)
	additional info: BindSimple: Transport encryption required.
```

The `8` is LDAP's result code strongerAuthRequired (RFC 4511 §4.1.9), and the second line is dc1 saying
why. Read it as "use TLS, or bind another way", not as a broken server.

<details class="deeper"><summary>Going deeper: signing, sealing and channel binding, one layer at a time</summary>

**Signing and sealing come from the SASL mechanism.** A SASL bind runs an authentication mechanism
inside LDAP. With Kerberos (GSSAPI) the client and DC end up sharing a session key, and the mechanism can
then wrap every later LDAP message: *sign* adds an integrity check, *seal* also encrypts. Samba's client
side picks this with `client ldap sasl wrapping`, whose values are `plain`, `sign` and `seal`; the man page
says an AD DC needs at least `sign`, and the default is `seal` (smb.conf(5)). On the server side,
`ldap server require strong auth = yes` refuses an unprotected SASL bind on a connection without TLS.

**TLS protects a simple bind, but doesn't stop relay on its own.** Inside TLS the password is encrypted
on the wire, so the clear-text problem is gone. The gap that remains: a client that authenticates to the
wrong machine, a relay in the middle, can have its SASL exchange passed on, over a second TLS connection
the relay itself opened to the real DC. Both TLS sessions are valid; the DC can't tell.

**Channel binding closes it.** RFC 5929 defines values that identify one TLS channel, such as
`tls-server-end-point` (a hash of the server's certificate) and `tls-unique` (from the first TLS
Finished message of the handshake). The client puts its channel's value into the authentication
exchange, and the DC compares it with the value of the TLS session it actually has. A relayed exchange
carries the value of the client-to-relay channel, which doesn't match the relay-to-DC channel, so the
bind is refused.

Why two kinds? RFC 5929 explains it by deployment: the certificate hash "may be used with existing TLS
server-side proxies", while tls-unique may need firmware or software updates to those proxies, though it
applies in more contexts ([RFC 5929 §6](https://www.rfc-editor.org/rfc/rfc5929.html#section-6)).

**How the Samba values map to Windows.** smb.conf(5) says `no` matches the Windows registry value
`LdapEnforceChannelBinding=0` and `allow_sasl_without_tls_channel_bindings` matches `1`. On Windows the
policy **Domain controller: LDAP server channel binding token requirements** sets the same thing with the
values *Never*, *When supported* and *Always* (KB4520412). Microsoft's path on Windows is to audit first:
DC events 2886 to 2889 report clients that bind unsigned or in clear text, so they can be fixed before
the requirement goes on (Microsoft Learn, How to enable LDAP signing).

</details>

```quiz
question: "A client binds with Kerberos inside TLS on port 636, but its library sends no channel binding value. dc1 runs the default ldap server require strong auth = yes. What happens, and which setting would let it in?"
choices:
  - text: "dc1 refuses it; allow_sasl_without_tls_channel_bindings would accept it, at the cost of the relay protection"
    correct: true
    why: "yes requires correct channel bindings on SASL binds over TLS; the looser value ignores missing bindings, which smb.conf(5) says to use only if yes isn't possible."
  - text: "dc1 accepts it: TLS alone is enough for SASL binds under yes"
    why: "Under yes, SASL binds over TLS must carry correct channel bindings; that is the point of the default."
  - text: "dc1 refuses it, and only ldap server require strong auth = no would accept it"
    why: "no would accept it too, but it also re-allows clear-text simple binds; the middle value is the narrower exception."
```

## Part 2 — SMB signing

Members reach the DCs over SMB too: Group Policy and logon scripts come from the `SYSVOL` and `NETLOGON`
shares, and files come from file servers such as fs1.

**Threat:** someone in the middle changes SMB messages, or relays a sign-in to another server.

**Defense:** **SMB signing**: every message carries a signature made from the session key, so a changed
message no longer matches, and the signature also confirms who sent it and to whom, which Microsoft says
prevents relay attacks (Microsoft Learn, Overview of SMB signing).

Signing happens if *either* end requires it; it is skipped only when neither does.

| | Samba (smb.conf) | Windows (Group Policy) |
|---|---|---|
| server requires signing | `server signing = mandatory`; the default, `default`, already means required on an AD DC and not required elsewhere | **Microsoft network server: Digitally sign communications (always)** = *Enabled* |
| client requires signing | `client signing = required` (the default offers signing but doesn't require it) | **Microsoft network client: Digitally sign communications (always)** = *Enabled* |
| old SMB1 off | `server min protocol = SMB2_02` (the default) | the SMB1 service has not been installed by default since Windows 10 |

So dc1 and dc2 already require signing; fs1, a member file server, doesn't until you set `server signing
= mandatory`, which `ad-domain-file-share` does (smb.conf(5), `server signing`, `client signing`, `server min
protocol`).

Microsoft adds two habits that keep the session key strong: use Kerberos, not NTLM, and reach shares by
their real name, not an IP address or a DNS alias, because those make Windows fall back to NTLM (Microsoft
Learn, Overview of SMB signing). By default Windows DCs require signing too.

```show
title: "When is an SMB session signed?"
text: "Step through the four combinations of client and server settings."
simplifies: "Shows SMB 2 and later only, where signing is either required or not; SMB1's extra 'enabled' setting is left out."
scene:
  type: table
  from: "Microsoft Learn, SMB signing overview; smb.conf(5) Samba 4.22, server signing"
tables:
  "signing":
    columns: [who requires signing, signed]
    rows:
      - ["neither", "?"]
      - ["client only", "?"]
      - ["server only", "?"]
      - ["both", "?"]
simulate:
  - caption: "Neither end requires it: the session isn't signed. This is a Samba member file server on its defaults, with a client on its defaults."
    tables: {"signing": {set: [["neither", "no"]]}}
    mark: {"signing": {"neither": bad}}
  - caption: "The client requires it: signed, even though the server doesn't ask."
    tables: {"signing": {set: [["client only", "yes"]]}}
  - caption: "The server requires it: signed. This is every AD DC, Samba or Windows, on its defaults, and fs1 after server signing = mandatory."
    tables: {"signing": {set: [["server only", "yes"]]}}
  - caption: "Outcome: both require it, signed. One end requiring signing is enough, so the baseline makes every server require it and does not depend on each client."
    tables: {"signing": {set: [["both", "yes"]]}}
```

```quiz
question: "fs1 is a Samba member file server with server signing left at its default. Does it require SMB signing?"
choices:
  - text: "No: the default requires signing only on an AD DC, so fs1 needs server signing = mandatory"
    correct: true
    why: "smb.conf(5) says the default means required when the server role is AD DC and not required otherwise."
  - text: "Yes: Samba requires signing on every server by default"
    why: "Only the AD DC role requires it by default; a member server doesn't."
  - text: "It doesn't matter, because SMB signing can't be turned on for a member"
    why: "Any Samba server can require signing with server signing = mandatory."
```

<details class="deeper"><summary>Going deeper: how SMB signs, and why the session key matters</summary>

**The algorithm depends on the dialect.** SMB1 signed with MD5. SMB 2.02 moved to HMAC-SHA-256, SMB 3.0 to
AES-CMAC, and Windows Server 2022 and Windows 11 added AES-128-GMAC (Microsoft Learn, Overview of SMB
signing).

The reason Microsoft gives for the later ones is speed: AES-based algorithms "can significantly accelerate"
the work on CPUs with AES instructions, and Windows negotiates AES-128-GMAC as the "better-performing"
choice when both ends support it ([Microsoft Learn, SMB security
enhancements](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-security)).

Signing protects integrity only; keeping the content private is SMB encryption's job, which Microsoft says
has "a notable performance operating cost" (SMB security enhancements).

Samba lists the same three for the SMB 3.1.1 dialect, in its order of preference: the default of
`server smb3 signing algorithms` is `AES-128-GMAC, AES-128-CMAC, HMAC-SHA256`. Its man page adds that
HMAC-SHA256 is the only algorithm SMB 2.02 and 2.10 have, and AES-128-CMAC the only one for 3.0 and 3.0.2
(smb.conf(5)).

**Every key comes from the session key.** Microsoft's overview says all keys used for SMB 2 and 3
signing and encryption are derived from the session key, and the session key from the sign-in. So the
sign-in sets the strength: a Kerberos sign-in starts with a strong random key, an NTLM sign-in with one
derived from the password. That is why the same page asks for Kerberos and for reaching shares by their
real name, since an IP address or a DNS alias makes Windows fall back to NTLM.

**Hardened paths.** Windows clients have a rule of their own for the two shares Group Policy comes from:
with what Microsoft calls Universal Naming Convention (UNC) hardening, the client requires signing when it
talks to `SYSVOL` and `NETLOGON`, and goes further
by requiring Kerberos (Microsoft Learn, Overview of SMB signing). The DC side already matches: a Samba
DC requires signing on its defaults (Part 2's table).

**Finding the devices that can't sign.** From Windows 11 24H2, administrators can turn on auditing for
clients or servers that don't support SMB signing or encryption, before requiring it (Microsoft Learn,
Overview of SMB signing). On Samba, `ad-domain-file-share` shows the difference from the client side, by
counting signed messages in `smbclient`'s debug output.

</details>

```quiz
question: "A laptop opens \\\\10.40.0.11\\netlogon by IP address instead of by dc1's name. dc1 requires signing. What does Microsoft say weakens?"
choices:
  - text: "The sign-in falls back to NTLM, so the session key the signatures come from starts weaker"
    correct: true
    why: "A share reached by IP address or alias can't get a Kerberos ticket, and every SMB signing key is derived from the session key of the sign-in."
  - text: "Nothing: signing is required, so the connection is as strong as any other"
    why: "Signing still happens, but its keys come from a weaker NTLM session key."
  - text: "Signing is turned off for connections by IP address"
    why: "dc1 still requires signing; what changes is the method that produces the key."
```

## Part 3 — NTLM: version 1 off, the rest limited

Kerberos is the normal way to sign in to a domain. **NTLM** (NT LAN Manager) is the older
challenge-and-response method that Windows falls back to when Kerberos can't be used, for example when
a server is reached by IP address or isn't in the domain (Microsoft Learn, LAN Manager authentication
level).

**Threat:** NTLM sign-ins can be replayed, relayed by a man in the middle, or guessed by brute force
(Microsoft Learn, Restrict NTLM in this domain), and the older LAN Manager (LM) and NTLMv1 responses are
the weakest.
**Defense:** refuse LM and NTLMv1 everywhere, then find and remove the remaining NTLM use so Kerberos
does the work. Microsoft has deprecated every NTLM version, and NTLMv1 is removed from Windows 11 24H2
and Windows Server 2025 (Microsoft Learn, Deprecated features).

| | Samba (smb.conf on each DC) | Windows (Group Policy) |
|---|---|---|
| refuse LM and NTLMv1 | `ntlm auth = ntlmv2-only` (the default); `lanman auth = no` (the default, deprecated since Samba 4.11) | **Network security: LAN Manager authentication level** = *Send NTLMv2 response only. Refuse LM & NTLM* |
| turn NTLM off | `ntlm auth = disabled` | **Network security: Restrict NTLM: NTLM authentication in this domain** = a *Deny* value, after auditing |
| find who still uses NTLM | the authentication audit log of Part 8, whose events name the method used | **Network security: Restrict NTLM: Audit NTLM authentication in this domain** |

The `ntlm auth` values, from loosest to strictest (smb.conf(5)):

- `ntlmv1-permitted` (alias `yes`) allows NTLMv1.
- `mschapv2-and-ntlmv2-only` allows NTLMv1 only when the client says it is doing MSCHAPv2.
- `ntlmv2-only` (alias `no`), the default, allows NTLMv2 only.
- `disabled` accepts no NTLM at all.

The man page warns that `disabled` also breaks sign-ins that Windows and Samba read-only DCs forward, so
test first. Microsoft gives the same advice for Windows: set the Audit policy to the value you plan to use,
read the NTLM operational log, add exceptions, and only then deny.

```show
title: "What each ntlm auth value lets in"
text: "Step from the loosest value to the strictest and see which sign-in methods dc1 still accepts."
simplifies: "Kerberos is shown for comparison; ntlm auth doesn't change it. MSCHAPv2 is shown as one column, the case mschapv2-and-ntlmv2-only allows."
scene:
  type: table
  from: "smb.conf(5) Samba 4.22, ntlm auth and lanman auth"
tables:
  "dc1 accepts":
    columns: [ntlm auth, NTLMv1, NTLMv1 for MSCHAPv2, NTLMv2, Kerberos]
    rows:
      - ["ntlmv1-permitted", "yes", "yes", "yes", "yes"]
      - ["mschapv2-and-ntlmv2-only", "no", "yes", "yes", "yes"]
      - ["ntlmv2-only (default)", "no", "no", "yes", "yes"]
      - ["disabled", "no", "no", "no", "yes"]
simulate:
  - caption: "ntlmv1-permitted lets NTLMv1 in. It is also the only value that lets lanman auth work at all."
    mark: {"dc1 accepts": {"ntlmv1-permitted": bad}}
  - caption: "mschapv2-and-ntlmv2-only lets NTLMv1 in only when the client says it is doing MSCHAPv2."
    mark: {"dc1 accepts": {"mschapv2-and-ntlmv2-only": warn}}
  - caption: "ntlmv2-only, the default: NTLMv1 is refused. This is the baseline's minimum."
    mark: {"dc1 accepts": {"ntlmv2-only (default)": ok}}
  - caption: "Outcome: disabled leaves Kerberos only. It is the goal once auditing shows nothing still needs NTLM, and it breaks forwarded sign-ins from read-only DCs, so it is a decision, not a default."
    mark: {"dc1 accepts": {"disabled": info}}
```

```quiz
question: "A Samba DC runs with ntlm auth at its default. A very old client tries to sign in with NTLMv1. What happens?"
choices:
  - text: "It is refused: the default, ntlmv2-only, accepts NTLMv2 but not NTLMv1"
    correct: true
    why: "smb.conf(5) gives ntlmv2-only as the default: NTLMv1 is not allowed, NTLMv2 is."
  - text: "It is accepted, because Samba allows every NTLM version for compatibility"
    why: "That is ntlmv1-permitted, which you have to set on purpose."
  - text: "It is refused, and so is NTLMv2: the default turns NTLM off"
    why: "Turning NTLM off is ntlm auth = disabled, which is not the default."
```

In `ad-domain-secure-defaults` you set `ntlm auth = disabled` on dc1 and try two sign-ins to its
`netlogon` share from ws1 with `smbclient`, first with NTLM (`--use-kerberos=disabled`) and then with
alice's Kerberos ticket. The test run printed, for the two together:

```text
Can't load /etc/samba/smb.conf - run testparm to debug it
session setup failed: NT_STATUS_NTLM_BLOCKED
  ..                                  D        0  Thu Dec 24 03:50:50 2026

		59848952 blocks of size 1024. 18192724 blocks available
```

The first line is ws1 noting it has no Samba configuration of its own, which is harmless.
`NT_STATUS_NTLM_BLOCKED` is dc1 refusing the NTLM sign-in; the listing after it is the Kerberos sign-in,
which `ntlm auth` doesn't touch.

<details class="deeper"><summary>Going deeper: why NTLM can be relayed and Kerberos can't, in three messages</summary>

**NTLM is three messages.** The client sends NEGOTIATE, the server answers with CHALLENGE, a random
number, and the client sends AUTHENTICATE, a response computed from the challenge and the user's password
hash (Microsoft, NTLM protocol specification §1.3.1.1). A domain member can't check the response itself, because it doesn't
hold the user's hash; it passes it to a DC, which can.

**What makes relay possible.** Nothing in the basic exchange says *which* server the client meant to
reach. A machine in the middle can open its own connection to a real server, take that server's
challenge, hand it to the victim as if it were its own, and pass the victim's answer back. The real
server sees a correct response and signs the relay in as the victim. That is the threat Part 2's signing
and Part 1's channel binding answer: signing keys come from the session key, which the relay never
learns, and channel binding ties the sign-in to one TLS connection.

**What Kerberos does differently.** A Kerberos service ticket is made for one service principal, such as
`cifs/fs1.ad.harbor.test`, and is locked with that service's own key (`krb-primer`). Another server can't
read it, so passing it on gains nothing. This is why the long-term goal in Microsoft's guidance is to
find the remaining NTLM use and remove it, not just to tighten it.

**Where Samba says which method was used.** Each authentication event in Samba's JSON audit log carries
a `passwordType` field. For NTLM sign-ins, Samba's source gives it values such as `NTLMv1`, `NTLMv2` and
`MSCHAPv2` (Samba source, `auth/auth_log.c`). Searching the log for `NTLMv1` and `NTLMv2` before setting a
stricter `ntlm auth` is Samba's equivalent of Windows' Audit NTLM policy; Part 8 turns the log on.

</details>

```quiz
question: "You plan to set ntlm auth = disabled on both DCs. What do you do first, according to both the Samba man page and Microsoft's guidance?"
choices:
  - text: "Find out who still signs in with NTLM, from the logs, and fix or except those clients before denying it"
    correct: true
    why: "Microsoft says audit, read the log, add exceptions, then deny; smb.conf(5) warns that disabled also breaks sign-ins forwarded by read-only DCs."
  - text: "Nothing: Kerberos takes over for every client automatically"
    why: "Clients that reach a server by IP address, or aren't in the domain, can't use Kerberos and simply fail."
  - text: "Turn off SMB signing, because it needs NTLM"
    why: "Signing works with Kerberos session keys too; it is not tied to NTLM."
```

## Part 4 — Kerberos: AES only

`krb-reading-trust` explained why RC4 is deprecated: an unsalted key made with MD4, the same key as the
NTLM hash (RFC 8429).

**Why was RC4 in Kerberos at all?** Its own specification, RFC 4757, says so. It documents the encryption
types of the Windows 2000 Kerberos. On upgrade from Windows NT 4.0, accounts had no DES key for standard
Kerberos, so the RC4-HMAC key is "the same as the existing Windows NT key (NT Password Hash) for
compatibility reasons" ([RFC 4757 §2](https://www.rfc-editor.org/rfc/rfc4757.html#section-2)).

RFC 8429 names the cost. That unsalted choice was made to ease migration from NTLM, so a server holding NT
hashes also holds Kerberos keys (§5.3), and the same hash works in every realm, which makes precomputed
tables possible (§5.2). RFC 8429 moved RFC 4757 to Historic (§7).

<details class="deeper"><summary>Going deeper: who wrote the RC4 specifications</summary>

RFC 4757 was written by Karthik Jaganathan, Larry Zhu and John Brezak of Microsoft and
published in December 2006 ([RFC 4757](https://www.rfc-editor.org/rfc/rfc4757.html)). RFC 8429, by Benjamin
Kaduk and Michiko Short, followed in October 2018 ([RFC 8429](https://www.rfc-editor.org/rfc/rfc8429.html)).

</details>

In AD, RC4 matters most for **service tickets**.

**Threat:** a service ticket is locked with a key made from the service account's password, and someone
who gets a copy can try to guess that password offline; an RC4 key makes each guess cheaper. Microsoft
names this Kerberoasting (Microsoft Learn, Detect and remediate RC4 usage). **Defense:** AES keys only,
and long random passwords for service accounts (Part 7).

| | Samba (smb.conf on each DC) | Windows |
|---|---|---|
| types the KDC itself will use | `kdc supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96` (the default also includes `arcfour-hmac-md5`) | **Network security: Configure encryption types allowed for Kerberos** = *AES128_HMAC_SHA1*, *AES256_HMAC_SHA1* |
| types assumed for accounts with no `msDS-SupportedEncryptionTypes` | `kdc default domain supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96` | registry value `DefaultDomainSupportedEncTypes` on each DC, `0x18` for AES only |
| no RC4 session keys for old clients | `kdc force enable rc4 weak session keys = no` (the default) | |

The middle row is the subtle one. Each account may carry `msDS-SupportedEncryptionTypes`, the list of types
its service supports. When it is missing or 0, the KDC uses the domain default.

Samba's default is RC4 ticket keys with AES session keys, which is why the baseline writes AES there
explicitly (smb.conf(5), `kdc default domain supported enctypes`). Windows has the same setting in the
registry.

Microsoft announced it would stop assuming RC4 by default on its DCs by the end of the second quarter of
2026, and Windows Server 2025 DCs don't issue RC4 TGTs at all (Microsoft Learn, Detect and remediate RC4
usage).

One catch: a key exists only once a password has been set, because each key is made from the password.
The Samba 4.17 release notes state that AES keys are stored by default in every Samba domain at function
level 2008 or higher, as Harbor's is. An account whose password was set before its domain stored AES keys
has none until the password changes; Microsoft's fix is the same, reset the password (Microsoft Learn,
Detect and remediate RC4 usage).

```show
title: "Which key locks a service ticket"
text: "Step through Harbor's service accounts and see which ticket key each one gets, before and after the baseline."
simplifies: "Only ticket keys are shown; session keys and the KDC's choice between AES-256 and AES-128 are left out. svc-web, svc-backup and svc-report are example accounts; svc-web stands for any account whose msDS-SupportedEncryptionTypes lists AES."
scene:
  type: table
  from: "smb.conf(5) Samba 4.22, kdc default domain supported enctypes; Microsoft Learn, RC4 usage"
tables:
  "service accounts":
    columns: [account, msDS-SupportedEncryptionTypes, has AES key, ticket key]
    rows:
      - ["svc-web", "AES listed", "yes", "?"]
      - ["svc-backup", "missing", "yes", "?"]
      - ["svc-report", "missing", "no (old password)", "?"]
simulate:
  - caption: "With Samba's defaults, svc-web lists AES in msDS-SupportedEncryptionTypes, so its tickets are locked with AES."
    tables: {"service accounts": {set: [["svc-web", "AES listed", "yes", "AES"], ["svc-backup", "missing", "yes", "?"], ["svc-report", "missing", "no (old password)", "?"]]}}
    mark: {"service accounts": {"svc-web": ok}}
  - caption: "svc-backup has no msDS-SupportedEncryptionTypes. The default domain value is RC4 ticket keys, so its tickets are locked with RC4: the weak case."
    tables: {"service accounts": {set: [["svc-web", "AES listed", "yes", "AES"], ["svc-backup", "missing", "yes", "RC4"], ["svc-report", "missing", "no (old password)", "?"]]}}
    mark: {"service accounts": {"svc-backup": bad}}
  - caption: "The baseline sets kdc default domain supported enctypes to the AES types. svc-backup's tickets are now locked with AES."
    tables: {"service accounts": {set: [["svc-web", "AES listed", "yes", "AES"], ["svc-backup", "missing", "yes", "AES"], ["svc-report", "missing", "no (old password)", "?"]]}}
    mark: {"service accounts": {"svc-backup": ok}}
  - caption: "svc-report's password was set before AES keys were stored, so it has no AES key and can't get an AES ticket. The KDC no longer offers RC4, so its service fails until the password is reset."
    tables: {"service accounts": {set: [["svc-web", "AES listed", "yes", "AES"], ["svc-backup", "missing", "yes", "AES"], ["svc-report", "missing", "no (old password)", "none until reset"]]}}
    mark: {"service accounts": {"svc-report": warn}}
  - caption: "Outcome: AES only is two settings plus a password reset for any account that lacks AES keys. Find those accounts before the switch, as Microsoft's guide says: audit first, then remove RC4."
```

```quiz
question: "A Samba DC keeps kdc default domain supported enctypes at its default. What key locks tickets for a service account with no msDS-SupportedEncryptionTypes?"
choices:
  - text: "RC4: the default assumes RC4 ticket keys for such accounts, with AES session keys"
    correct: true
    why: "smb.conf(5) gives the default as arcfour-hmac-md5 plus AES session keys, so the baseline writes the AES types there."
  - text: "AES-256, because Samba never uses RC4"
    why: "RC4 is still in Samba's defaults for kdc supported enctypes and for accounts that don't list their types."
  - text: "None: the KDC refuses accounts without the attribute"
    why: "The KDC falls back to the domain default; it doesn't refuse the account."
```

What does it look like from a client? In `ad-domain-secure-defaults` a small `krb5.conf` on ws1 offers
the KDC RC4 and nothing else, as a very old client would, and asks for a TGT for alice before and after
the two KDC settings change.

```show
title: "A client that only knows RC4, before and after the baseline"
text: "Step through the same RC4-only kinit on ws1, once on Samba's defaults and once after AES only."
simplifies: "The command is the lab's, with its krb5.conf left out (it lists arcfour-hmac as the only type); in the lab, alice's password is piped in with echo. The tab before 'renew until' is left out."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "#"
  from: "ad-domain-secure-defaults test run, ws1 against Samba 4.22.11 on dc1"
simulate:
  - caption: "On Samba's defaults, the RC4-only client asks for a TGT and gets one."
    run:
      cmd: "KRB5_CONFIG=/tmp/r.conf KRB5CCNAME=FILE:/tmp/r kinit alice; klist -e -c FILE:/tmp/r"
      out: |
        Password for alice@AD.HARBOR.TEST: 
        Warning: Your password will expire in 41 days on Fri Feb  5 04:51:01 2027
        Warning: encryption type arcfour-hmac used for authentication is deprecated and will be disabled
        Ticket cache: FILE:/tmp/r
        Default principal: alice@AD.HARBOR.TEST

        Valid starting     Expires            Service principal
        12/25/26 04:56:46  12/25/26 14:56:46  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
        renew until 12/26/26 04:56:46, Etype (skey, tkt): DEPRECATED:arcfour-hmac, aes256-cts-hmac-sha1-96
  - caption: "skey is the session key the client will use: RC4, marked DEPRECATED by ws1's own Kerberos library. The DC agreed to it because the client offered nothing else."
    run: {hl: {"DEPRECATED:arcfour-hmac": bad}}
  - caption: "tkt is the key that locks the TGT itself: the krbtgt account's AES-256 key. Only the DC ever reads it, so the client's limits don't change it."
    run: {hl: {"aes256-cts-hmac-sha1-96": ok}}
  - caption: "After kdc supported enctypes and kdc default domain supported enctypes are set to the AES types on both DCs, the same request is refused before any password is asked for."
    run:
      cmd: "KRB5_CONFIG=/tmp/r.conf KRB5CCNAME=FILE:/tmp/r kinit alice"
      out: |
        kinit: KDC has no support for encryption type while getting initial credentials
      hl: {"KDC has no support for encryption type": warn}
  - caption: "Outcome: modern clients, which offer AES first, see no change; only the client that can do nothing but RC4 is turned away. That is the trade the baseline makes, and why it starts with finding such clients."
```

<details class="deeper"><summary>Going deeper: how the KDC picks a key, and what the numbers mean</summary>

**Three lists meet.** For each ticket, the KDC has to agree on two keys: the key that locks the ticket,
chosen from the keys the *service* account has, and the session key, which the client and service will
share. The client sends the types it supports in its request; the service's types come from its
`msDS-SupportedEncryptionTypes`, or the domain default when that is missing or 0; and the KDC only ever
uses types in its own `kdc supported enctypes` (smb.conf(5); Microsoft Learn, Detect and remediate RC4
usage). The lab's run above shows the split: the client's limit gave an RC4 *session* key, while the
*ticket* stayed locked with the krbtgt account's AES-256 key.

**The bits.** Both Samba and Windows write the set as a bit mask. Samba's man page lists RC4 as 4, AES-128
as 8, AES-256 as 16, and 32 as "AES session keys allowed" even for accounts whose ticket keys are RC4
(smb.conf(5), `kdc default domain supported enctypes`). Microsoft's table uses the same values and adds
the two DES bits, 1 and 2; 0 means "not defined", which falls back to RC4 (Microsoft Learn, Detect and
remediate RC4 usage). So `0x18`, the value Microsoft gives for AES only, is 8 + 16. In
`ad-domain-secure-defaults`, `testparm` prints the two settings back as `24`, the same number in decimal.

**Why AES keys need a salt and RC4 doesn't have one.** The AES types are defined in RFC 3962: the key is
made from the password with PBKDF2 and a *salt*, normally the realm and the principal's name, so the same
password gives different keys for different accounts. The RC4 type is the account's NT hash, with no salt
(RFC 8429, which deprecates it). That is the "cheaper guess" of the threat above: one guess can be tried
against every RC4 key at once.

**Finding RC4 use on Samba.** On Windows, events 4768 and 4769 on the DCs record the ticket and session
encryption types (Microsoft Learn, Detect and remediate RC4 usage). On a Samba DC, the authentication
audit log of Part 8 does a similar job: for each sign-in at the KDC, the event's `serviceDescription` is
`Kerberos KDC`, and Samba's KDC puts the encryption type it used into the `passwordType` field (Samba
source, `source4/kdc/hdb-samba4.c`).

</details>

```quiz
question: "In the lab's run before the baseline, klist shows Etype (skey, tkt): DEPRECATED:arcfour-hmac, aes256-cts-hmac-sha1-96. What does that tell you?"
choices:
  - text: "The session key is RC4 because the client offered only RC4; the TGT itself is still locked with the krbtgt account's AES key"
    correct: true
    why: "skey is the key the client shares with the service; tkt is the key only the KDC reads. The client's limit affects the first, not the second."
  - text: "The TGT is locked with RC4 and protected with AES"
    why: "The order is session key first, then ticket key; the ticket key here is AES-256."
  - text: "The DC already refuses RC4, and the warning is cosmetic"
    why: "The ticket came back with an RC4 session key: the DC accepted RC4. After the baseline, the same request fails."
```

## Part 5 — Tiers and separate admin accounts

The settings so far protect messages. The biggest risk to a domain is simpler: an administrator's
password, or a ticket made from it, left behind on a machine an attacker controls.

**Threat:** someone who takes over an everyday workstation steals the credentials of any administrator
who signed in there, and uses them to climb to the DCs (Microsoft Learn, AD DS tier model).
**Defense:** the **tier model**: split accounts and machines by how much they control, and never use a
higher tier's credentials on a lower tier's machine.

| Tier | Controls | In Harbor |
|---|---|---|
| Tier 0 | the identity control plane: DCs, the accounts and groups that manage them, and anything with control over them (backup, monitoring, the virtualization host) | dc1, dc2, Domain Admins |
| Tier 1 | member servers and their applications | srv1, fs1, their server admins |
| Tier 2 | end-user devices and accounts | staff workstations, the help desk |

Microsoft's principles for it are short (Microsoft Learn, AD DS tier model): least privilege inside each
tier; no account used in two tiers; no everyday work with Domain Admins; a jump server takes the tier of the
highest credential used on it.

Administrators sign in from a **privileged access workstation**, a machine kept for administration only,
with no email or web browsing.

Keep Tier 0 small: Microsoft's page names "a common target" of fewer than five people with Domain
Admins-equivalent access, and no Domain Admins service accounts (Microsoft Learn, AD DS tier model, Keep
Tier 0 tightly scoped).

So each administrator has **separate accounts**: one for email and the web, with no admin rights, and
one per tier they administer. Domain Admins should hold no everyday accounts, and the built-in
Administrator account is kept for building the domain and recovery (Microsoft Learn, Implementing
least-privilege administrative models). In `ad-domain-secure-defaults` you create a separate admin account and
check that it works.

```show
title: "Where an admin's credentials may be used"
text: "Step through three sign-ins and see which ones keep the tiers apart."
simplifies: "One administrator, alice, with an everyday account and a Tier 0 account; alice-t0 is an example name. Tier 1 accounts work the same way one level down."
scene:
  type: tree
  layout: outline
  from: "Microsoft Learn, AD DS tier model (trust boundaries, privileged access workstations)"
  nodes:
    - {id: t0, label: "Tier 0: dc1, dc2"}
    - {id: paw, label: "Tier 0 admin workstation", parent: t0}
    - {id: t1, label: "Tier 1: srv1, fs1", parent: t0}
    - {id: t2, label: "Tier 2: workstations", parent: t1}
    - {id: ws, label: "alice's everyday PC", parent: t2}
simulate:
  - caption: "alice reads email and browses the web as alice, an account with no admin rights, on her everyday PC. That machine is Tier 2."
    mark: {ws: {text: "alice · ok", tone: ok}}
  - caption: "To change the domain she signs in as alice-t0, but only on the admin workstation kept for Tier 0, and from there reaches dc1."
    mark: {paw: {text: "alice-t0 · ok", tone: ok}, t0: {text: "reached from Tier 0 only", tone: ok}}
  - caption: "The mistake: typing alice-t0's password on the everyday workstation. Whoever controls that machine now has a Tier 0 credential."
    mark: {ws: {text: "alice-t0 here · exposed", tone: bad}}
  - caption: "Outcome: control flows down the tree, never up. A higher tier's password is typed only on a machine of the same tier, so a stolen workstation gives away an everyday account, not the domain."
    mark: {ws: {text: "alice · ok", tone: ok}}
```

```quiz
question: "Why does an administrator have a separate account for administration instead of adding Domain Admins rights to the everyday one?"
choices:
  - text: "So the powerful credential is never used on the machine where email and web browsing happen"
    correct: true
    why: "The tier model's rule is that higher-tier credentials are never exposed on lower-tier machines; the everyday account stays powerless."
  - text: "Because AD allows only one group membership per account"
    why: "An account can be in many groups; the reason is where the credential gets used."
  - text: "So the administrator can share the admin account with colleagues"
    why: "Sharing is exactly what the model forbids: each person has their own accounts, and no account spans two tiers."
```

<details class="deeper"><summary>Going deeper: the anti-patterns Microsoft lists, and what is Tier 0 by stealth</summary>

**Tier 0 is bigger than the DCs.** Microsoft's tier model page counts in Tier 0 everything that can
control the DCs, directly or indirectly: the built-in groups such as Backup Operators and Server
Operators, the identity services around AD, and the systems that operate or manage Tier 0, such as
backup, monitoring, patching, the hypervisor the DCs run on, antivirus and endpoint detection agents. Its
reason: these are "effectively in control of each other". In Harbor, that means whatever backs up dc1,
and the host dc1 and dc2 run on, are Tier 0 even though nobody calls them DCs.

**The anti-patterns.** The same page lists the mistakes that collapse the tiers (Microsoft Learn, AD DS
tier model):

- **Everything in Tier 0.** Calling every server Tier 0 makes Tier 0 large, the opposite of the goal.
- **Daily work with Domain Admins.** The highest credential ends up on everyday machines.
- **Agents with Domain Admins rights.** A monitoring, backup or endpoint agent that runs with Tier 0
  rights on a Tier 1 or Tier 2 host turns that host into a way into Tier 0.
- **Service accounts shared across tiers.** One account used on DCs and on member servers makes every
  member server a place to steal a Tier 0 credential.
- **Jump servers as a tier of their own.** A jump server takes the tier of the highest credential that
  touches it; one used to reach the DCs is Tier 0.

**The keyboard sets the tier.** Microsoft's phrase is that trust "starts at the first physical keyboard
used to sign in": a Tier 0 session must begin on a Tier 0 privileged access workstation, and any hop after
it stays inside the same tier. In the labs, ws1 plays that machine.

</details>

```quiz
question: "Harbor's backup server needs full control of dc1 to back it up. A Tier 1 admin also signs in to it to fix the backup software. What does the tier model say?"
choices:
  - text: "The backup server is Tier 0, so only Tier 0 accounts, signed in from a Tier 0 workstation, should manage it"
    correct: true
    why: "Microsoft counts systems that operate or manage Tier 0, backup among them, as Tier 0; a Tier 1 credential used there gives a Tier 1 attacker a path to the DCs."
  - text: "It is Tier 1, because it isn't a domain controller"
    why: "What it controls sets its tier, not what it is called; it controls dc1."
  - text: "It is in a tier of its own, between 0 and 1"
    why: "The model has no in-between tier: something that can control Tier 0 is Tier 0."
```

## Part 6 — Protected Users and AdminSDHolder

AD has two built-in ways to give powerful accounts extra protection. They have similar names and do
different jobs.

**Threat:** a powerful account's password or long-term key is left in a cache on a machine, or its
sign-in falls back to NTLM or RC4. **Defense:** the **Protected Users** group. Its members get rules
nobody can relax while they are members (Microsoft Learn, Protected Users; Samba 4.17 release notes):

- NTLM authentication is refused for them.
- Kerberos pre-authentication and TGTs don't use DES or RC4, only AES.
- Their accounts can't be delegated, constrained or unconstrained.
- Their TGTs last at most four hours and can't be renewed past that.
- On Windows computers, their credentials aren't cached, so offline sign-in stops working for them.

Samba supports the group from 4.17. If a domain doesn't have it yet, `samba-tool group add 'Protected
Users' --special` creates it; it is the group with relative ID (RID) 525. Microsoft and Samba both warn:
**never add service or computer accounts**. Microsoft adds: test before adding the most powerful admins,
because they can be locked out.

Microsoft also lists domain function level 2012 R2 as a prerequisite on Windows. Harbor runs at 2008 R2, so
check the level and test before relying on it here.

**Threat:** someone who is allowed to change permissions in an OU gives themselves control of an admin
account or group stored there. **Defense:** **AdminSDHolder**. It is an object,
`CN=AdminSDHolder,CN=System` in the domain, whose permissions are the template for a list of **protected
accounts and groups**: Domain Admins, Enterprise Admins, Schema Admins, Administrators, the Operators
groups, krbtgt and others.

On Windows a process called **SDProp** runs every 60 minutes by default on the DC that holds the
domain's PDC emulator role. It compares each protected object's permissions with the template and puts
them back if they differ. Inheritance is off on protected objects, so moving one to another OU doesn't
give it that OU's permissions (Microsoft Learn, Appendix C). Protected Users itself is not on that list.

**Samba doesn't run SDProp.** Samba's bug tracker has an open entry, "SDProp not implemented in Samba-AD",
in which a Samba developer confirms that Samba AD doesn't implement this Windows feature; the entry was
still open in March 2026 (Samba bugzilla 13954).

So on Harbor's Samba DCs, `CN=AdminSDHolder` exists, but nothing copies its permissions onto Domain Admins
or its members, and nothing puts them back after a change. On a Samba domain, the protection of admin
accounts is only what you build: admin accounts in an OU of their own, with nobody but Tier 0 given rights
on it, which is why `ad-domain-secure-defaults` puts `alice-adm` in `OU=Admins`.

```show
title: "Protected Users and AdminSDHolder side by side"
text: "Step through what each one protects and how."
simplifies: "Only the main rules are listed; Windows computers add more client-side rules for Protected Users. The 60 minutes is Windows' default interval."
scene:
  type: table
  from: "Microsoft Learn, Protected Users and Appendix C; Samba 4.17 release notes; Samba bugzilla 13954"
tables:
  "two protections":
    columns: [question, Protected Users, AdminSDHolder]
    rows:
      - ["what is it", "a group (RID 525)", "an object in CN=System"]
      - ["who is covered", "the members you add", "a fixed list of admin objects"]
      - ["what it guards", "how members sign in", "who may change the objects"]
      - ["how on Windows", "rules applied at every sign-in", "SDProp resets them (60 min)"]
      - ["how on Samba", "the same, from Samba 4.17", "nothing: no SDProp"]
      - ["never use for", "service and computer accounts", "—"]
simulate:
  - caption: "Protected Users is a group you fill. Its members get fixed sign-in rules."
    mark: {"two protections": {"what is it": {"Protected Users": info}}}
  - caption: "Those rules are about how members sign in: no NTLM, AES only, no delegation, four-hour TGTs."
    mark: {"two protections": {"what it guards": {"Protected Users": ok}}}
  - caption: "AdminSDHolder is a template of permissions. The protected list is fixed by AD; you don't add members."
    mark: {"two protections": {"what is it": {"AdminSDHolder": info}, "who is covered": {"AdminSDHolder": info}}}
  - caption: "On Windows it guards who may change those objects: a change made to a protected object's permissions is undone at the next SDProp run."
    mark: {"two protections": {"what it guards": {"AdminSDHolder": ok}, "how on Windows": {"AdminSDHolder": ok}}}
  - caption: "On Samba the template exists, but no SDProp applies it (Samba bugzilla 13954). Protected Users works the same on both."
    mark: {"two protections": {"how on Samba": {"AdminSDHolder": bad, "Protected Users": ok}}}
  - caption: "Outcome: on Windows an admin account benefits from both. On Samba, Protected Users hardens its sign-ins, and keeping it out of reach is up to you: an OU of its own, with tight permissions."
```

```quiz
question: "An administrator adds the account that runs the backup service to Protected Users. What is the problem?"
choices:
  - text: "Protected Users is for user accounts only; Microsoft and Samba both say never to add service or computer accounts"
    correct: true
    why: "The group's rules, such as four-hour TGTs and no delegation, are meant for people, and a service's password is always available on its host anyway."
  - text: "None: every account with a password should be in Protected Users"
    why: "Both sources exclude service and computer accounts."
  - text: "Protected Users would stop SDProp from resetting the account's permissions"
    why: "Protected Users and AdminSDHolder are separate mechanisms; group membership doesn't change SDProp."
```

<details class="deeper"><summary>Going deeper: what Protected Users changes in a Kerberos exchange</summary>

**The KDC enforces most of it.** Samba's 4.17 notes list what its KDC does for members of Protected
Users: NTLM is refused; TGTs encrypted with RC4 are neither issued to them nor accepted from them;
their TGTs last at most four hours; and constrained and unconstrained delegation are off. The same notes
add that tickets encrypted with AES, and *service* tickets encrypted with RC4, are not affected by the
RC4 rule (Samba 4.17 release notes). So on a domain that still allows RC4 for some services, Protected
Users hardens the member's own TGT, not every ticket they touch.

**The four hours change daily work.** In `ad-domain-secure-defaults` the test run's TGT lasted ten
hours, the default. A member of Protected Users would have to sign in again after four, which is the
point: a stolen TGT is useful for less time.

**The client enforces the rest.** Microsoft lists rules that only a Windows client can apply, such as not
caching the member's credentials, so offline sign-in stops working for them (Microsoft Learn, Protected
Users). Linux members and Samba DCs don't apply those, so on Harbor the group's value is the KDC side.

**Why the group is "special".** Samba's notes say the group is identified in the domain by its relative
ID, 525, and that this is why the group, if missing, should be created only with `samba-tool group add
'Protected Users' --special`, which gives it that RID (Samba 4.17 release notes). Microsoft's page lists
the same RID. A group that only carries the name, with another RID, isn't the one the KDC looks for.

</details>

```quiz
question: "On Harbor's Samba DCs, someone with rights on an OU changes the permissions on an admin account stored there. What puts the permissions back?"
choices:
  - text: "Nothing automatic: Samba doesn't run SDProp, so AdminSDHolder is a template nothing applies"
    correct: true
    why: "Samba bug 13954 records that SDProp isn't implemented; on Samba the defense is keeping admin accounts in an OU nobody else has rights on."
  - text: "SDProp, within 60 minutes, as on Windows"
    why: "That is Windows' behavior; Samba has no SDProp."
  - text: "Protected Users, if the account is a member"
    why: "Protected Users changes how members sign in, not who may change their account's permissions."
```

## Part 7 — Keys and passwords: krbtgt, service accounts and PSOs

The last piece of the baseline is the secrets themselves.

**Threat:** anyone who learns the krbtgt key can make TGTs the KDC accepts, for any user, because the krbtgt
key locks every TGT (`krb-reading-trust`).

**Defense:** change the krbtgt password, **twice**, with a wait between. The krbtgt account's password
history holds its two most recent passwords, so one change leaves the old one in the history; the second
change clears it out. Wait at least the longest ticket lifetime between the two (Windows' default is 10
hours) so tickets issued before the first change expire and nobody's sign-in breaks (Microsoft Learn, AD
Forest Recovery, Reset the krbtgt password).

When this module was built, a TGT from `kinit` on ws1 in Harbor's Samba domain was also valid for 10 hours:

```text
Valid starting     Expires            Service principal
12/24/26 02:28:43  12/24/26 12:28:43  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/25/26 02:28:43
```

On Samba, the Samba Security Documentation page on the wiki says three things. Samba as an AD DC does not
roll the krbtgt key over on its own. The Kerberos protocol carries a key version number with each ticket, so
tickets made with an older key can still be accepted.

And for a manual roll-over, the Samba sources ship a script, `source4/scripting/chgkrbtgtpass`, to be run
twice in an emergency "to remove the old key from the previous password slot". That is the same two-step
idea as Microsoft's procedure. The script is part of the source tree; check that your Samba packages include
it before you plan around it.

**Threat:** a service account with a short, human-chosen password that never changes is the easy target
for the offline guessing of Part 4. **Defense:** long random passwords for services, or better, a
**group managed service account** (gMSA), whose password the DCs compute and change on their own; the
servers allowed to use it fetch the current and previous password from a DC (Microsoft Learn, Group
Managed Service Accounts overview). Samba supports gMSAs from 4.21; they need a Key Distribution Service
(KDS) root key, made with `samba-tool domain kds root_key create` (Samba 4.21 release notes). Microsoft
adds: always give managed service accounts AES in their supported types.

**Threat:** administrators' passwords follow the same weak rules as everyone else's. **Defense:** a
**fine-grained password policy**, which Samba calls a **Password Settings Object** (PSO): a stricter
password and lockout policy for one group, such as the admins, while the domain policy covers everyone
else (Samba wiki, Password Settings Objects; Microsoft Learn, Fine-grained password policies).

| | Samba (samba-tool) | Windows |
|---|---|---|
| domain password policy | `samba-tool domain passwordsettings show`, `set` | Default Domain Policy |
| a stricter policy for a group | `samba-tool domain passwordsettings pso create`, then `pso apply` to the group | Active Directory Administrative Center, **Password Settings Container**, or `New-ADFineGrainedPasswordPolicy` |
| which policy a user gets | `samba-tool domain passwordsettings pso show-user` | **View Resultant Password Settings** |

A PSO applies to users and global security groups. When several apply to one user, the one with the
**lowest precedence number** wins, and one applied to the user directly beats one that comes through a
group (Samba wiki, Password Settings Objects). Samba has PSOs from 4.9, and the wiki says to create them
with samba-tool, because PSOs made by hand are ignored. You make one for Harbor's admins in `ad-domain-users-ous`.

```show
title: "Rotating the krbtgt key"
text: "Step through two password changes and see which keys the DC still accepts for TGTs already handed out."
simplifies: "Keys are named by password version; the DCs' use of the previous key follows Microsoft's procedure for Windows. The 10-hour wait is Windows' default ticket lifetime. Replication to dc2 between steps is left out."
scene:
  type: table
  from: "Microsoft Learn, AD Forest Recovery: Reset the krbtgt password"
tables:
  "krbtgt keys on the DCs":
    columns: [key, accepted for TGTs]
    rows:
      - ["k1 (current)", "yes"]
  "TGTs in use":
    columns: [holder, locked with, still valid]
    rows:
      - ["alice", "k1", "yes"]
simulate:
  - caption: "Before: every TGT is locked with k1. Suppose k1 may have been copied."
    mark: {"krbtgt keys on the DCs": {"k1 (current)": warn}}
  - caption: "First change: the DCs make k2 and lock new TGTs with it. k1 stays in the history of two, so alice's TGT still works."
    tables: {"krbtgt keys on the DCs": {set: [["k2 (current)", "yes"], ["k1 (previous)", "yes"]]}, "TGTs in use": {set: [["alice", "k1", "yes"], ["bob", "k2", "yes"]]}}
    mark: {"krbtgt keys on the DCs": {"k1 (previous)": warn}}
  - caption: "Wait at least the longest ticket lifetime, 10 hours by default. alice's k1 TGT has expired; she has a new one locked with k2."
    tables: {"TGTs in use": {set: [["alice", "k2", "yes"], ["bob", "k2", "yes"]]}}
  - caption: "Second change: k3 becomes current, k2 previous, and k1 is gone. Anything made with k1 is now refused."
    tables: {"krbtgt keys on the DCs": {set: [["k3 (current)", "yes"], ["k2 (previous)", "yes"], ["k1", "no"]]}}
    mark: {"krbtgt keys on the DCs": {"k1": bad, "k3 (current)": ok}}
  - caption: "Outcome: two changes remove the old key; the wait between them means nobody's real TGT broke. Changing twice at once would have cut off every TGT locked with k1 before it expired."
```

```quiz
question: "Why is the krbtgt password changed twice, with a wait between the changes?"
choices:
  - text: "AD keeps the two most recent passwords, so only the second change removes the old key; the wait lets tickets made with it expire first"
    correct: true
    why: "Microsoft's procedure: the krbtgt password history is 2, and the wait should be longer than the maximum ticket lifetime."
  - text: "Because the first change only applies to dc1 and the second to dc2"
    why: "Each change replicates to every DC; the reason is the password history of two."
  - text: "Because a password must be changed twice before Samba stores an AES key"
    why: "One password change creates AES keys; the double change is about removing the old krbtgt key."
```

<details class="deeper"><summary>Going deeper: key version numbers, and why the wait is "at least the ticket lifetime"</summary>

**Every key has a version.** Each time an account's password changes, its keys get a new key version
number, and every ticket says which version locked it. A service, or the KDC for a TGT, looks up the key
with that version. This is how a ticket made just before a change still works after it: the DC still
holds the previous key under the previous number (Samba wiki, Samba Security Documentation, Key
rollover). The same page says the same mechanism lets a member's keytab hold old keys, so a member
accepts tickets made with its previous machine password.

**Why two changes, not one.** The krbtgt account's password history is 2: it holds the two most recent
passwords, and resetting twice clears any old password from it (Microsoft Learn, Reset the krbtgt
password). The Samba page gives the reason in Kerberos terms: tickets made with the key in the previous
slot can still be accepted, so a key someone may have copied stays useful until a second change pushes
it out of that slot (Samba wiki, Samba Security Documentation).

**Why wait between them.** Real TGTs made with the old key are valid until they expire. If both changes
happen at once, the old key disappears while those TGTs are still in use, and every holder has to sign
in again; services that hold TGTs may fail. Waiting at least the maximum ticket lifetime, 10 hours by
default on Windows and also what Harbor's `kinit` showed, lets them expire first.

**When to do it.** Microsoft documents the double reset as a step of recovering a forest, and its page
also says the wait must be longer than the maximum ticket lifetime if that was changed from 10 hours. The
Samba wiki offers its script for "an emergency situation". Both fit the threat above: whenever the key
may have been copied, it has to go, twice.

</details>

<details class="deeper"><summary>Going deeper: how a gMSA's password works without anyone knowing it</summary>

**Nobody sets the password.** A group managed service account's password is computed by the DCs from a
root key, the Key Distribution Service (KDS) root key, and changes on a schedule. The servers allowed to
use the account ask a DC for the current password and the previous one, so a change never cuts off a
running service (Microsoft Learn, Group Managed Service Accounts overview).

**On Samba.** Samba supports gMSAs from 4.21, and the root key is made with `samba-tool domain kds
root_key create` (Samba 4.21 release notes). Microsoft adds a rule that matters for this baseline: give
managed service accounts AES in their supported encryption types, so Part 4's AES-only domain still serves
them. The list of hosts allowed to fetch the password is a security setting too: any host on it can act
as the service, so it names only the servers that run it.

**Why it beats a long random password.** A long random password set by hand removes the guessing problem
of Part 4, but it still has to be stored somewhere and changed by someone. A gMSA has neither problem:
the DCs change it, and no person ever knows it.

</details>

```quiz
question: "An administrator applies a strict PSO to the built-in Administrators group instead of to Domain Admins. What happens to the admins' passwords?"
choices:
  - text: "Nothing: the Samba wiki says a PSO applied to a built-in group has no effect, so the domain policy still applies"
    correct: true
    why: "Built-in groups are left out of the PSO calculation; apply PSOs to a global security group such as Domain Admins, or to users."
  - text: "The PSO applies to every member of Administrators, as with any group"
    why: "That is the trap: built-in groups don't count for PSOs (Samba wiki)."
  - text: "The PSO applies, but only after the next password change"
    why: "It doesn't apply at all through a built-in group, before or after a change."
```

<details class="deeper"><summary>Going deeper: how a DC works out which password policy applies</summary>

**One answer per user.** Whatever PSOs exist, each user ends up with exactly one policy. Samba computes
it and shows it in a constructed attribute on the user object, `msDS-ResultantPSO`, the name of the PSO
that applies; `samba-tool domain passwordsettings pso show-user` reads the same answer (Samba wiki,
Password Settings Objects). On Windows, **View Resultant Password Settings** in the Active Directory
Administrative Center does the same (Microsoft Learn, Fine-grained password policies).

**The order of the rules** (Samba wiki, Password Settings Objects):

1. PSOs linked to the user directly come first; if there is one or more, the lowest precedence number
   among them wins.
2. Otherwise, PSOs reaching the user through groups are compared, again lowest number first.
3. If none applies, the domain's own policy does (`passwordsettings show`).

**Two traps.** PSOs must be created with `samba-tool`, because only PSOs in the Password Settings
Container count, and a PSO applied to a *built-in* group has no effect (Samba wiki). Microsoft adds that
PSOs apply only to users and global security groups (Microsoft Learn, Fine-grained password policies).
Domain Admins is a global security group (Microsoft Learn, Active Directory security groups), which is
why `ad-domain-users-ous` can apply admins-pso to it.

**Where you see it work.** In `ad-domain-users-ous`, `pso show-user administrator` ends with "PSO applies
to user via group membership", and then a password that the domain policy would accept is refused:

```text
ERROR: Failed to set password for user 'administrator': (19, '0000052D: Constraint violation - check_password_restrictions: the password is too short. It should be equal to or longer than 16 characters!')
```

The refusal comes when the password is set: that is the moment the PSO's length and complexity rules are
checked against it.

</details>

## Part 8 — Audit logs, and who may add computers

Everything so far makes the domain harder to misuse. This last Part makes it answer two questions after
the fact: who signed in, failed, or changed something, and could an ordinary account have added a machine
to the domain?

The lab `ad-domain-secure-defaults` keeps this order: its Part 5 checks the last refusal, the plain LDAP
simple bind of Part 1, and its Part 6 does this Part on Harbor's two DCs.

**Threat:** a password is being guessed, an account is quietly added to Domain Admins, or NTLM is still in
use, and nobody can tell, because the DCs keep no record. **Defense:** turn on the DCs' **audit log** and
collect it on a central log server, as the Samba wiki suggests (Samba wiki, Setting up Audit Logging).

Samba writes audit events as **debug classes** of its normal log, each with a level (smb.conf(5), `log
level`). You turn them on in `[global]` on every DC, because events are logged only on the DC where they
happened (Samba wiki):

```text
[global]
	log level = 1 auth_audit:3 auth_json_audit:3 dsdb_json_audit:5 dsdb_password_json_audit:5 dsdb_group_json_audit:5
```

- `1` is the level for everything not named after it: Samba's ordinary log, kept low.
- `auth_audit:3` and `auth_json_audit:3`: every sign-in, in plain text and as JSON. The man page gives
  the levels: 2 logs failed sign-ins, 3 adds successful ones, 4 successful authorizations, 5 anonymous
  ones. The wiki adds that a higher level includes the events of the lower ones.
- `dsdb_json_audit:5`: every change to the DC's directory database, including changes replicated in from
  another DC.
- `dsdb_password_json_audit:5`: password changes and resets.
- `dsdb_group_json_audit:5`: group membership changes, such as someone added to Domain Admins.

The man page adds a class for failed database transactions, `dsdb_transaction_json_audit`, and a warning:
a change root makes directly on the database file isn't logged to the system logs, only to root's own
console. To get the events
off the DC, Samba's `logging` option sends its log to back ends such as `syslog` or `systemd`, and the
wiki suggests collecting them centrally from there (smb.conf(5), `logging`).

`ad-domain-secure-defaults`, Part 6, turns on `auth_json_audit:3` and `dsdb_json_audit:5`, each in a
file of its own (`@PATH` after the class, smb.conf(5)), and reads alice's sign-in and the quota change from them.

```show
title: "What dc1 writes down"
text: "Step through three things that happen on a Monday and the events dc1 writes for each."
simplifies: "Only a few fields of each event are shown, with their names from Samba's source; the event numbers are the Windows event IDs Samba writes into its JSON. dave's mistyped password and the log server are examples."
stage:
  nodes:
    ws1: {at: [80, 60], kind: host, label: "ws1"}
    dc1: {at: [400, 60], kind: server, label: "dc1 (audit log on)"}
    logs: {at: [720, 60], kind: server, label: "log server (example)"}
    srv1: {at: [400, 280], kind: host, label: "srv1"}
  links:
    - ws1-dc1
    - dc1-logs
    - srv1-dc1
tables:
  "dc1's audit events":
    columns: [eventId, type, what it says]
    rows: []
simulate:
  - caption: "dave mistypes his password in a kinit on ws1. The KDC on dc1 refuses it."
    send:
      - {from: ws1, to: dc1, label: "AS-REQ, wrong password", color: "#c92a2a"}
    tables: {"dc1's audit events": {set: [["4625", "Authentication", "failed sign-in: clientAccount, remoteAddress, status"]]}}
  - caption: "alice signs in on srv1 through SSSD. dc1 logs a success, with the service that checked it, Kerberos KDC, and the encryption type used."
    send:
      - {from: srv1, to: dc1, label: "AS-REQ, alice", color: "#1c7ed6"}
    tables: {"dc1's audit events": {set: [["4624", "Authentication", "sign-in: serviceDescription, passwordType"]]}}
  - caption: "An admin adds bob to Domain Admins. The group audit class logs it with Windows' number for a member added to a global security group."
    send:
      - {from: ws1, to: dc1, label: "group addmembers", color: "#e67700"}
    tables: {"dc1's audit events": {set: [["4728", "groupChange", "action Added: group, user"]]}}
  - caption: "dc1's logging back end sends each event on to a central log server, so the record no longer lives only on the DC it describes."
    send:
      - {from: dc1, to: logs, label: "syslog", color: "#2b8a3e"}
  - caption: "Outcome: one failed guess, one sign-in and one admin change, each with who, from where and what. A run of 4625s for one account is guessing; a 4728 nobody planned is the first thing to ask about."
```

The event numbers are worth knowing because tools built for Windows logs already understand them: Samba
uses Windows' IDs, such as 4624 for a successful sign-in, 4625 for a failed one, 4723 and 4724 for a
password change and reset, and 4728 for a member added to a global security group (Samba source,
`librpc/idl/windows_event_ids.idl`).

```quiz
question: "You set log level = 1 auth_json_audit:2 on dc1. A week later you want to know when alice last signed in. Can the log tell you?"
choices:
  - text: "No: level 2 logs only failed sign-ins; successful ones need level 3 or higher"
    correct: true
    why: "smb.conf(5) gives 2 for authentication failures and 3 for successes, each level including those below it."
  - text: "Yes: every level of auth_json_audit logs every sign-in"
    why: "The level picks which events are written; 2 stops at failures."
  - text: "Only if dsdb_json_audit is on too"
    why: "dsdb_json_audit logs database changes; a sign-in is an authentication event."
```

**Threat:** any authenticated user can create computer accounts in the domain. Microsoft's own page says
the default lets authenticated users join 10 machine accounts, set by the attribute
`ms-DS-MachineAccountQuota` on the domain object (Microsoft Learn, Default workstation number). A user
who creates a computer account controls its name and password, which Samba's own security advisory calls
"quite dangerous in the wrong hands" (Samba, CVE-2020-25717). **Defense:** set the quota to 0, and let
only a delegated group or an administrator create computer accounts.

Samba writes the same attribute, with the same value, when it provisions a domain: its provisioning
template sets `ms-DS-MachineAccountQuota: 10` (Samba source,
`source4/setup/provision_basedn_modify.ldif`). Whether Samba also enforces the quota for ordinary users is
less clear: a Samba bug about it, "MS-DS-Machine-Account-Quota to allow normal users to join machine
unsupported", was still open with a 2020 comment saying the attribute was unsupported (Samba bugzilla
8868). Either way, Samba's advisory says "Setting ms-DS-MachineAccountQuota to 0 ... is also advised, if
possible", so the baseline writes 0 and doesn't depend on which behavior a release has.

On a Samba DC, the change is one LDAP modify, made locally with `ldbmodify` against the DC's database:

```text
ldbmodify -H /var/lib/samba/private/sam.ldb <<'EOF2'
dn: DC=ad,DC=harbor,DC=test
changetype: modify
replace: ms-DS-MachineAccountQuota
ms-DS-MachineAccountQuota: 0
EOF2
```

- `ldbmodify` applies changes written in LDIF, the text format of `id-ldap`, to one of Samba's database
  files (ldbmodify(1)); `-H` names the file, here the DC's own `sam.ldb`.
- `dn:` is the object to change, the domain itself; `changetype: modify` and `replace:` swap the
  attribute's value for the one on the last line.
- It replicates to dc2 like any other change. Remember the man page's warning above: a change made this
  way, directly on the file, doesn't reach the system logs, so note it in your change record.

`ad-domain-secure-defaults`, Part 6, sets the quota to 0 with the same LDIF, sent to `dc1`'s LDAP server
instead of the file (`ldbmodify -H ldap://dc1.ad.harbor.test --use-kerberos=required`), so the change lands
in the audit log.

Its Samba refused alice's `computer create` at 10 as well, so the run can't show the quota at work.

Joins then go through an account that has been given the right to create computer objects in one OU, or
through accounts an admin creates in advance: `adcli preset-computer` "pre-creates one or more computer
accounts in the domain for machines to later use when joining the domain", and the machine then joins with a
one-time password (adcli(8)).

```show
title: "Who can create a computer account"
text: "Step through three accounts trying to add a machine, before and after the quota is set to 0."
simplifies: "srv9 is an example machine. joiners is an example group, given the right to create computer objects in OU=Servers; the delegation itself is the kind ad-domain-users-ous does for the help desk."
scene:
  type: table
  from: "Microsoft Learn, Default workstation number; Samba CVE-2020-25717 advisory; adcli(8)"
tables:
  "create srv9's computer account":
    columns: [who, quota 10 (default), quota 0]
    rows:
      - [dave, "?", "?"]
      - ["a member of joiners", "?", "?"]
      - [administrator, "?", "?"]
simulate:
  - caption: "With the default quota of 10, Microsoft's rule lets any authenticated user, dave included, create up to 10 computer accounts."
    tables: {"create srv9's computer account": {set: [[dave, "yes, up to 10", "?"], ["a member of joiners", "?", "?"], [administrator, "?", "?"]]}}
    mark: {"create srv9's computer account": {dave: bad}}
  - caption: "Members of Domain Admins, and users delegated the right to create computer accounts on a container, aren't limited by the quota at all."
    tables: {"create srv9's computer account": {set: [[dave, "yes, up to 10", "?"], ["a member of joiners", "yes, in OU=Servers", "?"], [administrator, "yes", "?"]]}}
  - caption: "The quota is set to 0. dave can no longer create any. The delegated group and the administrator are unaffected, because the quota never applied to them."
    tables: {"create srv9's computer account": {set: [[dave, "yes, up to 10", "no"], ["a member of joiners", "yes, in OU=Servers", "yes, in OU=Servers"], [administrator, "yes", "yes"]]}}
    mark: {"create srv9's computer account": {dave: ok}}
  - caption: "Outcome: 0 removes only the everyone-can-join path. Joins keep working for the people meant to do them, in the OU meant for them, and srv9 can also join with an account an admin made for it in advance."
```

```quiz
question: "After the quota is set to 0, the help desk can no longer join new laptops with their own accounts. What is the baseline's fix?"
choices:
  - text: "Delegate the right to create computer objects in the laptops' OU to the help desk group, or pre-create the accounts"
    correct: true
    why: "Delegated users aren't limited by the quota (Microsoft Learn), and adcli preset-computer creates accounts in advance; the quota stays 0 for everyone else."
  - text: "Set the quota back to 10"
    why: "That reopens joins to every authenticated user, which is what the baseline closed."
  - text: "Add the help desk to Domain Admins"
    why: "It would work, and it would put the help desk in Tier 0, the opposite of Part 5."
```

<details class="deeper"><summary>Going deeper: reading one authentication event</summary>

Samba's JSON authentication events are one JSON object per line in the log. The wrapper has a `type`,
`Authentication` or `Authorization`, and a `timestamp`, and the event's own fields sit in an object of the
same name (Samba wiki, Setting up Audit Logging; Samba source, `auth/auth_log.c`). The fields that answer
"who, where, how, and did it work":

| field | what it holds |
|---|---|
| `eventId` | 4624 for success, 4625 for failure (Windows' numbers) |
| `status` | the result as an NT status name, such as `NT_STATUS_OK` for success |
| `clientAccount`, `clientDomain` | the name the client gave |
| `becameAccount`, `becameSid` | the account it was mapped to, if it succeeded |
| `remoteAddress`, `localAddress` | the client's and the DC's address and port |
| `serviceDescription` | which service checked it, such as `Kerberos KDC` for a ticket request |
| `authDescription` | how, such as the Kerberos pre-authentication type |
| `passwordType` | for NTLM, `NTLMv1`, `NTLMv2` or `MSCHAPv2`; at the KDC, the encryption type |
| `workstation` | the client's computer name, where the protocol sends one |

The source's own comment shows how to make a table of it with `jq`, reading `.Authentication.status`,
`.Authentication.remoteAddress` and similar paths, one line per event (Samba source, `auth/auth_log.c`).

Three questions this answers for the earlier Parts: which clients still use `NTLMv1` (Part 3), which
sign-ins still use RC4 at the KDC (Part 4), and whether an admin account signs in from anywhere but the
admin workstation (Part 5).

</details>

## Summary

- On LDAP, a password in a simple bind must travel inside TLS, and a SASL bind must be signed, sealed or
  tied to its TLS session. Samba's default already requires this.
- SMB signing detects changed messages and stops relays. DCs require it by default; a Samba member file
  server doesn't until you set it.
- NTLM can be relayed because nothing in its basic exchange names the server the client meant to reach.
  Refuse version 1, find what still uses NTLM, and then limit the rest.
- RC4 keys have no salt and are the same as the NT hash, so a guess is cheaper. The baseline allows AES keys
  only, and an old account needs a password change before it has them.
- Credentials of a higher tier are never used on a machine of a lower tier, so each administrator has a
  separate account for administration.
- Protected Users hardens its members' sign-ins, and is not for service or computer accounts. AdminSDHolder
  protects admin objects on Windows; Samba doesn't run the process behind it.
- The krbtgt password is changed twice, with a wait of at least the longest ticket lifetime between, so that
  the old key goes without breaking current sign-ins.
- Audit logs are kept on the DC where an event happened, so they are turned on at every DC and collected
  centrally. The machine account quota is set to 0.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Baseline | the minimum set of security settings every system of one kind gets | Concepts for this lesson |
| Channel binding | putting a value from the client's TLS session into the sign-in, so a bind relayed into another session is refused | Part 1 — LDAP: signed, or inside TLS with channel binding |
| SMB signing | a signature on every SMB message, made from the session key | Part 2 — SMB signing |
| NTLM | the older challenge-and-response sign-in that Windows falls back to when Kerberos can't be used | Part 3 — NTLM: version 1 off, the rest limited |
| Kerberoasting | guessing a service account's password offline from a copy of a service ticket | Part 4 — Kerberos: AES only |
| Tier model | splitting accounts and machines by how much they control, with Tier 0 for the DCs and all that controls them | Part 5 — Tiers and separate admin accounts |
| Privileged access workstation | a machine kept for administration only, with no email or web browsing | Part 5 — Tiers and separate admin accounts |
| Protected Users | a group whose members get stricter sign-in rules, such as no NTLM and TGTs of at most four hours | Part 6 — Protected Users and AdminSDHolder |
| AdminSDHolder | the object whose permissions are the template for protected accounts and groups | Part 6 — Protected Users and AdminSDHolder |
| Group managed service account (gMSA) | a service account whose password the DCs compute and change on their own | Part 7 — Keys and passwords: krbtgt, service accounts and PSOs |
| Password Settings Object (PSO) | a password and lockout policy for one group or user, in place of the domain's policy | Part 7 — Keys and passwords: krbtgt, service accounts and PSOs |
| Machine account quota | the number of computer accounts an ordinary user may create in the domain | Part 8 — Audit logs, and who may add computers |

## Check your understanding

1. A Linux tool on srv1 can only do a simple bind on port 389 without TLS. dc1 refuses it. What do you
   change: dc1 or the tool?

   <details class="deeper"><summary>Answer</summary>

   The tool: make it use TLS (port 636 or StartTLS), or a Kerberos SASL bind that signs. Loosening `ldap
   server require strong auth` would put every password on the wire in clear text.

   </details>

2. fs1 requires SMB signing, but a laptop reaches it by IP address. Which part of the baseline does that
   weaken?

   <details class="deeper"><summary>Answer</summary>

   Microsoft notes that reaching a share by IP address makes Windows use NTLM instead of Kerberos, so
   the session key, and with it the signing, starts weaker. Use the server's real name.

   </details>

3. You set both `kdc supported enctypes` and `kdc default domain supported enctypes` to the AES types,
   and one old service stops working. What is the likely cause, and the fix?

   <details class="deeper"><summary>Answer</summary>

   Its account has no AES key, because its password was set before AES keys were stored. Reset the
   account's password so AES keys are created.

   </details>

4. An administrator uses one account for email and for Domain Admins work "to save time". Name two
   baseline rules this breaks.

   <details class="deeper"><summary>Answer</summary>

   No everyday work with Domain Admins, and no higher-tier credential used on a lower-tier machine. Give
   them a separate admin account used only from an admin workstation.

   </details>

5. An ordinary staff account created a computer account last month, and bob was added to Domain Admins
   on a Sunday. Which two settings from Part 8 would have prevented the first and recorded the second?

   <details class="deeper"><summary>Answer</summary>

   `ms-DS-MachineAccountQuota` set to 0 on the domain object stops ordinary users creating computer
   accounts. `dsdb_group_json_audit:5` in `log level` on every DC records the group change, as event
   4728, with the group and the member added.

   </details>

## Further consideration

1. Every Samba default in this lesson is already safe except two: RC4 for Kerberos and signing on a
   member file server. Why might Samba keep RC4 in its defaults, and what would you check in your own
   domain before removing it?
2. `ntlm auth = disabled` is stricter than the baseline asks for. What would you need to know about
   every client and every read-only DC before you set it?
3. Samba runs no SDProp. If you built a small script that copied AdminSDHolder's permissions onto the
   protected groups every hour, what would you have to protect the script itself from, and which tier
   would the machine running it be in?

## Where you'll see this

`ad-domain-provision` (the defaults a new Samba DC starts with), `ad-domain-users-ous` (a PSO for admins),
`ad-domain-join-linux` (srv1's machine account and its encryption types), `ad-domain-file-share` (`server signing =
mandatory` on fs1), `ad-domain-secure-defaults` (LDAP binds without TLS refused, NTLMv1 off, AES only, a
separate admin account, each checked with a client test; Part 5 the LDAP refusal of Part 1, Part 6 the
audit log and the machine account quota of Part 8), `ad-troubleshooting`.

## Reference

- [smb.conf(5), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/smb.conf.5.html): `ldap server
  require strong auth` (values, default, channel bindings), `client ldap sasl wrapping`, `server signing`,
  `client signing`, `server min protocol`, `server smb3 signing algorithms`, `ntlm auth`, `lanman auth`,
  `nt hash store`, `kdc supported enctypes`, `kdc default domain supported enctypes` (bit values), `kdc
  force enable rc4 weak session keys`, `log level` (audit classes and levels, the warning on local
  changes), `logging`
- [Samba 4.17 features added/changed](https://wiki.samba.org/index.php/Samba_4.17_Features_added/changed):
  Protected Users support, its rules (RC4 TGTs, four-hour TGTs, no delegation, AES tickets and RC4
  service tickets not affected), `samba-tool group add 'Protected Users' --special`, RID 525; AES keys
  stored by default at function level 2008 or higher; the new KDC encryption type options
- [Samba 4.21 features added/changed](https://wiki.samba.org/index.php/Samba_4.21_Features_added/changed):
  gMSA support, `samba-tool domain kds root_key create`; SASL binds over TLS and
  `allow_sasl_without_tls_channel_bindings`
- [Samba wiki: Password Settings Objects](https://wiki.samba.org/index.php/Password_Settings_Objects):
  PSO commands, precedence, direct links beat group links, built-in groups ignored, `msDS-ResultantPSO`,
  added in 4.9
- [Samba wiki: Setting up Audit Logging](https://wiki.samba.org/index.php/Setting_up_Audit_Logging):
  the audit classes and levels, events logged on the DC where they happen, central collection through
  syslog, the JSON event's wrapper
- [Samba wiki: Samba Security Documentation, Key rollover](https://wiki.samba.org/index.php/Samba_Security_Documentation):
  no automatic krbtgt roll-over on a Samba DC, KVNOs, `source4/scripting/chgkrbtgtpass` run twice
- [Samba bugzilla 13954: SDProp not implemented in Samba-AD](https://bugzilla.samba.org/show_bug.cgi?id=13954):
  confirmed as a missing feature, open in March 2026
- [Samba bugzilla 8868](https://bugzilla.samba.org/show_bug.cgi?id=8868): MS-DS-Machine-Account-Quota
  for normal users' joins listed as unsupported (2020 comment), still open
- [Samba security advisory CVE-2020-25717](https://www.samba.org/samba/security/CVE-2020-25717.html):
  the risk of user-created computer accounts, setting `ms-DS-MachineAccountQuota` to 0 advised
- Samba source, branch v4-22-stable ([github.com/samba-team/samba](https://github.com/samba-team/samba/tree/v4-22-stable)):
  `auth/auth_log.c` (JSON authentication fields, `passwordType` values, the `jq` example),
  `source4/kdc/hdb-samba4.c` (`Kerberos KDC` service description, encryption type in `passwordType`),
  `source4/dsdb/samdb/ldb_modules/group_audit.c` (`groupChange` events), `librpc/idl/windows_event_ids.idl`
  (4624, 4625, 4723, 4724, 4728 and others), `source4/setup/provision_basedn_modify.ldif`
  (`ms-DS-MachineAccountQuota: 10` at provisioning)
- [ldbmodify(1) (Debian 13)](https://manpages.debian.org/trixie/ldb-tools/ldbmodify.1.en.html): changes
  in LDIF applied to an LDB database, `-H`
- [adcli(8) (Debian 13)](https://manpages.debian.org/trixie/adcli/adcli.8.en.html): `preset-computer`,
  `join --one-time-password`
- [Default workstation number a user can join to the domain (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/default-workstation-numbers-join-domain):
  10 machine accounts by default, `ms-DS-MachineAccountQuota` on the domain object, admins and delegated
  users not limited
- [Active Directory security groups (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-groups):
  Domain Admins is a global group, RID 512
- [MS-NLMP: NT LAN Manager authentication protocol (Microsoft)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-nlmp/b38c36ed-2804-4868-a9ff-8dd3182128e4):
  NEGOTIATE, CHALLENGE and AUTHENTICATE messages
- [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962.html): AES encryption types for Kerberos, keys made from
  the password with PBKDF2 and a salt
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): LDAP result code 8, strongerAuthRequired
- [How to enable LDAP signing (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/enable-ldap-signing-in-windows-server):
  the threat, **Domain controller: LDAP server signing requirements**, **Network security: LDAP client
  signing requirements**, Event IDs 2886 to 2889
- [2020, 2023 and 2024 LDAP channel binding and LDAP signing requirements for Windows (KB4520412)](https://support.microsoft.com/en-us/topic/2020-2023-and-2024-ldap-channel-binding-and-ldap-signing-requirements-for-windows-kb4520412-ef185fb8-00f7-167d-744c-f299a66fc00a):
  **Domain controller: LDAP server channel binding token requirements**, its values, ADV190023
- [Overview of SMB signing (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-signing-overview):
  what signing protects, algorithms by dialect, keys derived from the session key, the two **Digitally
  sign communications (always)** policies, when a session is signed, DCs require signing, UNC hardening,
  avoid IP addresses and aliases, signing audit from Windows 11 24H2
- [Network security: LAN Manager authentication level (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/network-security-lan-manager-authentication-level):
  values, *Send NTLMv2 response only. Refuse LM & NTLM*
- [Network security: Restrict NTLM: NTLM authentication in this domain (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/network-security-restrict-ntlm-ntlm-authentication-in-this-domain):
  values, audit first, the NTLM threats
- [Deprecated features in the Windows client (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/whats-new/deprecated-features):
  all NTLM versions deprecated, NTLMv1 removed in Windows 11 24H2 and Windows Server 2025; SMB1 service
  removed by default in Windows 10
- [Detect and remediate RC4 usage in Kerberos (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/security/kerberos/detect-remediate-rc4-kerberos):
  RC4 and offline guessing of service tickets, `msDS-SupportedEncryptionTypes` and its bit table, events
  4768 and 4769,
  `DefaultDomainSupportedEncTypes` = `0x18`, the 2026 change, Windows Server 2025 and RC4 TGTs, resetting
  passwords that lack AES keys
- [Network security: Configure encryption types allowed for Kerberos (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/network-security-configure-encryption-types-allowed-for-kerberos):
  the policy and its values
- [RFC 4757](https://www.rfc-editor.org/rfc/rfc4757.html): The RC4-HMAC Kerberos Encryption Types Used by
  Microsoft Windows; Jaganathan, Zhu and Brezak (Microsoft), December 2006; §1 and §2, the NT password
  hash as the key for compatibility on upgrade from Windows NT 4.0
- [RFC 8429](https://www.rfc-editor.org/rfc/rfc8429.html): RC4 and triple DES deprecated for Kerberos; Kaduk
  and Short, October 2018; §5.2 the unsalted hash, §5.3 cross-protocol key reuse, §7 RFC 4757 to Historic
- [RFC 5929](https://www.rfc-editor.org/rfc/rfc5929.html): channel bindings for TLS; Altman, Williams and Zhu,
  July 2010; §3 and §4 the two binding types, §6 which applies where, including server-side proxies
- [SMB security enhancements (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-security):
  AES-CMAC and AES-128-GMAC as faster signing on CPUs with AES instructions, the cost of encryption
- [AD DS tier model (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/tier-model):
  Tiers 0 to 2, what counts as Tier 0, design principles, anti-patterns, privileged access workstations,
  keeping Tier 0 small ("fewer than five people" as a common target)
- [Securing privileged access: Enterprise access model (Microsoft Learn)](https://learn.microsoft.com/en-us/security/privileged-access-workstations/privileged-access-access-model):
  how the tier model grew into the control, management and data planes
- [Implementing least-privilege administrative models (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/implementing-least-privilege-administrative-models):
  no day-to-day accounts in Domain Admins, Enterprise Admins or Administrators; the built-in Administrator
  kept for building and recovery
- [Protected Users security group (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/security/credentials-protection-and-management/protected-users-security-group):
  its rules, the 2012 R2 function level prerequisite, no service or computer accounts, RID 525
- [Appendix C: Protected accounts and groups in Active Directory (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/appendix-c--protected-accounts-and-groups-in-active-directory):
  the protected list, AdminSDHolder, SDProp every 60 minutes on the PDC emulator
- [AD Forest Recovery: Reset the krbtgt password (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/forest-recovery-guide/ad-forest-recovery-reset-the-krbtgt-password):
  change it twice, password history of 2 cleared by two resets, wait longer than the 10-hour default
  ticket lifetime
- [Group Managed Service Accounts overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-managed-service-accounts/group-managed-service-accounts/group-managed-service-accounts-overview):
  passwords managed by the DCs, current and previous password, configure AES
- [Fine-grained password policies (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/adac/fine-grained-password-policies):
  users and global security groups, Password Settings Container, resultant settings
- [Group Policy overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-policy/group-policy-overview):
  what a GPO is and where it links

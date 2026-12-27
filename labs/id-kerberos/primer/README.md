# Tickets instead of passwords: how Kerberos works

## Before you start

- `ldap-primer`: the identity map, and the difference between "who are you?" and "what may you do?".
- `ldap-directory-sssd`: srv1 signing people in with the System Security Services Daemon (SSSD), which
  checks each password with a bind to the directory. This lesson starts from that sign-in.
- `hostnet-config-time`: how a Linux server keeps its clock right. Kerberos depends on it.

## The big picture

In `id-ldap` you built a sign-in that works: Alice types `ssh alice@srv1`, srv1 asks SSSD, and SSSD
checks her password with a bind to the directory. Look at where her password went. She typed it on ws1,
it crossed the network to srv1 inside SSH, srv1 handed it to SSSD, and SSSD sent it on to the directory.
Tomorrow she signs in to web1 and the same happens there. Every server she uses holds her password in its
memory for a moment, and so does every program on the way.

That is fine as long as every one of those servers is trustworthy. The day one is not, because it was
broken into or because a careless debug log writes what it receives, it collects the password of everyone
who signs in to it. One weak server puts every account at risk, including accounts on servers that were
never touched.

Kerberos, a protocol designed at the Massachusetts Institute of Technology (MIT) and defined today in
RFC 4120, removes the password from that path. It assumes the network is hostile: packets "can be read,
modified, and inserted at will" (RFC 4120 §1.1). One server, trusted by everyone, checks who you are, and
then hands you **tickets** to show the others. Alice's password is used once, on ws1, and never reaches
srv1 or web1 at all.

Think of a hotel. At the front desk you show your passport once and get a key card. The door of your room
never sees your passport: it trusts the card, because only the front desk can make cards that its locks
accept. Kerberos works the same way, with cryptography instead of plastic.

```mermaid
flowchart LR
  ws1["ws1<br/>the client (alice)"] -->|"1 who am I? (once)"| kdc1["kdc1<br/>the Key Distribution Center"]
  kdc1 -->|"2 tickets"| ws1
  ws1 -->|"3 ticket for srv1"| srv1["srv1<br/>a service (sshd)"]
  ws1 -->|"3 ticket for web1"| web1["web1<br/>a service (Apache)"]
```

```show
title: "A password at every door, or one ticket desk"
text: "Step through Alice signing in to two servers, first the id-ldap way, then the Kerberos way."
simplifies: "Each sign-in is cut to the one thing that matters here, what crosses the network; the encryption of SSH and the replies of the directory are left out."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    srv1: {at: [380, 40], kind: server, label: srv1}
    web1: {at: [380, 260], kind: server, label: web1}
    ldap1: {at: [720, 150], kind: server, label: "ldap1 (id-ldap)"}
    kdc1: {at: [60, 300], kind: server, label: kdc1}
  links:
    - ws1-srv1
    - ws1-web1
    - srv1-ldap1
    - web1-ldap1
    - ws1-kdc1
tables:
  "who saw alice's password":
    columns: [system, how]
    rows: []
simulate:
  - caption: "The id-ldap way. Alice signs in to srv1; her password travels to srv1, and srv1 passes it on to the directory to check it."
    send:
      - {from: ws1, to: srv1, label: "alice + password", color: "#e8590c"}
      - {from: srv1, to: ldap1, label: "bind: alice + password", color: "#e8590c", at: 0.8}
    tables: {"who saw alice's password": {set: [[srv1, "she typed it to srv1"], [ldap1, "srv1 sent it to check it"]]}}
  - caption: "She signs in to web1 the same way. Now a second server has held her password. Every new server adds one more place it can leak."
    send:
      - {from: ws1, to: web1, label: "alice + password", color: "#e8590c"}
      - {from: web1, to: ldap1, label: "bind: alice + password", color: "#e8590c", at: 0.8}
    tables: {"who saw alice's password": {set: [[web1, "she typed it to web1"]]}}
  - caption: "The Kerberos way. Alice proves who she is once, on ws1, to kdc1. Her password is not sent: ws1 uses a key made from it to read kdc1's answer."
    send:
      - {from: ws1, to: kdc1, label: "I am alice", color: "#1c7ed6"}
      - {from: kdc1, to: ws1, label: "a ticket-granting ticket", color: "#2b8a3e", at: 0.8}
    tables: {"who saw alice's password": {del: [srv1, ldap1, web1], set: [[ws1, "she typed it there, once"]]}}
  - caption: "For each server, ws1 shows a ticket from kdc1 instead of the password. srv1 and web1 check the ticket themselves; neither ever sees the password."
    send:
      - {from: ws1, to: srv1, label: "ticket for srv1", color: "#2b8a3e"}
      - {from: ws1, to: web1, label: "ticket for web1", color: "#2b8a3e", at: 0.6}
  - caption: "Outcome: the password stays on the computer where it was typed. A server that is broken into learns no passwords from the people who sign in to it."
```

## Concepts for this lesson

| Term | What it is (RFC 4120 §1.7 unless noted) |
|---|---|
| **principal** | anyone or anything with a Kerberos name: a person, a server's service, the ticket service itself |
| **realm** | the set of principals one Kerberos database vouches for, here `HARBOR.TEST` (§1.2) |
| **Key Distribution Center (KDC)** | the trusted server that holds every principal's key and hands out tickets; here `kdc1` |
| **secret key** (long-term key) | a key shared by one principal and the KDC only; for a person it is made from the password |
| **ticket** | a record that names the client and carries a session key, sealed with the *service's* key, so only that service can open it |
| **session key** | a fresh, short-lived key the KDC makes for one client and one service to share |
| **ticket-granting ticket (TGT)** | the first ticket of the day: a ticket for the KDC's own ticket service, used to get all the others (§1.1) |
| **authenticator** | a short record, sealed with the session key, that proves the ticket is being shown by its owner, right now |
| **credential cache** (ccache) | where the client keeps its tickets and session keys until they expire (MIT ccache docs) |
| **keytab** | a file on a server that holds the server's long-term keys, so it can open tickets without a person typing a password (MIT keytab docs) |

## Three parties, and who knows which key

Every Kerberos sign-in has three parties. The **client** is the program acting for a person: `ssh` or a
web browser on ws1, for Alice. The **service** is what she wants to reach: sshd on srv1, Apache on web1.
The **KDC** is the third party both of them trust. RFC 4120 calls Kerberos "a trusted third-party
authentication service" that uses "shared secret key" cryptography (§1.1).

Shared secret means this: each principal shares one long-term key with the KDC, and with nobody else.
Alice's key is made from her password, so she carries it in her head. srv1's key is a random value stored
in its keytab, `/etc/krb5.keytab` by default on Linux (MIT defaults page). The KDC holds a copy of every
key in its database. Notice what is missing: Alice and srv1 share no secret with each other. They have
never met. The whole protocol is the KDC introducing them, by giving them a key they can both use.

The KDC does that with a trick worth reading twice. It makes a new **session key**, then puts one copy in a
package sealed with Alice's key and another copy inside a ticket sealed with srv1's key. Alice can open
only her package; srv1 can open only the ticket. When Alice passes the ticket to srv1, each of them ends
up with the same session key, and each knows that only the KDC could have given it to them.

In MIT Kerberos, which the labs run, the KDC is two programs on kdc1: `krb5kdc` answers ticket requests on
port 88, over both User Datagram Protocol (UDP) and Transmission Control Protocol (TCP) (RFC 4120 §7.2,
MIT defaults page), and `kadmind` lets administrators add principals and change keys, on port 749 (MIT
kdc.conf docs).

```show
title: "Who knows which key"
text: "Step through the KDC introducing alice and srv1, who share no secret of their own."
simplifies: "The keys are shown by name only; the real ones are random bytes, and the ticket and package hold more fields than the key."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    kdc1: {at: [400, 40], kind: server, label: "kdc1 (KDC)"}
    srv1: {at: [740, 150], kind: server, label: "srv1 (sshd)"}
  links:
    - ws1-kdc1
    - kdc1-srv1
    - ws1-srv1
tables:
  "keys each party holds":
    columns: [party, keys]
    rows:
      - [ws1, "alice's key (from her password)"]
      - [kdc1, "alice's key, srv1's key, every key"]
      - [srv1, "srv1's key (in its keytab)"]
simulate:
  - caption: "At the start, alice and srv1 share nothing. Each shares one long-term key with kdc1, and kdc1 holds them all. The link between ws1 and srv1 carries no secret yet."
    ports: {ws1:srv1: {text: no shared key, tone: muted}}
  - caption: "kdc1 makes a fresh session key. It seals one copy for alice, with her key, and puts the other in a ticket sealed with srv1's key."
    send:
      - {from: kdc1, to: ws1, label: "session key + ticket", color: "#2b8a3e"}
    tables: {"keys each party holds": {set: [[ws1, "alice's key, the session key"]]}}
  - caption: "alice can't read the ticket: it is sealed with srv1's key. She passes it on as it is."
    send:
      - {from: ws1, to: srv1, label: "the ticket (sealed)", color: "#2b8a3e"}
  - caption: "srv1 opens the ticket with its own key and finds the same session key inside."
    ports: {ws1:srv1: {text: shared session key, tone: ok}, srv1:ws1: {text: shared session key, tone: ok}}
    tables: {"keys each party holds": {set: [[srv1, "srv1's key, the session key"]]}}
  - caption: "Outcome: two parties that never met share a key, and each trusts it because only kdc1 knows the keys it was sealed with."
```

Because the KDC holds every key, it is the most valuable machine in the realm. RFC 4120 expects it to run
on "physically secure hosts" (§1.1), and warns that a principal whose key is stolen can be impersonated
(§1.6). The same goes for a keytab: whoever can read srv1's keytab can pose as srv1. That is why keytabs
belong to root and are kept from other readers, which `krb-tickets-keys` looks at.

A good way to keep the three parties straight is to ask, for each one, "what would an intruder gain by
owning this machine?". Owning ws1 while Alice is signed in gives the intruder her tickets until they
expire, and her password if they can watch her type it. Owning srv1 gives the intruder srv1's key, so they
can pose as srv1 and read every ticket meant for it, but they learn no passwords. Owning kdc1 gives them
every key in the realm, including the key that locks every TGT, so they can make tickets for anyone to
anything. The damage grows from left to right, and that order is the order in which you protect them.

```quiz
question: "Which of these does srv1 hold that lets it check alice's ticket?"
choices:
  - text: "Its own long-term key, from its keytab"
    correct: true
    why: "The ticket is sealed with srv1's key. srv1 opens it with the copy in its keytab and finds the session key inside."
  - text: "alice's long-term key"
    why: "Only alice and the KDC know her key. srv1 never needs it, which is the whole point."
  - text: "The krbtgt key"
    why: "That key belongs to the KDC alone. A service that held it could make TGTs for anyone."
```

```quiz
question: "An intruder copies srv1's keytab, but never touches kdc1. What can they do?"
choices:
  - text: "Pose as srv1 and open tickets meant for srv1, but not sign in as alice elsewhere"
    correct: true
    why: "A keytab holds srv1's key only. It opens tickets sealed for srv1, and passwords never reach srv1 in a Kerberos sign-in."
  - text: "Make TGTs for any user"
    why: "That needs the krbtgt key, which only kdc1 holds."
  - text: "Read alice's password from her tickets"
    why: "No ticket holds a password. A ticket holds a session key and her name, sealed with srv1's key."
```

## Names: principals and realms

Every principal has a name of the form `primary/instance@REALM` (MIT kerberos(7)). The **primary** is a
person's or a service's name; the **instance** is optional. These are the names you meet in this module:

| Principal | Who it is | Why it looks like that |
|---|---|---|
| `alice@HARBOR.TEST` | Alice | a person: no instance |
| `alice/admin@HARBOR.TEST` | Alice when she administers the realm | a second principal with its own password, for privileged work (MIT kerberos(7)) |
| `host/srv1.harbor.test@HARBOR.TEST` | srv1's SSH and login service | the service, then the host's full name, in lower case (RFC 4120 §6.2.1) |
| `HTTP/web1.harbor.test@HARBOR.TEST` | Apache on web1 | the same shape, with the service name `HTTP` (MIT principal names docs) |
| `krbtgt/HARBOR.TEST@HARBOR.TEST` | the KDC's own ticket service | reserved: a TGT is a ticket for this principal (RFC 4120 §6.2, §7.3) |

A **realm** name looks like a Domain Name System (DNS) name, and by convention it *is* the DNS domain,
in capitals: harbor.test becomes `HARBOR.TEST` (RFC 4120 §6.1, MIT realm docs). Unlike DNS, realm names
are **case sensitive**: `HARBOR.TEST` and `harbor.test` are two different realms (RFC 4120 §6.1). A
client configured with the wrong case asks a realm that doesn't exist.

Service names have the opposite habit: the host part MUST be lower case (RFC 4120 §6.2.1). So the same
company name appears twice in a service principal, once as a host name in lower case and once as a realm
in capitals. Typing it the other way round is one of the first mistakes everyone makes, and the error
message talks about a principal that is "not found", not about case.

```show
title: "From ssh srv1 to a principal name"
text: "Step through ws1 turning what Alice typed into the name of the ticket it needs."
simplifies: "The DNS lookups are reduced to their answer; the card in the section on DNS below shows them."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    kdc1: {at: [420, 150], kind: server, label: kdc1}
  links:
    - ws1-kdc1
tables:
  "the name ws1 builds":
    columns: [part, value, from]
    rows: []
simulate:
  - caption: "Alice types ssh srv1. Remote login uses the service name host (MIT principal names docs), so the name starts host/."
    tables: {"the name ws1 builds": {set: [[service, host, "the application"]]}}
  - caption: "ws1 makes the host name full and lower case: srv1.harbor.test."
    tables: {"the name ws1 builds": {set: [[host, srv1.harbor.test, "the host name, folded to lower case"]]}}
  - caption: "It maps the domain harbor.test to the realm HARBOR.TEST, in capitals, from its krb5.conf."
    tables: {"the name ws1 builds": {set: [[realm, HARBOR.TEST, "krb5.conf"]]}}
  - caption: "ws1 asks kdc1 for a ticket to host/srv1.harbor.test@HARBOR.TEST. kdc1 has that principal, so the request can go ahead."
    send:
      - {from: ws1, to: kdc1, label: "host/srv1.harbor.test", color: "#1c7ed6"}
    ports: {kdc1:ws1: {text: principal found, tone: ok}}
  - caption: "Outcome: the name comes from what the user typed plus local rules, not from the server. If any part is wrong, kdc1 answers KDC_ERR_S_PRINCIPAL_UNKNOWN, 'Server not found in Kerberos database' (RFC 4120 §7.5.9)."
```

The realm database on kdc1 lists every principal it holds. This is the list from `krb-tickets-realm`,
right after the realm is built and alice, bob and alice/admin are added (`kadmin.local -q listprincs`):

```text
K/M@HARBOR.TEST
alice/admin@HARBOR.TEST
alice@HARBOR.TEST
bob@HARBOR.TEST
kadmin/admin@HARBOR.TEST
kadmin/changepw@HARBOR.TEST
krbtgt/HARBOR.TEST@HARBOR.TEST
```

Three of those you add yourself. The others the KDC makes when the database is created: `K/M` holds the
**master key** that locks every other key in the database file (it is the "master key principal" of
MIT's kdb5_util docs), `krbtgt/HARBOR.TEST` is the ticket service, and the two `kadmin/` principals
belong to kadmind, the administration service (MIT database docs). Service principals such as `host/srv1.harbor.test` don't exist yet:
`krb-tickets-ssh` adds the first one.

```quiz
question: "Which principal name is written correctly for the SSH service on srv1 in the realm HARBOR.TEST?"
choices:
  - text: "host/srv1.harbor.test@HARBOR.TEST"
    correct: true
    why: "Service host, the host name in lower case, the realm in capitals."
  - text: "host/SRV1.HARBOR.TEST@HARBOR.TEST, the host name in capitals like the realm"
    why: "The host part of a service principal is lower case (RFC 4120 §6.2.1). This name is a different principal, which the KDC doesn't have."
  - text: "host/srv1.harbor.test@harbor.test, everything in lower case like DNS"
    why: "Realm names are case sensitive: harbor.test is a different realm from HARBOR.TEST."
```

```quiz
question: "Why does alice have a second principal, alice/admin, instead of admin rights on alice?"
choices:
  - text: "So everyday tickets can't change the realm: admin work needs a separate password and principal"
    correct: true
    why: "An instance makes a separate principal with its own password (MIT kerberos(7)). A stolen everyday ticket for alice gives no admin rights."
  - text: "Because a principal can only have one ticket at a time"
    why: "A principal can hold any number of service tickets. The split is about privilege, not capacity."
  - text: "Because kadmind only accepts principals in another realm"
    why: "alice/admin is in HARBOR.TEST like alice. kadmind's ACL file decides which principals may administer."
```

<details class="deeper"><summary>Going deeper: when the KDC changes the name, canonicalization and referrals</summary>

The client builds the service's name, and the KDC either has that principal or answers "not found". RFC
6806 adds a middle way. A client that sets the **canonicalize** option (bit 15 of the KDC options, RFC
6806 §3) tells the KDC it may answer with a different name from the one asked for. Two cases use it.

- **Name changes inside a realm.** The KDC "MAY change the client and server principal names" in its
  reply (RFC 6806 §6). An alias such as `files.harbor.test` can then get a ticket for the principal the
  KDC really holds, and the client learns the real name from the reply.
- **Referrals.** When the KDC knows the service lives in another realm, it can return a cross-realm TGT
  for the next realm instead of an error: a **server referral** (RFC 6806 §8). The client then asks that
  realm's KDC. A **client referral** works the other way: the client asks the wrong realm for its own TGT,
  and the KDC answers with an error naming the right realm, `KDC_ERR_WRONG_REALM`, which the client
  follows (RFC 6806 §7).

With referrals, the client no longer has to know which realm each host belongs to; without them, the
`[domain_realm]` section of krb5.conf tells it (MIT krb5.conf docs). In this module every name lives in
one realm, so you won't see a referral; `krb-reading-trust` shows the cross-realm TGT that a referral
hands back.

</details>

## Exchange 1: the AS exchange gets a ticket-granting ticket

Kerberos has three exchanges, each a request and a reply. The first runs when Alice starts her day, by
logging in to ws1 or by running `kinit alice` (MIT kinit docs). It is the **Authentication Service (AS)**
exchange: the client asks the KDC's authentication service for a ticket to the ticket service, a TGT
(RFC 4120 §3.1).

The request, KRB_AS_REQ, is sent in the clear. It names Alice (`cname`), the realm, the service she wants
a ticket for (`sname`, here `krbtgt/HARBOR.TEST`), how long she would like it to last (`till`), the
encryption types ws1 can use, and a **nonce**: a random number that ws1 remembers so it can match the
reply to its request (RFC 4120 §3.1, §5.4.1).

The KDC looks Alice up and builds the reply, KRB_AS_REP, in two parts. One is the TGT, sealed with the
key of `krbtgt/HARBOR.TEST`, which only the KDC knows. The other is a package sealed with **Alice's own
key**, holding the session key for her TGT, its lifetime and the nonce. ws1 makes Alice's key from the
password she typed and opens the package. If the password is wrong, the package doesn't open, and kinit
says so. The password itself never crossed the network.

```show
title: "The AS exchange: kinit alice"
text: "Step through ws1 asking kdc1 for alice's ticket-granting ticket."
simplifies: "Only the fields this lesson talks about are shown, and pre-authentication, which the labs turn on, is left out. Values in angle brackets stand for random bytes."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    kdc1: {at: [460, 150], kind: server, label: "kdc1 (AS)"}
  links:
    - ws1-kdc1
tables:
  "alice's credential cache on ws1":
    columns: [ticket for, session key]
    rows: []
simulate:
  - caption: "Alice runs kinit alice and types her password on ws1. ws1 turns it into her long-term key and keeps the password itself nowhere."
    ports: {ws1:kdc1: {text: "alice's key", tone: info}}
  - caption: "ws1 sends KRB_AS_REQ in the clear: who she is, which ticket she wants, and a random nonce."
    send:
      - from: ws1
        to: kdc1
        label: KRB_AS_REQ
        color: "#1c7ed6"
        pdu: {proto: KRB_AS_REQ, cname: alice, realm: HARBOR.TEST, sname: krbtgt/HARBOR.TEST, nonce: "<random>"}
        tag: [cname, sname]
  - caption: "kdc1 makes a session key and answers with KRB_AS_REP: the TGT, sealed with krbtgt's key, and a package sealed with alice's key."
    send:
      - from: kdc1
        to: ws1
        label: KRB_AS_REP
        color: "#2b8a3e"
        pdu: {proto: KRB_AS_REP, ticket: "TGT, sealed: krbtgt key", enc-part: "sealed: alice's key", inside: "session key, times, nonce"}
        tag: [ticket, enc-part]
  - caption: "ws1 opens the package with alice's key, checks the nonce is the one it sent, and stores the TGT with its session key."
    tables: {"alice's credential cache on ws1": {set: [[krbtgt/HARBOR.TEST, "TGT session key"]]}}
    ports: {ws1:kdc1: {text: TGT cached, tone: ok}}
  - caption: "Outcome: alice holds a TGT. From now until it expires, ws1 never needs her password again."
```

**Why the labs add pre-authentication.** As written, the KDC answers anyone who asks for Alice's TGT, and
the answer is sealed with a key made from her password. RFC 4120 points out that this hands a stranger
something to guess her password against, offline (§3.1, §10). Its answer is **pre-authentication**:
proof, made with Alice's key, that the request comes from her. The request's padata field "SHOULD be used
for pre-authentication" (§3.1), and "it is strongly encouraged that Kerberos realms require the use of
pre-authentication" (§10). MIT's KDC doesn't
require it unless a principal is set to (MIT kdc.conf docs, `default_principal_flags`); the labs
turn it on, and `krb-reading-trust` explains how it works.

```quiz
question: "Without pre-authentication, Alice mistypes her password at kinit. Where is the mistake found?"
choices:
  - text: "On ws1, when the key made from the typed password can't open the package in KRB_AS_REP"
    correct: true
    why: "Without pre-authentication the KDC never sees the password or a key made from it; ws1 finds out when the package doesn't open."
  - text: "On kdc1, which compares the password in KRB_AS_REQ with its database"
    why: "KRB_AS_REQ carries no password at all; it only names alice and the ticket she wants."
  - text: "On srv1, the next time she signs in"
    why: "srv1 is not part of the AS exchange; it only ever sees tickets."
```

```quiz
question: "Why does ws1 put a random nonce in KRB_AS_REQ and check it in the reply?"
choices:
  - text: "So an old reply, recorded and sent again, can't be passed off as the answer to this request"
    correct: true
    why: "The nonce is inside the part sealed with alice's key, so only the KDC could have put the right one there (RFC 4120 §3.1.5)."
  - text: "So the KDC can make alice's key from it"
    why: "alice's key comes from her password and the salt. The nonce only ties reply to request."
  - text: "So the request is encrypted"
    why: "KRB_AS_REQ is sent in the clear. The nonce is a number, not a key."
```

<details class="deeper"><summary>Going deeper: an AS request, field by field, as MIT's client sends it</summary>

kdc1's journal writes one line for every request it answers, and the line for an AS request lists what
the client sent. This is alice's `kinit` in a capture run of `krb-tickets-realm`, the second of its two
requests:

```text
2026-12-25T21:47:20+00:00 kdc1 krb5kdc[446]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: ISSUE: authtime 1798235240, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST
```

Set beside the fields of `KDC-REQ-BODY` in RFC 4120 §5.4.1, in their order:

| Field | In alice's request | Where you see it |
|---|---|---|
| `kdc-options` | RENEWABLE-OK, MIT's `kdc_default_options` (bit 27); FORWARDABLE (bit 1) only with `kinit -f` | the `R` and, with `-f`, `F` in `klist -f` |
| `cname`, `realm` | `alice`, `HARBOR.TEST` | `alice@HARBOR.TEST` in the log line |
| `sname` | `krbtgt/HARBOR.TEST` | `for krbtgt/HARBOR.TEST@HARBOR.TEST` |
| `from`, `till`, `rtime` | no start time, `till` one day ahead (`ticket_lifetime`), no `rtime` without `-r` | the ticket's 10-hour life and its `renew until` |
| `nonce` | a random number | not logged; ws1 checks it in the reply (§3.1.5) |
| `etype` | eight encryption types, strongest first | the `8 etypes {...}` list; the KDC marks two `DEPRECATED` |
| `addresses` | none, since `noaddresses` is true by default (MIT krb5.conf docs) | |

The `padata` that carries pre-authentication sits beside the body, not in it (§5.4.1). That is why each
sign-in is two lines in the log: the first request has none and gets `NEEDED_PREAUTH`, error 25; the
second, the one above, carries PA-ENC-TIMESTAMP and gets `ISSUE`. The reply's `etypes` say which type
locked the reply (`rep`), the ticket (`tkt`) and the session key (`ses`): AES-256 for all three, the first
type alice offered that the KDC and krbtgt's keys share. `authtime` is the moment of this sign-in, in
seconds since 1970; every ticket alice gets from this TGT carries the same value.

</details>

## Exchange 2: the TGS exchange gets a ticket for srv1

Now Alice types `ssh srv1`. ws1 needs a ticket for `host/srv1.harbor.test`, and it gets one in the
**Ticket-Granting Service (TGS)** exchange (RFC 4120 §3.3). In MIT Kerberos the authentication service
and the ticket-granting service are two entry points of the same `krb5kdc` program; RFC 4120 says this is
how they are usually built (§1.1).

The request, KRB_TGS_REQ, carries the TGT and an **authenticator**: a short record with Alice's name and
the current time, sealed with the TGT's session key (RFC 4120 §3.3, §5.5.1). The KDC opens the TGT with
krbtgt's key, finds the session key inside, and uses it to open the authenticator. If the names match and
the time is recent, the TGT is really being used by Alice. Nobody else has that session key.

The reply, KRB_TGS_REP, has the same shape as the AS reply: a new ticket, sealed this time with **srv1's
key**, and a package with a new session key for Alice and srv1. The difference is what seals Alice's
package: the TGT's session key, not her long-term key (RFC 4120 §3.3). This is why the password is
needed only once. Every later ticket of the day is paid for with the TGT.

```show
title: "The TGS exchange: a ticket for host/srv1"
text: "Step through ws1 trading its TGT for a ticket to srv1."
simplifies: "Only the fields this lesson talks about are shown; the request's checksum and encryption types are left out."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    kdc1: {at: [460, 150], kind: server, label: "kdc1 (TGS)"}
  links:
    - ws1-kdc1
tables:
  "alice's credential cache on ws1":
    columns: [ticket for, session key]
    rows:
      - [krbtgt/HARBOR.TEST, "TGT session key"]
simulate:
  - caption: "ws1 writes an authenticator, alice's name and the time, and seals it with the TGT's session key."
    ports: {ws1:kdc1: {text: authenticator, tone: info}}
  - caption: "It sends KRB_TGS_REQ: the TGT, the authenticator, and the name of the service it wants."
    send:
      - from: ws1
        to: kdc1
        label: KRB_TGS_REQ
        color: "#1c7ed6"
        pdu: {proto: KRB_TGS_REQ, ticket: "the TGT", authenticator: "sealed: TGT session key", sname: host/srv1.harbor.test}
        tag: [sname]
  - caption: "kdc1 opens the TGT with krbtgt's key, takes out the session key, opens the authenticator with it and checks the name and the time."
    ports: {kdc1:ws1: {text: TGT checked, tone: ok}}
  - caption: "kdc1 answers KRB_TGS_REP: a ticket sealed with srv1's key, and a new session key for alice and srv1, sealed with the TGT's session key."
    send:
      - from: kdc1
        to: ws1
        label: KRB_TGS_REP
        color: "#2b8a3e"
        pdu: {proto: KRB_TGS_REP, ticket: "sealed: srv1's key", enc-part: "sealed: TGT session key", inside: "srv1 session key, times"}
        tag: [ticket]
    tables: {"alice's credential cache on ws1": {set: [[host/srv1.harbor.test, "srv1 session key"]]}}
  - caption: "Outcome: a second ticket in the cache, and still no password typed. A ticket for web1 tomorrow morning works the same way."
```

You can run this exchange on its own, without SSH. `kvno host/srv1.harbor.test` asks for a ticket to that
service and prints the key version number of the ticket it got (MIT kvno docs). In `krb-tickets-keys`,
after alice's `kinit`, it prints one line, and her cache then holds two tickets:

```text
host/srv1.harbor.test@HARBOR.TEST: kvno = 2
```

Here is alice's cache after she signed in to web1 in `krb-tickets-web`, two tickets, one from each
exchange:

```text
Ticket cache: FILE:/tmp/krb5cc_1000
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:06:53  12/24/26 11:06:53  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:06:53
12/24/26 01:06:53  12/24/26 11:06:53  HTTP/web1.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:06:53
```

The first line is the TGT from the AS exchange; the second is the ticket from the TGS exchange. Look at
the times: the service ticket ends exactly when the TGT does, because a ticket from the TGS can't outlive
the TGT that paid for it (RFC 4120 §3.3.3). The `renew until` lines are explained in the section on what a
ticket holds, below.

kdc1 sees the same two exchanges from its side, one log line per request: two for the sign-in, one for
the ticket to srv1. The fold below reads a real run line by line.

<details class="deeper"><summary>Going deeper: an AS exchange, then a TGS exchange, in kdc1's log</summary>

In a capture run of `krb-tickets-ssh`, alice ran `kdestroy`,
then `kinit alice`, then `kvno host/srv1.harbor.test` on ws1. kdc1's journal (`journalctl -u krb5-kdc`)
wrote these three lines for it, all stamped the same second. Only the date, time and process number at
the start of each line are trimmed; the rest is exactly as captured:

```text
kdc1 krb5kdc: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: NEEDED_PREAUTH: alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Additional pre-authentication required
kdc1 krb5kdc: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: ISSUE: authtime 1798235363, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST
kdc1 krb5kdc: TGS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: ISSUE: authtime 1798235363, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for host/srv1.harbor.test@HARBOR.TEST
```

Read them one at a time:

| Line | Exchange | What it says |
|---|---|---|
| 1 | AS, first try | `kinit`'s first request, from `10.30.0.31` (ws1), asks for a TGT: client `alice@HARBOR.TEST`, service `krbtgt/HARBOR.TEST@HARBOR.TEST`. It carries no proof of the password yet, so kdc1 answers `NEEDED_PREAUTH`, error 25 (RFC 4120 §7.5.9). This first "no" is normal. |
| 2 | AS, second try | The same request again, now with the encrypted timestamp. kdc1 can open it with alice's key, so it answers `ISSUE`: alice has her TGT. |
| 3 | TGS | `kvno` shows that TGT and asks for a ticket to `host/srv1.harbor.test@HARBOR.TEST`. Same client, same address, a different service name. There is no `NEEDED_PREAUTH` line: the TGS exchange checks the TGT and its authenticator, not the password (RFC 4120 §3.3). |

The principal names are the ones from the section on names: `alice@HARBOR.TEST` is a user, with no
instance; `krbtgt/HARBOR.TEST@HARBOR.TEST` is the ticket-granting service of the realm (RFC 4120 §7.3);
`host/srv1.harbor.test@HARBOR.TEST` is srv1's SSH service, written as service, then host name, then realm.

The encryption types, the "etypes", tell you which key did what. Each one is a name with its number in
brackets, such as `aes256-cts-hmac-sha1-96(18)`.

- **`8 etypes {...}`** is the list ws1 offered, strongest first. It is the same in all three requests,
  because it comes from ws1's own configuration. kdc1 marks two of them `DEPRECATED`, the old 3DES and
  RC4 types.
- **`rep`** is the type of the key that locked the reply. In line 2 that is alice's long-term key, made
  from her password (RFC 4120 §3.1.3). In line 3 it is the TGT's session key, or a subkey that ws1 made
  for this one request and sent inside the authenticator; RFC 4120 allows either (§3.3.3), and MIT's
  client makes a subkey, which its `KRB5_TRACE` output prints as `Generated subkey for TGS request`.
- **`tkt`** is the type of the key that locked the ticket: krbtgt's key in line 2, srv1's key in line 3.
  srv1's keytab in that run held two keys for `host/srv1.harbor.test`, AES-256 and AES-128, and the KDC
  used the AES-256 one.
- **`ses`** is the type of the new session key inside the ticket: for alice and the TGS in line 2, for
  alice and srv1 in line 3. The KDC picks it from the types alice offered and the service's keys share;
  `krb-reading-trust` explains the rule.

Last, `authtime 1798235363` is the same in lines 2 and 3. It is seconds since 1970, here 21:49:23 UTC on
December 25, 2026, the moment alice signed in. The ticket for srv1 carries the time of the
sign-in that paid for it, not the time it was issued (RFC 4120 §5.3). Every ticket alice gets from this
TGT will show the same number.

</details>

```quiz
question: "In the TGS exchange, which key seals the package that gives alice the new session key for srv1?"
choices:
  - text: "The session key of her TGT"
    correct: true
    why: "The TGS reply is sealed with the TGT's session key (RFC 4120 §3.3), which is why her password isn't needed again."
  - text: "Her long-term key, made from her password"
    why: "That key seals only the AS reply. Using the TGT's session key here is what lets the password be typed once."
  - text: "srv1's key"
    why: "srv1's key seals the ticket itself, the part alice can't read; her own package uses a key she has."
```

```quiz
question: "alice's TGT expires at 11:06. She asks for a ticket to web1 at 10:50. When does that ticket expire?"
choices:
  - text: "At 11:06, with the TGT"
    correct: true
    why: "A ticket from the TGS can't end later than the TGT it was paid for with (RFC 4120 §3.3.3)."
  - text: "Ten hours after 10:50"
    why: "The realm's maximum is a ceiling, not a promise. The TGT's end time is a second ceiling."
  - text: "Never, because service tickets don't expire"
    why: "Every ticket has an endtime. Short lives are what limits a copied ticket."
```

## Exchange 3: the AP exchange shows the ticket to srv1

The last exchange happens between ws1 and srv1, and the KDC takes no part in it. RFC 4120 calls it the
client/server authentication exchange, and its messages KRB_AP_REQ and KRB_AP_REP, AP as in the
"application request" (§3.2, §5.5.1). Applications carry these messages inside their own protocol: SSH and
HTTP each wrap them, usually through the Generic Security Service Application Program Interface (GSS-API),
whose Kerberos version is RFC 4121.

KRB_AP_REQ holds the ticket for srv1 and a new authenticator, sealed with the session key that is inside
that ticket (RFC 4120 §3.2.1, §3.2.2). srv1 checks it like this (§3.2.3):

1. It opens the ticket with its own key, read from its keytab. A ticket sealed with a key srv1 doesn't have
   fails here.
2. It takes the session key out of the ticket and opens the authenticator with it.
3. It compares the client name in the ticket with the one in the authenticator.
4. It compares the authenticator's time with its own clock. A difference of more than the allowed **clock
   skew** fails, with KRB_AP_ERR_SKEW.
5. It looks the authenticator up in its **replay cache**, the list of authenticators it has seen recently.
   One it has seen before fails with KRB_AP_ERR_REPEAT, so a copied request can't be sent twice.

If Alice's side asks for it, srv1 proves itself too: KRB_AP_REP, sealed with the session key, sends back
the time from her authenticator. Only the real srv1 could open the ticket, so only the real srv1 could
answer. That is **mutual authentication** (RFC 4120 §3.2.4): Alice also knows she reached the right server.

```show
title: "The AP exchange: alice shows her ticket to srv1"
text: "Step through srv1 checking alice's ticket and authenticator, with no call to kdc1."
simplifies: "The messages are shown bare; in the lab they travel inside SSH's GSS-API exchange. The keytab read and the five checks happen in one moment on srv1."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    srv1: {at: [460, 150], kind: server, label: "srv1 (sshd)"}
    kdc1: {at: [260, 30], kind: server, label: "kdc1 (not asked)"}
  links:
    - ws1-srv1
    - ws1-kdc1
tables:
  "srv1's checks":
    columns: [check, result]
    rows: []
simulate:
  - caption: "ws1 sends KRB_AP_REQ: the ticket for host/srv1 and a fresh authenticator sealed with the session key from that ticket."
    send:
      - from: ws1
        to: srv1
        label: KRB_AP_REQ
        color: "#1c7ed6"
        pdu: {proto: KRB_AP_REQ, ticket: "sealed: srv1's key", authenticator: "alice, time, sealed", ap-options: mutual-required}
        tag: [ap-options]
  - caption: "srv1 opens the ticket with the key in its keytab and finds alice's name and the session key."
    tables: {"srv1's checks": {set: [["ticket opens with my key", ok], ["authenticator opens", ok]]}}
  - caption: "The names in ticket and authenticator match, the time is within the skew of srv1's clock, and the replay cache has never seen this authenticator."
    tables: {"srv1's checks": {set: [["names match", ok], ["time within skew", ok], ["not a replay", ok]]}}
    ports: {srv1:ws1: {text: alice verified, tone: ok}}
  - caption: "alice's side asked for mutual authentication, so srv1 answers KRB_AP_REP with her own timestamp, sealed with the session key."
    send:
      - from: srv1
        to: ws1
        label: KRB_AP_REP
        color: "#2b8a3e"
        pdu: {proto: KRB_AP_REP, enc-part: "alice's time, sealed"}
    ports: {ws1:srv1: {text: srv1 verified, tone: ok}}
  - caption: "Outcome: each side has proved itself to the other, kdc1 wasn't asked, and the password never left ws1."
```

**Who you are is not what you may do.** A valid ticket proves that this is Alice. It does not say she may
log in to srv1: RFC 4120 says Kerberos "does not, by itself, provide authorization" (§1.4). srv1 still
decides, as it did in `id-ldap`, from her account and groups in the directory. That is why SSSD's
Kerberos provider must be paired with an identity provider such as LDAP (sssd-krb5(5)): LDAP answers
"what may you do?", Kerberos answers "who are you?".

The server also decides which *local account* a principal becomes. sshd on srv1 maps `alice@HARBOR.TEST`
to the Linux user `alice` through MIT's `DEFAULT` rule, under which "the principal name will be used as the
local user name", for one-component names in the default realm (MIT krb5.conf docs, `auth_to_local`).
A `.k5login` file in an account's home directory changes that: it lists the principals that may use the
account, and once it exists, only those may (MIT k5login docs). That is how two administrators can share
one service account without sharing a password.

srv1's sshd writes the decision down. From a capture run of `krb-tickets-ssh`, `journalctl -u ssh` on srv1:

```text
2026-12-25T21:49:23+00:00 srv1 sshd-session[439]: Authorized to alice, krb5 principal alice@HARBOR.TEST (krb5_kuserok)
2026-12-25T21:49:23+00:00 srv1 sshd-session[439]: Accepted gssapi-with-mic for alice from 10.30.0.31 port 44302 ssh2: alice@HARBOR.TEST
```

Two separate steps, in that order: `krb5_kuserok`, the library call sshd uses to ask whether a principal may use a
local account, decided that the principal `alice@HARBOR.TEST` may be the local user `alice`; then sshd
accepted the sign-in by `gssapi-with-mic`, its name for a GSS-API (Kerberos) sign-in.

<details class="deeper"><summary>Going deeper: authorization data, and a first look at the PAC</summary>

A ticket has room for authorization after all: the `authorization-data` field of its sealed part (RFC 4120
§5.3). The RFC leaves its content to others, and marks optional items by wrapping them in AD-IF-RELEVANT,
so a service that doesn't understand an item may ignore it (§5.2.6).

Microsoft's Active Directory fills that field with a **Privilege Attribute Certificate** (PAC), ad-type
`AD-WIN2K-PAC`, number 128 (RFC 4120 §7.5.4). The PAC carries the user's group memberships and other
account information (Microsoft `MS-PAC`), signed by the KDC, so a Windows server can build the user's
access rights from the ticket without asking a directory. MIT's KDC, since release 1.20, puts a minimal
PAC in its tickets too (MIT krb5 1.20 release notes); the Linux services in these labs don't read it, and
still ask SSSD and LDAP. `id-ad` reads a full PAC.

So "Kerberos doesn't do authorization" is true of the protocol, and Active Directory's design choice is to
ship authorization facts inside the ticket anyway. Either way, the server still makes the decision.

</details>

A capture run of `krb-tickets-ssh` tried exactly that. alice signed in to srv1 once, then kdc1's KDC was
stopped (`systemctl stop krb5-kdc`). The next `ssh srv1.harbor.test hostname` from ws1, with the ticket
already in her cache, still worked:

```text
srv1
rc=0
```

A ticket she didn't have yet, for web1, couldn't be had:

```text
kvno: Cannot contact any KDC for realm 'HARBOR.TEST' while getting credentials for HTTP/web1.harbor.test@HARBOR.TEST
rc=1
```

And bob, with no TGT at all, couldn't start his day:

```text
kinit: Cannot contact any KDC for realm 'HARBOR.TEST' while getting initial credentials
rc=1
```

That is the KDC's place in one picture: needed for every new ticket, never for one already issued. It is
also why real realms run more than one KDC; `krb-tickets-replica` adds the second.

```quiz
question: "kdc1 is switched off for ten minutes. Alice already has a ticket for host/srv1 in her cache. Can she still SSH to srv1?"
choices:
  - text: "Yes: the AP exchange is between ws1 and srv1 only, and srv1 checks the ticket with its keytab"
    correct: true
    why: "srv1 never calls the KDC to check a ticket. Only new tickets, for web1 for example, need kdc1."
  - text: "No: srv1 has to ask kdc1 whether the ticket is valid"
    why: "That would put the KDC in every sign-in. The ticket is sealed with srv1's own key, which is how srv1 knows it is genuine."
  - text: "Only if she types her password again"
    why: "The password is only used to open the AS reply; srv1 never takes it in a Kerberos sign-in."
```

## What a ticket holds, and how long it lasts

A ticket has a small part in the clear, naming the realm and the service it is for, and a sealed part
(RFC 4120 §5.3). The sealed part, which only the service can read, holds:

| Field | Holds |
|---|---|
| `key` | the session key for this client and this service |
| `cname`, `crealm` | the client's name and realm: `alice`, `HARBOR.TEST` |
| `authtime` | when Alice first proved who she was, with her password, that morning |
| `starttime`, `endtime` | when the ticket starts and stops being valid |
| `renew-till` | for a renewable ticket, the last moment it can be renewed (§2.3) |
| `flags` | options such as forwardable or renewable (§2) |
| `caddr` | optionally, the client addresses the ticket may be used from |

Tickets don't last forever, which is what limits the damage if one is copied. In MIT Kerberos a client
asks for one day by default (`ticket_lifetime`, MIT krb5.conf docs) and the KDC grants at most 24 hours
(`max_life`, MIT kdc.conf docs). A user asking for more than the maximum with `kinit -l` gets the
maximum (MIT kinit docs).

**Renewing** is the way to keep a ticket short and still not type the password every few hours. A
renewable ticket has two end times: `endtime`, when it stops working, and `renew-till`, the last moment
it can be renewed. Before `endtime`, the client sends it back to the KDC and gets "a new ticket with a new
session key and a later expiration time"; after `renew-till`, "the ticket expires permanently" (RFC 4120
§2.3). Each renewal is also a moment the KDC can say no, for example for a ticket reported stolen (§2.3).

Three settings decide whether a ticket is renewable and for how long, and their defaults surprise people:

| Setting | Where | MIT default | What it does |
|---|---|---|---|
| `renew_lifetime` | client `krb5.conf` | 0 | the renewable life a client asks for when the user gives no `kinit -r` |
| `max_renewable_life` | `kdc.conf`, and each principal | 0 | the longest renewable life the KDC grants; a realm that wants renewing sets it |
| `kdc_default_options` | client `krb5.conf` | 0x00000010, RENEWABLE-OK | KDC options sent with every initial ticket request |

(MIT krb5.conf docs, kdc.conf docs.) The third row is the one to read twice. **RENEWABLE-OK** says: "if
you can't give me the lifetime I asked for, a renewable ticket will do". The KDC "MAY issue a renewable
ticket with a renew-till equal to the requested endtime" (RFC 4120 §2.9.1). So on a realm whose
`max_renewable_life` is above 0, a plain `kinit` that asks for more than `max_life` comes back renewable,
even though the user never typed `-r`. The Harbor realm of the labs is exactly that case: `max_life` is
10 hours, `max_renewable_life` 7 days, and ws1's client asks for the default one day. alice's plain
`kinit` in `krb-tickets-keys` gives this (`klist -e` adds the encryption types):

```text
Valid starting     Expires            Service principal
12/24/26 01:15:31  12/24/26 11:15:31  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:15:31, Etype (skey, tkt): aes256-cts-hmac-sha1-96, aes256-cts-hmac-sha1-96 
```

She asked for one day and got 10 hours, the realm's `max_life`. Because the request carried
RENEWABLE-OK, the KDC made up the difference with a renew-till at the requested end, one day after the
start. A user who asks for no more than `max_life` gets a ticket that isn't renewable, since nothing was
cut. With MIT's own defaults on both sides, `max_renewable_life` is 0 and no ticket is renewable at all.

<details class="deeper"><summary>Going deeper: RENEWABLE-OK, measured on the lab's realm</summary>

A capture run of `krb-tickets-realm` asked kdc1 for bob's TGT three times, with `klist -f` after each.
The flags are `R` renewable, `I` initial, `A` pre-authenticated (MIT klist docs).

A plain `kinit bob`, which asks for the default one day:

```text
Valid starting     Expires            Service principal
12/25/26 21:46:37  12/26/26 07:46:37  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 21:46:37, Flags: RIA
```

`kinit -l 8h bob`, which asks for less than the realm's 10-hour `max_life`:

```text
Valid starting     Expires            Service principal
12/25/26 21:46:49  12/26/26 05:46:49  krbtgt/HARBOR.TEST@HARBOR.TEST
	Flags: IA
```

`kinit -l 20h bob`:

```text
Valid starting     Expires            Service principal
12/25/26 21:46:59  12/26/26 07:46:59  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 17:46:59, Flags: RIA
```

Each line matches the rule. Eight hours fit, so the ticket was issued as asked, with no `R`. One day and
20 hours didn't, so each was cut to 10 hours and made renewable up to exactly the end that was asked for:
21:46:37 the next day, and 17:46:59, 20 hours after 21:46:59. None of them used the realm's 7 days; that
takes `kinit -r 7d`, or `renew_lifetime = 7d` in krb5.conf.

Two practical notes. A script that checks "is the TGT renewable?" gets a different answer depending on
the lifetime it asked for. And a realm that wants no renewing at all sets `max_renewable_life = 0`, or
`-allow_renewable` on principals, which "prohibits this principal from obtaining renewable tickets" (MIT
kadmin docs); a client can't be trusted to leave RENEWABLE-OK off.

</details>

ws1 keeps tickets and their session keys in Alice's **credential cache**. In MIT Kerberos the default is
a file, `FILE:/tmp/krb5cc_%{uid}`, one per user ID; other kinds keep it in kernel memory (`KEYRING`) or a
daemon (`KCM`) (MIT ccache docs and defaults page). The cache holds no password, so a stolen cache is
worth only what its tickets are worth, until they expire (MIT ccache docs). `klist` shows it, and
`kdestroy` empties it.

```show
title: "One day in alice's credential cache"
text: "Step through the tickets that come and go in alice's cache on ws1 over one working day."
simplifies: "The times stand for MIT's own defaults, one day for a TGT and no renewing (max_renewable_life 0); the Harbor realm of the labs is set to 10 hours, renewable. Real entries also carry flags and encryption types."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    kdc1: {at: [400, 40], kind: server, label: kdc1}
    srv1: {at: [740, 100], kind: server, label: srv1}
    web1: {at: [740, 260], kind: server, label: web1}
  links:
    - ws1-kdc1
    - ws1-srv1
    - ws1-web1
tables:
  "klist on ws1":
    columns: [service principal, valid until]
    rows: []
simulate:
  - caption: "Morning: kinit alice. The AS exchange puts her TGT in the cache, valid for one day, the client default."
    send:
      - {from: ws1, to: kdc1, label: "AS: kinit alice", color: "#1c7ed6"}
      - {from: kdc1, to: ws1, label: TGT, color: "#2b8a3e", at: 0.8}
    tables: {"klist on ws1": {set: [[krbtgt/HARBOR.TEST@HARBOR.TEST, "+1 day"]]}}
  - caption: "ssh srv1: a TGS exchange adds a ticket for host/srv1, and the AP exchange uses it. A service ticket can't outlive the TGT it came from (RFC 4120 §3.3.3)."
    send:
      - {from: ws1, to: kdc1, label: "TGS: host/srv1", color: "#1c7ed6"}
      - {from: ws1, to: srv1, label: "AP: ticket", color: "#2b8a3e", at: 0.8}
    tables: {"klist on ws1": {set: [[host/srv1.harbor.test@HARBOR.TEST, "same end as TGT"]]}}
  - caption: "She opens the wiki on web1: one more TGS exchange, one more ticket, still no password."
    send:
      - {from: ws1, to: kdc1, label: "TGS: HTTP/web1", color: "#1c7ed6"}
      - {from: ws1, to: web1, label: "AP: ticket", color: "#2b8a3e", at: 0.8}
    tables: {"klist on ws1": {set: [[HTTP/web1.harbor.test@HARBOR.TEST, "same end as TGT"]]}}
  - caption: "She leaves for the day and runs kdestroy. The cache is emptied; tomorrow starts again with kinit."
    tables: {"klist on ws1": {del: [krbtgt/HARBOR.TEST@HARBOR.TEST, host/srv1.harbor.test@HARBOR.TEST, HTTP/web1.harbor.test@HARBOR.TEST]}}
  - caption: "Outcome: one password a day, one ticket per service, and everything ends by itself when the TGT's day is up."
```

```quiz
question: "In the Harbor realm (max_life 10 hours, max_renewable_life 7 days), alice runs a plain kinit, asking for the default one day. What does she get?"
choices:
  - text: "A 10-hour TGT, renewable until one day after she asked"
    correct: true
    why: "The KDC cuts the lifetime to max_life, and because the request carried RENEWABLE-OK, it sets renew-till to the end she asked for (RFC 4120 §2.9.1)."
  - text: "A one-day TGT"
    why: "No ticket in this realm lives longer than max_life, 10 hours."
  - text: "A 10-hour TGT, renewable for 7 days"
    why: "Seven days is the ceiling. She gets that much only if she asks for it, with kinit -r 7d."
```

```quiz
question: "Someone copies alice's credential cache file at 09:00. Her TGT expires at 18:00 and is renewable for a week. What limits the damage?"
choices:
  - text: "The tickets stop working at 18:00 unless renewed, and each renewal asks the KDC, which can refuse it"
    correct: true
    why: "A cache holds tickets and session keys, no password. A renewable ticket still has to go back to the KDC before endtime (RFC 4120 §2.3)."
  - text: "Nothing: a stolen cache gives her password"
    why: "The cache holds no password (MIT ccache docs)."
  - text: "The tickets only work from alice's IP address"
    why: "Tickets can carry addresses (caddr), but MIT's noaddresses setting is true by default, so initial tickets carry none (MIT krb5.conf docs)."
```

## Why the clocks have to agree

Every check above that mentions time depends on clocks. The authenticator says "now", and srv1 compares
that with its own "now". RFC 4120 requires every host to have a clock that is "loosely synchronized" with
the others, and the replay cache is the reason: srv1 only has to remember authenticators that are still
inside the allowed difference, instead of every authenticator ever seen (§1.6, §3.2.3). The RFC puts the
usual allowance at about five minutes. In MIT Kerberos it is the `clockskew` setting in krb5.conf, 300
seconds by default (MIT krb5.conf docs).

So when srv1's clock runs ten minutes slow, nothing about Alice or her ticket is wrong, yet srv1 refuses
her with KRB_AP_ERR_SKEW, "Clock skew too great" (RFC 4120 §7.5.9). A clock far enough off also makes a
fresh ticket look expired or not yet valid (§3.2.3). This is why every host in the labs takes its time
from the lab's time server on ns1 with the Network Time Protocol (NTP), as in `hostnet-config-time`.

The time source matters as much as the setting: someone who can move a server's clock can play tricks with
ticket lifetimes, so RFC 4120 says a clock synchronization protocol used for this "MUST itself be
secured" (§1.6). MIT clients also soften the problem on their own side: with `kdc_timesync`, on by
default, a client remembers how far its clock is from the KDC's and corrects for it when it asks for
tickets and signs in to services (MIT krb5.conf docs). That fixes the client's own clock error only; it
does nothing for a server whose clock is wrong.

```show
title: "srv1's clock runs ten minutes slow"
text: "Step through the same valid ticket refused, then accepted once srv1's clock is back in step."
simplifies: "Times are shown as minutes past nine; the 300-second allowance is MIT's default clockskew."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (09:30)"}
    srv1: {at: [460, 150], kind: server, label: "srv1 (09:20)"}
    ns1: {at: [260, 30], kind: server, label: "ns1 (NTP)"}
  links:
    - ws1-srv1
    - ns1-srv1
    - ns1-ws1
tables:
  "srv1 compares":
    columns: [clock, time]
    rows: []
simulate:
  - caption: "Alice's authenticator says 09:30, the time on ws1. srv1's clock says 09:20."
    send:
      - {from: ws1, to: srv1, label: "KRB_AP_REQ, time 09:30", color: "#1c7ed6"}
    tables: {"srv1 compares": {set: [[authenticator, "09:30"], [srv1, "09:20"], [difference, "600 s, allowed 300 s"]]}}
  - caption: "The difference is larger than the clock skew srv1 accepts, so srv1 refuses the request, though the ticket itself is fine."
    send:
      - {from: srv1, to: ws1, label: KRB_AP_ERR_SKEW, color: "#c92a2a"}
    ports: {srv1:ws1: {text: clock skew, tone: bad}}
  - caption: "srv1 takes its time from ns1 again and its clock catches up to 09:30."
    send:
      - {from: ns1, to: srv1, label: "NTP: the time", color: "#2b8a3e"}
    tables: {"srv1 compares": {set: [[srv1, "09:30"], [difference, "0 s, allowed 300 s"]]}}
    ports: {srv1:ws1: null}
  - caption: "Alice tries again with a fresh authenticator, and srv1 accepts it."
    send:
      - {from: ws1, to: srv1, label: "KRB_AP_REQ, time 09:30", color: "#1c7ed6"}
    ports: {srv1:ws1: {text: accepted, tone: ok}}
  - caption: "Outcome: Kerberos trusts time as much as keys. A wrong clock on any one host stops sign-ins to it, with nothing wrong in the realm."
```

The KDC checks time too. With pre-authentication on, as in the labs, alice's AS request carries a
timestamp sealed with her key, and the KDC refuses one outside its clock skew. In `krb-tickets-time-dns`,
ws1 runs `kinit` ten minutes in the future, with `kdc_timesync` off, and gets:

```text
kinit: Clock skew too great while getting initial credentials
```

Nothing in that message is about the password, because nothing about the password was wrong. The same
error from srv1 instead of kdc1 would mean srv1's clock, not ws1's: always ask *who* said it.

```quiz
question: "ws1's clock is right. srv1's clock is 8 minutes slow. Alice already has a valid ticket for srv1. What happens when she runs ssh srv1?"
choices:
  - text: "srv1 refuses her with a clock skew error, though her ticket is fine"
    correct: true
    why: "Her authenticator says ws1's time; srv1 compares it with its own clock, 480 s apart, more than the 300 s default."
  - text: "It works, because kdc_timesync corrects the difference"
    why: "kdc_timesync corrects the client's offset from the KDC. ws1 and the KDC agree here; it is srv1 that is wrong."
  - text: "kdc1 refuses to issue the ticket"
    why: "She already has the ticket, and kdc1's clock agrees with ws1. The AP exchange is between ws1 and srv1 only."
```

```quiz
question: "Why does Kerberos need clocks to agree at all, when every ticket is sealed with strong keys?"
choices:
  - text: "So a server can reject an old copied request by its time, and only has to remember authenticators from the last few minutes"
    correct: true
    why: "The clock skew bounds the replay cache: anything older than the skew is refused by time, anything newer is looked up (RFC 4120 §3.2.3)."
  - text: "Because the keys are made from the time"
    why: "Long-term keys come from passwords or random bytes, session keys from random bytes. Time is checked, not used as key material."
  - text: "So the KDC can schedule its key changes"
    why: "Key changes are done by administrators. Time matters for freshness and ticket lifetimes."
```

<details class="deeper"><summary>Going deeper: the replay cache, and what happens when a server loses it</summary>

RFC 4120 is strict here: a server "MUST utilize a replay cache to remember any authenticator presented
within the allowable clock skew" (§3.2.3). An authenticator older than the skew is refused by its time; a
newer one is looked up, and refused with KRB_AP_ERR_REPEAT if it has been seen. Together the two rules
stop a copied KRB_AP_REQ for good.

On disk, MIT's default replay cache type `dfl` keeps its records in one file per user ID that runs a
service, named `krb5_EUID.rcache2`, in the directory named by `KRB5RCACHEDIR` or `TMPDIR`, or a built-in
default such as `/var/tmp` (MIT replay cache docs). sshd on srv1 runs as root, so its cache is root's. In a capture run of `krb-tickets-ssh`, after two
SSH sign-ins, srv1's `/var/tmp` held it:

```text
-rw------- 1 root root 10144 Dec 25 21:50 krb5_0.rcache2
```

The `file2` format, new in release 1.18, stores "replay records" in a hash-based format, not the
authenticators themselves. A type called `none` turns the cache off; MIT documents it, and a server that
uses it gives up the protection the RFC requires.

The interesting case is a server that forgets, because its cache was deleted or it restarted with an
empty one. RFC 4120 answers that too: "If a server loses track of authenticators presented within the
allowable clock skew, it MUST reject all requests until the clock skew interval has passed" (§3.2.3).
That is the clock skew working one more time: after five minutes, nothing it might have forgotten can be
replayed, because it would be refused by its time.

</details>

## Why the names have to match

The ticket ws1 asks for is named after the server, and srv1 can only open a ticket sealed with a key in
its keytab. So the client and the server must agree, to the letter, on the server's name. That name
comes from DNS, in two ways.

**Finding the KDC.** ws1 learns where the KDC is either from its own krb5.conf (`kdc =` in the realm's
section) or from DNS Service (SRV) records such as `_kerberos._udp.HARBOR.TEST` and
`_kerberos._tcp.HARBOR.TEST`, pointing at port 88 on kdc1 (RFC 4120 §7.2.3, MIT realm docs). RFC 4120
notes that a file on every client goes out of date, which DNS avoids.

**Naming the server.** By default, MIT's client also uses DNS to turn the name you typed into the
server's "real" name (MIT principal names docs). With `dns_canonicalize_hostname` true, it looks up
srv1's address and follows any alias; with `rdns` true, it then looks up the name of that address, the
Pointer (PTR) record, and uses whatever that says. Both are on by default (MIT krb5.conf docs). If the
reverse record names an old host, ws1 asks for a ticket to a principal that srv1 doesn't have.

RFC 4120 is stricter than these defaults: it says implementations "MUST NOT use insecure DNS queries" to
choose the server's name, since a forged DNS answer could send Alice to the wrong server (§1.3). MIT's
docs suggest `rdns = false` where forward and reverse DNS are hard to keep matching, and since release
1.18 `dns_canonicalize_hostname = fallback` tries the typed name first (MIT principal names docs). You
meet both in `krb-tickets-time-dns`.

```show
title: "A reverse record that names the wrong host"
text: "Step through ws1 building the principal for srv1 from DNS, once with a matching PTR record and once with a stale one."
simplifies: "Each lookup is shown as one question and one answer; oldbox.harbor.test is a made-up name for an old host."
stage:
  nodes:
    ws1: {at: [60, 150], kind: host, label: "ws1 (alice)"}
    ns1: {at: [420, 40], kind: server, label: "ns1 (DNS)"}
    kdc1: {at: [420, 260], kind: server, label: kdc1}
  links:
    - ws1-ns1
    - ws1-kdc1
tables:
  "the name ws1 asks for":
    columns: [lookup, answer]
    rows: []
simulate:
  - caption: "Alice types ssh srv1. ws1 looks up the address of srv1.harbor.test."
    send:
      - {from: ws1, to: ns1, label: "address of srv1?", color: "#1c7ed6"}
      - {from: ns1, to: ws1, label: "srv1's address", color: "#2b8a3e", at: 0.8}
    tables: {"the name ws1 asks for": {set: [[forward, "srv1.harbor.test has an address"]]}}
  - caption: "With rdns on, ws1 asks for the name of that address. The PTR record says srv1.harbor.test, so ws1 asks kdc1 for host/srv1.harbor.test, which exists."
    send:
      - {from: ws1, to: ns1, label: "PTR of that address?", color: "#1c7ed6"}
      - {from: ns1, to: ws1, label: srv1.harbor.test, color: "#2b8a3e", at: 0.8}
      - {from: ws1, to: kdc1, label: "TGS: host/srv1.harbor.test", color: "#1c7ed6", at: 1.6}
    tables: {"the name ws1 asks for": {set: [[reverse, srv1.harbor.test], [principal, host/srv1.harbor.test]]}}
    ports: {kdc1:ws1: {text: ticket issued, tone: ok}}
  - caption: "Now someone leaves a stale PTR record naming an old host, oldbox.harbor.test. ws1 believes it and asks for host/oldbox.harbor.test."
    send:
      - {from: ws1, to: ns1, label: "PTR of that address?", color: "#1c7ed6"}
      - {from: ns1, to: ws1, label: oldbox.harbor.test, color: "#c92a2a", at: 0.8}
      - {from: ws1, to: kdc1, label: "TGS: host/oldbox.harbor.test", color: "#1c7ed6", at: 1.6}
    tables: {"the name ws1 asks for": {set: [[reverse, oldbox.harbor.test], [principal, host/oldbox.harbor.test]]}}
  - caption: "kdc1 has no such principal and answers KDC_ERR_S_PRINCIPAL_UNKNOWN. Alice's ticket, password and srv1 are all fine."
    send:
      - {from: kdc1, to: ws1, label: KDC_ERR_S_PRINCIPAL_UNKNOWN, color: "#c92a2a"}
    ports: {kdc1:ws1: {text: principal unknown, tone: bad}}
  - caption: "Outcome: the server's name is decided on the client, partly from DNS. Fix the record, or turn off rdns, and the right name comes back."
```

```quiz
question: "Alice can SSH to srv1 with a ticket from ws1, but Bob's laptop, with a different krb5.conf, gets 'Server not found in Kerberos database' for the same srv1. Where do you look first?"
choices:
  - text: "At the service principal Bob's laptop asked for, and the DNS and krb5.conf settings that built it"
    correct: true
    why: "The client builds the server's principal name itself. A different krb5.conf, or different DNS answers, gives a different name."
  - text: "At Bob's password"
    why: "A wrong password fails at kinit, in the AS exchange, long before any ticket for srv1 is asked for."
  - text: "At srv1's clock"
    why: "A clock problem gives a skew error from srv1; 'Server not found' comes from the KDC, about a name."
```

## Watching it happen: KRB5_TRACE and the KDC's log

Everything in this lesson happens inside libraries, and the error a user sees is one line long. Two tools
let you see the steps: the client's trace, and the KDC's log. Between them they answer the first
question of every Kerberos problem: *which party said no, and to what?*

**The client's trace.** MIT's library prints each step it takes when the environment variable
`KRB5_TRACE` names a file; `/dev/stdout` prints it to the screen. It works for any program that uses the
library, `kinit`, `kvno`, `ssh` or `curl`, since MIT krb5 1.9, except setuid programs and the login
system (MIT troubleshooting docs). The form MIT gives is:

```console
env KRB5_TRACE=/dev/stdout kinit alice
```

| Part | What it does |
|---|---|
| `env` | runs the next program with the variable set, for this one command only |
| `KRB5_TRACE=/dev/stdout` | where the library writes its trace; a file name works too |
| `kinit alice` | the program to watch, with its usual arguments |

<details class="deeper"><summary>Going deeper: what a trace shows, step by step</summary>

Each line of a trace starts with the process ID and a timestamp, then one step, such as
`Getting credentials user@KRBTEST.COM` in MIT's own example (MIT troubleshooting docs). For a `kinit` the steps are
the ones this lesson walks through: the KDC it picked and the address it sent to, the
pre-authentication-required answer, the encryption type and salt it was told to use, the encrypted
timestamp, and the decrypted reply. For an `ssh` or a `kvno` they add the ticket looked up in the cache
or asked for at the TGS. When a step fails, the trace shows the last one that worked, which is usually
the answer to "who said no?".

</details>

**The KDC's log.** `krb5kdc` writes one line per request: the exchange (`AS_REQ` or `TGS_REQ`), the
encryption types the client offered, the client's address, the result, and who asked for what. Where it
goes is set in the `[logging]` section of `kdc.conf`, with `kdc =` for `krb5kdc` and `admin_server =` for
`kadmind`, and "if no logging specification is given, the default is to use syslog" (MIT kdc.conf docs).
The labs' kdc.conf has no `[logging]` section, so on kdc1 the lines land in the system journal, and
`journalctl -u krb5-kdc` reads them:

```text
2026-12-25T21:45:58+00:00 kdc1 krb5kdc[446]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: NEEDED_PREAUTH: alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Additional pre-authentication required
2026-12-25T21:45:58+00:00 kdc1 krb5kdc[446]: preauth (encrypted_timestamp) verify failure: Preauthentication failed
2026-12-25T21:45:58+00:00 kdc1 krb5kdc[446]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: PREAUTH_FAILED: alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Preauthentication failed
2026-12-25T21:46:37+00:00 kdc1 krb5kdc[446]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: NEEDED_PREAUTH: bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Additional pre-authentication required
2026-12-25T21:46:37+00:00 kdc1 krb5kdc[446]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: ISSUE: authtime 1798235197, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST
```

These five lines, from a capture run of `krb-tickets-realm`, are two sign-ins. The first three are alice
with a wrong password, sent by the lab's own check for its Task 3: kinit's first request carries no pre-authentication,
the KDC answers `NEEDED_PREAUTH` (error 25, KDC_ERR_PREAUTH_REQUIRED), kinit sends the encrypted
timestamp, and it doesn't decrypt: `PREAUTH_FAILED` (24). The last two are bob doing it right: the same
first round, then `ISSUE`. Each line names the client address, `10.30.0.31`, ws1; what was asked for;
and, for an `ISSUE`, the encryption type of the reply (`rep`), the ticket (`tkt`) and the session key
(`ses`), all type 18, AES-256. `authtime` is in seconds since 1970. So two requests per sign-in are normal
on a realm that requires pre-authentication, and the first one always "fails".

`FILE:` appends to a file, `FILE=` overwrites it, and `SYSLOG`, `STDERR` and `CONSOLE` are the other
places (MIT kdc.conf docs).

<details class="deeper"><summary>Going deeper: a log file that never appeared, and why</summary>

A capture run of `krb-tickets-keys` added this to kdc1's `kdc.conf` and restarted the KDC:

```text
[logging]
    kdc = FILE:/var/log/krb5kdc.log
```

The KDC came back up (`systemctl is-active` said `active`), new sign-ins worked, and the file never
appeared:

```text
ls: cannot access '/var/log/krb5kdc.log': No such file or directory
```

The request lines kept arriving in the journal instead. The reason is in Debian's service unit for the
KDC, which `systemctl cat krb5-kdc` shows:

```text
ReadOnlyDirectories=/
ReadWriteDirectories=-/var/tmp /tmp /var/lib/krb5kdc -/var/run /run
```

systemd mounts the whole file system read-only for `krb5kdc` and lets it write only in those
directories. `/var/log` isn't one of them, so the KDC can't create its file there. A file log on this
system needs either a path the unit allows, or a change to the unit, which is a decision about the KDC's
sandbox.

</details>

```show
title: "Who said no? Reading the client and the KDC together"
text: "Step through three failed sign-ins and see which tool shows the cause of each."
simplifies: "Each failure is reduced to the line that names it; the messages are the ones MIT's tools print, from the krb-tickets labs and RFC 4120 §7.5.9."
scene:
  type: table
  from: "krb-tickets-realm, krb-tickets-time-dns, krb-tickets-ssh; MIT troubleshooting docs; RFC 4120 §7.5.9"
tables:
  "three failures":
    columns: [user sees, said by, KDC log shows]
    rows: []
simulate:
  - caption: "A wrong password at kinit. kinit prints Password incorrect. The KDC said it: its log has PREAUTH_FAILED for alice."
    tables: {"three failures": {set: [["Password incorrect", "kdc1 (AS)", "PREAUTH_FAILED"]]}}
  - caption: "ws1's clock ten minutes ahead, kdc_timesync off. kinit prints Clock skew too great. Again the KDC, which logs the same words."
    tables: {"three failures": {set: [["Clock skew too great", "kdc1 (AS)", "PREAUTH_FAILED, skew"]]}}
  - caption: "A ticket for srv1 that srv1 can't open. ssh prints Permission denied. The KDC log shows an ISSUE: kdc1 was happy. So the no came from srv1, and srv1's own log is the next place to look."
    tables: {"three failures": {set: [["Permission denied", "srv1 (AP)", "ISSUE (no error)"]]}}
    mark: {"three failures": {"Permission denied": warn}}
  - caption: "Outcome: an error in the KDC log means the AS or TGS exchange failed; a clean ISSUE line means look at the service. The client trace shows the same split from the other side."
```

```quiz
question: "alice's ssh srv1 fails. kdc1's log shows TGS_REQ ... ISSUE ... alice@HARBOR.TEST for host/srv1.harbor.test. Where is the problem?"
choices:
  - text: "Between ws1 and srv1: the KDC issued the ticket, so srv1 refused it"
    correct: true
    why: "ISSUE means the TGS exchange worked. The AP exchange happens without kdc1, so srv1's keytab, clock and logs are next."
  - text: "On kdc1, which issued the wrong ticket"
    why: "The log shows the ticket was for the right principal. Whether srv1 can open it depends on srv1's keytab."
  - text: "In alice's password"
    why: "A password problem fails at kinit, in the AS exchange, long before any ticket for srv1."
```

```quiz
question: "KRB5_TRACE is set in a shell, and kvno prints a trace. A setuid program run from the same shell prints none. Why?"
choices:
  - text: "MIT's library ignores KRB5_TRACE in setuid programs, and in the login system"
    correct: true
    why: "MIT's troubleshooting docs list both as exceptions. For those, the KDC's log is the other side to read."
  - text: "KRB5_TRACE only works for root"
    why: "Any user can trace their own kinit, kvno or ssh."
  - text: "The trace only covers the AS exchange"
    why: "It covers every step the library takes: AS, TGS and the AP side of applications."
```

## Check your understanding

1. In `id-ldap`, srv1 checked Alice's password with a bind. With Kerberos and a ticket from ws1, what does
   srv1 receive instead, and what can it learn from it?

   <details class="deeper"><summary>Answer</summary>

   A ticket sealed with its own key and an authenticator sealed with the session key inside it. From them
   it learns that this is alice, that the request is fresh, and nothing about her password.

   </details>

2. Why can't Alice read her own ticket for srv1, and why doesn't she need to?

   <details class="deeper"><summary>Answer</summary>

   It is sealed with srv1's key, which only srv1 and the KDC have. She doesn't need to: her copy of the
   session key came separately, sealed with a key she has.

   </details>

3. Someone copies a KRB_AP_REQ off the network and sends it to srv1 a second later. What stops it?

   <details class="deeper"><summary>Answer</summary>

   srv1's replay cache: it has already seen that authenticator within the clock skew, so it answers
   KRB_AP_ERR_REPEAT. Without the session key, the copier can't write a new authenticator.

   </details>

4. A client is set up with the realm `harbor.test` in lower case. What happens, and why doesn't DNS's own
   indifference to case help?

   <details class="deeper"><summary>Answer</summary>

   Realm names are case sensitive, so `harbor.test` is a different realm from `HARBOR.TEST` and has no
   principals; requests for it fail even though the DNS names would match.

   </details>

5. Alice's TGT expires at the end of the day. Which of her tickets still work after that?

   <details class="deeper"><summary>Answer</summary>

   None of the ones she got from it: a service ticket can't outlive the TGT it came from. She runs `kinit`
   again and starts a new day.

   </details>

## Where you'll see this

The labs of this module put each idea of this lesson on one shared topology: `kdc1` runs the MIT KDC and
kadmind, `ns1` the DNS server and the lab's time server, `srv1` sshd, `web1` Apache with mod_auth_gssapi,
and `ws1` is Alice's computer.

```mermaid
flowchart TD
  P["krb-primer<br/>(this lesson)"] --> T["krb-reading-trust<br/>keys, encryption types, keytabs,<br/>cross-realm, delegation, pre-authentication, PKINIT"]
  T --> R["krb-tickets-realm<br/>build HARBOR.TEST on kdc1, kinit, klist"]
  R --> S["krb-tickets-ssh<br/>SSH to srv1 with a ticket"]
  S --> W["krb-tickets-web<br/>a web page on web1 with a ticket"]
  W --> D["krb-tickets-time-dns<br/>clock skew and names that don't match"]
  D --> K["krb-tickets-keys<br/>keytabs, key versions, changing keys"]
  K --> X["krb-troubleshooting<br/>tickets"]
```

- `krb-reading-trust`, next: the keys themselves, encryption types, keytabs, trust between realms,
  delegation, pre-authentication, and Public Key Cryptography for Initial Authentication (PKINIT,
  RFC 4556), which signs in with a certificate instead of a password.
- `krb-tickets-realm`: the AS exchange and the credential cache, on a realm you build.
- `krb-tickets-ssh` and `krb-tickets-web`: the TGS and AP exchanges, through SSH and through a browser.
- `krb-tickets-time-dns`: the clock and name failures of the last two sections.
- `krb-tickets-keys`: keytabs and what happens when a service's key changes.
- `krb-tickets-replica`: a second KDC, so tickets keep coming when kdc1 is down.

## Reference

- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120): Kerberos V5. The protocol and its assumptions (§1.1,
  §1.6), choosing the server's name and DNS (§1.3), authorization (§1.4), terms (§1.7), renewable tickets
  (§2.3), the AS, AP and TGS exchanges (§3.1, §3.2, §3.3), ticket fields (§5.3), realm and principal names
  (§6.1, §6.2), port 88 and KDC discovery with SRV records (§7.2), the TGS's name (§7.3), error codes (§7.5.9)
- [RFC 4121](https://www.rfc-editor.org/rfc/rfc4121): the Kerberos mechanism of GSS-API, how applications
  carry the AP exchange
- [RFC 4556](https://www.rfc-editor.org/rfc/rfc4556): PKINIT, named here and covered in `krb-reading-trust`
- [RFC 6806](https://www.rfc-editor.org/rfc/rfc6806): principal name canonicalization and referrals between
  realms, for further reading
- [krb5.conf (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `clockskew` (300 s), `ticket_lifetime` (1 day), `renew_lifetime` (0), `dns_canonicalize_hostname` and
  `rdns` (true), `kdc_timesync`, `default_realm`, `kdc`
- [kdc.conf (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html):
  `max_life` (24 hours), `max_renewable_life` (0), `default_principal_flags`, `kadmind_port` (749)
- [MIT Kerberos defaults](https://web.mit.edu/kerberos/krb5-latest/doc/mitK5defaults.html): the default
  credential cache `FILE:/tmp/krb5cc_%{uid}`, keytab `/etc/krb5.keytab`, and ports 88 and 749
- [Realm configuration decisions (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/realm_config.html):
  realm names in capitals, SRV records for KDCs
- [Principal names and DNS (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/princ_dns.html):
  `service/hostname` names, forward and reverse canonicalization, `rdns = false`, `fallback`
- [Credential cache (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/basic/ccache_def.html) and
  [keytab (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/basic/keytab_def.html): what each holds
- [kerberos(7) (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_config/kerberos.html):
  `primary/instance@REALM`, admin instances, realms in capitals
- [kinit (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html):
  the initial ticket, `-l` and the configured maximum
- [sssd-krb5(5)](https://man.archlinux.org/man/sssd-krb5.5.en): SSSD's Kerberos provider, paired with an
  identity provider such as LDAP
- RFC 4120, further sections used in this lesson: the default salt (§4), the client checking the AS
  reply's nonce (§3.1.5), the replay cache and losing it (§3.2.3), renewable tickets and RENEWABLE-OK
  (§2.3, §2.9.1), authorization data and AD-IF-RELEVANT (§5.2.6), ad-type 128 (§7.5.4), requiring
  pre-authentication (§3.1, §10)
- [RFC 6806](https://www.rfc-editor.org/rfc/rfc6806): the canonicalize option (§3), name changes (§6),
  client referrals (§7) and server referrals (§8)
- [kdc.conf `[logging]` (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html#logging):
  `kdc`, `admin_server`, `FILE:`, `FILE=`, syslog as the default
- [Troubleshooting (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/troubleshoot.html):
  `KRB5_TRACE`, since 1.9, and the programs that ignore it
- [Replay cache (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/basic/rcache_def.html): the
  `dfl` type, `krb5_EUID.rcache2`, `KRB5RCACHEDIR`, `file2` (1.18), `none`
- [krb5.conf (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `kdc_default_options` (0x00000010, RENEWABLE-OK), `noaddresses` (true), `auth_to_local` and its
  `DEFAULT` rule, `k5login_authoritative`, `[domain_realm]`
- [.k5login (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_config/k5login.html):
  who may use an account
- [kadmin (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  `-allow_renewable`, `listprincs`
- [kvno](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kvno.html) and
  [klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html) (MIT Kerberos):
  getting one service ticket, and the flag letters of `klist -f`
- [Database administration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html) and
  [kdb5_util](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kdb5_util.html) (MIT
  Kerberos): the principals of a new database, the master key principal
- [MIT krb5 1.20 release notes](https://web.mit.edu/kerberos/krb5-1.20/): minimal PACs in tickets
- [`MS-PAC`](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/166d8064-c863-41e1-9c23-edaaa5f36962):
  the Privilege Attribute Certificate

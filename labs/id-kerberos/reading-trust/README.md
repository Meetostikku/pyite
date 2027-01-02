# Keys and trust: encryption types, keytabs, realms and delegation

## Introduction

**What this lesson is about.** In `krb-primer` Kerberos looked like a ticket office: you prove who you
are once, and the Key Distribution Center (KDC) hands you tickets that servers accept. That lesson tells
where Kerberos came from. This one goes one level down. Every one of those tickets is locked with a key,
and every key is a secret someone has to keep: how strong it is, where it is stored, which other realms
share one, and which services may borrow your tickets.

**Where its keys came from.** The first published account of Kerberos, in 1988, says its encryption is
based on the Data Encryption Standard (DES) ([Steiner, Neuman and Schiller,
1988](https://css.csail.mit.edu/6.566/2018/readings/kerberos.pdf)). The Advanced Encryption Standard
(AES) types came to Kerberos in RFC 3962, in February 2005. In July 2012 RFC 6649 said Kerberos
implementations and deployments should not implement or deploy single DES, and in October 2018 RFC 8429
began the same deprecation for triple DES and RC4. Part 2 explains why each was retired, and why the
realm in this module uses AES only.

**Where this lesson fits.** This is the second lesson of the Kerberos module, `id-kerberos`, after
`krb-primer`, and a reading with nothing to build. The `krb-tickets` labs then put its Parts into
practice: pre-authentication in `krb-tickets-realm`, keytabs in `krb-tickets-ssh`, delegation in
`krb-tickets-web`, key changes and AES-only hosts in `krb-tickets-keys`, and trust between realms in
`krb-tickets-crossrealm`.

## Before you start

- `krb-primer`: the three parties, the Authentication Service (AS), Ticket-Granting Service (TGS) and
  application (AP) exchanges, tickets, the ticket-granting ticket (TGT), realms and principals. This
  lesson goes one level down: the keys behind those tickets, and who is trusted with what.
- `ldap-reading-design`: why a directory never lets anyone read a password hash. The same idea comes back
  here, because most Kerberos keys are made from passwords.

## The big picture

The safety of a realm comes down to a few questions, and each Part takes one of them:

- Which keys exist, and who holds each one? (Part 1)
- How strong is the lock? (Part 2)
- Where are service keys stored on disk? (Part 3)
- Which other realms do you trust? (Part 4)
- Which services may act for you? (Part 5)
- How does the KDC know it is really you before it hands out the first ticket? (Part 6)

The examples use the realm you build in the `krb-tickets` labs, `HARBOR.TEST`:

```text
HARBOR.TEST                                 the realm (by habit, the DNS name in capitals)
├── kdc1        the KDC and kadmind         holds every principal's long-term key
├── alice@HARBOR.TEST                       a person: her key is made from her password
├── host/srv1.harbor.test@HARBOR.TEST       a service: its key is random, kept in srv1's keytab
├── HTTP/web1.harbor.test@HARBOR.TEST       a web service, in krb-tickets-web
└── krbtgt/HARBOR.TEST@HARBOR.TEST          the KDC's own key: it locks every TGT
```

```mermaid
flowchart TD
  A["Keys: long-term and session<br/>(who holds which)"] --> B["Encryption types<br/>(AES only)"]
  B --> C["Keytabs<br/>(service keys on disk, kvno, rotation)"]
  C --> D["Trust between realms<br/>(krbtgt/OTHER@REALM)"]
  D --> E["Delegation<br/>(who may act for you)"]
  E --> F["Pre-authentication and PKINIT<br/>(the first exchange)"]
```

```show
title: "Every secret in the Harbor realm, and who holds it"
text: "Step through the realm's secrets one at a time, from the most valuable down, and see where each one lives."
simplifies: "One row per kind of secret; a real realm has one service key per service and one password key per person, each in two AES types."
scene:
  type: table
  from: "RFC 4120 §1.1, §1.7; MIT docs: database, keytab, ccache; names from krb-tickets"
tables:
  "the realm's secrets":
    columns: [secret, kept in, locks, lost means]
    rows: []
simulate:
  - caption: "The master key, K/M. It sits in kdc1's stash file and locks every other key in the database file on disk."
    tables: {"the realm's secrets": {set: [["master key (K/M)", "kdc1: stash file", "the database file", "every key, with the file"]]}}
  - caption: "The krbtgt key. Only kdc1 holds it, and it locks every TGT. Whoever has it can make a TGT for anyone."
    tables: {"the realm's secrets": {set: [["krbtgt/HARBOR.TEST", "kdc1: database", "every TGT", "the whole realm"]]}}
  - caption: "A service key, such as host/srv1's. kdc1 holds one copy, srv1's keytab the other."
    tables: {"the realm's secrets": {set: [["host/srv1 key", "kdc1 + srv1 keytab", "tickets for srv1", "posing as srv1"]]}}
  - caption: "A person's key, made from a password. kdc1 holds it; alice holds it in her head."
    tables: {"the realm's secrets": {set: [["alice's key", "kdc1 + alice's memory", "her AS reply", "signing in as alice"]]}}
  - caption: "A session key. It lives in alice's credential cache and inside one ticket, and dies when the ticket expires."
    tables: {"the realm's secrets": {set: [["session key", "ws1 ccache + the ticket", "one client and one service", "one ticket's life"]]}}
    mark: {"the realm's secrets": {"master key (K/M)": bad, "krbtgt/HARBOR.TEST": bad, "session key": ok}}
  - caption: "Outcome: the higher a row, the longer the key lives and the more it unlocks. This lesson works down the list: how keys are made strong, kept, rotated, shared with other realms and lent out."
```

## Concepts for this lesson

- **Long-term key** (RFC 4120 calls it a *secret key*): a key a principal shares with the KDC for a long
  time. For a person it may be made from a password (RFC 4120 §1.7).
- **Session key**: a short-lived key the KDC makes for one client and one service, for one login session
  (RFC 4120 §1.7).
- **Encryption type** (enctype): the named recipe for a key and for how data is locked with it, such as
  `aes256-cts-hmac-sha1-96` (RFC 3961, RFC 3962).
- **Keytab** ("key table"): a file that holds long-term keys for one or more principals, so a service can
  decrypt tickets without anyone typing a password (MIT Kerberos, Keytab).
- **kvno** (key version number): a number on each long-term key that says which version of the key
  locked a message, so the receiver can tell an old key from a new one (RFC 4120 §1.7).

## Part 1 — Two kinds of keys

Kerberos has two kinds of keys, and it helps to think of them as a house key and a hotel key card. A
**long-term key** is the house key: each principal has one, shared only with the KDC, and it changes
rarely. Alice's is made from her password by the encryption type's *string-to-key* function, so her
password and her key are as good as the same secret (RFC 4120 §3.1.3). A service such as
`host/srv1.harbor.test` has a random long-term key, because no person types it. The KDC's own principal,
`krbtgt/HARBOR.TEST@HARBOR.TEST`, has one too, and it is the most important key in the realm: every
TGT is locked with it.

A **session key** is the hotel key card. The KDC makes a fresh, random one for each ticket it issues and
puts two copies in its answer: one inside the ticket, locked with the service's long-term key, and one in
the part of the reply only the client can open (MIT Kerberos, Encryption types). The client and the
service then share a key neither had a moment before, and it is thrown away when the ticket expires. RFC
4120 asks that a session key be impossible to guess from earlier ones, ideally from a true random source
(§3.1.3).

The rule that makes Kerberos work: **long-term keys are used as little as possible**. RFC 4120 §1.6 explains the
concern behind it: if a user picks a poor password, an attacker can mount an offline dictionary attack on
any message encrypted under a key derived from it. Each message locked with the password-made key is more
ciphertext to guess against. The RFC doesn't spell out the design reasoning beyond that.

A session key, by contrast, is a per-ticket key carried inside the ticket (§1.1), so it belongs to one
ticket and one service. Alice's password-made key opens exactly one message a day, the AS reply, and
everything after that uses the session key from her TGT.

```show
title: "Which key locks what"
text: "Step through alice signing in to srv1 and see which key locks each message."
simplifies: "Each message is reduced to the part a key protects; nonces, times, flags and the authenticator's other fields are left out."
scene:
  type: ladder
  from: "RFC 4120 §3.1-§3.3 (the AS, TGS and AP exchanges), names from the krb-tickets labs"
  parties: [{ws1: "ws1 (alice)"}, {kdc: "kdc1 (KDC)"}, {srv1: "srv1 (sshd)"}]
simulate:
  - caption: "alice runs kinit. Her AS request names herself and the TGS she wants a ticket for, krbtgt/HARBOR.TEST."
    send: [{from: ws1, to: kdc, label: "AS-REQ alice → krbtgt"}]
  - caption: "The reply has two locked parts. The TGT is locked with the krbtgt key, which only the KDC knows. The part for alice, with the TGT's session key in it, is locked with alice's password-made key."
    send: [{from: kdc, to: ws1, label: "AS-REP: TGT + part for alice",
            pdu: {proto: KRB AS-REP, Ticket key: krbtgt long-term, Client part key: alice long-term, Inside: TGT session key}, new: [Inside]}]
    mark: {ws1: "password key"}
  - caption: "To reach srv1, alice sends the TGT back with an authenticator locked with the TGT's session key. Her long-term key is no longer needed."
    send: [{from: ws1, to: kdc, label: "TGS-REQ: TGT + authenticator"}]
  - caption: "The service ticket is locked with srv1's long-term key, from its keytab. Alice's copy of the new session key is locked with the TGT's session key."
    send: [{from: kdc, to: ws1, label: "TGS-REP: ticket for host/srv1",
            pdu: {proto: KRB TGS-REP, Ticket key: host/srv1 long-term, Client part key: TGT session key, Inside: srv1 session key}, new: [Ticket key]}]
  - caption: "alice hands srv1 the ticket. srv1 opens it with its own key, finds the session key inside, and checks the authenticator with it."
    send: [{from: ws1, to: srv1, label: "AP-REQ: ticket + authenticator"}]
    mark: {srv1: "keytab key"}
  - caption: "Outcome: three long-term keys (alice's, krbtgt's, srv1's) and two session keys. Alice's password-made key locked one message only."
```

```quiz
question: "Why does alice's long-term key protect only the AS reply, and not every message she sends?"
choices:
  - text: "Because the TGT's session key takes over: later requests are locked with it"
    correct: true
    why: "After the AS exchange the client proves itself with the TGT and an authenticator under the TGT's session key, so the password-made key is used once."
  - text: "Because her long-term key expires after the AS exchange"
    why: "A long-term key lasts until the password changes; it is not used again because the session key replaces it, not because it expires."
  - text: "Because the KDC doesn't know her long-term key"
    why: "The KDC holds every principal's long-term key; that is how it locks the AS reply for her."
```

```quiz
question: "A session key from alice's ticket for srv1 is stolen. How long is it useful to the thief?"
choices:
  - text: "Until that ticket expires, and only toward srv1"
    correct: true
    why: "A session key belongs to one ticket, for one client and one service, and dies with it."
  - text: "Until alice changes her password"
    why: "That is how long her long-term key lasts. A session key is random and unrelated to her password."
  - text: "Forever, toward any service"
    why: "Every new ticket comes with a fresh session key; an old one opens nothing else."
```

## Part 2 — Encryption types: why AES only

An **encryption type** is the recipe behind a key: which cipher locks the data, how its integrity is
checked, and how a password becomes a key. Each has a name and a number in the Internet Assigned Numbers
Authority (IANA) registry. A principal can hold keys of several enctypes at once, one key per type,
which is how a realm moves from an old type to a new one. Some recipes have aged badly, and the Internet
Engineering Task Force (IETF) has retired them in two steps:

| Enctype (number) | Status | Why | Source |
|---|---|---|---|
| `des-cbc-crc` (1), `des-cbc-md4` (2), `des-cbc-md5` (3) | SHOULD NOT be implemented or deployed | the Data Encryption Standard (DES) has a 56-bit key; commercial hardware could break one in under a day by 2008 | RFC 6649 |
| `des3-cbc-sha1-kd` (16) and the other triple DES (3DES) types | deprecated | a weak string-to-key, a 64-bit block, very slow | RFC 8429 |
| `rc4-hmac` (23), called `arcfour-hmac` by MIT | SHOULD NOT be implemented or deployed | biases in the RC4 stream, an unsalted password-to-key based on Message Digest 4 (MD4), the same key as Windows NT LAN Manager (NTLM) hashes | RFC 8429 §5, §7 |
| `aes128-cts-hmac-sha1-96` (17), `aes256-cts-hmac-sha1-96` (18) | current | the Advanced Encryption Standard (AES); keys from passwords through PBKDF2 with HMAC-SHA1 | RFC 3962 |
| `aes128-cts-hmac-sha256-128` (19), `aes256-cts-hmac-sha384-192` (20) | current | AES with SHA-2 for integrity and key making; integrity is checked before decrypting | RFC 8009 |

Two words in that table need a note. **Salt** is extra text mixed into a password before it becomes a
key; with AES the default salt comes from the principal's name, so two people with the same password get
different keys (RFC 3962). RC4 ignores the salt: its key comes from a single MD4 hash of the UTF-16 password
with no salt at all ([RFC 8429 §5.2](https://www.rfc-editor.org/rfc/rfc8429.html#section-5.2)). The RFC adds
that this choice was deliberate, so systems could move in place from the NT LAN Manager (NTLM) logon
protocol, and that it makes the Kerberos key compatible with the NTLM hash (§5.3).


**PBKDF2** (Password-Based Key Derivation Function 2) runs the password through Hash-based Message
Authentication Code (HMAC) rounds many times, so each offline guess costs more to try.

The table's "64-bit block" is a problem of its own. Triple DES inherits the 64-bit block size of single DES,
so an attacker who collects roughly 2^32 blocks of ciphertext has a good chance of a block collision, which
could reveal a couple of blocks of plaintext but not necessarily the key ([RFC 8429
§6.2](https://www.rfc-editor.org/rfc/rfc8429.html#section-6.2)).

<details class="deeper"><summary>Going deeper: why RFC 8009 moved to Encrypt-then-MAC</summary>

RFC 8009 lists its differences from the AES types of RFC 3962 (enctypes 17 and 18). It uses HMAC with
SHA-256 or SHA-384 instead of SHA-1, in "environments that desire to use" those hashes. It also changes
what the HMAC covers: it is "calculated over the cipher state concatenated with the AES output, instead of
being calculated over the confounder and plaintext" (RFC 8009 §1). The sender therefore encrypts first and
computes the HMAC afterward, the order called Encrypt-then-MAC.

The RFC gives one reason for that ordering: it "allows the message receiver to verify the integrity of the
message before decrypting the message" (§1). It doesn't say which attacks that is meant to prevent.

</details>

<details class="deeper"><summary>Going deeper: how alice's password becomes an AES key</summary>

For the AES types of RFC 3962, string-to-key runs in two steps. First PBKDF2 with HMAC-SHA1 stretches the
password, mixed with the salt, through an **iteration count** of rounds; RFC 3962 sets the default at 4096
and lets a KDC ask for more ([RFC 3962 §4](https://www.rfc-editor.org/rfc/rfc3962.html#section-4)). Then the result is passed through the enctype's own key
derivation to give the final 128- or 256-bit key. Nothing else goes in, which is the point: the KDC can
make the same key from the password on the day it is set, and the client can make it again at every
`kinit`, without the key ever crossing the network.

The default salt is the realm followed by the principal's name components, so alice's AES keys in
`HARBOR.TEST` are made from her password and `HARBOR.TESTalice` (RFC 4120 §4, "the default salt string").
Two consequences follow. Two people with the same password still get different keys. And renaming a
principal or its realm changes the default salt, so keys made under the old name no longer match a key
made from the same password under the new one.

When pre-authentication is required, the KDC tells the client which enctype and salt to use in its
`PA-ETYPE-INFO2` hint (RFC 4120 §5.2.7.5), so the client doesn't have to guess.

</details>

### What MIT Kerberos does by default

MIT Kerberos, which the labs run, has followed the RFCs release by release ([MIT Kerberos, Encryption
types](https://web.mit.edu/kerberos/krb5-latest/doc/admin/enctypes.html); krb5.conf; kdc.conf):

- `allow_weak_crypto` has defaulted to false since release 1.8, which filters single DES out of the
  enctype lists; since 1.18 single DES isn't supported at all.
- `des3-cbc-sha1` and `arcfour-hmac` are marked **deprecated**. Since 1.21, two flags, `allow_des3` and
  `allow_rc4`, both false by default, stop the KDC from issuing session keys of those types.
- The default `supported_enctypes` in `kdc.conf`, the types kadmind makes new long-term keys in, is
  `aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal`: AES only.
- The default `permitted_enctypes` in `krb5.conf` still *names* `des3-cbc-sha1` and `arcfour-hmac-md5`,
  for old peers. So "AES only" is something a realm writes down on purpose, not something it gets for
  free. In `krb-tickets-keys` you do exactly that.

### How the session key's type is chosen

The KDC picks a session key's enctype from the **intersection of three lists**: what the KDC permits
(`permitted_enctypes`), the enctypes of the service's newest long-term keys, and the list the client
asked for (MIT Kerberos, Encryption types). Since release 1.21 MIT assumes every service supports
`aes256-cts-hmac-sha1-96`. The ticket itself is locked with the service's first long-term key of its
newest kvno. If no type is in all the lists, the KDC answers `KDC_ERR_ETYPE_NOSUPP` (RFC 4120 §3.1.3).

```show
title: "Picking the session key's encryption type"
text: "Step through how the KDC narrows three lists to one enctype, and what happens to a service with only an old key."
simplifies: "Each list is shortened to the types that matter here; the client's list is MIT's default permitted_enctypes, the service keys are MIT's default supported_enctypes."
scene:
  type: table
  from: "MIT krb5 docs: enctypes (session key selection, allow_rc4), krb5.conf and kdc.conf defaults"
tables:
  "the three lists":
    columns: [enctype, client asks, KDC permits, srv1 has key]
    rows:
      - ["aes256-cts-hmac-sha1-96", "yes", "yes", "yes"]
      - ["aes128-cts-hmac-sha1-96", "yes", "yes", "yes"]
      - ["des3-cbc-sha1", "yes", "no session keys", "no"]
      - ["arcfour-hmac", "yes", "no session keys", "no"]
  "the result":
    columns: [service, session key enctype]
    rows: []
simulate:
  - caption: "alice's client sends its list. With MIT defaults it still names des3 and arcfour, for old peers."
    mark: {"the three lists": {"des3-cbc-sha1": {"client asks": warn}, "arcfour-hmac": {"client asks": warn}}}
  - caption: "The KDC permits des3 and arcfour on paper, but allow_des3 and allow_rc4 are false, so it won't make a session key of either type."
    mark: {"the three lists": {"des3-cbc-sha1": {"KDC permits": bad}, "arcfour-hmac": {"KDC permits": bad}}}
  - caption: "srv1's keys were made with the default supported_enctypes: AES-256 and AES-128 only."
    mark: {"the three lists": {"aes256-cts-hmac-sha1-96": ok, "aes128-cts-hmac-sha1-96": ok}}
  - caption: "Only the AES types are in all three lists, so the session key is AES."
    tables: {"the result": {set: [["host/srv1", "an AES type"]]}}
  - caption: "Outcome: the KDC never uses a type one party lacks. A realm that also removes des3 and arcfour from permitted_enctypes in every host's krb5.conf makes AES the only answer by rule. In krb-tickets, kdc1's log shows ws1 still offering the default list of eight types, des3 and arcfour among them, and the KDC choosing aes256-cts-hmac-sha1-96."
```

```quiz
question: "A realm's kdc.conf makes AES-only keys, but krb5.conf keeps MIT's default permitted_enctypes. Is the realm AES only?"
choices:
  - text: "Not by rule: permitted_enctypes still names des3 and arcfour, so a principal with an old key could still be accepted for some uses"
    correct: true
    why: "New keys are AES, but old keys in the database and the permitted list are separate settings; writing the AES list into permitted_enctypes makes it a rule."
  - text: "Yes: supported_enctypes decides every ticket's type"
    why: "supported_enctypes only decides which keys kadmind makes; the KDC still reads permitted_enctypes and whatever keys already exist."
  - text: "No: MIT always issues RC4 session keys when the client asks first"
    why: "Since release 1.21 allow_rc4 is false by default, so the KDC doesn't issue arcfour-hmac session keys."
```

```quiz
question: "Why does an RC4 key give away more than an AES key made from the same password?"
choices:
  - text: "RC4's key ignores the salt and is the same as the account's NTLM hash, so it can be reused and precomputed"
    correct: true
    why: "RFC 8429 §5 lists the unsalted MD4 string-to-key among RC4's weaknesses; two users with one password share one key."
  - text: "RC4 keys are longer"
    why: "Length isn't the issue; the problems are the unsalted string-to-key and biases in the RC4 stream."
  - text: "RC4 keys are sent across the network"
    why: "No long-term key is sent in Kerberos, of any type."
```

## Part 3 — Keytabs: passwords on disk

A person types a password; a service can't. So a service's long-term key lives in a **keytab**, a file of entries, each
with a principal, a kvno, an enctype and the key itself (MIT Kerberos, Keytab). On a server the default is
`/etc/krb5.keytab` (MIT Kerberos, defaults). `sshd` on srv1 reads it to open alice's ticket for
`host/srv1.harbor.test`.

Think of a keytab as the password of every principal it holds, written down. Anyone who copies the file can
decrypt tickets meant for that service and can prove to the KDC that they *are* that service. MIT's advice
is plain: protect keytabs as users protect passwords, keep them on local disk, readable only by root, and
never send one over a network in the clear. The safest way to make one is to run kadmin's `ktadd` on the
host that will use it, so the key never travels as a file (MIT Kerberos, Application servers). Give each
service its own principal and keytab, so a leak from one server doesn't open another.

### Reading a keytab

You run this on srv1 in `krb-tickets-ssh`:

```console
klist -k -t -e /etc/krb5.keytab
```

| Option | What it does |
|---|---|
| `-k` | list the keys in a keytab instead of the tickets in your cache |
| `-t` | show when each entry was written |
| `-e` | show each key's encryption type |
| `/etc/krb5.keytab` | the keytab to read; without it, the default keytab |

From a capture run of `krb-tickets-ssh`, right after srv1's key was written:

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Timestamp         Principal
---- ----------------- --------------------------------------------------------
   2 12/25/26 21:49:20 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 12/25/26 21:49:20 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
```

```text
-rw------- 1 root root 170 Dec 25 21:49 /etc/krb5.keytab
```

Each line shows a kvno, a time, the principal and, with `-e`, the enctype. There is one line per enctype,
so a service with AES-256 and AES-128 keys shows two lines with the same kvno. `klist -K` would print the
key itself: don't, for the same reason you don't print a password (MIT Kerberos, klist).

### Rotating a key without breaking logins

Keys should change now and then, after someone with root leaves, or when you move to a newer enctype.
The catch: tickets already handed out were locked with the **old** key, and they stay valid until they
expire.

The kvno is what makes a smooth change possible: RFC 4120 defines it as a tag that identifies which key
was used for encryption when a long-lived key changes, "used during the transition to a new key so that
the party decrypting a message can tell whether the data was encrypted with the old or the new key" (§1.7).
So the service can keep the old key and the new one side by side and pick the right one.

MIT's `k5srvutil` does the change in two steps (MIT Kerberos, k5srvutil):

| Command | What it does |
|---|---|
| `k5srvutil change` | asks kadmind for new random keys and writes them into the keytab with a new kvno; the old entries stay |
| `k5srvutil delold` | removes the entries that are not the newest kvno; run it *after* existing tickets for the service have expired |
| `-e` | make the new keys in these enctypes instead of the default ones |
| `-i` | ask before each key |

Between the two steps, old tickets work with the old key and new tickets with the new one. Once the
longest ticket lifetime has passed (`max_life` defaults to 24 hours in `kdc.conf`), nobody holds an old
ticket any more, and `delold` can go. Removing old keys early breaks those tickets; keeping them forever
leaves an old key on disk to be stolen (MIT Kerberos, k5srvutil; Encryption types).

```show
title: "Rotating srv1's host key"
text: "Step through a key change and watch which key opens which ticket."
simplifies: "One enctype is shown per kvno; a real keytab has one entry per enctype. kvno 2 and 3 follow the numbers in MIT's ktadd examples."
scene:
  type: table
  from: "MIT krb5 docs: k5srvutil (change, delold), appl_servers and kadmin ktadd examples; RFC 4120 §1.7"
tables:
  "kdc1 database":
    columns: [principal, kvno, used for new tickets]
    rows:
      - ["host/srv1", "2", "yes"]
  "srv1 keytab":
    columns: [kvno, enctype]
    rows:
      - ["2", "aes256-cts-hmac-sha1-96"]
  "tickets":
    columns: [holder, locked with, srv1 can open]
    rows: []
simulate:
  - caption: "Before the change: alice holds a ticket for host/srv1 locked with kvno 2. srv1's keytab has kvno 2, so it opens."
    tables: {"tickets": {set: [["alice", "kvno 2", "yes"]]}}
  - caption: "k5srvutil change: kdc1 gets a new random key, kvno 3, and the keytab gets it too. The kvno 2 entry stays."
    tables: {"kdc1 database": {set: [["host/srv1", "3", "yes"]]}, "srv1 keytab": {set: [["2", "aes256-cts-hmac-sha1-96"], ["3", "aes256-cts-hmac-sha1-96"]]}}
  - caption: "bob gets a ticket now: the KDC locks it with kvno 3. alice's older ticket still says kvno 2, and srv1 still has that key. Both log in."
    tables: {"tickets": {set: [["alice", "kvno 2", "yes"], ["bob", "kvno 3", "yes"]]}}
    mark: {"tickets": {"alice": ok, "bob": ok}}
  - caption: "After the longest ticket lifetime, alice's kvno 2 ticket has expired. k5srvutil delold removes kvno 2 from the keytab."
    tables: {"srv1 keytab": {set: [["3", "aes256-cts-hmac-sha1-96"]]}, "tickets": {set: [["bob", "kvno 3", "yes"]]}}
  - caption: "Outcome: no login broke, and no old key is left on disk. In krb-tickets-keys you watch the kvno change, then remove the old key early and see a ticket that is still valid refused."
```

```quiz
question: "Right after a host key change, an administrator runs delold at once. What happens to users who got service tickets an hour earlier?"
choices:
  - text: "Their tickets stop working on that server, because the key that locked them is gone from the keytab"
    correct: true
    why: "Their tickets carry the old kvno; with that key deleted, the service can't open them until the users get new tickets."
  - text: "Nothing: the KDC re-locks their tickets with the new key"
    why: "The KDC never touches a ticket after issuing it; the client holds it, locked with the key of the time."
  - text: "Nothing: services try every key in the KDC database"
    why: "A service reads only its own keytab; it never sees the KDC database."
```

```quiz
question: "srv1's keytab is owned by root with mode 644. What is wrong, and why does it matter?"
choices:
  - text: "Any local user can read srv1's key and pose as srv1, so it should be readable by root only"
    correct: true
    why: "A keytab is the service's password on disk (MIT, Application servers). Mode 600 keeps it from other users."
  - text: "Nothing: keytabs hold only public keys"
    why: "Kerberos keys are shared secrets. Whoever reads the file holds the same secret as the KDC."
  - text: "sshd will refuse to start"
    why: "sshd doesn't check the mode. That is exactly why the administrator has to."
```

### The two keys behind all the others: krbtgt and the master key

Service keys live in keytabs; two keys live only on kdc1, and every other key depends on them.

**The krbtgt key** locks every TGT. MIT's database guide notes that it "is created when the Kerberos
database is initialized and need not be changed", but that it keeps only the encryption types the KDC
supported on that day, so a realm that has moved to newer types, or wants to retire a key that may have
leaked, changes it anyway (MIT Kerberos, Database administration, Changing the krbtgt key).

The trap is the same as with a service key, only larger: "Changing this key using the normal kadmin
change_password command would invalidate any previously issued TGTs". Every user in the realm would lose
their TGT at once. So the change is made with the old key kept:

```console
kadmin.local -q "cpw -randkey -keepold krbtgt/HARBOR.TEST"
```

| Part | What it does |
|---|---|
| `cpw` | change_password, kadmin's command to set a principal's key |
| `-randkey` | "Sets the key of the principal to a random value": nobody needs to know it |
| `-keepold` | "Keeps the existing keys in the database", so TGTs locked with them still open |

(MIT kadmin docs.) In a capture run of `krb-tickets-keys`, alice got a TGT first, then kdc1's krbtgt key
was changed. Before and after:

```text
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
```

```text
Key for "krbtgt/HARBOR.TEST@HARBOR.TEST" randomized.
Key: vno 2, aes256-cts-hmac-sha1-96
Key: vno 2, aes128-cts-hmac-sha1-96
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
```

New TGTs are locked with vno 2: "Only the first krbtgt key of the newest key version is used to encrypt
ticket-granting tickets" (MIT database docs). alice's TGT from before still says vno 1, and kdc1 still
has that key, so her next request still worked:

```text
HTTP/web1.harbor.test@HARBOR.TEST: kvno = 3
```

Once every TGT locked with the old key has expired, the old key goes, with `purgekeys`, which purges
"previously retained old keys"; `-keepkvno 2` keeps version 2 and newer (MIT kadmin docs). The capture
did that at once, on purpose, while alice still held her old TGT:

```text
Old keys for principal "krbtgt/HARBOR.TEST@HARBOR.TEST" purged.
Key: vno 2, aes256-cts-hmac-sha1-96
Key: vno 2, aes128-cts-hmac-sha1-96
```

```text
kvno: KDC returned error string: PROCESS_TGS while getting credentials for host/srv1.harbor.test@HARBOR.TEST
```

That is what a plain `cpw -randkey` would have done to every user at once. In a real realm you wait out
the longest TGT life, which with renewing is `max_renewable_life`, 7 days in Harbor, before `purgekeys`.
MIT also notes that, until then, "the old key is still valid and is still vulnerable": rotating after a
suspected leak only helps once the old key is purged.


The second key, the master key, takes more steps to change, because the KDC needs it to read everything else.

<details class="deeper"><summary>Going deeper: the master key, the stash file, and changing them</summary>

**The master key** locks the keys inside the KDC's database file. It belongs to the principal `K/M`, and
kdc1 reads it at start from the **stash file** (`/etc/krb5kdc/stash` in the labs), so the KDC can start
without anyone typing the master password. A copy of the database file is useless without it, which is
why it makes sense to keep backups of the database and of the stash file in different places. MIT's `kdb5_util` changes it in steps, so
the database is never left unreadable (MIT kdb5_util docs, Database administration, Updating the master
key):

| Command | What it does |
|---|---|
| `kdb5_util list_mkeys` | "List all master keys, from most recent to earliest" |
| `kdb5_util add_mkey -s` | adds a new master key "but does not mark it as active"; `-s` writes it to the stash file |
| `kdb5_util use_mkey 2` | sets when master key kvno 2 becomes active (now, if no time is given) |
| `kdb5_util update_princ_encryption` | re-encrypts every principal's keys "using the active database master key" |
| `kdb5_util purge_mkeys` | deletes master keys "that are not used to protect any principals" |

In a capture run of `krb-tickets-realm`, kdc1 had one master key, made by `kdb5_util create`:

```text
Master keys for Principal: K/M@HARBOR.TEST
KVNO: 1, Enctype: aes256-cts-hmac-sha1-96, Active on: Thu Jan 01 00:00:00 UTC 1970 *
```

The `*` marks the active key; "Active on" 1970 means "since the beginning", the zero time. Every principal
says which master key protects it, as `MKey: vno 1` in `getprinc`, and `K/M` itself carries
`DISALLOW_ALL_TIX`: nobody can get a ticket for the master key principal.

On a realm with replica KDCs, the new master key must reach each replica's stash file before it becomes
active, which is why MIT's procedure puts propagation and `kdb5_util stash` on every replica between
`add_mkey` and `use_mkey` (MIT Kerberos, Database administration). `krb-tickets-replica` builds a replica.

</details>

```quiz
question: "Why is the krbtgt key changed with cpw -randkey -keepold, and not plain cpw -randkey?"
choices:
  - text: "Without -keepold every TGT already issued stops working, because the key that locked it is gone"
    correct: true
    why: "TGTs are locked with the krbtgt key of the day. -keepold keeps the old key in the database until those TGTs expire (MIT database docs)."
  - text: "Because -keepold is needed for the new key to be random"
    why: "-randkey makes it random. -keepold only decides whether the old key stays."
  - text: "Because without -keepold users must change their passwords"
    why: "User keys are separate from the krbtgt key. Their passwords stay as they are; only their TGTs would break."
```

```quiz
question: "Someone copies kdc1's database file, /var/lib/krb5kdc/principal, but not the stash file. Can they use the keys in it?"
choices:
  - text: "Not directly: the keys in it are encrypted with the master key, which is in the stash file and K/M"
    correct: true
    why: "That is the master key's job. With the stash too, they would have everything, so the two are kept apart."
  - text: "Yes, every key is stored in the clear"
    why: "MIT encrypts principal keys with the master key; update_princ_encryption exists because of that."
  - text: "Yes, but only the krbtgt key"
    why: "krbtgt's key is stored like any other, encrypted with the master key."
```

## Part 4 — Trust between realms

A realm is one KDC's territory. Sooner or later a person in one realm needs a service in another: a
partner company, or a second realm run by another team. Kerberos joins realms the way two clubs agree to
honor each other's member cards: the two KDCs share a key (RFC 4120 §1.2). That key belongs to a special
principal named after the TGS of the *other* realm.

Say Harbor trusts a partner realm, `PARTNER.TEST` (an example name, not a lab). The shared principal is
`krbtgt/PARTNER.TEST@HARBOR.TEST`: a ticket-granting service in realm `PARTNER.TEST`, registered in
`HARBOR.TEST` (RFC 4120 §7.3). When alice asks kdc1 for a service in `PARTNER.TEST`, kdc1 can't issue it,
since it doesn't know the partner service's key. It issues a **cross-realm TGT** instead, locked with the
shared key. Alice takes that to the partner KDC, which can open it, because it holds the same key under
the same name, and gives her the service ticket.

Trust has a direction. RFC 4120 says the inter-realm key "usually differs from its own normal TGS key" and
that a separate key may be used for each direction (§1.2); it doesn't say why.
`krbtgt/PARTNER.TEST@HARBOR.TEST` lets Harbor's users into `PARTNER.TEST`; the other way needs a second
principal, `krbtgt/HARBOR.TEST@PARTNER.TEST`.

In MIT Kerberos each principal must exist in **both** databases with the same key, the same kvno
and the same enctypes, which may mean setting the kvno by hand with `-kvno` (MIT Kerberos, Database
administration, Cross-realm authentication).

```show
title: "alice reaches a service in another realm"
text: "Step through a cross-realm request and see which KDC can open which ticket."
simplifies: "Only the TGS exchanges are drawn; alice already has her TGT for HARBOR.TEST, and the final AP exchange is the same as at home. PARTNER.TEST is an example realm."
scene:
  type: ladder
  from: "RFC 4120 §1.2, §3.3.3.2 and §7.3; MIT krb5 docs: database, Cross-realm authentication"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1 HARBOR.TEST"}, {kdcp: "KDC PARTNER.TEST"}]
simulate:
  - caption: "alice asks her own KDC for a ticket to a service in PARTNER.TEST."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ: service in PARTNER.TEST"}]
  - caption: "kdc1 doesn't hold that service's key. It answers with a cross-realm TGT, locked with the key of krbtgt/PARTNER.TEST@HARBOR.TEST."
    send: [{from: kdc1, to: ws1, label: "TGS-REP: krbtgt/PARTNER.TEST"}]
    mark: {kdc1: "shared key locks it"}
  - caption: "alice presents that TGT to the partner KDC. Its transited field, the record of realms in between, stays empty: on a direct trust there are none, and HARBOR.TEST is already named as alice's realm."
    send: [{from: ws1, to: kdcp, label: "TGS-REQ: cross-realm TGT"}]
  - caption: "The partner KDC holds the same key under the same name and kvno, so it opens the TGT and issues the service ticket."
    send: [{from: kdcp, to: ws1, label: "TGS-REP: service ticket"}]
    mark: {kdcp: "same key, same kvno"}
  - caption: "Outcome: no password crossed between realms; one shared key did the work. If the kvno or enctypes differed between the two databases, the partner KDC couldn't open the TGT."
```

### Paths and what a trust really means

Realms can trust each other through others: in a hierarchy each realm shares a key with its parent and
with each child, so a request can hop from realm to realm (RFC 4120 §1.2). MIT's `[capaths]` section in
`krb5.conf` writes down direct paths that don't follow the names, and servers use it to check the path a
ticket took (MIT Kerberos, krb5.conf). Every realm in between that a request passed through is recorded in
the ticket's **transited** field. RFC 4120 says the service SHOULD check that field, or leave the check to
its own KDC (§1.2, §2.7, §3.3.3.2).

The defensive point: a trust means "I accept *your* KDC's word about who your users are". Anyone who can
issue tickets in the trusted realm can speak for its users in yours. So a trust is set up on purpose,
for one direction when one is enough, and the shared key is treated like the krbtgt key it is.

### A path through several realms

RFC 4120 describes two ways to connect many realms (§1.2). In a **hierarchy**, each realm shares a key
with its parent and a different key with each child, and a request climbs up and down the tree. Say Harbor
has a branch realm `OFFICE.HARBOR.TEST` under `HARBOR.TEST`, and the partner a `LAB.PARTNER.TEST` under
`PARTNER.TEST` (example names).

With no direct key between the two companies, the path would need a
common parent above both. Real companies rarely share a parent, so they write the path down instead:
MIT's `[capaths]` section in `krb5.conf` is "for direct (non-hierarchical) cross-realm authentication",
and a value of `.` "means that the two realms share keys directly, and no intermediate realms should be
allowed to participate" (MIT krb5.conf docs).

This is what a `[capaths]` entry looks like on clients and servers of `HARBOR.TEST`, for a path from Harbor
to `LAB.PARTNER.TEST` that goes through `PARTNER.TEST`:

```text
[capaths]
    HARBOR.TEST = {
        PARTNER.TEST = .
        LAB.PARTNER.TEST = PARTNER.TEST
    }
```

Read it as: from `HARBOR.TEST`, `PARTNER.TEST` is one hop (a shared key, nothing in between); to reach
`LAB.PARTNER.TEST`, go through `PARTNER.TEST`. alice's client then collects one cross-realm TGT per hop:
`krbtgt/PARTNER.TEST@HARBOR.TEST` from kdc1, then `krbtgt/LAB.PARTNER.TEST@PARTNER.TEST` from the partner's
KDC, and finally the service ticket from the lab realm's KDC.

```show
title: "Two hops to a partner's lab realm"
text: "Step through alice collecting one cross-realm TGT per hop, and watch the transited field grow."
simplifies: "Only the TGS exchanges are drawn; each one also carries an authenticator. The realm names are examples, not labs."
scene:
  type: ladder
  from: "RFC 4120 §1.2, §2.7, §3.3.3.2; MIT krb5 docs: krb5.conf [capaths]"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1 HARBOR.TEST"}, {kdcp: "KDC PARTNER.TEST"}, {kdcl: "KDC LAB.PARTNER.TEST"}]
simulate:
  - caption: "alice wants a service in LAB.PARTNER.TEST. Her capaths say the first hop is PARTNER.TEST, so she asks kdc1 for that realm's TGS."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ: krbtgt/PARTNER.TEST"}]
  - caption: "kdc1 issues krbtgt/PARTNER.TEST@HARBOR.TEST, locked with the key it shares with the partner. The transited field is empty: HARBOR.TEST is alice's own realm."
    send: [{from: kdc1, to: ws1, label: "cross-realm TGT 1"}]
  - caption: "She shows that TGT to the partner KDC and asks for the next hop, krbtgt/LAB.PARTNER.TEST."
    send: [{from: ws1, to: kdcp, label: "TGS-REQ: krbtgt/LAB.PARTNER.TEST"}]
  - caption: "The partner KDC issues it. The TGT it was shown came from HARBOR.TEST, alice's own realm, which her name already carries, so nothing is added yet."
    send: [{from: kdcp, to: ws1, label: "cross-realm TGT 2"}]
  - caption: "The lab realm's KDC was shown a TGT issued by PARTNER.TEST, so it adds PARTNER.TEST to the transited field, checks the path against its policy, and sets TRANSITED-POLICY-CHECKED on the service ticket."
    send: [{from: ws1, to: kdcl, label: "TGS-REQ: the service"}, {from: kdcl, to: ws1, label: "service ticket (T flag)"}]
    mark: {kdcl: "transited: PARTNER.TEST"}
  - caption: "Outcome: each hop is one shared key and one TGT. The service trusts every realm in the path, so a path that is longer than it needs to be is a wider trust than it needs to be."
```

The **transited** field is how a service sees that path. RFC 4120 §1.2 says it is "important for the
end-service to know which realms were transited when deciding how much faith to place in the authentication
process".

A KDC shown a TGT from another realm adds the realm that issued it, unless that is the client's own
realm, and never its own ("the ticket-granting service does not add the name of its own realm", RFC 4120
§3.3.3.2). The RFC's stated reason is that this "prevents a malicious Kerberos server from intentionally
leaving out its own name". The field is stored in a compressed form where a name ending in `.` is joined to
the one before it.

Checking it is required: application servers "MUST either do the transited-realm checks themselves" or
reject cross-realm tickets that lack the **TRANSITED-POLICY-CHECKED** flag, which a KDC sets when it has
done the check (RFC 4120 §2.7). `klist -f` shows that flag as `T` (MIT klist docs).

### Setting up a trust in MIT Kerberos

A trust takes four decisions and two principals; the table after the fold is what to compare when it
doesn't work.

<details class="deeper"><summary>Going deeper: setting up a trust in MIT Kerberos, step by step</summary>

MIT's database guide spells out the steps (MIT Kerberos, Database administration, Cross-realm
authentication):

1. Decide the direction. For Harbor's users to reach the partner, both KDCs need
   `krbtgt/PARTNER.TEST@HARBOR.TEST`. For the reverse, both also need `krbtgt/HARBOR.TEST@PARTNER.TEST`.
2. Create each principal on both KDCs with `kadmin`'s `addprinc`, with the same password on both sides.
   The two copies "must all have the same passwords, key version numbers, and encryption types", which
   may mean giving `-kvno` to match a principal that already exists. MIT recommends that these passwords be
   "at least 26 characters of random ASCII text": nobody types them, so there is no reason to make them
   guessable.
3. Tell clients which realm owns which hosts, with `[domain_realm]` in `krb5.conf` (`.partner.test =
   PARTNER.TEST`), and, if the path isn't a simple hierarchy, write it in `[capaths]`.
4. Decide, on the partner's servers, which Harbor principals may log in. A ticket from Harbor proves
   who alice is; it doesn't make her a local user. On a Linux server that is a `.k5login` file in the
   account's home directory, which lists the principals allowed to use that account, or an
   `auth_to_local` rule in `krb5.conf` that maps names from another realm to local users. The `DEFAULT`
   rule maps only principals of the server's own default realm, with one component (MIT krb5.conf docs,
   k5login docs).

</details>

| Symptom on the client | What to compare |
|---|---|
| kdc1 answers "Server not found" for the partner's service | `[domain_realm]` on ws1: the client asked kdc1 for a name in its own realm instead of a cross-realm TGT |
| the partner KDC can't open the cross-realm TGT | key, kvno and enctypes of `krbtgt/PARTNER.TEST@HARBOR.TEST` in both databases |
| the service ticket is issued, the login is refused | `.k5login` or `auth_to_local` on the partner's server: authentication worked, authorization didn't |
| a two-hop path is refused | `[capaths]` on the KDCs and servers, and the transited check |

```quiz
question: "Harbor and the partner both create krbtgt/PARTNER.TEST@HARBOR.TEST, but with different passwords. What happens when alice tries a partner service?"
choices:
  - text: "kdc1 issues the cross-realm TGT, and the partner KDC can't open it"
    correct: true
    why: "Each KDC made its own key from its own password. kdc1 locks the TGT with its key; the partner KDC's key doesn't open it."
  - text: "kdc1 refuses to issue the cross-realm TGT"
    why: "kdc1 has the principal and its key, so it issues the TGT. It can't know the partner's copy is different."
  - text: "It works, because only the kvno has to match"
    why: "MIT's guide requires the same password, kvno and encryption types on both sides; the key is what opens the ticket."
```

```quiz
question: "alice@HARBOR.TEST gets a valid ticket for a server in PARTNER.TEST, but ssh still says Permission denied. What is the most likely gap?"
choices:
  - text: "The server has no .k5login or auth_to_local rule mapping alice@HARBOR.TEST to a local account"
    correct: true
    why: "MIT's default mapping rule only maps principals of the server's own realm. A principal from another realm needs an explicit mapping."
  - text: "The cross-realm key is wrong"
    why: "A wrong key fails at the partner KDC, before any service ticket exists. Here the ticket was issued."
  - text: "The ticket has no transited field"
    why: "On a direct trust the transited field is empty, and that is correct."
```

<details class="deeper"><summary>Going deeper: what Active Directory adds to the same mechanism</summary>

Active Directory speaks this same Kerberos, with Microsoft's extensions written down in `MS-KILE`
(Kerberos Protocol Extensions). Two of them change how trusts feel in practice.

**Referrals**: when a service lives in another realm, the KDC can answer with the cross-realm TGT for the
next hop instead of an error, so the client doesn't need a `[domain_realm]` table to know where to go
(RFC 6806 §8).

The **Privilege Attribute Certificate** (PAC), carried in the ticket's authorization data (ad-type
`AD-WIN2K-PAC`, 128, RFC 4120 §7.5.4), holds the user's group memberships and other account information
(`MS-PAC`), so a server can decide what alice may do from the ticket alone. Since release 1.20, MIT's KDC
also includes "minimal PACs in tickets" (MIT krb5 1.20 release notes). `id-ad` builds a domain and reads
both.

</details>

```quiz
question: "Harbor creates krbtgt/PARTNER.TEST@HARBOR.TEST on both KDCs, and nothing else. Who can now reach whose services?"
choices:
  - text: "Harbor's users can reach PARTNER.TEST's services; partner users can't reach Harbor's"
    correct: true
    why: "That principal is the partner TGS as seen from HARBOR.TEST, so kdc1 can issue TGTs the partner KDC accepts; the other direction needs krbtgt/HARBOR.TEST@PARTNER.TEST."
  - text: "Both directions work, because a shared key is shared both ways"
    why: "Each direction has its own principal and may have its own key; one principal opens one direction."
  - text: "Neither, until the two realms exchange their krbtgt/REALM@REALM keys"
    why: "A realm's own krbtgt key never leaves its KDC; only the cross-realm principal's key is shared."
```

## Part 5 — Delegation: letting a service act for you

Sometimes a service must go on to another service **as you**: a web page on web1 that reads your files
from a file server, or an SSH session on srv1 from which you want to reach srv2 without typing a password.
That is **delegation**, and Kerberos has two answers with very different risks.

The first is the **forwarded TGT**. A TGT with the FORWARDABLE flag may be traded at the TGS for a new
TGT for use on another machine, marked FORWARDED (RFC 4120 §2.6). Your client sends that TGT to srv1, and
srv1 can now ask the KDC for tickets as you, to *any* service, for as long as the TGT lives. RFC 4120 calls
this the way to delegate your identity "in a form usable for all purposes" (§2.5).

That is **unconstrained delegation**: it is like lending someone
your house key and your car key and your office badge so they can fetch one file. If that server is ever
taken over, whoever controls it can act as every user who delegated to it, anywhere in the realm:
forwarding grants "complete use of the client's identity" (RFC 4120 §2.6).

The second is **constrained delegation**: the service gets tickets *as you* only to the services an
administrator listed for it. Microsoft's Service for User (S4U) extensions do this: S4U2Self lets a service
get a ticket from a user to itself, and S4U2Proxy lets it trade a user's ticket for a ticket to one allowed
back-end service, without the user ever sending a TGT (Microsoft, `MS-SFU`; MIT Kerberos, GSSAPI developer
guide). You meet them again in `id-ad`; this module uses neither.

<details class="deeper"><summary>Going deeper: the two S4U steps, and the flags MIT uses for them</summary>

Picture web1 as a front end that must read alice's files from a file server on her behalf.

- **S4U2Self** ("service for user to self"): web1 asks the KDC for a ticket *from alice to web1*, though
  alice never sent web1 one. This is for users who signed in some other way, say with a form or a
  certificate checked by web1 itself. The KDC returns a ticket to web1 for alice, and sets the forwardable
  flag only if web1 asked for it and the KDC's policy allows it; a per-account setting decides whether the
  KDC sets that flag (Microsoft `MS-SFU`, S4U2self and the abstract data model).
- **S4U2Proxy** ("service for user to proxy"): web1 sends that ticket, or a real one alice gave it, back to
  the KDC and asks for a ticket *from alice to the file server*. The KDC checks its delegation policy: the
  file server must be on web1's list of services it may forward tickets to, or the file server's own
  account must allow web1, and the ticket web1 sends must be forwardable. If not, the KDC returns an error
  (Microsoft `MS-SFU`, S4U2proxy sections).

alice's TGT never leaves ws1, and web1 can reach only the back ends the policy allows, not the whole realm. In MIT
Kerberos, `+ok_to_auth_as_delegate` on a service principal lets it get forwardable S4U2Self tickets "from
arbitrary users", for use with constrained delegation (MIT kadmin docs).

</details>

### The settings that keep delegation narrow

| Setting | Where | What it does |
|---|---|---|
| `forwardable` | client `krb5.conf` | when true, ask for forwardable tickets by default; it defaults to **false** |
| `-allow_forwardable` | a principal's flags in kadmin | the principal can't get forwardable tickets at all |
| `+ok_as_delegate` | a service principal's flags in kadmin | marks the service's tickets "Okay as delegate" (`O` in `klist -f`), a hint that clients may delegate to it |
| `enforce_ok_as_delegate` | client `krb5.conf` | when true, GSSAPI delegation happens only to services whose tickets carry that flag |

(MIT Kerberos, krb5.conf, kadmin, klist.) The defensive habit: leave `forwardable` off unless a task needs
it, use a forwarded ticket only toward hosts you trust as much as your own workstation, and prefer a
back end that accepts its own ticket from you over one reached through a middle service holding your TGT.

### A forwarded TGT, seen in the lab

OpenSSH forwards a TGT when the client asks with `ssh -K`, the command-line form of
`GSSAPIDelegateCredentials yes` (ssh(1), ssh_config(5)). The TGT must be forwardable for that to work, so
alice asks for one with `kinit -f`; `-F` asks for one that isn't (MIT kinit docs). These outputs are from
a capture run of the `krb-tickets` labs, with srv1 and web1 set up as in `krb-tickets-web`.

First a plain `kinit`, then `ssh -K`, and on srv1 `klist -f`:

```text
klist: No credentials cache found (filename: /tmp/krb5cc_1000)
```

Nothing arrived. kdc1's journal says why: ssh asked for a forwarded TGT, and the KDC refused, since the
TGT it was shown wasn't forwardable:

```text
2026-12-25T21:53:24+00:00 kdc1 krb5kdc[742]: TGS_REQ (8 etypes {...}) 10.30.0.31: TGT NOT FORWARDABLE: authtime 1798235603,  alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, KDC can't fulfill requested option
```

(The list of eight encryption types is cut to `{...}` here; Part 2 shows it in full.) Now with
`kinit -f`. alice's own cache on ws1 shows `F`, forwardable, beside `R` renewable, `I` initial and `A`
pre-authenticated:

```text
Valid starting     Expires            Service principal
12/25/26 21:53:37  12/26/26 07:53:37  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 21:53:37, Flags: FRIA
```

`ssh -K` again, and this time srv1 runs `klist -f` and then fetches the intranet page with
`curl --negotiate`, as alice, with no password:

```text
Ticket cache: FILE:/tmp/krb5cc_1000_6ED6zkY77O
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 21:53:43  12/26/26 07:53:37  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 21:53:37, Flags: FfRAT
<p>Signed in as alice@HARBOR.TEST.</p>
```

Read the flags: `F` forwardable, `f` **forwarded**, `R` renewable, `A` pre-authenticated, `T` transit
policy checked (MIT klist docs). There is no `I`: this TGT came from a TGS exchange, not from alice's
password. sshd put it in a cache of its own for her session, with a random suffix. It starts at 21:53:43,
when it was made, but ends at 07:53:37 with the TGT it was made from. And two lines of web1's access log
show who fetched the page, and from where:

```text
10.30.0.31 - alice@HARBOR.TEST [25/Dec/2026:21:53:11 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
10.30.0.21 - alice@HARBOR.TEST [25/Dec/2026:21:53:44 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
```

The first line is alice on ws1 (10.30.0.31). The second is alice too, as far as web1 can tell, but from
srv1 (10.30.0.21). That second line is the whole risk of a forwarded TGT in one line: anyone with root on
srv1 during her session could have read that cache and asked for any service as alice, until 07:53 or,
by renewing, until the next evening. kdc1 logged the trade too, a TGS request for `krbtgt/HARBOR.TEST`
itself, the moment ssh asked for the forwarded copy:

```text
2026-12-25T21:53:43+00:00 kdc1 krb5kdc[742]: TGS_REQ (1 etypes {aes256-cts-hmac-sha1-96(18)}) 10.30.0.31: ISSUE: authtime 1798235617, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST
```

```show
title: "ssh -K: alice's TGT travels to srv1"
text: "Step through the forwarded TGT from kinit -f on ws1 to a web page fetched as alice from srv1, as in the capture run."
simplifies: "The GSS-API messages inside SSH are reduced to the ticket they carry; the AP exchange with srv1 and web1 is one arrow each."
scene:
  type: ladder
  from: "capture run of krb-tickets-web, Dec 25: klist -f, kdc1 journal, web1 access.log"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1"}, {srv1: "srv1 (sshd)"}, {web1: "web1"}]
simulate:
  - caption: "kinit -f: alice's TGT is forwardable, flags FRIA."
    send: [{from: ws1, to: kdc1, label: "AS-REQ, forwardable"}, {from: kdc1, to: ws1, label: "TGT (F)"}]
  - caption: "ssh -K: ws1 asks kdc1 for a forwarded copy of the TGT, a TGS request for krbtgt itself, and a ticket for host/srv1."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ: forwarded TGT"}, {from: kdc1, to: ws1, label: "TGT (Ff)"}]
  - caption: "The forwarded TGT rides inside the SSH sign-in. sshd stores it in a cache for alice's session."
    send: [{from: ws1, to: srv1, label: "AP-REQ + forwarded TGT"}]
    mark: {srv1: "alice's TGT"}
  - caption: "On srv1, curl uses that TGT to get a ticket for HTTP/web1, from srv1's address."
    send: [{from: srv1, to: kdc1, label: "TGS-REQ: HTTP/web1"}, {from: srv1, to: web1, label: "GET as alice"}]
    mark: {web1: "alice from 10.30.0.21"}
  - caption: "Outcome: web1 can't tell alice on ws1 from alice on srv1. Whoever holds the forwarded TGT is alice, to any service, until it expires."
```


### Services that sign in as themselves

Not every client is a person. A nightly report on srv1 that reads the intranet needs a ticket too, and
there is nobody to type a password at 02:00. The answer is a principal for the job and a **client
keytab**: the job's long-term key on disk, used with `kinit -k -t` (MIT kinit docs).

| Option | What it does |
|---|---|
| `-k` | get the ticket with a key from a keytab, not a typed password |
| `-t /etc/svc-report.keytab` | the keytab to read; without it, `kinit -k` uses the default keytab, and `-i` the default *client* keytab |
| `-c FILE:/tmp/svc-report.cc` | keep the tickets in a cache of the job's own, not root's |
| `svc-report` | the principal to sign in as |

From the same capture run, on srv1. An administrator makes the principal with a random key, then writes
that key to a keytab of its own, as with srv1's host key:

```console
kadmin -p alice/admin -q "addprinc -randkey svc-report"
kadmin -p alice/admin -q "ktadd -k /etc/svc-report.keytab svc-report"
```

```text
Principal "svc-report@HARBOR.TEST" created.
Entry for principal svc-report with kvno 2, encryption type aes256-cts-hmac-sha1-96 added to keytab WRFILE:/etc/svc-report.keytab.
Entry for principal svc-report with kvno 2, encryption type aes128-cts-hmac-sha1-96 added to keytab WRFILE:/etc/svc-report.keytab.
```

kvno 2, not 1: `addprinc -randkey` made version 1, and `ktadd` randomizes the key again as it writes it
(MIT kadmin docs, `ktadd`). Then the job signs in with the keytab and uses the ticket:

```text
Ticket cache: FILE:/tmp/svc-report.cc
Default principal: svc-report@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 21:54:39  12/26/26 07:54:39  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 21:54:39
```

```text
<p>Signed in as svc-report@HARBOR.TEST.</p>
```

```text
10.30.0.21 - svc-report@HARBOR.TEST [25/Dec/2026:21:54:52 +0000] "GET /intranet/ HTTP/1.1" 200 550 "-" "curl/8.14.1"
```

web1's log names the job, not a person. And the principal has no password anyone knows: asked for one,
`kinit svc-report` gets nowhere.

```text
Password for svc-report@HARBOR.TEST: 
kinit: Password incorrect while getting initial credentials
```


Three habits keep this safe. Give each job its own principal, so the KDC log names the job and one leak
opens one job. Keep the keytab mode 600, owned by the account that runs the job, because it is that
principal's password on disk. And let the job call `kinit -k -t` itself each time it runs, rather than
making tickets long-lived: the key in the keytab gets a fresh ticket in a moment, so the tickets can stay
as short as everyone else's.

```quiz
question: "alice runs a plain kinit, then ssh -K srv1. On srv1, klist finds no credentials. Why?"
choices:
  - text: "Her TGT wasn't forwardable, so there was nothing ssh could forward"
    correct: true
    why: "The forwardable option in krb5.conf defaults to false. kinit -f asks for a forwardable TGT; then ssh -K can forward it."
  - text: "srv1 doesn't accept forwarded tickets"
    why: "The same srv1 accepts one as soon as alice's TGT is forwardable."
  - text: "ssh -K only works with passwords"
    why: "-K is GSSAPI credential delegation; it needs a Kerberos sign-in, not a password."
```

```quiz
question: "A backup job on srv1 runs kinit -k -t /etc/backup.keytab backup at the start of each run. What does a thief who copies that keytab get?"
choices:
  - text: "The power to sign in as backup@HARBOR.TEST, until the key is changed"
    correct: true
    why: "A client keytab is the principal's long-term key. Rotating it, as for a service key, is the cure."
  - text: "Only the current ticket, until it expires"
    why: "A cache gives tickets until they expire; a keytab gives new tickets for as long as the key is valid."
  - text: "Root on srv1"
    why: "The keytab holds a Kerberos key, not a local password. What backup@HARBOR.TEST may do is decided by each service."
```

```show
title: "Two ways to let web1 act for alice"
text: "Step through what web1 holds in each case, and where it could act as alice."
simplifies: "files1 is an example back end, not a lab node; the S4U request messages are left out."
scene:
  type: table
  from: "RFC 4120 §2.5 and §2.6; MS-SFU overview; Microsoft Learn, constrained delegation"
tables:
  "what web1 can do as alice":
    columns: [delegation, web1 holds, can reach as alice]
    rows:
      - ["none", "a ticket to itself", "only web1"]
      - ["forwarded TGT", "alice's TGT", "any service, until expiry"]
      - ["constrained (S4U2Proxy)", "a ticket to itself", "files1 only"]
simulate:
  - caption: "Without delegation, alice's ticket to web1 is good at web1 only. web1 can't open it for anything else."
    mark: {"what web1 can do as alice": {"none": ok}}
  - caption: "With a forwarded TGT, alice hands web1 a TGT of her own. web1 can ask the KDC for a ticket to any service as alice."
    mark: {"what web1 can do as alice": {"forwarded TGT": {"can reach as alice": warn}}}
  - caption: "The risk: if web1 is taken over, every TGT forwarded to it speaks for its user everywhere in the realm until it expires."
    mark: {"what web1 can do as alice": {"forwarded TGT": bad}}
  - caption: "With constrained delegation, web1 keeps only its own ticket from alice and asks the KDC for one named back end. The KDC refuses any other."
    mark: {"what web1 can do as alice": {"constrained (S4U2Proxy)": ok}}
  - caption: "Outcome: both let web1 fetch alice's files; only constrained delegation limits the damage if web1 is lost."
```

```quiz
question: "Why is a forwarded TGT called unconstrained delegation?"
choices:
  - text: "Because the service holding it can get tickets as the user to any service until it expires"
    correct: true
    why: "A TGT is good for any service ticket at the TGS, so whoever holds the forwarded TGT can be the user anywhere in the realm."
  - text: "Because it never expires"
    why: "A forwarded TGT has a lifetime like any ticket; the problem is how far it reaches, not how long."
  - text: "Because it lets the service read the user's password"
    why: "A TGT carries no password; it is a ticket and a session key, which is risky enough on its own."
```

## Part 6 — Pre-authentication and PKINIT: protecting the first step

Look again at the AS exchange. In plain Kerberos anyone can send an AS request naming alice, and the KDC
answers with a reply locked with alice's password-made key. RFC 4120 points out what that gives away:
without **pre-authentication**, the KDC doesn't know whether the asker really is alice, and an outsider
gets a message locked with her password, which they could guess passwords against offline, with no KDC to
notice or slow them down (§1.6, §3.1). Pre-authentication stops that by making the client prove it knows
the key *before* the KDC sends anything locked with it.

The common method is the **encrypted timestamp**, PA-ENC-TIMESTAMP: the client locks the current time
with its long-term key and puts it in the request; the KDC unlocks it with its own copy of that key, which
only works if the client knew the key (RFC 4120 §5.2.7.2).

A KDC that requires it and gets none answers `KDC_ERR_PREAUTH_REQUIRED`, with a
list of the methods it accepts and the enctype and salt the client should use. A wrong password gives
`KDC_ERR_PREAUTH_FAILED` (§3.1.3). RFC 4120 strongly encourages every realm to require it (§10).

```show
title: "An AS exchange with pre-authentication"
text: "Step through kinit for alice on a principal that requires pre-authentication."
simplifies: "Nonces, times and most fields are left out; the KDC's error carries its METHOD-DATA, shortened here to the hint the client uses."
scene:
  type: ladder
  from: "RFC 4120 §3.1.1, §3.1.3, §5.2.7.2 and §7.5.9 (error codes)"
  parties: [{ws1: "ws1 (alice)"}, {kdc: "kdc1 (KDC)"}]
simulate:
  - caption: "The first AS request carries no pre-authentication. The KDC sends nothing locked with alice's key."
    send: [{from: ws1, to: kdc, label: "AS-REQ (no padata)"}]
  - caption: "It answers with an error: pre-authentication required, here is how. ETYPE-INFO2 tells the client the enctype and salt to make the key with."
    send: [{from: kdc, to: ws1, label: "KRB-ERROR PREAUTH_REQUIRED (25)",
            pdu: {proto: KRB-ERROR, error-code: "KDC_ERR_PREAUTH_REQUIRED (25)", e-data: METHOD-DATA, hint: "`PA-ETYPE-INFO2` (etype, salt)"}, tag: [error-code]}]
  - caption: "kinit asks alice for her password, turns it into a key with that enctype and salt, and locks the current time with it."
    send: [{from: ws1, to: kdc, label: "AS-REQ + PA-ENC-TIMESTAMP"}]
    mark: {ws1: "key → time"}
  - caption: "The KDC unlocks the timestamp with alice's stored key. Only someone who knows that key could have locked it: this is alice. Only now does it send the AS reply."
    send: [{from: kdc, to: ws1, label: "AS-REP: TGT + part for alice"}]
    mark: {kdc: "timestamp ok"}
  - caption: "Outcome: an outsider who names alice gets an error, not something to guess against. With a wrong password the KDC answers KDC_ERR_PREAUTH_FAILED (24), as you see in krb-tickets-realm."
```

In MIT Kerberos pre-authentication is a per-principal flag, and it is **not** among the default
principal flags in `kdc.conf`; kadmin sets it with `+requires_preauth`, and `+requires_hwauth` requires
pre-authentication with a hardware device (MIT Kerberos, kdc.conf, kadmin). The labs turn it on. `klist -f` shows `A`
(preAuthenticated) on a ticket that was issued this way.

### What encrypted timestamp doesn't fix, and FAST

Without pre-authentication, anyone can send a KRB_AS_REQ and get known plaintext to attack the principal's
key (RFC 4120 §3.1). The encrypted timestamp is still locked with a password-made key. RFC 6113 §5.4 says it
"ameliorates the situation somewhat by requiring that an attacker observe a successful authentication", so
someone who *watches* alice sign in can copy it and guess against it later.

**FAST** (Flexible Authentication Secure Tunneling) cuts that exposure (RFC 6113 §5.4): the
pre-authentication travels inside a protected channel to the KDC, locked with a fresh **armor key** made
from a ticket the client already has, such as the host's own TGT or an anonymous PKINIT ticket. Combined
with the encrypted challenge factor, FAST "requires an attacker to mount a successful man-in-the-middle
attack to observe ciphertext" (§5.4).

<details class="deeper"><summary>Going deeper: how a FAST request is put together</summary>

FAST wraps the whole AS request, padata and all, in a new pre-authentication item, **`PA-FX-FAST`** (padata
type 136, RFC 6113 §5.4.2). Inside it sits the **armor**: today the only armor type is an `AP-REQ`,
FX_FAST_ARMOR_AP_REQUEST (1), built from a ticket the client already has (RFC 6113 §5.4.1). The client
and the KDC mix the session key of that armor ticket with a fresh subkey to get the **armor key**, which
"is used to encrypt pre-authentication data in the FAST request and the response" (RFC 6113 §5.4.1).

Where does a workstation get a ticket before its user has signed in? Two answers:

- **The host's own key.** ws1 can use its keytab entry `host/ws1.harbor.test` to get a TGT for itself,
  and use that to armor alice's request. It works only on machines that have keytabs.
- **Anonymous PKINIT.** A client with no keys at all asks for a ticket as the anonymous principal; MIT
  says such tickets "can be used as a FAST armor ticket", and `restrict_anonymous_to_tgt = true` limits
  anonymous tickets to that use (MIT PKINIT docs, kdc.conf docs). The KDC needs the principal
  `WELLKNOWN/ANONYMOUS` for this.

In MIT's `kinit`, `-T` names the credential cache that holds the armor ticket (MIT kinit docs). FAST also
protects the KDC's answers: an error inside FAST carries a `PA-FX-ERROR` item (137) under the armor key, so
an onlooker can't forge a "pre-authentication failed" either (RFC 6113 §5.4.4). The labs of this module
don't turn FAST on: the point here is to know what an armored request protects that the plain encrypted
timestamp doesn't.

</details>

### PKINIT: a certificate instead of a password

Everything so far still rests on a password, which means security still depends on humans choosing and
protecting secrets. **PKINIT** (Public Key Cryptography for Initial Authentication in Kerberos, RFC 4556)
changes the first step itself: alice proves who she is with an X.509 certificate and its private key. RFC 4556
§1 gives its reasons: it spares users from managing strong passwords and lets Kerberized applications use
existing key services. It notes that because the TGT means the client exposes its long-term secrets only
once, the initial exchange is "a convenient place to integrate public-key cryptography", and that symmetric
cryptography after it "is preferred for performance".

Her request carries a signed bundle with a timestamp and a nonce; the KDC checks the signature, her
certificate chain and that the certificate belongs to the principal she named, and sends a reply locked
**not** with her long-term key but with a key only the two of them can work out, by Diffie-Hellman key
agreement or by encrypting it to her public key (RFC 4556 §3.2). The client checks the KDC's certificate
too, so alice knows she reached the real KDC (§3.2.4).

In MIT Kerberos the KDC needs `pkinit_identity` (its own certificate and key) and `pkinit_anchors` (the
certification authorities (CAs) it trusts). The client needs `pkinit_anchors` too, to trust the KDC's
certificate, and its own `pkinit_identities`, which may be a file or a smart card through Public-Key
Cryptography Standards (PKCS) #11. alice's principal must require pre-authentication. Then `kinit alice`
works with no password at all (MIT Kerberos, PKINIT configuration; kdc.conf; krb5.conf).

That is how Kerberos uses a stronger factor: the KDC doesn't care *how* alice unlocked her private key,
only that she has it. How factors themselves work, and how passwords should be stored, is taught in the
Cybersecurity area's reading on authentication.

<details class="deeper"><summary>Going deeper: what the KDC checks in a PKINIT request</summary>

A PKINIT request replaces PA-ENC-TIMESTAMP with a `PA-PK-AS-REQ` item (RFC 4556 §3.2.1). Inside is a
signed bundle, the **AuthPack**, holding a timestamp, a nonce, a checksum of the rest of the request and,
for Diffie-Hellman, alice's public value. The KDC then works through a list (RFC 4556 §3.2.2):

1. The signature checks out with the public key in alice's certificate.
2. The certificate chains to a certification authority in the KDC's `pkinit_anchors`.
3. The certificate really names alice's principal, through a name in the certificate that the KDC
   matches against the one in the request.
4. The timestamp is recent and the checksum matches the request, so it can't be replayed or moved to
   another request.

Only then does it answer. The reply key is either agreed by Diffie-Hellman, so neither side ever sends
it, or made by the KDC and encrypted to alice's public key (RFC 4556 §3.2.3). Either way the reply is
something only the holder of alice's private key can open, which is why a stolen password no longer
helps. The client in turn checks the KDC's certificate against its own `pkinit_anchors`, so a fake KDC
can't answer for the real one (RFC 4556 §3.2.4).

</details>

```quiz
question: "Why does a realm require pre-authentication even though the AS reply is locked with the user's key?"
choices:
  - text: "Without it anyone can ask for a reply locked with a user's password-made key and guess passwords against it offline"
    correct: true
    why: "Pre-authentication makes the client prove it knows the key first, so the KDC never hands that message to a stranger."
  - text: "Without it the KDC can't tell which enctype to use"
    why: "The client lists its enctypes in every AS request; pre-authentication is about who is asking, not the cipher."
  - text: "Without it the TGT isn't locked"
    why: "The TGT is always locked with the krbtgt key, with or without pre-authentication."
```

```quiz
question: "With PKINIT, which key locks the AS reply?"
choices:
  - text: "A key agreed for this one reply, by Diffie-Hellman or encrypted to alice's public key"
    correct: true
    why: "RFC 4556 replaces the password-made reply key with one only alice's private key can reach, so no password is involved."
  - text: "alice's password-made long-term key, as always"
    why: "That is exactly what PKINIT avoids; the KDC locks the reply with a key that depends on her certificate's key pair."
  - text: "The krbtgt key"
    why: "The krbtgt key locks the TGT inside the reply, as in every AS exchange; it never locks alice's own part."
```

## Summary

- A realm has two kinds of keys. Long-term keys belong to principals, change rarely and are used as little
  as possible; session keys are fresh for each ticket and are thrown away when it expires.
- DES, triple DES and RC4 are deprecated and AES is current. MIT Kerberos makes only AES long-term keys by
  default, but its client list still names older types, so an AES-only realm is written down on purpose.
- A keytab is a password on disk: anyone who copies it can open the service's tickets and pose as the
  service.
- A key is rotated in two steps. The new key goes in beside the old one under a higher kvno, and the old
  key is removed only after every ticket locked with it has expired. The krbtgt key follows the same rule
  for the whole realm.
- Two realms trust each other through a krbtgt principal whose key, kvno and encryption types match in
  both databases. Each direction needs its own principal, and the transited field records the realms in
  between.
- A cross-realm ticket proves who a user is; the server in the other realm still has to be told which
  local account that user may use.
- A forwarded TGT lets a server act as the user toward any service, which is unconstrained delegation.
  Constrained delegation limits it to the services an administrator listed.
- Pre-authentication stops the KDC from handing anyone a message locked with a user's password-made key.
  FAST hides the exchange from someone watching, and PKINIT replaces the password with a certificate.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encryption type (enctype) | the named recipe for a key and for how data is locked with it | Part 2 — Encryption types: why AES only |
| Salt | extra text mixed into a password before it becomes a key; for AES, by default, it comes from the principal's name | Part 2 — Encryption types: why AES only |
| Key version number (kvno) | a number on each long-term key that says which version of the key locked a message | Rotating a key without breaking logins |
| krbtgt key | the KDC's own key, which locks every TGT in the realm | The two keys behind all the others: krbtgt and the master key |
| Master key | the key that locks all the other keys inside the KDC's database file | The two keys behind all the others: krbtgt and the master key |
| Cross-realm TGT | a ticket for another realm's ticket service, locked with the key the two KDCs share | Part 4 — Trust between realms |
| Transited field | the ticket's record of the realms a request passed through in between | Paths and what a trust really means |
| Unconstrained delegation | giving a service a forwarded TGT, so it can act as the user toward any service | Part 5 — Delegation: letting a service act for you |
| Constrained delegation | a service gets tickets as the user only to services an administrator listed for it | Part 5 — Delegation: letting a service act for you |
| Client keytab | a job's own long-term key on disk, used to sign in with nobody there to type a password | Services that sign in as themselves |
| Flexible Authentication Secure Tunneling (FAST) | carries pre-authentication inside a protected channel, locked with an armor key made from a ticket the client already has | What encrypted timestamp doesn't fix, and FAST |
| PKINIT | signing in to the KDC with a certificate and its private key instead of a password | PKINIT: a certificate instead of a password |

## Check your understanding

1. srv1's keytab is copied by someone who shouldn't have it. What can they do, and what do you change?

   <details class="deeper"><summary>Answer</summary>

   They can open tickets for `host/srv1` and pose as srv1 to clients. Change the key (`k5srvutil change`
   with kadmin), so new tickets use a new kvno, then `delold` once the old tickets have expired, and find
   out how the file was readable.

   </details>

2. A client lists `arcfour-hmac` first in its enctypes. On a current MIT KDC, does it get an RC4
   session key?

   <details class="deeper"><summary>Answer</summary>

   No. Since release 1.21 `allow_rc4` is false by default, so the KDC won't issue arcfour-hmac session
   keys; it picks a type all three lists share, which with default keys is AES.

   </details>

3. After a cross-realm trust is set up, the partner KDC refuses Harbor's cross-realm TGTs. Name one thing
   to compare between the two databases.

   <details class="deeper"><summary>Answer</summary>

   The `krbtgt/PARTNER.TEST@HARBOR.TEST` principal's key, kvno and enctypes must be the same in both;
   any difference and the partner KDC can't open the ticket.

   </details>

4. A web application asks every user to send it a forwarded TGT. What would you suggest instead?

   <details class="deeper"><summary>Answer</summary>

   Constrained delegation to the one back end it needs, so the server can act for users only there, or a
   back end that accepts the user's own ticket directly.

   </details>

## Where you'll see this

`krb-tickets-realm` (principals with pre-authentication, `KDC_ERR_PREAUTH_FAILED`), `krb-tickets-ssh`
(a host keytab and `klist -k`), `krb-tickets-web` (an HTTP service principal and its keytab),
`krb-tickets-time-dns` (the timestamp check when clocks drift), `krb-tickets-keys` (AES-only enctypes,
rotating a host keytab and its kvno, an old ticket working until it expires), `krb-troubleshooting`.

## Reference

- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): secret and session keys, kvno (§1.7), realms,
  inter-realm keys and the transited field (§1.2, §3.3.3.2), offline guessing (§1.6), forwardable tickets (§2.5, §2.6), transited policy checking
  (§2.7), the AS exchange, pre-authentication and its errors (§3.1), PA-ENC-TIMESTAMP (§5.2.7.2), the
  TGS's name across realms (§7.3), error codes (§7.5.9), requiring pre-authentication (§10)
- [Steiner, Neuman and Schiller, 1988](https://css.csail.mit.edu/6.566/2018/readings/kerberos.pdf): the first
  published account of Kerberos, encryption based on DES (Introduction)
- [RFC 3961](https://www.rfc-editor.org/rfc/rfc3961.html): the encryption and checksum framework for Kerberos
- [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962.html): AES enctypes 17 and 18, PBKDF2 with HMAC-SHA1, the
  default salt; dated February 2005 (Introduction)
- [RFC 8009 §1](https://www.rfc-editor.org/rfc/rfc8009.html): AES with HMAC-SHA2, enctypes 19 and 20, and what the HMAC covers
- [RFC 6649](https://www.rfc-editor.org/rfc/rfc6649.html): single DES and RC4-HMAC-EXP deprecated, July 2012
  (Introduction, Part 2)
- [RFC 8429 §5.2–§5.3, §6.2](https://www.rfc-editor.org/rfc/rfc8429.html): triple DES (64-bit block birthday bound) and RC4 (unsalted MD4 string-to-key) deprecated, and why; dated October 2018 (Introduction)
- [RFC 6113](https://www.rfc-editor.org/rfc/rfc6113.html): FAST, the armor key, and the limits of the encrypted
  timestamp (§5.4)
- [RFC 4556](https://www.rfc-editor.org/rfc/rfc4556.html): PKINIT, the signed request, reply key delivery and
  the KDC's certificate (§3.2)
- [MIT Kerberos: Encryption types](https://web.mit.edu/kerberos/krb5-latest/doc/admin/enctypes.html):
  session key selection, weak and deprecated types, `allow_rc4`, `allow_des3`, migration
- [MIT Kerberos: kdc.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html):
  `supported_enctypes`, `max_life`, `default_principal_flags`, `pkinit_identity`, `pkinit_anchors`
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `permitted_enctypes`, `allow_weak_crypto`, `forwardable`, `enforce_ok_as_delegate`, `[capaths]`, `pkinit_anchors`,
  `pkinit_identities`
- [MIT Kerberos: Keytab](https://web.mit.edu/kerberos/krb5-latest/doc/basic/keytab_def.html) and
  [defaults](https://web.mit.edu/kerberos/krb5-latest/doc/mitK5defaults.html): what a keytab holds, its
  default path
- [MIT Kerberos: Application servers](https://web.mit.edu/kerberos/krb5-latest/doc/admin/appl_servers.html):
  protecting keytabs, `ktadd` on the host
- [MIT Kerberos: k5srvutil](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/k5srvutil.html):
  `change` and `delold`
- [MIT Kerberos: kadmin](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  `requires_preauth`, `requires_hwauth`, `allow_forwardable`, `ok_as_delegate`, `ktadd`
- [MIT Kerberos: klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html):
  `-k`, `-t`, `-e`, `-K`, and the flag letters of `-f`
- [MIT Kerberos: Database administration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html#cross-realm-authentication):
  cross-realm principals with the same key, kvno and enctypes
- [MIT Kerberos: PKINIT configuration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/pkinit.html):
  KDC and client certificates, `kinit` without a password
- [MIT Kerberos: GSSAPI developer guide](https://web.mit.edu/kerberos/krb5-latest/doc/appdev/gssapi.html):
  constrained delegation (S4U2Self, S4U2Proxy)
- [`MS-SFU`](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/3bff5864-8135-400e-bdd9-33b552051d94):
  Service for User and constrained delegation
- RFC 4120, further sections used in this lesson: the default salt (§4), PA-ETYPE-INFO2 (§5.2.7.5),
  transited policy checks and TRANSITED-POLICY-CHECKED (§2.7), hierarchical realms (§1.2), ad-type 128
  (§7.5.4), Security Considerations (§10)
- RFC 3962 §4: PBKDF2's default iteration count, 4096
- RFC 4556 §3.2.1–§3.2.4: the PKINIT request, what the KDC checks, the reply key, the client's checks
- RFC 6113 §5.4.1, §5.4.2, §5.4.4: armor, the armor key, PA-FX-FAST (136), PA-FX-ERROR (137)
- [RFC 6806](https://www.rfc-editor.org/rfc/rfc6806.html): server referrals (§8)
- [MIT Kerberos: Database administration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html):
  changing the krbtgt key, updating the master key, cross-realm passwords of 26+ random characters
- [MIT Kerberos: kdb5_util](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kdb5_util.html):
  `list_mkeys`, `add_mkey`, `use_mkey`, `update_princ_encryption`, `purge_mkeys`
- [MIT Kerberos: kadmin](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  `cpw -randkey -keepold`, `purgekeys -keepkvno`, `ok_to_auth_as_delegate`, `ktadd`
- [MIT Kerberos: kinit](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html):
  `-f`, `-F`, `-k`, `-t`, `-i`, `-c`, `-T`
- [MIT Kerberos: .k5login](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_config/k5login.html):
  which principals may use an account
- [ssh(1)](https://man.openbsd.org/ssh.1) and [ssh_config(5)](https://man.openbsd.org/ssh_config.5):
  `-K`, `GSSAPIDelegateCredentials`
- [MIT krb5 1.20 release notes](https://web.mit.edu/kerberos/krb5-1.20/): minimal PACs in tickets
- [`MS-KILE`](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-kile/2a32282e-dd48-4ad9-a542-609804b02cc9):
  Microsoft's Kerberos protocol extensions
- [`MS-PAC`](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/166d8064-c863-41e1-9c23-edaaa5f36962):
  the Privilege Attribute Certificate
- [Kerberos constrained delegation overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/security/kerberos/kerberos-constrained-delegation-overview):
  why constrained delegation replaced delegating to any service

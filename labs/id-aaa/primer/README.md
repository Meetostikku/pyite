# AAA servers and the directory

## Introduction

**What it is.** Every login to a network device raises three questions: who are you, what may you do,
and what did you do. Together they are called Authentication, Authorization and Accounting (AAA). An
AAA server answers them for many devices from one place, so a person doesn't need a separate account on
every router and switch. Two protocols carry the questions between a device and its server: Remote
Authentication Dial-In User Service (RADIUS) and Terminal Access Controller Access-Control System Plus
(TACACS+). This lesson is about the server in the middle, and the office directory it reads the people
from.

**The problem it solves.** RADIUS and the older TACACS were both written for dial-in: people connecting by modem to a terminal server
or a modem pool. RADIUS opens by saying that modem pools are "a link to the outside world", and that the
security, authorization and accounting they need is best done by managing a single "database" of users ([RFC
2865 §1](https://www.rfc-editor.org/rfc/rfc2865.html#section-1)). Swap the modem pool for a router's SSH
port or an office's desk ports, and the problem is the one this lesson solves.

**Where it came from: TACACS and TACACS+.** TACACS, the oldest of the three protocols, began on the Advanced Research Projects Agency Network (ARPANET). Some of its routing nodes, the Interface Message Processors,
accepted dial-up lines, and someone wanted to control who could use them. So each of those nodes sent the
user name and password to a host running a TACACS server, which said yes or no ([RFC
1492](https://www.rfc-editor.org/rfc/rfc1492.html), Background).

Brian A. Anderson of BBN wrote up a Telnet option for user identification, titled "TACACS User
Identification Telnet Option", in December 1984 ([RFC 927](https://www.rfc-editor.org/rfc/rfc927.html)). In
July 1993 Craig Finseth of the University of Minnesota wrote RFC 1492 to document the extended TACACS that
Cisco's terminal servers used, because he could not get a copy of the original specification. He names the
benefit of the design: the decision is "delegated to a host", where whoever runs the server controls the
rules.

TACACS+ was written up as an Internet-Draft by D. Carrel and L. Grant, "The TACACS+ Protocol Version 1.78"
of January 1997, known as "The Draft", and never standardized ([RFC 8907
§1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1) and its reference list). The draft's own header,
written by its two authors at Cisco Systems, says January 1997
([draft-grant-tacacs-02](https://www.ietf.org/archive/id/draft-grant-tacacs-02.txt)); RFC 8907 §10 says
"1998" for the same document, so the RFC disagrees with itself.

Implementations spread anyway. In September 2020 RFC 8907, by Thorsten Dahm, Andrej Ota, Douglas C. Medway
Gash, David Carrel and Lol Grant, documented the subset common to device administration as an Informational
RFC. It calls The Draft "a product of its time" that did not address all the security concerns of modern
standards, and it removes some of The Draft's features, one of them explicitly "for security reasons" ([RFC 8907
§1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)).

**Where it came from: RADIUS.** John Vollbrecht of Merit Network, which ran the National Science Foundation's network, NSFnet, tells how in
1991 Merit set out to choose a vendor of dial-in servers for its distributed dial-in service. Steve Willens
of Livingston answered with a design for a RADIUS server, and Livingston built the prototype RADIUS client
into its PortMaster dial-in server ([Interlink Networks, History of the RADIUS
Server](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm)).

RFC 2865 credits the same origin: "originally developed by Steve Willens of Livingston Enterprises for their
PortMaster series" (§11). The Internet Engineering Task Force (IETF) formed a RADIUS working group in
December 1995 (Interlink's history), published RFC 2058 in January 1997, and the current RFC 2865 in June
2000, by Carl Rigney, Steve Willens, Allan C. Rubens and William Allen Simpson.

FreeRADIUS was founded in June 1999 by Miquel van Smoorenburg and Alan DeKok ([FreeRADIUS,
About](https://www.freeradius.org/about/)). DeKok, writing from FreeRADIUS, is an author of several of the
later RADIUS RFCs this lesson cites: 5080, 5997 (August 2010), 6613, 7360 and 9765.

**Where it's used today.** RADIUS still checks a great many network logins. The researchers who
described the BlastRADIUS attack in 2024 list where it is used: logins to routers and switches, Virtual
Private Networks (VPNs), industrial control systems, Internet providers' Digital Subscriber Line (DSL)
and fiber links, and authentication in mobile networks ([blastradius.fail](https://www.blastradius.fail/)).
The worldwide eduroam roaming network protects its RADIUS traffic with RADIUS over Transport Layer Security (TLS), the RadSec of
Part 4 ([RFC 6614 §1](https://www.rfc-editor.org/rfc/rfc6614.html#section-1)). TACACS+ is, in its RFC's
words, "widely deployed today", mainly for device administration: logins to network devices, central
authorization of what people do there, and an audit of it ([RFC
8907 §1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)).

**Where this lesson fits.** This is the first lesson of the AAA module, which follows the web single
sign-on module in the Identity area. It explains the whole chain once, in seven Parts. The labs of the
`aaa-office` series then build it on one office, from `aaa-office-radius-directory` to
`aaa-office-eap-tls`, and `aaa-troubleshooting` breaks it for you to repair. What you'll do next, near
the end, maps each lab to the Parts it builds.

## Before you start

This module builds on lessons you have already done, and doesn't teach them again:

- `services-reading-management-plane`, section "Central accounts: AAA": the three questions of
  Authentication, Authorization and Accounting (AAA), how Remote Authentication Dial-In User Service
  (RADIUS) and Terminal Access Controller Access-Control System Plus (TACACS+) carry them, method lists and
  falling back to local accounts, and the BlastRADIUS attack.
- `security-access-control-dot1x` and `security-access-control-radius-policy`: 802.1X on a switch port, a
  RADIUS policy, and ending a live session with a Change of Authorization (CoA).
- `ldap-primer` and `id-ldap`: a directory of people and groups, and checking a password with a bind.
- `ad-primer`: Active Directory, the same idea for a Windows office.

In those lessons the AAA server kept its own list of users. This one connects it to the office
directory, and then asks what happens when a server fails, when someone on the path is hostile, and
when no server answers at all.

## The big picture

Harbor's office has a router (r1), a desk switch (sw1) with a computer on it (pc1), and a device that runs
SR Linux, Nokia's network operating system (dev1). Every login to them should be checked in one place. That
place is not one server but a chain: the device asks an AAA server, and the AAA server asks the directory.

```mermaid
flowchart LR
  R1["r1 (router)<br/>SSH login"] -->|RADIUS| RS["radius1 and radius2<br/>FreeRADIUS"]
  SW["sw1 (desk switch)<br/>802.1X for pc1"] -->|"RADIUS, later RadSec"| RS
  D1["dev1 (SR Linux)<br/>SSH login"] -->|TACACS+| TS["tacacs1<br/>tac_plus-ng"]
  RS -->|"LDAPS: password, groups"| L["ldap1<br/>office directory"]
  TS -->|"LDAPS: password, groups"| L
  D1 -.->|"no server answers"| BG["one local<br/>emergency account"]
```

The directory knows people and groups. The devices know protocol attributes: a privilege level, a
Virtual LAN (VLAN), a role. The AAA servers translate between the two. The rest of this lesson takes
that chain apart: the translation, how the password is checked, what two servers buy you, how to
protect the RADIUS path, what a second factor adds, and the one account that works when everything
else is down.

```show
title: "Who knows what along the chain"
text: "Step through the three kinds of system in the office, and what each one keeps. Nobody keeps everything, and that is the point."
simplifies: "One row per kind of system; the shared secrets and certificates between them are left out. The groups, levels and VLANs are the lab's own policy."
scene:
  type: table
  from: "aaa-office lab files: ldap1's groups, radius1's clients.conf, r1's and dev1's AAA settings"
tables:
  chain:
    columns: [system, "keeps", "does not keep"]
    rows: []
simulate:
  - caption: "ldap1, the directory, keeps the people: their names, a salted hash of each password, and the groups they are in."
    tables: {chain: {set: [[ldap1, "people, password hashes, groups", "devices, levels, VLANs"]]}}
    mark: {chain: {ldap1: info}}
  - caption: "The AAA servers keep the policy: which group means which level or VLAN, and the list of devices allowed to ask. No person is stored on them."
    tables: {chain: {set: [["radius1, radius2, tacacs1", "policy, devices allowed to ask", "people, passwords"]]}}
    mark: {chain: {"radius1, radius2, tacacs1": info}}
  - caption: "The devices keep the list of servers to ask, and what an answer means to them: level 15 is a full shell, VLAN 30 is the contractors' network."
    tables: {chain: {set: [["r1, sw1, dev1", "servers to ask, answer meanings", "people, bar one local account"]]}}
    mark: {chain: {"r1, sw1, dev1": info}}
  - caption: "Outcome: a person exists in one place, the directory. Change them there and every device follows; lose a link in the chain and logins stop, which Parts 3 and 7 deal with."
```

## Concepts for this lesson

| Term | What it is |
|---|---|
| **AAA client** | the device that asks: a router, a switch, an SR Linux box. RADIUS calls it the Network Access Server (NAS) |
| **AAA server** | the server that answers: here FreeRADIUS for RADIUS and tac_plus-ng for TACACS+ |
| **directory** | the office's list of people and groups, here OpenLDAP on ldap1 |
| **service account** | the AAA server's own read-only account in the directory, used to search for people and groups |
| **bind** | logging in to the directory as someone; a bind with the user's own password checks that password |
| **reply attribute** | a value in the server's answer that tells the device what to do: a privilege level, a VLAN |
| **failover** | asking the next server in the list when one doesn't answer |
| **RadSec** | RADIUS carried inside a Transport Layer Security (TLS) connection |
| **break-glass account** | one local account on a device, for when no AAA server can be reached |
| **Access-Challenge** | a RADIUS answer that says "not decided yet": the server asks one more question, such as a code or the next step of the Extensible Authentication Protocol (EAP) |
| **proxy** | a RADIUS server that forwards a request to another one, its home server, instead of answering itself |
| **accounting** | records the device sends about what happened: a session started or stopped, a command was typed |

## Part 1 — The AAA server as a translator

**The plain idea.** Think of a hotel. Reception has the guest list. The key card machine on each
floor doesn't need the list: it needs to know which doors this card opens. Someone has to turn "Ms
Smith, two nights, spa package" into "rooms 412 and the spa door". That is what an AAA server does
between the directory and the devices.

Why not keep users on the AAA server, in its own file? Because then there are two lists. A person who leaves
must be removed from the directory and from the AAA server, and from a second AAA server if there is one. A
directory is already where the office adds people, removes them and puts them in groups. If the AAA server
reads it, one change in the directory changes every network login, and groups decide roles. In
`aaa-office-radius-directory` FreeRADIUS's users file is turned off completely from the start, so nothing is
kept on the RADIUS server except the list of devices allowed to ask it.

To read the directory, FreeRADIUS uses its LDAP module, `rlm_ldap`, over the Lightweight Directory
Access Protocol (LDAP). It connects with LDAP over TLS (LDAPS), as a read-only service account, so it
can search for people and their groups but change nothing.

Then it translates. The directory says alice is in the group netadmins. The router doesn't know what
netadmins means. It understands a RADIUS reply attribute. Request for Comments (RFC) 5607 defines
**Management-Privilege-Level**, attribute 136, a number for how much a person may do on the device it
manages. It recommends that bigger numbers mean more privilege, and leaves the meaning of each number to the
device (RFC 5607 §6.4).

In the lab, netadmins becomes 15 and netviewers becomes 1. On r1, `pam_radius`, the RADIUS module for
Pluggable Authentication Modules (PAM), copies that number into the login session as `Privilege` (its
`privilege_level` option), and r1's login shell gives 15 full access and anything else show commands only.

Why a new attribute in 2009, when RADIUS already had one for device logins? RFC 2865's Service-Type has two
values for a command line, NAS-Prompt and Administrative, originally meant for the console port of the
device, usually a serial port. RFC 5607 points out that devices now commonly have more than those two levels
of management access, and may also be managed through the web, the Simple Network Management Protocol (SNMP)
or the Network Configuration Protocol (NETCONF), so it adds attributes for them, a privilege level among
them ([RFC 5607 §1](https://www.rfc-editor.org/rfc/rfc5607.html#section-1)).

The cost of that freedom is that the number means whatever the device decides it means, so a 15 on one
vendor's box is not a promise about another's.

```show
title: "alice logs in to r1: the directory's groups become a privilege level"
text: "Step through one SSH login: r1 asks radius1, radius1 asks ldap1, and the group comes back as a number r1 understands."
simplifies: "The LDAP search, bind and group lookup are drawn as one message each; the SSH exchange between noc1 and r1 is left out. The groups and levels are the lab's own policy."
scene:
  type: ladder
  from: "aaa-office-radius-directory, the lab's checks and solution (FreeRADIUS 3.2.7, pam_radius 3.0.0)"
  parties: [{r1: "r1 (AAA client)"}, {radius1: "radius1 (FreeRADIUS)"}, {ldap1: "ldap1 (OpenLDAP)"}]
simulate:
  - caption: "alice types her directory password into r1's SSH login. r1 keeps no password for her: pam_radius sends an Access-Request to radius1."
    send:
      - {from: r1, to: radius1, label: "Access-Request: alice"}
  - caption: "radius1 has no users of its own. As its service account, it searches ldap1 for alice's entry."
    send:
      - {from: radius1, to: ldap1, label: "search uid=alice"}
      - {from: ldap1, to: radius1, label: "uid=alice,ou=people", at: 0.8}
  - caption: "To check the password, radius1 binds to ldap1 as alice, with the password she typed. The bind succeeds."
    send:
      - {from: radius1, to: ldap1, label: "bind as alice"}
      - {from: ldap1, to: radius1, label: "bind ok", at: 0.8}
  - caption: "radius1 asks which groups name alice as a member. One of them is netadmins."
    send:
      - {from: radius1, to: ldap1, label: "groups with member alice"}
      - {from: ldap1, to: radius1, label: "netadmins, staff", at: 0.8}
    mark: {radius1: "netadmins → 15"}
  - caption: "radius1's policy turns netadmins into Management-Privilege-Level 15 and answers Access-Accept."
    send:
      - {from: radius1, to: r1, label: "Access-Accept, level 15"}
  - caption: "Outcome: alice gets r1's full shell. bob, in netviewers, would get level 1; carol, in neither group, an Access-Reject."
    mark: {r1: "alice: privilege 15"}
```

A desk port works the same way with other attributes. RFC 3580 says how a RADIUS server puts a port
in a VLAN: three tunnel attributes in the Access-Accept, Tunnel-Type VLAN (13), Tunnel-Medium-Type 802,
and Tunnel-Private-Group-ID carrying the VLAN number (RFC 3580 §3.31). In the lab, the group staff
means VLAN 10 and contractors means VLAN 30. Move carol from one group to the other in the directory,
and pc1's next 802.1X login lands in the other VLAN, with no change on radius1 or sw1.

Why does a VLAN travel in attributes named after tunnels? They were defined for tunnels first: RFC 2868
(June 2000) added them for compulsory tunneling in dial-up networks, where the RADIUS server tells the
tunnel end points which tunnel to build, with no choice left to the user ([RFC 2868
§1](https://www.rfc-editor.org/rfc/rfc2868.html#section-1)). RFC 3580 (September 2003) then used the same
attributes for 802.1X, with a Tunnel-Type of VLAN, and gave an example of why someone would want it: a
wireless host can stay in the same VLAN as it moves around a campus ([RFC 3580
§3.31](https://www.rfc-editor.org/rfc/rfc3580.html#section-3.31)).

One detail trips up policies: the VLAN number is sent as text, because Tunnel-Private-Group-ID is a string
attribute (RFC 3580 §3.31).

TACACS+ has its own word for the same idea: the `priv-lvl` attribute, 0 to 15, where 1 is a normal user and
15 the most privileged (RFC 8907 §9). Part 5 comes back to it.

What does such an answer look like? In `aaa-office-radius-directory` you ask radius1 yourself with
`radtest`, FreeRADIUS's test client, run on radius1. Its arguments, in order: the user name, the
password, the server to ask (`localhost`), the NAS port number to put in the request (`0`, no real port)
and the shared secret of the `localhost` client (`testing123`, the stock test value). It prints the
packet it sent and the answer it got. These are the answers from the lab's capture, once the policy is
in place:

```show
title: "Three people, three answers from radius1"
text: "Step through radtest's answers for alice, bob and carol. The directory decides; radius1 only translates."
simplifies: "Only the 'Received' lines of each answer; radtest also prints the request it sent."
scene: {type: terminal, host: "radius1", prompt: "#", from: "aaa-office-radius-directory, dispatcher capture Dec 24, radtest on radius1 (FreeRADIUS 3.2.7)"}
simulate:
  - caption: "alice is in netadmins, so the policy adds Management-Privilege-Level 15 to the Accept."
    run:
      cmd: radtest alice Alice-2026 localhost 0 testing123
      out: |
        Received Access-Accept Id 134 from 127.0.0.1:1812 to 127.0.0.1:60473 length 44
        	Message-Authenticator = 0xd0a5fe091e8c53d138f886a46e0b1dd3
        	Management-Privilege-Level = 15
      hl: {"Management-Privilege-Level = 15": ok}
  - caption: "bob is in netviewers: the same Accept, with level 1."
    run:
      cmd: radtest bob Bob-2026 localhost 0 testing123
      out: |
        Received Access-Accept Id 187 from 127.0.0.1:1812 to 127.0.0.1:59183 length 44
        	Message-Authenticator = 0xe734c9f6cc9bd87886b35e2eb61d07a8
        	Management-Privilege-Level = 1
      hl: {"Management-Privilege-Level = 1": info}
  - caption: "carol's password is right, but she is in neither group, so the policy answers Access-Reject."
    run:
      cmd: radtest carol Carol-2026 localhost 0 testing123
      out: |
        (0) -: Expected Access-Accept got Access-Reject
        Received Access-Reject Id 11 from 127.0.0.1:1812 to 127.0.0.1:60163 length 38
        	Message-Authenticator = 0x0b454d44b6d58064c75aba2ead2cb6b5
      hl: {"Access-Reject": bad}
  - caption: "Outcome: one directory, three answers, and every answer starts with a Message-Authenticator. Part 4 explains why it comes first."
```

<details class="deeper"><summary>Going deeper: reading the answer byte by byte</summary>

Every RADIUS packet starts with a 20-byte header: a Code (1 byte: 2 for Access-Accept, 3 for
Access-Reject), an Identifier (1 byte, which matches the answer to its request), a Length (2 bytes,
the whole packet) and a 16-byte Authenticator (RFC 2865 §3). Attributes follow, each with a 1-byte type,
a 1-byte length that counts the type and length bytes too, and the value (RFC 2865 §5).

RFC 2865 lists that shape among the protocol's key features: every transaction is made of
variable-length type-length-value pieces, so "new attribute values can be added without disturbing
existing implementations" ([RFC 2865 §1](https://www.rfc-editor.org/rfc/rfc2865.html#section-1)). The length
byte is what makes it work, in this reading: a client or server MAY ignore an attribute of an unknown
type ([RFC 2865 §5](https://www.rfc-editor.org/rfc/rfc2865.html#section-5)), and since each attribute carries
its own length, a reader can find where the next one starts. The RFC doesn't spell out that second step.
An example is Management-Privilege-Level on a client older than RFC 5607.

That explains radtest's numbers. carol's Reject is 38 bytes: the 20-byte header and one attribute,
Message-Authenticator, which is type 80 and always 18 bytes long, 2 for type and length and 16 for a keyed
hash of the packet, a Hash-based Message Authentication Code (HMAC) that Part 4 explains (RFC 3579 §3.2).
alice's Accept is 44: the same 38, plus Management-Privilege-Level, type 136, whose value is a 4-byte
integer, so 6 bytes in all (RFC 5607 §6.4). The `Id 134` in the request and in the answer is that Identifier
field.

The 16-byte Authenticator in the header of an answer is the Response Authenticator, a Message Digest 5 (MD5)
hash of the packet with the shared secret appended:
`MD5(Code + ID + Length + RequestAuth + Attributes + Secret)` (RFC 2865 §3). Remember that formula for Part
4: BlastRADIUS attacks exactly this.

</details>

```quiz
question: "carol moves from the staff group to contractors in ldap1. What else must change before pc1's next login lands in VLAN 30?"
choices:
  - text: "Nothing: radius1 reads her groups from the directory at every login"
    correct: true
    why: "The policy on radius1 maps groups to VLANs; the directory says which group she is in, so the next Access-Accept names VLAN 30."
  - text: "Her entry in radius1's users file"
    why: "There is no users file: in the lab it is turned off, so the directory is the only list."
  - text: "The VLAN on sw1's port, by hand"
    why: "sw1 sets the port's VLAN from the Access-Accept's Tunnel-Private-Group-ID; nobody configures it per person."
```

## Part 2 — How the password is checked

**The plain idea.** There are two ways to check a password against a directory. Either you ask the
directory to try it ("can alice log in with this?"), or you read what the directory holds about her
password and compare it yourself. Which one works depends on what the device sends.

An LDAP **bind as the user** is the first way. It needs the password itself, in the clear, on the
RADIUS server. FreeRADIUS's documentation puts it bluntly: bind-as-user works only with the Password
Authentication Protocol (PAP), because only a PAP request carries a `User-Password` (FreeRADIUS, LDAP
authentication). A router's SSH login sends PAP: the person typed the password, and the router passes it
on, hidden with the shared secret.

A desk port is harder. 802.1X carries the Extensible Authentication Protocol (EAP), and many EAP methods
never send the password. The Microsoft Challenge Handshake Authentication Protocol (MS-CHAP) version 2, used
inside Protected EAP (PEAP), sends a proof computed from the password instead. To check that proof, the
server needs the password in clear text or the Windows-format hash of it (FreeRADIUS calls it
`NT-Password`). FreeRADIUS's documentation says MS-CHAP works only with those two, and with no other kind of
stored hash (FreeRADIUS, LDAP password storage).

An OpenLDAP directory such as ldap1 normally keeps neither, and it should not hand password hashes to a
RADIUS server anyway. So against ldap1, MS-CHAP can't be checked. That is a fact about this kind of
directory, not about every directory: Active Directory can check the proof itself, for a RADIUS server
joined to its domain (the fold below).

So the lab uses EAP Tunneled TLS (EAP-TTLS, RFC 5281). It works in two phases. First pc1 and the
server build a TLS tunnel, and pc1 checks the server's certificate. Then, inside the tunnel, pc1 sends
its name and password as PAP (RFC 5281 §7, §11.2.5). The tunnel protects the password on its way; the
server gets it in the clear and can bind as the person. That is why radius1's EAP configuration sets
`default_eap_type = ttls`, with `pap` inside.

The problem is as old as RADIUS. RFC 2865 already notes that the Challenge Handshake Authentication
Protocol, the challenge-response method of dial-up links, needs the password "available in cleartext to the
server", and that a server without it MUST answer Access-Reject ([RFC 2865
§2.2](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.2)).

So there is a trade. A challenge-response method protects the password on the wire and asks the server to
hold something password-equivalent; a plain-password method lets the server hold only a salted hash and asks
the wire to protect the password. FreeRADIUS's documentation says there is no perfect solution here: the
choice may be to give up a method or to relax the storage rules, and only a local administrator can decide
(FreeRADIUS, LDAP password storage, "Additional Considerations").

EAP-TTLS was designed for exactly that corner. Its motivation section says that most password methods send a
hash of the password with a random challenge, and that an eavesdropper who sees both may test guesses
against them offline, which wireless made a real risk. So TTLS sets out to support "legacy password
protocols" against existing databases, while keeping both the password and the user's identity from being
observed on the way ([RFC 5281 §2](https://www.rfc-editor.org/rfc/rfc5281.html#section-2)).

The identity part is why a TTLS client SHOULD send a placeholder such as "anonymous" as its first, outer
name, and the real name only inside the tunnel (RFC 5281 §7.3). The accounting lab meets the side effect: a
switch that knows only the outer name records "anonymous" until the server tells it otherwise.

```show
title: "Which login methods a directory bind can check"
text: "Step through three ways a password can arrive at the RADIUS server, and whether binding as the user can check each."
simplifies: "Three rows of FreeRADIUS's compatibility guidance; CHAP and the many other EAP methods are left out."
scene:
  type: table
  from: "FreeRADIUS 3.2 docs (LDAP authentication, password storage); radius1's eap module in the lab"
tables:
  methods:
    columns: [method, "what arrives", "server needs", "bind works?"]
    rows: []
simulate:
  - caption: "PAP, from r1's SSH login: the password itself, hidden with the shared secret. The server can bind as the user."
    tables: {methods: {set: [[PAP, the password, "nothing stored", "yes"]]}}
    mark: {methods: {PAP: ok}}
  - caption: "MS-CHAP version 2, inside PEAP: a proof made from the password. The server needs the clear password or its Windows-format hash."
    tables: {methods: {set: [[PEAP / MS-CHAPv2, a proof, "clear or NT hash", "no"]]}}
    mark: {methods: {PEAP / MS-CHAPv2: bad}}
  - caption: "EAP-TTLS with PAP inside: a TLS tunnel first, then the password itself inside it."
    tables: {methods: {set: [[EAP-TTLS / PAP, "the password, in TLS", "nothing stored", "yes"]]}}
    mark: {methods: {EAP-TTLS / PAP: ok}}
  - caption: "Outcome: with an LDAP directory that keeps only salted hashes, the password must reach the server itself. PAP for device logins, EAP-TTLS with PAP for desk ports."
```

<details class="deeper"><summary>Going deeper: PEAP and MS-CHAP version 2 against Active Directory</summary>

In a Windows office, PEAP with MS-CHAP version 2 is a common 802.1X login. Microsoft's deployment guide
calls it easier to deploy than EAP-TLS, because people log in with a name and password and only the
server needs a certificate (Microsoft Learn, Deploy password-based 802.1X authenticated wireless
access). It works there because the
RADIUS server doesn't need the NT hash itself: it passes the challenge and the person's proof to a
Domain Controller (DC), which holds the hash, and the DC says whether the proof is right.

Microsoft's own RADIUS server, the Network Policy Server (NPS), does this when it is a member of an
Active Directory Domain Services (AD DS) domain: it then "uses the directory service as its user account
database" (Microsoft Learn, NPS overview). FreeRADIUS does the same through Samba. The RADIUS server is
joined to the domain, Samba's `winbindd` runs on it, and FreeRADIUS's `mschap` module calls the
`ntlm_auth` program for every MS-CHAP login. `ntlm_auth` "uses winbind to access the user and
authentication data for a domain" (Samba, ntlm_auth(1)).

The line FreeRADIUS documents in its `mschap` module looks like this (FreeRADIUS 3.2.7,
`mods-available/mschap`):

```text
ntlm_auth = "/path/to/ntlm_auth --request-nt-key --allow-mschapv2 --username=%{...} --challenge=%{...} --nt-response=%{...}"
```

- `--request-nt-key` asks for the NT key back; the module's comment says `ntlm_auth` does the
  authentication and returns the NT-Key.
- `--allow-mschapv2` explicitly allows MS-CHAP version 2 (Samba, ntlm_auth(1)).
- `--username`, `--challenge` and `--nt-response` are filled in by FreeRADIUS from the request: who,
  the challenge the server sent, and the proof the laptop answered with. The `%{...}` parts are
  FreeRADIUS expansions, shortened here.

The same comment gives a first test, run on the RADIUS server: `ntlm_auth --username=NAME
--password=PASSWORD`. If it succeeds, the person exists in the domain and the password is right, and
you have learned which user name format the domain expects.

The groups can still come from the directory over LDAPS, with the same `rlm_ldap` you meet in this
module, pointed at the DC. So the rule to take away is narrower than "PEAP can't use a directory":
MS-CHAP needs something that holds the NT hash. OpenLDAP normally doesn't; a domain controller does, and
checks the proof for you. `ad-primer` explains the domain itself.

</details>

<details class="deeper"><summary>Going deeper: bind, or read the password?</summary>

FreeRADIUS's own documentation prefers reading the stored password from the directory and checking it
on the RADIUS server, and calls bind-as-user slow, because every login opens a new directory
connection (FreeRADIUS, LDAP authentication). Reading the password means the RADIUS service account may
read password hashes. The same documentation says a database storing clear-text passwords has to be balanced against users
sending clear-text passwords in authentication protocols, and leaves the decision to the local
administrator (FreeRADIUS, LDAP password storage). The lab chooses the bind, so radius1's service account can read
people and groups but never a password.

</details>

```quiz
question: "The office wants laptops to use PEAP with MS-CHAP version 2 on desk ports, with radius1 checking passwords by binding to ldap1. Why won't it work?"
choices:
  - text: "MS-CHAP never sends the password, so radius1 has nothing to bind with"
    correct: true
    why: "A bind needs the password itself; MS-CHAP sends a proof that needs the clear password or its Windows-format hash to check, and ldap1 hands out neither. Against Active Directory, a domain controller could check the proof instead."
  - text: "PEAP doesn't use a TLS tunnel"
    why: "PEAP does build a TLS tunnel; the problem is what travels inside it."
  - text: "ldap1 refuses binds from a RADIUS server"
    why: "ldap1 accepts binds; it is the method that gives radius1 no password to bind with."
```

## Part 3 — Two servers, one directory

**The plain idea.** One AAA server is one thing that can stop every login in the office. Two servers
help only if either one can answer every question. So the second server, radius2, is not a copy you
keep in step by hand: it reads the same directory. Nothing lives on either server that the other
lacks. Across sites, each server can read a nearby replica of the directory, as `ldap-directory-replication`
built.

The device holds the list of servers, in order. On r1, `/etc/pam_radius_auth.conf` has one line per
server: address, shared secret, timeout. The pam_radius documentation says the servers are tried in
order, the default timeout is 3 seconds, and the next server is used only when a server does not
respond. The first answer, accept or reject, ends the attempt (pam_radius_auth.conf). Its `retry`
option sets how many times a request is sent again before the module gives up (pam_radius `USAGE`).

That makes a failover cost easy to work out: the device waits the timeout, for each try, before it
moves on. With r1's 3-second timeout and radius1 silent, alice's login waits at least 3 seconds longer
than usual before radius2 answers. In `aaa-office-radius-resilient` you stop radius1 and time it.

Why does the device, and not the network, do all this waiting and resending? Because RADIUS runs over the
User Datagram Protocol (UDP), and RFC 2865 has a section, "Why UDP?", that explains the choice:

- A copy of each request must be kept above the transport anyway, so it can be sent to a second server.
- A person will wait a few seconds for a login but not minutes, so reliable delivery by the Transmission
  Control Protocol (TCP) two minutes later "is not useful".
- With no connections to keep, clients and servers can reboot independently.
- UDP let the early single-threaded servers become multi-process easily.

The price, the RFC admits, is that RADIUS must manage its own retransmission timers ([RFC 2865
§2.4](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.4)). Those timers are what r1's file sets.

```show
title: "radius1 is silent: what the failover costs"
text: "Step through one login while radius1 is stopped. r1 waits its timeout, then asks radius2."
simplifies: "One try per server, as in r1's pam_radius_auth.conf; the directory lookups behind radius2 are left out. The times are the configured timeout, not a measurement."
scene:
  type: ladder
  from: "aaa-office-radius-resilient, r1's pam_radius_auth.conf in the lab's solution (timeout 3 s)"
  parties: [{radius1: "radius1 (stopped)"}, {r1: "r1 (pam_radius)"}, {radius2: "radius2"}]
simulate:
  - caption: "alice logs in to r1. pam_radius sends the Access-Request to the first server in its list, radius1."
    send:
      - {from: r1, to: radius1, label: "Access-Request: alice", time: "+0 s", drop: "no answer"}
    mark: {radius1: {text: stopped, tone: bad}}
  - caption: "No answer comes. r1 waits the timeout from its file, 3 seconds. A silent server costs that wait on every login that tries it."
    mark: {r1: {text: "waiting 3 s", tone: warn}}
  - caption: "After the timeout, pam_radius asks the next server in its list."
    send:
      - {from: r1, to: radius2, label: "Access-Request: alice", time: "+3 s"}
  - caption: "radius2 reads the same directory, so it gives the same answer radius1 would have."
    send:
      - {from: radius2, to: r1, label: "Access-Accept, level 15"}
  - caption: "Outcome: alice is in, at least 3 seconds later than usual. More tries or a longer timeout would make every login during the outage slower."
    mark: {r1: {text: "alice: privilege 15", tone: ok}}
```

How long should the wait be? RADIUS itself leaves retries and fallback open (RFC 2865 §2). RFC 5080
gives clients a recommended schedule: a first timeout of 2 seconds, each next one twice the last with
up to 10% random jitter either way, no single timeout above 16 seconds, at most 5 retransmissions, and
a limit on the whole exchange that defaults to 30 seconds and SHOULD be between 5 and 30 (RFC 5080
§2.2.1). Short timeouts mean fast failover; too short, and a busy server is wrongly given up on, and
many clients resending at once can bury it.

Leaving it open had a price. RFC 2865 called retry and fallback algorithms "the topic of current
research", and the authors of Diameter, a later AAA protocol, wrote that because RADIUS "does not define
failover mechanisms", failover "differs between implementations"
([RFC 6733 §1](https://www.rfc-editor.org/rfc/rfc6733.html#section-1)). That is why you read each device's own
documentation, as pam_radius's here, rather than the RFC, to know how it fails over.

<details class="deeper"><summary>Going deeper: the RFC 5080 schedule, worked out</summary>

RFC 5080 borrows its variables from DHCPv6 (RFC 5080 §2.2.1):

| Variable | Means | Default |
|---|---|---|
| IRT | Initial Retransmission Time, the first timeout | 2 s |
| MRC | Maximum Retransmission Count | 5 |
| MRT | Maximum Retransmission Time, the cap on one timeout | 16 s |
| MRD | Maximum Retransmission Duration, the cap on the whole exchange | 30 s |
| `RAND` | a random factor between -0.1 and +0.1, new each time | |

The first timeout is `RT = IRT + RAND*IRT`, each next one `RT = 2*RTprev + RAND*RTprev`, and a timeout
above MRT becomes `MRT + RAND*MRT`. Leave the jitter out and the timeouts are 2, 4, 8 and 16 seconds.
The client sends at 0, 2, 6 and 14 seconds, and at 30 seconds MRD ends the exchange. So with the
defaults, MRD stops the client before MRC does: four transmissions, 30 seconds, then the client gives up
on that server.

Why the jitter and the doubling? The RFC's own example: after a power failure, 3,000 NAS devices with a
fixed one-second timer would send 3,000 Access-Requests every second, "sufficient to overwhelm most
RADIUS servers" (RFC 5080 §2.2.1). Doubling backs off when the server is struggling, and jitter keeps
the clients from resending in step. On a retransmission to the same server, the client keeps the same
Identifier, Request Authenticator and source port, so the server can recognize the copy (RFC 5080 §2.10).

Device logins usually wait far less than 30 seconds per server, because a person is waiting at a
prompt. r1's pam_radius sends each request once per server by default (its `retry` option adds more)
and waits the timeout from its file, which it keeps between 3 and 60 seconds (pam_radius `USAGE`,
`pam_radius_auth.conf`). With two servers at 3 seconds each, a login with both servers silent waits at
least 6 seconds before pam_radius gives up.

</details>

### When the directory is the one that's down

Two RADIUS servers protect you against a RADIUS server failing. They don't protect you against the
directory failing, because both read the same ldap1. What a RADIUS server answers then decides what
the device does, so it is worth knowing exactly.

In FreeRADIUS 3.2, when `rlm_ldap` can't get a connection to the directory, it returns `fail`, and a
request whose authorize section fails is answered with an Access-Reject (FreeRADIUS 3.2.7 source,
`rlm_ldap.c` and `src/main/auth.c`). To r1, a reject is an answer, not silence. Look at r1's PAM line
from `aaa-office-radius-directory`:

```text
auth  [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so privilege_level
```

- `success=done`: a RADIUS accept lets the person in.
- `authinfo_unavail=ignore`: only if no RADIUS server answered at all does PAM go on to the next line,
  the local password. pam_radius reports that case after logging "All RADIUS servers failed to
  respond" (pam_radius source).
- `default=die`: any other result, a reject included, refuses the login at once.

So with ldap1 down, every login on r1 is refused, and the local emergency password never gets its turn.

```show
title: "ldap1 is down: radius1 answers, and the answer is no"
text: "Step through alice's login on r1 while ldap1 is unreachable. Both RADIUS servers are fine; the directory behind them is not."
simplifies: "radius1's directory search is drawn as one message; radius2 would answer the same. aaa-office-radius-resilient, Part 5, captures this outage."
scene:
  type: ladder
  from: "FreeRADIUS 3.2.7 source (rlm_ldap.c, auth.c); r1's PAM file in aaa-office-radius-directory"
  parties: [{r1: "r1 (PAM)"}, {radius1: "radius1"}, {ldap1: "ldap1 (down)"}]
simulate:
  - caption: "alice logs in to r1. pam_radius sends the Access-Request to radius1, which is up."
    send:
      - {from: r1, to: radius1, label: "Access-Request: alice"}
  - caption: "radius1 tries to reach ldap1 to find alice. No connection: rlm_ldap returns fail."
    send:
      - {from: radius1, to: ldap1, label: "search uid=alice", drop: "no connection"}
    mark: {ldap1: {text: down, tone: bad}, radius1: {text: "ldap: fail", tone: warn}}
  - caption: "A failed authorize section ends in an Access-Reject. radius1 answers without waiting for r1's 3-second timeout: about a second later in aaa-office-radius-resilient."
    send:
      - {from: radius1, to: r1, label: "Access-Reject"}
  - caption: "To PAM a reject is a real answer. default=die refuses the login; the local line is never tried."
    mark: {r1: {text: "refused, no local try", tone: bad}}
  - caption: "Outcome: two healthy RADIUS servers, and nobody gets in, not even with the break-glass password. The weak link was the one directory behind both."
```

Two fixes are common, and they work at different layers:

- **Give the RADIUS servers a second directory server.** `rlm_ldap`'s `server` setting can be given
  more than once, and the stock file points to OpenLDAP's rules for more than one host (FreeRADIUS
  3.2.7, `mods-available/ldap`). Point the second one at a replica, as `ldap-directory-replication`
  builds. Now a directory server failing costs a reconnect, not every login.
- **Say nothing when the directory fails.** FreeRADIUS ships a `do_not_respond` policy that tells the
  server to send no reply at all (FreeRADIUS 3.2.7, `policy.d/control`). Called when the LDAP module
  fails, it turns the outage into silence, so the device moves on to its next server, and finally to its
  local account. The cost: every login during the outage waits all the timeouts first.

`aaa-office-radius-resilient` takes ldap1 away and lets you see which answer radius1 gives.

<details class="deeper"><summary>Going deeper: the timers inside rlm_ldap</summary>

How long a login hangs when the directory is slow, rather than down, is set by `rlm_ldap`'s own
timers. The stock file explains each one (FreeRADIUS 3.2.7, `mods-available/ldap`), and
`aaa-office-radius-directory` sets them:

| Setting | What it limits | Stock default | Lab |
|---|---|---|---|
| `net_timeout` | the wait for the directory to answer at the network level (`LDAP_OPT_NETWORK_TIMEOUT`) | 10 s | 2 s |
| `srv_timelimit` | the time the directory server itself may spend on a query (`LDAP_OPT_TIMELIMIT`) | 20 s | 3 s |
| `res_timeout` | the wait for a whole LDAP query to finish | 20 s | 5 s |
| `pool { retry_delay }` | after a failed attempt to open a connection, how long no new one is tried | 30 s in the stock file | 5 s |

The defaults are the ones the comments in the file name; the sample file itself sets shorter values
for the first three. The rule of thumb that follows from Part 3: every one of these must be well under
the device's RADIUS timeout. If radius1 is still waiting for ldap1 when r1's 3 seconds run out, r1 has
already moved on to radius2, which then waits for the same slow ldap1.

</details>

<details class="deeper"><summary>Going deeper: proxies, realms and a dead home server</summary>

A RADIUS server can pass a request on instead of answering it. It is then a proxy, and the server it
forwards to is the home server (RFC 2865 §2.3). Proxies are how a request crosses organizations, and how
a small device can reach servers it can't talk to directly.

A proxy needs a way to match the answer to the request it forwarded. RFC 2865 gives it Proxy-State: a
forwarding server MAY add one to the request, and the home server MUST copy every Proxy-State, unchanged
and in order, into its answer (RFC 2865 §2, §5.33). Hold on to that rule: Part 4's attack uses
exactly this echo.

`aaa-office-radius-resilient` uses a proxy in its Task 4. sw1's 802.1X program, hostapd, speaks only UDP, so
a small FreeRADIUS on sw1 takes hostapd's requests on localhost and forwards them over RadSec. In
FreeRADIUS's `proxy.conf` that is three pieces: a `home_server` for each of radius1 and radius2, a
`home_server_pool` of `type = fail-over` holding both, and a `realm` that uses the pool. A realm is a name
for "where requests of this kind go"; often it is picked from the part of the user name after the `@`, and
the lab's proxy simply sends every request to its one realm.

The proxy has to decide when a home server is dead, and when it is back. The stock `proxy.conf` explains it
(FreeRADIUS 3.2.7): no answer within `response_window` (20 s in the stock file) makes the server a "zombie",
and if it answers nothing during the `zombie_period` (40 s) it is dead.

With `status_check = status-server` the proxy sends Status-Server from the start of the zombie period, every
`check_interval` (30 s), and marks the server alive when it answers (RFC 5997 §4.3). With
`status_check = none` it simply marks the server alive again after `revive_interval` (120 s) and hopes.

The file advises against that: with a 40-second zombie period and a 300-second revive interval, "about 10%
of the time, all authentications will fail".

</details>

A device that asks a dead server on every login wastes that wait every time. So clients can mark a
server as not responding and skip it for a while. RFC 2865 discouraged sending test logins to see
whether a server is alive (RFC 2865 §2.6). RFC 5997 later added Status-Server, a packet a server
answers only for itself, so a client can probe a server it stopped using and go back to it when it
answers again (RFC 5997 §2, §4.3).

Why a new packet, and not a test login with a dummy account? RFC 5997 lists what goes wrong with a test
Access-Request ([RFC 5997 §2.1](https://www.rfc-editor.org/rfc/rfc5997.html#section-2.1)).

- The server may treat it as a real login, or as a failed one, warn an administrator and deliberately delay
  its Access-Reject, so the client can't tell a slow server from a cautious one.
- The dummy account is a real user on the server, which an attacker might use unless the policy is designed
  carefully.

The Status-Server code itself was already reserved in RFC 2865 §3, as experimental, with no details; RFC
5997 filled them in, and requires a Message-Authenticator on every Status-Server so that it can't be spoofed
(RFC 5997 §1.1, §2).

```quiz
question: "radius1 is stopped. r1's file lists radius1 then radius2, each with a 3-second timeout. bob types a wrong password. What happens?"
choices:
  - text: "After about 3 seconds radius2 answers Access-Reject, and bob is refused"
    correct: true
    why: "r1 waits out radius1's timeout, then asks radius2; a reject is an answer, so it ends the attempt."
  - text: "r1 refuses bob at once, because radius1 is down"
    why: "A silent server is skipped after its timeout; it doesn't decide anything."
  - text: "r1 lets bob in with a local password, because a server is down"
    why: "radius2 answered. Local accounts, if used at all, are for when no server answers (Part 7)."
```

```quiz
question: "ldap1 is down, radius1 and radius2 are up and answer Access-Reject for everyone. r1's PAM line is [success=done authinfo_unavail=ignore default=die]. Can the on-call engineer get in with r1's local emergency password?"
choices:
  - text: "No: a reject is an answer, so default=die refuses the login before the local line is tried"
    correct: true
    why: "Only authinfo_unavail, no RADIUS server answering at all, moves PAM on to the local password. Making the servers silent on a directory failure, or giving them a second directory server, changes that."
  - text: "Yes: the directory is down, so r1 falls back to local accounts"
    why: "r1 can't see the directory. It sees two RADIUS servers that answered, and their answer was no."
  - text: "Yes, but only after both RADIUS servers time out"
    why: "They don't time out: each answers with a reject, about a second after the request in aaa-office-radius-resilient, well inside r1's 3-second timeout."
```

## Part 4 — Protecting the RADIUS path

`services-reading-management-plane` showed the weak spot: RADIUS over the User Datagram Protocol (UDP)
protects its packets with Message Digest 5 (MD5) and the shared secret (RFC 2865 §3). Only the password
is hidden. In 2024, BlastRADIUS (CVE-2024-3596 in the Common Vulnerabilities and Exposures list) showed
that someone on the path can turn an Access-Reject into a forged Access-Accept, using an MD5 collision,
without learning the secret (blastradius.fail). This Part is about the two fixes.

**Why RADIUS protects so little.** The threat RFC 2865 names among its key features is someone "snooping on
an unsecure network" who could read a user's password. So it hides the password, and authenticates the
transactions with a shared secret that "is never sent over the network" ([RFC 2865
§1](https://www.rfc-editor.org/rfc/rfc2865.html#section-1)). Its own security section is less sure: the
password-hiding method "has not been subjected to significant amounts of cryptanalysis", and some in the
Internet Engineering Task Force (IETF) community were concerned it might not protect passwords well enough
(§8).

Message-Authenticator is introduced in RFC 2869 (June 2000), which says it adds the attribute for EAP
support ([RFC 2869 §2.3](https://www.rfc-editor.org/rfc/rfc2869.html#section-2.3)); it fills a narrower gap. A request with
a User-Password proves which device sent it, through the way the secret hides the password; a
challenge-handshake or EAP request has no User-Password, so Message-Authenticator signs those instead
([RFC 2869 §7.1](https://www.rfc-editor.org/rfc/rfc2869.html#section-7.1)). A plain password login was never
required to carry one, and logins without EAP are the ones BlastRADIUS attacks (blastradius.fail).

**Why a quick hash swap is not a fix.** Simply replacing MD5 with a stronger hash is not a short-term fix.
The researchers who described the attack say that RADIUS "does not provide for any cryptographic agility",
so such a change would be incompatible with all existing implementations
([blastradius.fail](https://www.blastradius.fail/)). The gap had been known since 2006 (see the fold on where RadSec
and the BlastRADIUS fixes came from, at the end of this Part).

**The quick fix: Message-Authenticator everywhere.** Message-Authenticator, attribute 80, is a
Hash-based Message Authentication Code (HMAC) with MD5 over the whole packet, keyed with the shared
secret (RFC 3579 §3.2). The BlastRADIUS write-up's short-term fix is for clients and servers to always
send and require it, in every request and every response, as the first attribute in an Accept or Reject
(blastradius.fail). Who checks it matters, because each side stops a different step of the attack:

- **The server, on requests.** The attack starts by changing the client's Access-Request: the attacker
  adds Proxy-State attributes to it. A valid Message-Authenticator can't be recomputed without the
  secret, so a server that requires one drops the changed request, and there is no Reject to turn into
  an Accept. FreeRADIUS's `require_message_authenticator = yes` does this; `limit_proxy_state = yes` is
  the weaker form for clients that can't sign yet: a request without the attribute is accepted only if
  it carries no Proxy-State (FreeRADIUS 3.2.7, `radiusd.conf`). FreeRADIUS notes that upgrading alone
  doesn't turn either one on (FreeRADIUS security advisories).
- **The client, on responses.** A client that requires a valid Message-Authenticator in every answer
  drops a forged Accept that lacks one. The write-up says a client that doesn't require it is vulnerable
  (blastradius.fail). pam_radius 3.0.0 has this as its own `require_message_authenticator` option, which
  discards an Accept, Challenge or Reject without the attribute (pam_radius `USAGE`).

In `aaa-office-radius-resilient`, radius1 and radius2 require a Message-Authenticator in every request
from r1 and sw1. pam_radius signs every Access-Request it sends with one (pam_radius source), so r1 keeps
working.

**The lasting fix: RadSec.** RADIUS over TLS (RFC 6614), called RadSec, carries the whole RADIUS packet
inside a TLS connection over the Transmission Control Protocol (TCP), on port 2083, using the TCP
transport of RFC 6613 (RFC 6614 §2.1, §2.3). Now the user name, the attributes and the answer are all
encrypted, and nobody on the path can change them. RFC 6614 requires a ciphersuite with confidentiality,
not integrity alone (RFC 6614 §2.3, §6).

Why certificates? A shared secret can't prove who is on the other end of a TLS connection. RFC 6614
requires both sides to authenticate each other, with X.509 certificates as the mandatory method (RFC 6614
§2.3). The old MD5 steps still run inside, with the secret fixed to the word `radsec`, because TLS now
does the protecting (RFC 6614 §2.3, §3.4). In the lab, sw1 gets a client certificate from the office
Certificate Authority (CA), and radius1 and radius2 require it.

RadSec was designed for roaming. The introduction of RFC 6614 names the problem: RADIUS crosses
administrative domains and "potentially hostile networks", as in the worldwide eduroam network. A peer known
only by its IP address and shared secret forces long proxy chains, each hop a point of failure that can read
what it forwards; certificates let a server check who it talks to by issuer and other properties instead
(RFC 6614 §1).

Why keep MD5 inside TLS at all? The working group saw TLS as a simple "wrapper" and wanted to make
essentially no changes to how RADIUS packets are encoded, authenticated and validated. RFC 9765's author,
who took part in that decision, now calls it "likely wrong": the MD5 adds no security over TLS, and it
keeps RADIUS out of systems that forbid digests with known weaknesses, as Federal Information Processing
Standard (FIPS) 140 does
([RFC 9765 §1](https://www.rfc-editor.org/rfc/rfc9765.html#section-1)).

```show
title: "Three ways to carry one Access-Request"
text: "Step through what someone on the path between sw1 and radius1 can read or forge in each case."
simplifies: "Three cases from the RFCs and the BlastRADIUS write-up; RADIUS over DTLS and proxies are left out (see the folds below)."
scene:
  type: table
  from: "RFC 2865, RFC 3579, RFC 6614, blastradius.fail; sw1 and radius1 in aaa-office-radius-resilient"
tables:
  paths:
    columns: [transport, "user name", "forged Accept", protected by]
    rows: []
simulate:
  - caption: "Plain RADIUS over UDP: only the password is hidden. With BlastRADIUS, a reply can be forged."
    tables: {paths: {set: [[UDP, readable, possible, "MD5 + secret"]]}}
    mark: {paths: {UDP: bad}}
  - caption: "UDP with Message-Authenticator required: the server drops a request the attacker changed, and a client that requires it drops an answer without a valid one. The user name is still readable."
    tables: {paths: {set: [["UDP + Msg-Auth", readable, "stopped by the checks", "HMAC-MD5 + secret"]]}}
    mark: {paths: {"UDP + Msg-Auth": warn}}
  - caption: "RadSec: the whole packet travels inside TLS on TCP 2083, between two sides that checked each other's certificates."
    tables: {paths: {set: [[RadSec, encrypted, "not possible", "TLS + certificates"]]}}
    mark: {paths: {RadSec: ok}}
  - caption: "Outcome: Message-Authenticator, checked by the server on requests and by the client on answers, stops the forgery; RadSec also hides everything and proves who each side is."
```

<details class="deeper"><summary>Going deeper: how BlastRADIUS forges an Accept without the secret</summary>

Recall the Response Authenticator from Part 1: `MD5(Code + ID + Length + RequestAuth + Attributes +
Secret)`, with the secret at the very end (RFC 2865 §3). The client checks an answer by computing the
same hash. The attacker can't compute it, because it doesn't know the secret. It doesn't need to.

MD5 reads its input in blocks, from the front. A chosen-prefix collision is two different beginnings P1
and P2, plus two blocks of "gibberish" G1 and G2 the attacker computes, such that `MD5(P1 + G1) =
MD5(P2 + G2)`. Because of MD5's step-by-step structure, the two stay equal when the same ending is added
to both, whatever that ending is (blastradius.fail, attack details). Here the ending is the secret.

The steps, from the researchers' write-up (blastradius.fail):

1. The attacker, on the path, sees the client's Access-Request. From its Identifier and Request
   Authenticator it can predict the server's Access-Reject byte by byte, and write the Access-Accept it
   wants: those are P1 and P2.
2. It computes the collision for those two beginnings. In the proof of concept that took 3 to 6
   minutes, longer than the usual client timeouts, which they expect better hardware to shorten.
3. It sends the server the request with the Reject's gibberish added as Proxy-State attributes. The
   server must echo Proxy-State unchanged (RFC 2865 §5.33), so the gibberish lands in its Reject.
4. The Reject's Response Authenticator, computed by the server with the real secret, is also right for
   the attacker's Accept. The attacker swaps one for the other.

The attacker never learns a password or the secret. Now the defenses read clearly. A server that
requires Message-Authenticator in requests drops step 3. A Message-Authenticator first in the Reject
spoils step 1: it is an HMAC keyed with the secret, so the attacker can no longer predict the Reject's
beginning, which is why the write-up asks for it as the first attribute. And a client that requires it
in answers drops a forged Accept without a valid one. The write-up also lists what does not help:
MFA, shorter timeouts, and random shared secrets among them.

EAP logins were already safer: RFC 3579 requires a Message-Authenticator in any Access-Request,
Accept, Reject or Challenge that carries an EAP-Message, and says a server or client MUST silently
discard a packet whose Message-Authenticator doesn't match (RFC 3579 §3.2). So the write-up counts EAP
methods as protected (blastradius.fail).

</details>

<details class="deeper"><summary>Going deeper: what radius1 logged before the flags were set</summary>

FreeRADIUS 3.2 ships both settings at `auto` (FreeRADIUS 3.2.7, `radiusd.conf`). With `auto`, the server
looks at the first packet from each client and decides:

- For `limit_proxy_state`: a first request with Proxy-State but no Message-Authenticator switches it off for
  that client; anything else switches it on.
- For `require_message_authenticator`: a first request with the attribute but no EAP-Message switches it on.

If the request carries EAP too, as every 802.1X request does, the server can't tell an updated client from
an old one, because the older RFCs already required the attribute with EAP, so it leaves the flag at `auto`.
The choice is not saved: after a restart it is made again.

That is what radius1 wrote about sw1 in `aaa-office-radius-directory`, before the lab turned the stronger
setting on (from the lab's capture, trimmed):

```text
Error: BlastRADIUS check: Received packet without Proxy-State.
Error: Setting "limit_proxy_state = true" for client sw1
Error: The packet contains Message-Authenticator.
Error: Please set "require_message_authenticator = true" for client sw1
```

In this lab only one of the two settings was at auto for sw1. Its entry in clients.conf already turns the
stronger setting off with an explicit no, so the server made no guess about that one. With it off, the
server still checks limit_proxy_state, which sw1 left at the auto default (FreeRADIUS 3.2.7, listen.c).
sw1's first request carried no Proxy-State, so the server turned `limit_proxy_state` on for sw1. The request
also carried a Message-Authenticator, so the server asks you to make the stronger setting permanent, which
`aaa-office-radius-resilient` does. The lesson for an audit: a server at `auto` protects you only as far as
its guess, and only until the next restart. Set the flags explicitly.

</details>

There is a newer step. RFC 9765, published in April 2025 as an Experimental RFC, defines RADIUS/1.1:
over TLS, the two sides agree with Application-Layer Protocol Negotiation (ALPN) to drop the shared
secret and the MD5 steps entirely, and it requires TLS 1.3 or later (RFC 9765). The lab uses RadSec as
RFC 6614 defines it.

<details class="deeper"><summary>Going deeper: RadSec, RADIUS over DTLS and RADIUS/1.1 side by side</summary>

Three RFCs put RADIUS inside a secure channel. All three are Experimental. The RADIUS Extensions working
group planned for that: RFC 6421 says it adopted a two-phase process in which crypto-agility solutions are
first published as Experimental, and only later chosen for the Standards Track, on deployment experience and
evidence of interoperable implementations ([RFC 6421
§1.3](https://www.rfc-editor.org/rfc/rfc6421.html#section-1.3)).

RadSec and RADIUS/DTLS each assess themselves against those requirements (RFC 6614 Appendix C, RFC 7360
§10.1), and each calls itself one of several approaches to RADIUS's cryptographic weaknesses. Their own
document-status sections name what is still open: how to verify certificates, how peers manage keys, and,
for RadSec, head-of-line blocking (RFC 6614 §1.3, RFC 7360 §1.3).

| | RADIUS/TLS (RadSec) | RADIUS/DTLS | RADIUS/1.1 |
|---|---|---|---|
| RFC | 6614 (May 2012), on the TCP transport of RFC 6613 | 7360 (September 2014) | 9765 (April 2025) |
| Carried over | TCP, port 2083 | UDP, port 2083 | TLS or DTLS, the same ports |
| Shared secret | fixed to `radsec` | fixed to `radius/dtls` | none at all |
| MD5 steps | still run, with the fixed secret | still run, with the fixed secret | removed |
| TLS version | support for 1.1 or later (§2.3) | DTLS, per RFC 7360 | 1.3 or later |

**Why DTLS as well as TLS?** Datagram TLS (DTLS) is TLS adapted to UDP. RFC 7360 says it avoids TCP's
head-of-line blocking: over TCP, one lost segment holds up every RADIUS packet behind it on the
connection, while over DTLS each packet stands alone (RFC 7360 §1.3). It also keeps RADIUS's UDP
design, so a device's existing retransmission logic still applies.

**TCP changes the timers.** Over TCP the transport already retransmits, so RFC 6613 says a RADIUS
client MUST NOT resend a request on the same connection, nor on another connection to the same server
while the first is healthy (RFC 6613 §2.6.1). It also makes Status-Server the required watchdog that
tells a live connection from a dead one (RFC 6613 §2.6). That is why a RadSec proxy's dead-server
detection, from the Part 3 fold, matters more than any retransmission count.

**What RADIUS/1.1 removes.** The two sides offer the ALPN name `radius/1.1` in the TLS handshake. If both
agree, the shared secret is gone, the Request and Response Authenticators are no longer used,
Message-Authenticator is not sent, and User-Password travels as it is, protected by TLS alone. The
one-byte Identifier is replaced by a four-byte Token that matches answers to requests (RFC 9765). Without
MD5 in the protocol at all, there is nothing left for an MD5 collision to attack.

</details>

<details class="deeper"><summary>Going deeper: Diameter, the IETF's answer to RADIUS's limits</summary>

The IETF also designed a new AAA protocol: Diameter, first published as RFC 3588 in September
2003 and today RFC 6733 (October 2012). Its introduction lists what RADIUS lacks, each paired with
Diameter's answer ([RFC 6733 §1](https://www.rfc-editor.org/rfc/rfc6733.html#section-1)):

- **Failover** is undefined in RADIUS; Diameter adds application-layer acknowledgements and a failover
  state machine.
- **Security**: RADIUS requires authentication only on responses, and has no per-packet confidentiality; Diameter
  supports TLS over TCP and DTLS over the Stream Control Transmission Protocol (SCTP).
- **Reliable transport**: RADIUS over UDP leaves retransmission to each implementation, which in
  accounting "may translate directly into revenue loss"; Diameter runs over TCP or SCTP.
- **Server-initiated messages**, optional in RADIUS (RFC 5176), are mandatory in Diameter.
- **Capability negotiation and peer discovery**: RADIUS clients and servers can't learn each other's
  capabilities, and every peer and shared secret is configured by hand, which tempts people to reuse the
  secret; Diameter negotiates, and can find peers through the Domain Name System (DNS).

Diameter does not share a packet format with RADIUS; the RFC expects the two to meet through gateways
that speak both (§1). It runs on port 3868 over TCP or SCTP, and 5658 for TLS or DTLS (§2.1). This
module's devices speak RADIUS and TACACS+ only, so the labs don't use it.

</details>

<details class="deeper"><summary>Going deeper: where RadSec and the BlastRADIUS fixes came from</summary>

RadSec began as a product feature. It was first implemented as "RADSec" by Open Systems Consultants, of
Currumbin Waters, Australia, in their Radiator RADIUS server, and funding for the RFC came from a project
co-funded by the European Commission ([RFC 6614 §8](https://www.rfc-editor.org/rfc/rfc6614.html#section-8)).

RADIUS's lack of cryptographic agility was known long before BlastRADIUS: in 2006 the IETF's RADIUS
Extensions working group was asked to take on crypto-agility, and the proposal named the message digest and
the password-hiding function among the deficiencies to fix ([RFC 6421
§1.1](https://www.rfc-editor.org/rfc/rfc6421.html#section-1.1)).

The BlastRADIUS researchers are Sharon Goldberg, Miro Haller, Nadia Heninger, Mike Milano, Dan Shumow, Marc
Stevens and Adam Suhl. They described the attack in a 2024 paper, twenty years after "an MD5 hash collision
was first demonstrated in 2004" ([blastradius.fail](https://www.blastradius.fail/)).

</details>

```quiz
question: "radius1 requires a Message-Authenticator in every request from sw1. What can someone on the UDP path still do?"
choices:
  - text: "Read the user name and other attributes"
    correct: true
    why: "Message-Authenticator signs the packet but encrypts nothing; only RadSec hides the attributes."
  - text: "Forge an Access-Accept for a rejected login"
    why: "The attack must first get a changed request past radius1, and radius1 drops a request without a valid Message-Authenticator. That server check is the BlastRADIUS fix the lab turns on."
  - text: "Read the shared secret from the HMAC"
    why: "The secret is the HMAC's key; it never travels in the packet."
```

```quiz
question: "A vendor's RADIUS server can't be upgraded yet and never sends Message-Authenticator. Its clients are updated. Which setting on the clients would make them refuse every answer from it?"
choices:
  - text: "Requiring a Message-Authenticator in every response, as pam_radius's require_message_authenticator does"
    correct: true
    why: "The client then drops any Accept, Challenge or Reject without the attribute, which is every answer from that server. Update the server first, then turn the client check on."
  - text: "limit_proxy_state on the clients"
    why: "limit_proxy_state is a server setting about requests from clients that carry Proxy-State; it doesn't change what a client accepts."
  - text: "Nothing: Message-Authenticator is optional, so clients ignore it"
    why: "After BlastRADIUS, both FreeRADIUS and pam_radius have settings that require it; requiring it is the point of the fix."
```

## Part 5 — TACACS+: roles from the directory, every command recorded

TACACS+ asks the same questions with a different shape (`services-reading-management-plane` compares the
two). Here the point is the directory. In `aaa-office-tacacs`, tacacs1 runs tac_plus-ng, a TACACS+
server, with its LDAP back end `ldapmavis-mt` reading ldap1 over LDAPS. A profile per directory group
answers with a privilege level: 15 for netadmins, 1 for netviewers, and nothing for anyone else.

**Why TACACS+ is shaped the way it is.** RFC 8907 names the key element of the design: authentication,
authorization and accounting are separated, which "makes TACACS+ a suite of three protocols", and a
deployment may use any of them without the others. The separation is what makes it useful for device
administration, for authorizing and accounting each command in a session.

It runs over TCP "to ensure reliable delivery", and its authentication exchange may be of any length and
content, so new login methods fit ([RFC 8907 §1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)).
One consequence is easy to miss: the protocol makes no provision to tie an authorization request to the
authentication before it (§1).

dev1 runs SR Linux. Its documentation says that with `priv-lvl-authorization` on, the `priv-lvl` value
in the TACACS+ authorization reply maps to a role on the device, and a person may use roles with a level
equal to or lower than the one returned (Nokia SR Linux, Securing access). The lab's dev1 has two roles:
netadmin at level 15, which may write, and netviewer at level 1, which may only read.

TACACS+ can also authorize every command one by one: the device sends the command and its arguments
before running it, and the server says yes or no (RFC 8907 §8.2). That is per-command authorization.
dev1 uses the other kind, one decision per session: the role from the level decides what bob may do,
and dev1 itself refuses his configuration change.

Accounting works for every command. SR Linux can send a record when a command starts and when it
stops (Nokia SR Linux, Securing access). RFC 8907 goes further for devices that do command accounting:
they MUST send an accounting start for every command entered, however it was authorized, with the
command in the `cmd` argument (RFC 8907 §8.3). tacacs1 writes the records to its log: who, which device,
from where, what, and when.

```show
title: "bob on dev1: a role from the directory, and a record of what he typed"
text: "Step through bob's login and one command: tacacs1 asks ldap1, answers with a level, and records the command."
simplifies: "The TACACS+ authentication exchange is drawn as one message each way; the directory lookups behind it as one. Roles and levels are the lab's own."
scene:
  type: ladder
  from: "aaa-office-tacacs, the lab's checks and dev1 solution (SR Linux 25.10, tac_plus-ng)"
  parties: [{dev1: "dev1 (SR Linux)"}, {tacacs1: "tacacs1"}, {ldap1: "ldap1"}]
simulate:
  - caption: "bob logs in to dev1 over SSH. dev1 sends his name and password to tacacs1 on TCP 49."
    send:
      - {from: dev1, to: tacacs1, label: "authentication: bob"}
  - caption: "tacacs1 checks the password against ldap1 and finds bob in netviewers."
    send:
      - {from: tacacs1, to: ldap1, label: "bind as bob, read groups"}
      - {from: ldap1, to: tacacs1, label: "ok, netviewers", at: 0.8}
    mark: {tacacs1: "netviewers → 1"}
  - caption: "dev1 asks what bob may do. tacacs1's answer carries priv-lvl 1, and dev1 gives him the netviewer role."
    send:
      - {from: dev1, to: tacacs1, label: "authorization: bob"}
      - {from: tacacs1, to: dev1, label: "pass, priv-lvl=1", at: 0.8}
    mark: {dev1: "bob: netviewer"}
  - caption: "bob types show version. dev1 sends an accounting start, runs it, then sends a stop."
    send:
      - {from: dev1, to: tacacs1, label: "accounting start: show version"}
      - {from: dev1, to: tacacs1, label: "accounting stop: show version", at: 0.8}
  - caption: "Outcome: bob can look but not change. A set command from him is refused by his role, and his commands are on record at tacacs1."
```

```quiz
question: "bob is moved from netviewers to netadmins in ldap1. What changes on dev1, and when?"
choices:
  - text: "His next login gets priv-lvl 15 from tacacs1, so dev1 gives him the netadmin role"
    correct: true
    why: "tacacs1 reads his groups at each login and answers with the level; dev1 maps the level to a role."
  - text: "Nothing until someone adds him to the netadmin role on dev1"
    why: "dev1 has no people in its roles; the level from tacacs1 picks the role."
  - text: "Every command he types is now approved one by one by tacacs1"
    why: "That would be per-command authorization; dev1 uses one decision per session, from the level."
```

This is what the records look like. In `aaa-office-tacacs`, bob logs in to dev1 and types three things;
tacacs1's accounting log shows each one twice, at its start and at its stop (from the lab's capture,
trimmed to three commands):

```text
2026-12-24 10:57:34 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	show version
2026-12-24 10:57:35 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	show version
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	enter candidate
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	enter candidate
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	set / interface ethernet-1/1 description test
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	set / interface ethernet-1/1 description test
```

Read a line left to right: when, the device that sent it (dev1, 10.60.0.30), the person, how they came
in (`ssh`), where from (noc1, 10.60.0.20), start or stop, the service, and the command as typed. Note
the last one: bob, a netviewer, typed a `set`. dev1 answered him `No authorization to execute command`,
yet the start and the stop are both on record. Accounting records what was typed, not what was allowed,
and the stop alone doesn't say the command failed.

```quiz
question: "An auditor asks which commands bob typed on dev1 last Tuesday, including the ones his role refused. Where do you look, and why there?"
choices:
  - text: "tacacs1's accounting log: dev1 sends a record for every command entered, refused or not"
    correct: true
    why: "RFC 8907 §8.3 asks for a record for every command entered, however it was authorized, and the lab's log shows bob's refused set command too."
  - text: "ldap1's log: the directory decides what bob may do"
    why: "ldap1 only answers who bob is and which groups he is in, once per login. It never sees his commands."
  - text: "tacacs1's authorization log: every command is authorized by tacacs1"
    why: "dev1 uses one decision per session, so tacacs1 sees one authorization per login, not one per command."
```

<details class="deeper"><summary>Going deeper: TACACS+ obfuscation, and TACACS+ over TLS</summary>

The body of a TACACS+ packet is hidden with the shared secret: an MD5-based pad is XORed over it (RFC 8907
§4.5). The RFC is careful with the word. The original draft called this encryption, but "the algorithm
would not meet modern standards", so RFC 8907 calls it obfuscation (RFC 8907 §4.5). The packet header,
with the session number and the packet type, is never hidden.

The security section spells out what that means: an attacker with access to the stream "should be
assumed to be able to read and modify all TACACS+ packets", for example to change accounting records so
that they can't be trusted for an audit. The obfuscation is open to brute-force, known-plaintext and
chosen-plaintext attacks, and has no forward secrecy
([RFC 8907 §10.1](https://www.rfc-editor.org/rfc/rfc8907.html#section-10.1)). Hence the rule administrators
MUST follow: never rely on the obfuscation, and run TACACS+ only over a network that is separated from
other traffic and ensures privacy and integrity (§10.5).

RFC 9887, published in December 2025 on the Standards Track, carries TACACS+ inside TLS 1.3. It has its
own port, TCP 300, and keeps 49 for plain TACACS+. Inside TLS the old obfuscation MUST NOT be used: the
client sets the flag that says the body is not obfuscated, and TLS does the protecting (RFC 9887). It is
the same move RadSec made for RADIUS: stop patching MD5, and put the whole conversation in a channel
built for the job.

</details>

<details class="deeper"><summary>Going deeper: RADIUS accounting, the record of who was where</summary>

RADIUS has accounting too, in its own RFC and on its own port: Accounting-Request (Code 4) and
Accounting-Response (Code 5), on UDP 1813 (RFC 2866 §1, §4). The NAS sends a record, and the server MUST
answer only if it has stored the record; if it couldn't, it MUST NOT answer, so the NAS keeps resending
(RFC 2866 §4.1). Each record says what happened in Acct-Status-Type (RFC 2866 §5.1):

| Value | Name | Sent when |
|---|---|---|
| 1 | Start | a session begins: a person logs in, a port is authorized |
| 2 | Stop | the session ends; it can carry the duration and byte counts (RFC 2866 §5.3, §5.7) |
| 3 | Interim-Update | during a long session, every Acct-Interim-Interval seconds (RFC 2869 §2.1) |
| 7 | Accounting-On | the NAS marks the start of its accounting, for example when it boots |

Acct-Session-Id ties the start and the stop of one session together, and every record must name the
NAS, by NAS-IP-Address or NAS-Identifier (RFC 2866 §4.1). A record never carries a password: User-Password
is not allowed in an Accounting-Request (RFC 2866 §4.1).

Why must the server stay silent when it can't store a record? RFC 2866 doesn't say why, but it pairs the
rule with another: it recommends that the client keep sending an Accounting-Request, with some backoff,
until it is acknowledged, or send it to another server
([RFC 2866 §2](https://www.rfc-editor.org/rfc/rfc2866.html#section-2)). Read together, an Accounting-Response is a
receipt, so a server that answered without storing would stop the client from ever sending the record again. The record also carries how
long the client has been trying, in Acct-Delay-Time, so the server can work out roughly when the event
really happened (RFC 2866 §5.2).

One more historical detail: early deployments used UDP ports 1645 for authentication and
1646 for accounting, which clashed with other assigned services; the official ports are 1812 and 1813
(RFC 2865 §3, RFC 2866 §3). A device and a server that disagree on which pair to use simply never hear
each other.

In this module r1 already sends it. Its PAM stack ends with `session optional pam_radius_auth.so`, and
pam_radius sends an accounting Start when an SSH session opens and a Stop when it closes (pam_radius
source, `pam_sm_open_session` and `pam_sm_close_session`). A desk switch can do the same for its ports.
`aaa-office-accounting` turns it on for sw1 and reads the records to answer the question an incident
always asks: who was on which port, and when.

A record of the past is half the job. When a person's group changes, their open session keeps the old VLAN
until the next login: on sw1, hostapd re-authenticates a port every `eap_reauth_period`, 3600 seconds. To
act before then, the server sends the NAS a request on UDP 3799 (RFC 5176 §2.1, §2.3): a Disconnect-Request
ends the session, so the next login gets the new VLAN, and a CoA-Request changes the session in place, as
`security-access-control-radius-policy` showed.

</details>

## Part 6 — A second factor for device logins

**The plain idea.** A password can be stolen or guessed. Multi-Factor Authentication (MFA) asks for a
second kind of proof, such as a code from a device the person carries. The National Institute of
Standards and Technology (NIST) asks for it on privileged accounts in its control catalog (NIST SP
800-53 rev. 5, IA-2(1)), and an administrator login to a router is such an account.

RADIUS has had a place for this since RFC 2865. When the server wants one more answer before deciding,
it replies with an **Access-Challenge** (Code 11). It may carry a Reply-Message, text to show the person,
and a State value. The device asks the person, then sends a new Access-Request with the answer in place
of the password, and the same State, unmodified (RFC 2865 §4.4, §5.24). State is how the server knows
that this new request continues the earlier one: the password was already checked, and now it waits
for the code. A device that can't handle a challenge must treat it as a reject (RFC 2865 §4.4).

The challenge was there from the start for the second factors of the dial-up era. RFC 2865 describes
users "equipped with special devices such as smart cards or software" that compute the answer to an
unpredictable number the server shows them; someone without the device "can only guess at the response"
([RFC 2865 §2.1](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.1)). Its own example has the server
send "Challenge 12345678, enter your response at the prompt". Today's six-digit app codes need no number
shown, but they can ride on the same exchange, as the card below draws it.

You have already met Access-Challenge without a second factor. Every 802.1X login in this module is a
chain of them: the server sends each EAP step inside an Access-Challenge, and sw1 answers each with a
new Access-Request (RFC 3579 §2.1). A challenge just means "not decided yet; here is my next question".

```show
title: "A code after the password: Access-Challenge"
text: "Step through a login with a second factor, as RFC 2865 describes the exchange."
simplifies: "The exchange as the RFC defines it; the labs don't build this separate prompt (aaa-office-eap-tls has the code typed right after the password), and the code and prompt text are placeholders."
scene:
  type: ladder
  from: "RFC 2865 §4.4 (message names and order); not a lab run"
  parties: [{person: "the person"}, {r1: "device"}, {aaa: "RADIUS server"}]
simulate:
  - caption: "The person types a user name and password. The device sends them in an Access-Request."
    send:
      - {from: person, to: r1, label: "name, password"}
      - {from: r1, to: aaa, label: "Access-Request", at: 0.8}
  - caption: "The password is right, but the server wants more. It answers Access-Challenge, with a prompt (Reply-Message) and a State value."
    send:
      - {from: aaa, to: r1, label: "Access-Challenge: State, prompt"}
  - caption: "The device shows the prompt and the person types the code from their device."
    send:
      - {from: r1, to: person, label: "prompt"}
      - {from: person, to: r1, label: "code", at: 0.8}
  - caption: "The device sends a new Access-Request: the code where the password was, and the same State."
    send:
      - {from: r1, to: aaa, label: "Access-Request: code, State"}
  - caption: "Outcome: the server checks the code and answers Access-Accept. A stolen password alone is no longer enough."
    send:
      - {from: aaa, to: r1, label: "Access-Accept"}
```

<details class="deeper"><summary>Going deeper: building a code check with the tools in this module</summary>

The pieces exist in the software the labs use. The EAP-TLS lab's Part 4 builds one form of it: alice types
her code straight after her password, in the same field. No lab builds the separate prompt that
Access-Challenge gives.

**The server.** FreeRADIUS 3.2.7 ships a `totp` module for Time-based One-Time Passwords (TOTP), the
six-digit codes of authenticator apps (RFC 6238). Its stock file says it can only be used in the
`authenticate` section; it reads the person's secret from `control:TOTP-Secret` and the code they typed from
`request:TOTP-Password`, and returns `ok` or `fail` (FreeRADIUS 3.2.7, `mods-available/totp`). The secret
could be one more attribute in the person's directory entry, read like their groups; the EAP-TLS lab keeps
it in a small file on the RADIUS server. RFC 6238 recommends a time step of 30 seconds (RFC 6238 §5.2). The
lab's settings also accept the code of the step before, so there a code can work for up to 60 seconds.

**Why 30 seconds.** RFC 6238 calls the default "a balance between security and usability". A longer step
gives anyone who sees a code longer to use it, and makes a person wait longer for the next code after a
login. A wider acceptance window has the same cost, so the RFC recommends allowing at most one step of
network delay ([RFC 6238 §5.2](https://www.rfc-editor.org/rfc/rfc6238.html#section-5.2)).

**Where the algorithm came from.** TOTP, RFC 6238 of May 2011, extends the counter-based HMAC-based One-Time Password (HOTP) of
RFC 4226 with the time as its moving factor; who wrote both, and why, is in `sso-primer`, Part 8's fold "Going deeper: where
one-time codes and WebAuthn came from".

**The device.** pam_radius answers challenges itself: for every Access-Challenge it gets, it shows the
challenge message, asks the person for the response and sends it back (pam_radius source and `USAGE`).
Three options shape that. `prompt=` sets the text of the first prompt; the `USAGE` file suggests
`prompt=TokenCode` with hardware tokens, so the person isn't shown the same prompt twice.
`max_challenge=` caps how many challenges a server may send, a workaround for broken servers that is
off by default. `prompt_attribute` makes pam_radius honor the Prompt attribute of RFC 2869, which tells
the device whether to echo what the person types (RFC 2869 §5.10).

**What to keep out.** The stock `totp` file warns against generating the QR code that carries the
secret with Google's chart service, because "doing this will give the secret to Google!", and suggests a
local tool instead (FreeRADIUS 3.2.7, `mods-available/totp`).

</details>

What a second factor does **not** do matters as much:

- **A stolen session.** It checks the person at login. Once an SSH session is open, the code isn't
  asked again.
- **A compromised AAA server.** The server decides who gets in. Whoever controls it controls the
  answer, code or no code.
- **A forged reply on the path.** The BlastRADIUS write-up lists MFA among the measures that do not stop
  the attack, because the forged Accept never needs the code (blastradius.fail). Message-Authenticator
  and RadSec from Part 4 do.
- **The break-glass account.** A local account on the device never passes through the RADIUS server, so
  the server's second factor doesn't apply to it. Part 7 deals with that account differently.

```quiz
question: "Harbor adds a one-time code to every RADIUS login on r1. Which risk does that NOT reduce?"
choices:
  - text: "Someone on the path forging an Access-Accept with BlastRADIUS"
    correct: true
    why: "The forged reply doesn't need the code; requiring Message-Authenticator or moving to RadSec does stop it."
  - text: "An engineer's password found in a leaked list"
    why: "That is what the code is for: the password alone no longer gets in."
  - text: "Someone guessing a weak password"
    why: "A right guess still needs the code, so this risk goes down."
```

```quiz
question: "After an Access-Challenge, r1 sends a new Access-Request with the person's code. How does the server know it belongs to the login whose password it already checked?"
choices:
  - text: "r1 copies the State value from the challenge, unchanged, into the new request"
    correct: true
    why: "RFC 2865 §5.24: the client MUST send State back unmodified. The server ties it to the half-finished login."
  - text: "r1 sends the password again with the code"
    why: "The new request carries the answer in place of the password; the State says which login it continues."
  - text: "The server matches it by r1's IP address"
    why: "Many logins can come from one device at once; the address can't tell them apart."
```

## Part 7 — Break glass: when no server answers

**The plain idea.** Think of the fire extinguisher behind glass. You never use it on a normal day,
everyone sees when it has been used, and it is refilled at once. A break-glass account is the same for
a device: one local account that gets in when every AAA server is unreachable.

NIST's catalog names them in its guidance on account management: "local logon accounts used for
special tasks or when network resources are unavailable (may also be known as accounts of last
resort)". It keeps them apart from emergency and temporary accounts, which are created for a short time
and removed after (NIST SP 800-53 rev. 5, AC-2 discussion and AC-2(2)). A break-glass account on a
router is the first kind: it lives on the device for years, and waits. The design in
`aaa-office-break-glass` has four parts:

- **One account you use, and the factory ones closed.** dev1 gets one local account, `emergency`, with a
  long password kept offline. SR Linux ships with two local users of its own, both with the same
  documented default password: `admin`, the CLI user, and `linuxadmin`, a Linux user that may use
  `sudo` to root. Nokia recommends changing both as soon as possible (Nokia SR Linux 25.10, Securing
  access). In the configuration tree they are `admin-user` and `linuxadmin-user`, as
  `baseline-network-devices` showed. A factory password left on either is a second break-glass
  account that anyone with the manual can use.
- **Only when no server answers.** SR Linux moves to the next method in its list when no server in the
  group answers (Nokia SR Linux, Securing access). For RADIUS, the same guide says a rejected login is
  passed on to the next method too. So the lab sets dev1 to stop at a reject, and a "no" from tacacs1
  never falls through to the local account.
- **Logged and alerted.** dev1 sends its logs to noc1, and every line that names the emergency account
  raises an alert.
- **Changed after use.** Once the password has been typed in an emergency, it is no longer a secret
  kept offline, so it is changed.

```show
title: "Who gets in to dev1, with tacacs1 up and with it stopped"
text: "Step through the two logins the lab tries, first with tacacs1 answering, then with it stopped."
simplifies: "The two logins of the lab's Runs view; timings and the syslog line are left out."
scene:
  type: table
  from: "aaa-office-break-glass, the lab's checks and Runs view (SR Linux 25.10, tac_plus-ng)"
tables:
  logins:
    columns: [case, alice, emergency, why]
    rows: []
simulate:
  - caption: "tacacs1 is up. alice is in the directory, so tacacs1 accepts her. emergency is not, so tacacs1 rejects it, and the reject ends the attempt."
    tables: {logins: {set: [[tacacs1 up, logged in, refused, "tacacs1 answered"]]}}
    mark: {logins: {tacacs1 up: ok}}
  - caption: "tacacs1 is stopped. No server answers dev1, so it moves on to its local accounts."
    tables: {logins: {set: [[tacacs1 stopped, refused, logged in, "no server answered"]]}}
    mark: {logins: {tacacs1 stopped: warn}}
  - caption: "Outcome: the emergency account works only in the outage, and noc1 raises an alert either way, for the attempt and for the login."
```

Notice what this costs: during the outage alice can't log in, but the person with the sealed password
can. That is the trade the design makes on purpose.

r1 has such an account too, `emergency`, behind the `authinfo_unavail=ignore` line from Part 3. It gets its
turn only after both RADIUS servers stay silent, at least 6 seconds with r1's file, and never when they
answer with rejects, as they do by default when the directory behind them is down. It needs the same four
parts as dev1's.

```quiz
question: "Why should dev1 try its local account only when no TACACS+ server answers, not also when tacacs1 says no?"
choices:
  - text: "Otherwise a person the directory refused could try again with a local password"
    correct: true
    why: "A reject is a decision; falling through after it would let a local account undo what the directory decided."
  - text: "Local logins are slower than TACACS+"
    why: "Speed isn't the reason; local logins don't even wait for a server."
  - text: "SR Linux can't log a local login"
    why: "It can; in the lab every emergency login is sent to noc1 and raises an alert."
```

## What you'll do next

The labs of this module put each part of this lesson on one topology: r1 (FRR with pam_radius), sw1
(a desk switch with hostapd for 802.1X) and pc1, dev1 (SR Linux), radius1 and radius2 (FreeRADIUS),
tacacs1 (tac_plus-ng), ldap1 (OpenLDAP) and noc1 (where you log in from, and where alerts land).

- `aaa-office-radius-directory`: no users file; LDAPS, binds, groups to levels and VLANs (Parts 1, 2).
- `aaa-office-radius-resilient`: radius2, failover timing, a directory outage, Message-Authenticator, RadSec
  (Parts 3, 4).
- `aaa-office-tacacs`: tac_plus-ng from the directory, roles on dev1, command accounting (Part 5).
- `aaa-office-break-glass`: one local account, only when no server answers, with an alert (Part 7).
- `aaa-office-accounting`: RADIUS accounting from sw1, who was on which port when, and ending a session at
  once (the accounting fold in Part 5).
- `aaa-office-eap-tls`: desk-port logins with a certificate instead of a password, with the groups still
  read from the directory, and a revoked certificate refused (Part 2's other answer); then a one-time code
  for router logins (Part 6).
- `aaa-troubleshooting`: tickets on the same office.

```show
title: "Which lab takes which question"
text: "Step through the module's labs and the question from this lesson each one answers on the office topology."
simplifies: "One line per lab; each lab's Parts and checks are in its own workbook."
scene:
  type: table
  from: "labs/id-aaa: the office series and the troubleshooting lab"
tables:
  labs:
    columns: [lab, "the question", "lesson Part"]
    rows: []
simulate:
  - caption: "First the chain itself: radius1 reads ldap1, and a group becomes a level on r1 and a VLAN on sw1."
    tables: {labs: {set: [[aaa-office-radius-directory, "group to attribute", "1, 2"]]}}
  - caption: "Then what breaks it: radius1 stopped, ldap1 gone, a forged answer on the path."
    tables: {labs: {set: [[aaa-office-radius-resilient, "failures, forged answers", "3, 4"]]}}
  - caption: "TACACS+ on dev1: a role per session, a record per command."
    tables: {labs: {set: [[aaa-office-tacacs, "roles and command records", "5"]]}}
  - caption: "No server at all: the one local account, and the alert it raises."
    tables: {labs: {set: [[aaa-office-break-glass, "when nothing answers", "7"]]}}
  - caption: "The record: which session, on which port, from when to when."
    tables: {labs: {set: [[aaa-office-accounting, "who was where, when", "5"]]}}
  - caption: "Last, a desk login with a certificate instead of a password, and the directory only for groups; then a one-time code after the password on r1."
    tables: {labs: {set: [[aaa-office-eap-tls, "certificates, one-time codes", "2, 6"]]}}
  - caption: "Outcome: the troubleshooting lab breaks the same office, and you find where the chain broke."
    tables: {labs: {set: [[aaa-troubleshooting, "where the chain broke", "all"]]}}
```

## Summary

- An AAA server is a translator. The directory knows people and groups, a device knows attributes, and the
  server turns one into the other: a group becomes a privilege level, a VLAN or a role.
- When every AAA server reads the directory and keeps no users of its own, one change in the directory
  changes every network login.
- A directory bind needs the password itself, so it works with PAP, or with EAP-TTLS and PAP inside the
  tunnel. MS-CHAP sends only a proof, which OpenLDAP normally can't check; a domain controller can.
- Failover is the client's job. It waits its timeout for each silent server before it asks the next one, and
  the first answer, accept or reject, ends the attempt.
- A second RADIUS server doesn't help when the directory behind both is down. By default FreeRADIUS then
  answers with a reject, and a reject keeps the local emergency account from getting its turn.
- BlastRADIUS turns a reject into a forged accept without the shared secret. A server that requires a
  Message-Authenticator in requests, and a client that requires one in answers, each stop a different step;
  RadSec puts the whole packet inside TLS.
- TACACS+ separates authentication, authorization and accounting. dev1 takes one role per session from the
  privilege level, and its accounting records every command typed, refused or not.
- A second factor protects against a stolen password, not against an open session, a compromised server or a
  forged reply. A break-glass account is for the day no server answers: one account, alerted on every use
  and changed afterward.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network Access Server (NAS) | RADIUS's name for the AAA client, the device that asks | Concepts for this lesson |
| Reply attribute | a value in the server's answer that tells the device what to do, such as a privilege level or a VLAN | Part 1 — The AAA server as a translator |
| Management-Privilege-Level | RADIUS attribute 136, a number for how much a person may do on the device; the device decides what each number means | Part 1 — The AAA server as a translator |
| Bind as the user | logging in to the directory with the person's own password, to check that password | Part 2 — How the password is checked |
| EAP-TTLS | an 802.1X login method that builds a TLS tunnel first, then sends the name and password inside it | Part 2 — How the password is checked |
| Failover | asking the next server in the list when one doesn't answer within the timeout | Part 3 — Two servers, one directory |
| Status-Server | a RADIUS packet that asks a server whether it is alive, without a test login | Part 3 — Two servers, one directory |
| Message-Authenticator | RADIUS attribute 80, a keyed hash over the whole packet, made with the shared secret | Part 4 — Protecting the RADIUS path |
| RadSec | RADIUS inside a TLS connection, on TCP port 2083, with certificates on both sides | Part 4 — Protecting the RADIUS path |
| Privilege level (priv-lvl) | the TACACS+ attribute, 0 to 15, that dev1 maps to a role | Part 5 — TACACS+: roles from the directory, every command recorded |
| Access-Challenge | a RADIUS answer that means not decided yet: the server asks one more question | Part 6 — A second factor for device logins |
| Break-glass account | a local account on a device that gets in when no AAA server can be reached | Part 7 — Break glass: when no server answers |

## Check your understanding

1. Why does the lab turn off FreeRADIUS's users file?

   <details class="deeper"><summary>Answer</summary>

   So there is one list of people, the directory. Adding, removing and regrouping someone there changes
   every network login, on both RADIUS servers, with nothing to keep in step.

   </details>

2. Why does the desk port use EAP-TTLS with PAP inside, and not PEAP with MS-CHAP version 2?

   <details class="deeper"><summary>Answer</summary>

   radius1 checks passwords by binding to the directory as the person, which needs the password itself.
   PAP inside the TLS tunnel delivers it; MS-CHAP sends only a proof that needs the clear password or its
   Windows-format hash, and ldap1 hands out neither. Against Active Directory the answer changes: a
   RADIUS server joined to the domain lets a domain controller check the proof.

   </details>

3. r1 lists two servers with a 3-second timeout each, and the first one is down. What does a login cost?

   <details class="deeper"><summary>Answer</summary>

   At least 3 seconds more than usual, the wait for the silent first server, times the number of tries it
   gets, before the second one answers. If instead the directory behind both servers is down, the first
   server answers with a reject, about a second later in the lab's capture, and nobody gets in.

   </details>

4. What does RadSec protect that a required Message-Authenticator doesn't?

   <details class="deeper"><summary>Answer</summary>

   Privacy and identity: the whole packet, user name included, is encrypted, and both sides prove who
   they are with certificates. Message-Authenticator only signs the packet.

   </details>

5. Give two things a second factor on RADIUS logins does not protect against.

   <details class="deeper"><summary>Answer</summary>

   Any two of: a session that is already open, a compromised AAA server, a forged reply on the path
   (BlastRADIUS), and the local break-glass account, which never asks the server.

   </details>

## Further consideration

- **Bind or read.** FreeRADIUS's documentation prefers reading the stored password over binding. Which
  would you choose for an office of 50, and for a campus of 50,000 logins an hour? What would the
  service account then be allowed to read?
- **Where the servers live.** With two sites, should each site's devices list their local server first?
  What happens to logins at a site whose link to the directory is down?
- **Per-command authorization.** It lets the server approve every command, but every command then waits
  for the server. When is that worth it?
- **The sealed password.** Who keeps the break-glass password, how is it changed on every device after
  use, and how do you test that it still works without using it?
- **Reject or silence.** When the directory fails, should your RADIUS servers answer Access-Reject or
  nothing at all? Think of a router with a local break-glass account, and of a switch port where the
  device falls back to a guest VLAN when no server answers.

## Where you'll see this

- `aaa-office-radius-directory`: Parts 1 and 2.
- `aaa-office-radius-resilient`: Parts 3 and 4.
- `aaa-office-eap-tls`: Part 2, logins without a password, and Part 6, a one-time code.
- `aaa-office-accounting`: the accounting fold of Part 5.
- `aaa-office-tacacs`: Part 5.
- `aaa-office-break-glass`: Part 7.
- `aaa-troubleshooting`: all of it, as tickets.

## Reference

- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): June 2000, Rigney, Willens, Rubens and
  Simpson; §1 modem pools and a single database of users, key features (shared secret never sent,
  passwords hidden from snooping, extensible attributes), §2 Proxy-State copied unmodified and in order,
  retry and fallback "the topic of current research", §2.1 challenge/response with smart cards, §2.2 the
  challenge handshake needs the cleartext password, §2.3 proxies, §2.4 "Why UDP?", §2.6 keep-alives
  discouraged, §3 packet format, Codes, the Response Authenticator formula, port 1812 and the early 1645, §4.4 Access-Challenge,
  §5 attribute format and unknown types ignored, §5.24 State, §5.33 Proxy-State, §8 password hiding not
  subjected to significant cryptanalysis, §11 originally developed by Steve Willens of Livingston
  Enterprises for the PortMaster
- [RFC 2058: RADIUS](https://www.rfc-editor.org/rfc/rfc2058.html): January 1997, the first RADIUS RFC
  (obsoleted by RFC 2138, which RFC 2865 obsoletes)
- [draft-grant-tacacs-02: The TACACS+ Protocol Version 1.78](https://www.ietf.org/archive/id/draft-grant-tacacs-02.txt):
  the Internet-Draft known as "The Draft", dated January 1997
- [RFC 927: TACACS user identification Telnet option](https://www.rfc-editor.org/rfc/rfc927.html): Brian A.
  Anderson, BBN, December 1984
- [RFC 1492: An access control protocol, sometimes called TACACS](https://www.rfc-editor.org/rfc/rfc1492.html):
  Craig Finseth, University of Minnesota, July 1993; its Background section, used in the Introduction (ARPANET's dial-up nodes, Cisco's
  extended TACACS, the decision "delegated to a host", no copy of the original specification)
- [Interlink Networks: History of the RADIUS Server](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm):
  John Vollbrecht's account; Merit's 1991 search for dial-in servers, NSFnet, Steve Willens of Livingston,
  the prototype client in the PortMaster, the IETF RADIUS working group of December 1995
- [FreeRADIUS: About](https://www.freeradius.org/about/): founded June 1999 by Miquel van Smoorenburg and
  Alan DeKok
- [RFC 2866: RADIUS accounting](https://www.rfc-editor.org/rfc/rfc2866.html): §2 keep resending until
  acknowledged, §3 UDP 1813 and the early 1646, §5.2 Acct-Delay-Time, §4.1
  Accounting-Request (reply only when stored, NAS-IP-Address or NAS-Identifier, no User-Password),
  §5.1 Acct-Status-Type values, §5.3 and §5.7 byte counts and session time
- [RFC 2869: RADIUS extensions](https://www.rfc-editor.org/rfc/rfc2869.html): June 2000; §2.1 Interim-Update
  and Acct-Interim-Interval, §5.10 Prompt, §7.1 Message-Authenticator for requests without a
  User-Password
- [RFC 3579: RADIUS support for EAP](https://www.rfc-editor.org/rfc/rfc3579.html): §2.1 EAP carried in
  Access-Challenge rounds, §3.2 Message-Authenticator (attribute 80, 18 bytes, HMAC-MD5 over the whole
  packet keyed with the shared secret; required with EAP-Message; a bad one silently discarded)
- [RFC 2868: RADIUS attributes for tunnel protocol support](https://www.rfc-editor.org/rfc/rfc2868.html): June
  2000; §1 compulsory tunneling in dial-up networks
- [RFC 3580: IEEE 802.1X RADIUS usage guidelines](https://www.rfc-editor.org/rfc/rfc3580.html): September 2003;
  §3.31 VLAN assignment with Tunnel-Type 13, Tunnel-Medium-Type 802 and Tunnel-Private-Group-ID, a
  wireless host kept in its VLAN across a campus, the VLAN ID as a string
- [RFC 5080: Common RADIUS implementation issues](https://www.rfc-editor.org/rfc/rfc5080.html): §2.2.1
  retransmission (IRT 2 s, MRC 5, MRT 16 s, MRD 30 s by default and SHOULD be 5 to 30 s, RAND ±0.1, the
  3,000-NAS example), §2.10 same Identifier and Request Authenticator on a retransmission
- [RFC 5176: Dynamic authorization extensions to RADIUS](https://www.rfc-editor.org/rfc/rfc5176.html): §2.1
  Disconnect-Request, §2.3 UDP port 3799
- [RFC 5281: EAP-TTLS](https://www.rfc-editor.org/rfc/rfc5281.html): §2 motivation (dictionary attacks on
  challenge-response, legacy password protocols, identity not observable), §7 the two phases, §7.3
  "anonymous" as the outer identity, §11.2.5 PAP inside the tunnel
- [RFC 5607: RADIUS authorization for NAS management](https://www.rfc-editor.org/rfc/rfc5607.html): July
  2009; §1 Service-Type's two console-era levels, more levels and management protocols today; §6.4
  Management-Privilege-Level (attribute 136, a four-octet integer)
- [RFC 5997: Status-Server in RADIUS](https://www.rfc-editor.org/rfc/rfc5997.html): Alan DeKok, August 2010;
  §1 the code reserved in RFC 2865 without details, §1.1 Message-Authenticator against spoofing, §2,
  §2.1 why a test Access-Request is inappropriate, §4.3 probing a server and failing over
- [RFC 6238: TOTP](https://www.rfc-editor.org/rfc/rfc6238.html): May 2011; §5.2 the 30-second time step as a
  balance between security and usability, at most one step of delay
- [RFC 4226: HOTP](https://www.rfc-editor.org/rfc/rfc4226.html): the counter-based algorithm TOTP extends
- [RFC 6613: RADIUS over TCP](https://www.rfc-editor.org/rfc/rfc6613.html): May 2012, Experimental; §2.6
  Status-Server as the watchdog, §2.6.1 no retransmission over a working connection
- [RFC 6614: TLS encryption for RADIUS](https://www.rfc-editor.org/rfc/rfc6614.html): May 2012, Experimental;
  §1 roaming, eduroam and static trust, §1.3 document status (open questions), §8 first implemented as "RADSec" by Open Systems Consultants in
  Radiator, European Commission co-funding, Appendix C crypto-agility; §2.1 TCP port 2083, §2.3 TLS 1.1
  or later, mutual authentication with X.509 certificates and the fixed
  secret `radsec`, §6 no integrity-only ciphersuites
- [RFC 7360: DTLS as a transport layer for RADIUS](https://www.rfc-editor.org/rfc/rfc7360.html): September
  2014, Experimental; §1.3 document status (open questions) and no head-of-line blocking, §10.1 crypto-agility, §2.1 the fixed secret
  `radius/dtls`, §3.1 UDP 2083
- [RFC 6421: Crypto-agility requirements for RADIUS](https://www.rfc-editor.org/rfc/rfc6421.html): §1.1 the
  RADIUS Extensions working group's work item of 2006 (message digest, key wrap, password hiding), §1.3
  Experimental first, then the Standards Track
- [RFC 3588](https://www.rfc-editor.org/rfc/rfc3588.html) (September 2003) and
  [RFC 6733: Diameter base protocol](https://www.rfc-editor.org/rfc/rfc6733.html) (October 2012): §1 what
  RADIUS lacks (failover, transmission-level security, reliable transport, agents, server-initiated
  messages, capability negotiation, peer discovery) and transition through gateways, §2.1 ports 3868 and
  5658
- [RFC 9765: RADIUS/1.1](https://www.rfc-editor.org/rfc/rfc9765.html): April 2025, Experimental; §1 why
  RADIUS/TLS kept MD5 and why that was "likely wrong", FIPS 140; ALPN
  `radius/1.1`, no shared secret, MD5 or Message-Authenticator, the Token field, TLS 1.3 or later, TLS
  and DTLS
- [RFC 8907: TACACS+](https://www.rfc-editor.org/rfc/rfc8907.html): September 2020, Dahm, Ota, Medway Gash,
  Carrel and Grant; §1 widely deployed today, mainly for device administration (Introduction), "The Draft" (Carrel and Grant, version 1.78, January 1997; §10 says 1998), the separation of
  the three A's, TCP for reliable delivery, no link between authentication and authorization; §3.4 TCP
  port 49, §4.5 obfuscation, §10.1 what an attacker on the path can do, §10.5 a separated network, §8.2
  per-command authorization (`cmd`, `cmd-arg`), §8.3 an accounting start for every command entered, §9
  privilege levels 0 to 15
- [RFC 9887: TACACS+ over TLS 1.3](https://www.rfc-editor.org/rfc/rfc9887.html): December 2025, Standards
  Track; TCP port 300, TLS 1.3 minimum, obfuscation MUST NOT be used
- [BlastRADIUS (blastradius.fail)](https://www.blastradius.fail/): the researchers (Goldberg, Haller,
  Heninger, Milano, Shumow, Stevens, Suhl), their 2024 paper, MD5 collision first shown in 2004, no
  cryptographic agility in RADIUS, where RADIUS is used today (Introduction); its
  [attack details](https://www.blastradius.fail/attack-details), with
  [CVE-2024-3596](https://www.cve.org/CVERecord?id=CVE-2024-3596): the chosen-prefix collision carried
  in Proxy-State, the 3 to 6 minute proof of concept, Message-Authenticator sent and required in every
  request and response and first in an Accept or Reject, a client that doesn't require it is
  vulnerable, RadSec, EAP protected, MFA not a mitigation
- [FreeRADIUS security advisories](https://www.freeradius.org/security/): BlastRADIUS; upgrading alone
  doesn't set the flags
- FreeRADIUS 3.2.7 source, [`raddb/radiusd.conf.in`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/radiusd.conf.in):
  `require_message_authenticator` and `limit_proxy_state`, their `yes`, `no` and `auto` meanings, `auto`
  not kept across restarts; [`raddb/mods-available/ldap`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/mods-available/ldap): more than one
  `server`, `net_timeout`, `srv_timelimit`, `res_timeout`, `pool` `retry_delay`;
  [`raddb/mods-available/mschap`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/mods-available/mschap): `ntlm_auth`, winbindd, the
  command-line test; [`raddb/mods-available/totp`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/mods-available/totp);
  [`raddb/policy.d/control`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/policy.d/control): `do_not_respond`;
  [`raddb/proxy.conf`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/raddb/proxy.conf): `response_window`, `zombie_period`, `status_check`,
  `check_interval`, `revive_interval`, the 10% example;
  [`src/modules/rlm_ldap/rlm_ldap.c`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/src/modules/rlm_ldap/rlm_ldap.c) and
  [`src/main/auth.c`](https://github.com/FreeRADIUS/freeradius-server/blob/release_3_2_7/src/main/auth.c): no LDAP connection returns `fail`, a failed authorize
  section answers Access-Reject
- [FreeRADIUS 3.2: LDAP authentication](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/authentication.html):
  bind-as-user works only with PAP (including EAP-TTLS/PAP); slow; reading the password preferred
- [FreeRADIUS 3.2: LDAP password storage](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/password_storage.html):
  MS-CHAP needs a clear-text or NT-hashed password; PAP the only method for other hashes; no perfect solution, left to the administrator
- [InkBridge Networks: RADIUS protocol and password compatibility](https://www.inkbridgenetworks.com/blog/blog-10/radius-protocol-and-password-compatibility-57):
  PEAP and EAP-MSCHAPv2 follow the MS-CHAP row; EAP-TTLS/PAP follows PAP
- [Samba: ntlm_auth(1)](https://www.samba.org/samba/docs/current/man-html/ntlm_auth.1.html): uses
  winbind for the domain's user and authentication data; `--allow-mschapv2`, `--request-nt-key`
- [Microsoft Learn: Network Policy Server overview](https://learn.microsoft.com/en-us/windows-server/networking/technologies/nps/nps-top):
  NPS as a domain member uses AD DS as its user account database
- [Microsoft Learn: Deploy password-based 802.1X authenticated wireless access](https://learn.microsoft.com/en-us/windows-server/networking/core-network-guide/cncg/wireless/a-deploy-8021x-wireless-access):
  PEAP-MS-CHAP v2 easier to deploy than EAP-TLS, only the RADIUS server needs a certificate
- [pam_radius](https://github.com/FreeRADIUS/pam_radius), release 3.0.0: `pam_radius_auth.conf`
  (servers tried in order, default timeout 3 seconds and kept between 3 and 60, the next server only
  when one doesn't respond), USAGE (`retry`, `privilege_level`, `require_message_authenticator`,
  `prompt`, `max_challenge`, `prompt_attribute`, challenges answered), source
  (`src/pam_radius_auth.c`: a Message-Authenticator in every Access-Request, "All RADIUS servers failed
  to respond" and PAM_AUTHINFO_UNAVAIL, accounting Start and Stop from the session hooks)
- [event-driven-servers (tac_plus-ng)](https://github.com/MarcJHuber/event-driven-servers): the TACACS+
  server tacacs1 runs, with its MAVIS back ends
- [Nokia SR Linux 25.10: Securing access](https://documentation.nokia.com/srlinux/25-10/books/config-basics/secur-access.html):
  server groups and the next method when no server answers, a RADIUS reject passed on to the next
  method, `priv-lvl` to role mapping, command accounting start-stop, the default `admin` and `linuxadmin`
  users and their default password, to be changed as soon as possible
- [NIST SP 800-53 rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2 discussion
  (local logon accounts used when network resources are unavailable, "accounts of last resort", kept
  apart from emergency accounts), AC-2(2) automated temporary and emergency account management, IA-2(1)
  multi-factor authentication to privileged accounts
- aaa-office lab files and captures (PYITE, Dec 2026): radius1's clients.conf, eap module and rlm_ldap
  settings, r1's pam_radius_auth.conf and PAM stack, sw1's hostapd.conf (`eap_reauth_period=3600`) and
  RadSec proxy, dev1's AAA configuration, the groups on ldap1, radtest answers, radius1's log and
  tacacs1's accounting log from the dispatcher capture of Dec 24, and each lab's checks
